//! 引擎（`winxime-server.exe`）不在时的自愈。
//!
//! 2026-12-14 实机故障：TSF 前端（System32 里的 DLL + CTF 注册）一直在，引擎进程却没了——
//! `Run\XimeServer` 指向早被删掉的 `C:\Program Files\Xime\`，开发暂存目录又被改名，
//! 于是每次开机都静默启动失败。TSF 连不上管道就把按键原样交还宿主，表现是「输入法
//! 装好了，但只能打英文」，日志里连一条 INFO 都没有（见 `D-028`）。
//!
//! 本模块让 TSF 自己把引擎拉起来。三条硬约束：
//!
//! 1. **先复查、再拉起**：服务端启动时若发现已有引擎，会先把它关掉再接管
//!    （`winxime-server` 的 `main` 里那一段）。误判一次就会打断用户正在打的字，
//!    所以拉起前用 2 秒口径单独探一次管道。
//! 2. **绝不阻塞宿主 UI 线程**：探测、拉起、等待就绪全在后台线程里；调用方只拿一个 bool。
//! 3. **单飞 + 冷却**：多个宿主进程可能同时发现引擎不在（每个 TIP 实例各有一份状态）。
//!    用独占锁文件跨进程串行化，并给 30 秒冷却，避免每次按键都去拉起。

use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::OnceLock;
use std::time::{Duration, Instant};
use tracing::{debug, info, warn};
use winreg::enums::{HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE};
use winreg::RegKey;

/// 调试用：显式指定引擎路径（优先级最高，便于在一台机器上验多个构建）。
const ENV_OVERRIDE: &str = "XIME_SERVER_EXE";
const SERVER_EXE: &str = "winxime-server.exe";
/// 安装版一直写这条自启动（`main.wxs` 的 `RunStartup` 组件）。
const RUN_KEY: &str = "SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Run";
const RUN_VALUE: &str = "XimeServer";
/// 引擎真实路径的权威记录：MSI 与 `rebuild.ps1` 都写，`winxime-tsf-register` 卸载时删。
const SERVER_PATH_KEY: &str = "SOFTWARE\\Xime";
const SERVER_PATH_VALUE: &str = "ServerPath";

/// 同一次故障里不要每个键都去拉起。
const COOLDOWN: Duration = Duration::from_secs(30);
/// 拉起后等管道就绪的上限：首次启动要做 rime 部署，给宽一点。
const READY_TIMEOUT: Duration = Duration::from_secs(15);
const POLL_INTERVAL: Duration = Duration::from_millis(250);
/// `CreateProcess` 不能弹控制台窗口（debug 构建的 server 带控制台）。
const CREATE_NO_WINDOW: u32 = 0x0800_0000;
/// `ERROR_SHARING_VIOLATION`：锁文件被别人独占，说明有人正在拉起。
const ERROR_SHARING_VIOLATION: i32 = 32;

static IN_FLIGHT: AtomicBool = AtomicBool::new(false);
static LAST_ATTEMPT_MS: AtomicU64 = AtomicU64::new(0);

/// 是否正在后台恢复（按键路径据此跳过会阻塞 1 秒的连接尝试）。
pub fn is_recovering() -> bool {
    IN_FLIGHT.load(Ordering::Acquire)
}

/// 踢一次后台恢复；真正起了线程才返回 `true`。
///
/// 冷却中、已有恢复在跑、线程起不来都返回 `false`（调用方只需照常放行按键）。
pub fn kick_recovery() -> bool {
    if IN_FLIGHT.swap(true, Ordering::AcqRel) {
        return false;
    }
    if !cooldown_elapsed(
        LAST_ATTEMPT_MS.load(Ordering::Acquire),
        now_ms(),
        COOLDOWN.as_millis() as u64,
    ) {
        IN_FLIGHT.store(false, Ordering::Release);
        return false;
    }
    LAST_ATTEMPT_MS.store(now_ms(), Ordering::Release);

    let spawned = std::thread::Builder::new()
        .name("xime-engine-recovery".to_string())
        .spawn(recover_in_background);
    match spawned {
        Ok(_) => true,
        Err(e) => {
            warn!("无法创建引擎恢复线程（{e}）：输入法会继续退化为英文输入");
            IN_FLIGHT.store(false, Ordering::Release);
            false
        }
    }
}

fn recover_in_background() {
    recover_blocking();
    IN_FLIGHT.store(false, Ordering::Release);
}

