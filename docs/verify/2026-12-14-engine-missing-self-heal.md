# 引擎进程缺失导致「只能打英文」（`D-028`）

- 日期：2026-12-14
- 范围：`crates/winxime-tsf/src/server_launcher.rs`（新增自愈模块 + 4 个单测）、`text_input_processor.rs`（接线）、`rebuild.ps1`（写 `ServerPath`）、`crates/winxime-server/wix/main.wxs`（MSI 写 `ServerPath`）。
- 不改：`winxime-server` 的启动/接管逻辑（它「发现已有引擎就关掉再接管」是既有设计，本次只保证不自相矛盾）、上游 `libimedesktop`。

## 1. 现场取证（2026-12-14，未运行任何本仓程序）

| 平台 | 命令或步骤 | 实际输出 | 覆盖范围 |
| --- | --- | --- | --- |
| Windows 11 10.0.26100 / 用户 kingz | `Get-Item C:\Windows\System32\winxime_tsf.dll` | 存在，2026-12-12 10:54，4,275,200 B | TSF 前端在位 |
| 同上 | 读 `HKLM\SOFTWARE\Classes\CLSID\{5C1E4D8A-...}\InprocServer32` | `C:\WINDOWS\System32\winxime_tsf.dll`，`ThreadingModel=Apartment` | 注册未指向已删目录 |
| 同上 | 读 `HKLM\SOFTWARE\Microsoft\CTF\TIP\{5C1E4D8A-...}\LanguageProfile\0x00000804\{...}` | `Enable=1`，`Description=曦码·曜输入法` | 语言列表里启用 |
| 同上 | `Get-Process winxime-server` | 无输出 | 引擎**没在运行** |
| 同上 | 枚举 `\\.\pipe\` 里含 `Winxime` 的项 | 无输出（`WinximeNamedPipe` 不存在） | TSF 无管道可连 |
| 同上 | `Test-Path 'C:\Program Files\Xime\winxime-server.exe'` | `False`；`C:\Program Files\Xime` 整个目录不存在 | 自启动指向死路径 |
| 同上 | 读 `HKCU/HKLM ...\CurrentVersion\Run\XimeServer` | `C:\Program Files\Xime\winxime-server.exe` | 每次登录静默失败 |
| 同上 | `Get-Content %APPDATA%\Xime\logs\tsf.log -Tail 6` | 最后一行 `2026-12-14T12:19:29Z Activate: host=DeepSeek Harness.exe`，之后**没有** `start_session: got response` | 按键根本没进引擎 |
| 同上 | `Get-Content %APPDATA%\Xime\logs\server.log -Tail` | 停在 `2026-12-12T10:08Z`（本地 18:08），紧接事件日志 18:08:49 重启 | 引擎从那次重启起消失 |

链路：TSF DLL 被宿主加载 → `OnTestKeyDown` → `process_key_event` → 命名管道 → `winxime-server`。
连不上时 `process_key_event` 直接 `return false`，键原样交给应用——表现就是「输入法装好了，但只能打英文」。

## 2. 为什么会变成这样

1. 2026-12-12 10:54 `rebuild.ps1` 成功：DLL 进 System32、CTF 注册写好、server 从 `D:\cargo-target\msix-pkg` 跑起来。
2. 11:35 暂存目录被改名 `msix-pkg.old-20261212111714`（MSIX 松散文件注册随之失效）。
3. 18:08:49 重启；自启动指向早已删除的 `C:\Program Files\Xime\`，于是**再没有任何东西启动 server**。
4. 重启后 TSF 前端照常被加载（所以语言列表里有输入法、托盘却没有图标——托盘属于 server）。

## 3. 修法（`D-028`）

- 新模块 `server_launcher.rs`：按 `XIME_SERVER_EXE` → `HKLM\SOFTWARE\Xime\ServerPath` → `HKCU\...\ServerPath` → `Run\XimeServer`（剥引号与参数）→ `%ProgramFiles%\Xime\winxime-server.exe` 顺序找引擎；找到后在后台线程拉起并轮询就绪。
- 拉起前用 2 秒口径**单独复查**管道：服务端启动时会关掉已有引擎再接管，误判会打断用户正在打的字。
- 跨进程单飞：`%LOCALAPPDATA%\Xime\run\engine-launch.lock` 以 `share_mode(0)` 独占打开；30 秒冷却，避免每个宿主各拉一个。
- 按键路径不再为「引擎不在」付出每次 1 秒的 `CreateFile` 挂起：恢复在飞或 3 秒退避窗口内直接放行。
- `rebuild.ps1` Step 3c 与 `main.wxs` 的 `RunStartup` 组件写 `HKLM\SOFTWARE\Xime\ServerPath`；卸载由 `winxime-tsf-register -unregister-and-remove` 删除该键。

## 4. 证据

| 平台 | 命令或步骤 | 实际输出 | 覆盖范围 |
| --- | --- | --- | --- |
| Windows 11 / rustc 1.98.0-nightly | `cargo build --quiet`（`CC=CXX=scoop llvm clang-cl`） | 退出码 0；本仓 0 warning（上游 `libimedesktop` 有 4 条 unused 警告，只读不可改） | 改动能编过 |
| 同上 | `cargo test -p winxime-tsf` | `13 passed; 0 failed`（新增 4 个：路径解析、去重、存在性过滤、冷却） | 自愈模块的纯逻辑 |
| 同上 | `cargo test --workspace` | **209 passed / 1 ignored / 0 failed**（server 185、tsf 13、setup 10、tsf-register 1） | 无回归 |
| 同上 | `cargo clippy -p winxime-tsf --all-targets` | 退出码 0，0 warning（`suspicious_open_options` 已用 `.truncate(false)` 消掉） | 本仓 0 lint |
| 同上 | `cargo clippy --workspace --all-targets` | 退出码 0；仅上游 `xime-setup` / `xime-speech-service` 各 2 条 unused | 本仓 0 lint |
| 同上 | `node scripts/doccheck.mjs` / `node scripts/refcheck.mjs` | `doccheck: 通过`；`refcheck: 通过（34 个文件）` | 文档机检 |

## 5. 实机验收（用户执行，我不代跑）

1. 结束 `winxime-server`（任务管理器或托盘退出）→ 在记事本连打 `w`：1~3 秒内候选栏恢复，不用重启记事本。
2. 删掉 `HKCU/HKLM ...\Run\XimeServer`，只留 `HKLM\SOFTWARE\Xime\ServerPath` → 同样能自愈。
3. 把 `winxime-server.exe` 改名为 `.bak` → 打字**不卡**（不再每键 1 秒），`tsf.log` 里一条 WARN 列出查过的路径。
4. 连按 50 键、同时在两个应用里打字 → 只应出现一个 `winxime-server.exe` 进程；已跑着的引擎不应被顶掉。

## 6. 未做 / 遗留

- 「服务未启动」的可见提示（语言栏/托盘）未做：没有 server 就没有托盘与通知通道，要另设计 TSF 侧 UI 线程，单独一轮（已进 `D-028` 的「遗留」）。
- AppContainer（UWP）宿主里 TSF 起不了进程，只能等引擎在别处起来，日志里是 WARN。
- `full-uninstall.ps1` 仍硬依赖 `winxime-tsf-register.exe`，该文件不在时第一步 `exit 1`（另开一轮）。
