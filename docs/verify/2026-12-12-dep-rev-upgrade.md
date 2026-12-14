# 依赖 rev 升级：`a4bf08a` → 修复提交 `0cf9d76`（`D-022`）

- 日期：2026-12-12
- 范围：`Cargo.toml`（8 个 core 依赖 rev）、`Cargo.lock`（9 行 `source` + 3 行依赖边）、上游 `ximeiorg/libimedesktop`（PR #13，一行依赖）。
- 不改：本仓任何 Rust 源码（上一轮补的 `AppMetadata::data_dir_name` 已覆盖这次字段变化）。

## 1. 为什么不是直接钉 `main`（`698b9a5`）

`main` 的 `698b9a5` 在 Windows 上**编不过**：

```
error[E0433]: cannot find module or crate `windows` in this scope
  --> crates/xime-rime/src/key.rs:177:9
```

`2fb5d89` 给 `xime-rime` 新增的 `src/key.rs` 在 `#[cfg(target_os = "windows")]` 下调用
`GetAsyncKeyState` / `GetKeyState`，但 `crates/xime-rime/Cargo.toml` 没有 `windows` 依赖。
上游在 macOS 开发、`xime-rime` 也不在 `default-members` 里，所以这段 cfg 从未参与编译。

修在上游（`ximeiorg/libimedesktop#13`，提交 `0cf9d76`）：

```toml
[target.'cfg(windows)'.dependencies]
windows = { version = "0.62.2", features = ["Win32_UI_Input_KeyboardAndMouse"] }
```

feature 集合与 `crates/librime` 里同一段 key 映射代码完全一致（两边是同一份逻辑）。

## 2. 这次升级带进来的上游改动（`a4bf08a..0cf9d76`，12 个提交）

- `cea6032` `xime-rime` 的 `Drop` 不再 finalize —— 多会话宿主关一个会话不再拆掉整个运行时
- `8b6f79f` / `cc0d1cc` macOS 上「方案词表」改本地解析、不再提供该页（不影响 Windows）
- `f8077a5` 「方案选单快捷键」从选项页搬到快捷键页
- `bfb119d` `rime_init_with` 支持指定 librime 日志目录
- `c1e95cb` 「恢复默认方案」改成方案包页的显式按钮，卸载不再自动还原
- `10ef670` 部署成功后自动重启输入法；应用配置目录改到数据根下
- `a40a7b5` / `b86f5a6` / `2fb5d89` / `463a1a7` / `fc46442` / `698b9a5` libxime 纯 Rust 后端的接入与回退、key 模块、依赖钉 rev、同步部署
- 结构性变化：`xime-config` 改为依赖 `xime-rime`，两者都引入 `librime` / `libxime` 双后端 feature（默认 `librime`，宿主不用改）

## 3. 证据

| 平台 | 命令或步骤 | 实际输出 | 覆盖范围 |
| --- | --- | --- | --- |
| Windows 11 / nightly-2026-07-03 | `cargo build -p xime-rime`（上游工作区，`698b9a5`） | **失败**：`E0433 cannot find module or crate 'windows'`（`key.rs:177`） | 确认上游 Windows 缺口 |
| 同上 | 同上，打上 `0cf9d76` 的修复后 | **退出码 0**（30.7s） | 修复有效 |
| 同上 | `git push origin fix/xime-rime-windows-key-deps` | `* [new branch]` 推送成功 | 分支已上远端 |
| GitHub API | `POST /repos/ximeiorg/libimedesktop/pulls` | **PR #13 已创建**（open） | 上游流程 |
| 同上 | `cargo fetch`（移开 `[patch]`） | 9 个包全部 `Adding … libimedesktop.git?rev=0cf9d760…` | 锁文件重指到新 rev |
| 同上 | `cargo build --quiet` | **退出码 0** | 宿主适配新 rev 可编译 |
| 同上 | `cargo test --workspace` | **205 passed / 0 failed / 1 ignored** | 行为无回归 |
| 同上 | `cargo clippy --workspace --all-targets` | 退出码 0；本仓 **0 lint**（上游 4 处既有告警仍在） | 无新增 lint |
| 同上 | `git diff Cargo.lock` | 12 增 / 10 删 = 9 行 `source`（rev）+ `xime-config` 的 `librime`→`xime-rime` + `xime-rime` 新增 `thiserror` / `windows`；无其它版本漂移 | 锁文件最小化 |

## 4. 遗留

- **PR #13 待合并**。合并后：① `Cargo.toml` 的 8 处 rev 改成合并提交；② 本地克隆 `git checkout` 到同一提交（`[patch]` 必须与 rev 逐字一致，见 `D-018`）。
- 本地克隆现在停在分支 `fix/xime-rime-windows-key-deps`（= `0cf9d76`），与钉的 rev 相同，所以本地 `[patch]` 编的就是锁文件声明的那份代码。
- 升级后**未实机验证**：部署后是否真的自动重启输入法、配置目录落到 `%APPDATA%\Xime` 下、「恢复默认方案」按钮行为（这三项是上游这次带来的行为变化），要重建后跑一次 `.\rebuild.ps1` + 打开设置页确认。