fn recover_blocking() {
    // 复查：宁可多等 2 秒，也不能把正在跑的引擎顶掉。
    if winxime_ipc::check_server_running() {
        debug!("引擎恢复：复查时管道已可用，跳过拉起");
        return;
    }

    let candidates = candidate_paths();
    let Some(server) = first_existing(&candidates) else {
        warn!(
            "输入法引擎（{SERVER_EXE}）没在运行，也没找到它的可执行文件，中文输入暂时不可用（只能打英文）。\
             已查这些位置：{}。下一步：重新运行 rebuild.ps1（管理员）或重装 MSI，安装脚本会写好 ServerPath。",
            candidates
                .iter()
                .map(|p| p.display().to_string())
                .collect::<Vec<_>>()
                .join("；")
        );
        return;
    };

    let lock = acquire_launch_lock();
    if lock.is_busy() {
        debug!("引擎恢复：另一个进程正在拉起，本次跳过");
        return;
    }
    // 拿到锁之后再复查一次：等锁期间别人可能已经把引擎拉起来了。
    if winxime_ipc::check_server_running() {
        debug!("引擎恢复：等锁期间引擎已就绪");
        return;
    }

    match spawn_server(&server) {
        Ok(pid) => info!(
            "引擎未运行，已在后台拉起 {}（pid {pid}），等待管道就绪",
            server.display()
        ),
        Err(e) => {
            warn!("拉起引擎失败：{}（{e}）：中文输入仍不可用，请检查该文件是否存在且可执行", server.display());
            return;
        }
    }

    let deadline = Instant::now() + READY_TIMEOUT;
    while Instant::now() < deadline {
        if winxime_ipc::check_server_running() {
            info!("引擎已就绪，中文输入恢复");
            return;
        }
        std::thread::sleep(POLL_INTERVAL);
    }
    warn!(
        "已拉起引擎，但 {} 秒内管道仍未就绪：{}（首次启动要做 rime 部署，可稍等或看 server.log）",
        READY_TIMEOUT.as_secs(),
        server.display()
    );
}

/// 按优先级列出可能的引擎路径（去重，**不**过滤存在性——找不到时要能把查过的地方写进日志）。
fn candidate_paths() -> Vec<PathBuf> {
    let mut raw: Vec<PathBuf> = Vec::new();

    if let Some(value) = std::env::var_os(ENV_OVERRIDE) {
        raw.push(PathBuf::from(value));
    }
    // 权威记录：安装程序 / rebuild.ps1 写得最准。
    for value in [
        reg_string(HKEY_LOCAL_MACHINE, SERVER_PATH_KEY, SERVER_PATH_VALUE),
        reg_string(HKEY_CURRENT_USER, SERVER_PATH_KEY, SERVER_PATH_VALUE),
    ]
    .into_iter()
    .flatten()
    {
        raw.push(PathBuf::from(value));
    }
    // 自启动项：老版本只写了这一条，值里可能带参数或引号。
    for value in [
        reg_string(HKEY_CURRENT_USER, RUN_KEY, RUN_VALUE),
        reg_string(HKEY_LOCAL_MACHINE, RUN_KEY, RUN_VALUE),
    ]
    .into_iter()
    .flatten()
    {
        if let Some(program) = program_from_command(&value) {
            raw.push(program);
        }
    }
    // 最后兜底：安装版的固定目录。
    for var in ["ProgramFiles", "ProgramFiles(x86)"] {
        if let Some(base) = std::env::var_os(var) {
            raw.push(PathBuf::from(base).join("Xime").join(SERVER_EXE));
        }
    }

    dedup_paths(raw)
}

fn reg_string(root: winreg::HKEY, subkey: &str, value: &str) -> Option<String> {
    RegKey::predef(root)
        .open_subkey(subkey)
        .ok()?
        .get_value::<String, _>(value)
        .ok()
}

/// 从 `Run` 的值里取出可执行文件路径：既可能是 `"C:\a b\x.exe" -q`，也可能不带引号。
fn program_from_command(raw: &str) -> Option<PathBuf> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }
    if let Some(rest) = trimmed.strip_prefix('"') {
        let end = rest.find('"')?;
        return Some(PathBuf::from(&rest[..end]));
    }
    let end = trimmed.find(char::is_whitespace).unwrap_or(trimmed.len());
    Some(PathBuf::from(&trimmed[..end]))
}

fn dedup_paths(paths: Vec<PathBuf>) -> Vec<PathBuf> {
    let mut seen: Vec<String> = Vec::new();
    let mut out: Vec<PathBuf> = Vec::new();
    for path in paths {
        let key = path.to_string_lossy().to_lowercase();
        if seen.contains(&key) {
            continue;
        }
        seen.push(key);
        out.push(path);
    }
    out
}

fn first_existing(paths: &[PathBuf]) -> Option<PathBuf> {
    paths.iter().find(|path| path.is_file()).cloned()
}

fn spawn_server(path: &Path) -> std::io::Result<u32> {
    use std::os::windows::process::CommandExt;
    use std::process::{Command, Stdio};

    let mut command = Command::new(path);
    if let Some(dir) = path.parent() {
        command.current_dir(dir);
    }
    // 服务器的输出不该继承宿主的控制台/管道；它自己写 %APPDATA%\Xime\logs。
    command
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    command.creation_flags(CREATE_NO_WINDOW);
    command.spawn().map(|child| child.id())
}

enum LaunchLock {
    /// 拿到独占句柄；`None` = 锁文件建不出来，退化为「不做跨进程串行化」。
    /// 句柄只在 `recover_blocking` 期间需要活着（Drop 即释放），故不读它。
    Held { _guard: Option<std::fs::File> },
    /// 另一个进程正持有独占锁 = 正在拉起。
    Busy,
}

impl LaunchLock {
    fn is_busy(&self) -> bool {
        matches!(self, LaunchLock::Busy)
    }
}

fn acquire_launch_lock() -> LaunchLock {
    use std::os::windows::fs::OpenOptionsExt;

    let Some(base) = std::env::var_os("LOCALAPPDATA") else {
        return LaunchLock::Held { _guard: None };
    };
    let dir = PathBuf::from(base).join("Xime").join("run");
    if let Err(e) = std::fs::create_dir_all(&dir) {
        debug!("锁目录不可用（{e}）：本次不做跨进程串行化");
        return LaunchLock::Held { _guard: None };
    }
    let path = dir.join("engine-launch.lock");
    // share_mode(0) = 独占打开：别人持有时这里报 sharing violation。
    // truncate(false)：锁文件的内容不被使用，绝不能顺手清空（那是文件内容语义，不是锁）。
    match std::fs::OpenOptions::new()
        .create(true)
        .write(true)
        .truncate(false)
        .share_mode(0)
        .open(&path)
    {
        Ok(file) => LaunchLock::Held {
            _guard: Some(file),
        },
        Err(e) if e.raw_os_error() == Some(ERROR_SHARING_VIOLATION) => LaunchLock::Busy,
        Err(e) => {
            debug!("锁文件打不开（{e}）：本次不做跨进程串行化");
            LaunchLock::Held { _guard: None }
        }
    }
}

fn now_ms() -> u64 {
    static START: OnceLock<Instant> = OnceLock::new();
    START.get_or_init(Instant::now).elapsed().as_millis() as u64
}

/// 距上次尝试是否已过冷却；`last_ms == 0` 表示从没试过。
fn cooldown_elapsed(last_ms: u64, now_ms: u64, cooldown_ms: u64) -> bool {
    last_ms == 0 || now_ms.saturating_sub(last_ms) >= cooldown_ms
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn program_path_is_taken_from_run_value() {
        assert_eq!(
            program_from_command(r#""C:\Program Files\Xime\winxime-server.exe" -q"#),
            Some(PathBuf::from(r"C:\Program Files\Xime\winxime-server.exe"))
        );
        assert_eq!(
            program_from_command(r"C:\Xime\winxime-server.exe -q"),
            Some(PathBuf::from(r"C:\Xime\winxime-server.exe"))
        );
        assert_eq!(
            program_from_command(r"C:\Xime\winxime-server.exe"),
            Some(PathBuf::from(r"C:\Xime\winxime-server.exe"))
        );
        assert_eq!(program_from_command("   "), None);
        assert_eq!(program_from_command("\"unterminated"), None);
    }

    #[test]
    fn duplicate_candidates_are_collapsed_case_insensitively() {
        let deduped = dedup_paths(vec![
            PathBuf::from(r"C:\A\winxime-server.exe"),
            PathBuf::from(r"C:\B\winxime-server.exe"),
            PathBuf::from(r"c:\a\WINXIME-SERVER.EXE"),
        ]);
        assert_eq!(deduped.len(), 2);
        assert_eq!(deduped[0], PathBuf::from(r"C:\A\winxime-server.exe"));
        assert_eq!(deduped[1], PathBuf::from(r"C:\B\winxime-server.exe"));
    }

    #[test]
    fn only_existing_candidates_are_used() {
        let dir = std::env::temp_dir().join(format!("xime-launcher-{}", std::process::id()));
        let _ = std::fs::create_dir_all(&dir);
        let real = dir.join(SERVER_EXE);
        let _ = std::fs::write(&real, b"");
        let missing = dir.join("nope.exe");

        assert_eq!(
            first_existing(&[missing.clone(), real.clone()]),
            Some(real)
        );
        assert_eq!(first_existing(&[missing]), None);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn cooldown_blocks_immediate_retry() {
        assert!(cooldown_elapsed(0, 1_000, 30_000));
        assert!(!cooldown_elapsed(1_000, 1_500, 30_000));
        assert!(cooldown_elapsed(1_000, 31_000, 30_000));
        // 时钟回退（now < last）按「还没到」处理，宁可少拉一次。
        assert!(!cooldown_elapsed(5_000, 4_000, 30_000));
    }
}
