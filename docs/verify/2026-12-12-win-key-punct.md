# Win 键 / 菜单键打出中文标点（远程 #42，`D-019`）

- 日期：2026-12-12
- 范围：`crates/winxime-tsf/src/text_input_processor.rs`（新增 `should_send_to_rime` 判据 + 三组单测）。
- 不改：`librime` 的 `vk_to_xk`（上游只读）、方案 punctuator、服务端。

## 1. 根因链（本机取证，未运行程序）

| 环节 | 事实 |
| --- | --- |
| 入口过滤 | `process_key_event` 只挡 `VK_SHIFT` / `VK_CONTROL` / `VK_MENU` 三个通用修饰键；`VK_LWIN`(0x5B) / `VK_RWIN`(0x5C) / `VK_APPS`(0x5D) / `VK_SLEEP`(0x5F) 直接往下走 |
| 转换 | `vk_to_xk_with_shift` 只特判 `0x87`(F24) 与 F1–F23，其余交给 `librime::vk_to_xk` |
| 上游表 | `crates/librime/src/key.rs` 的 `vk_to_xk` 分支结尾是 `_ => vk as i32`：**未登记 VK 原值回退**；表里没有 0x5B–0x5F、没有 0x2C/0x2D/0x2F/0x6C、也没有 0xA0 以上 |
| X11 语义 | 91/92/93/95 在 X11 里就是 `[` `\` `]` `_` 的 keysym（ASCII 区与 keysym 一一对应） |
| 症状 | 方案 punctuator 把 `[` 转成「【」等；出厂 wubi86 的 `[` 是列表型，于是表现为"凭空弹出候选栏" |

同一根因的其它键（报告未提，本次一并覆盖）：`VK_SNAPSHOT`(0x2C→`,`)、`VK_INSERT`(0x2D→`-`)、`VK_HELP`(0x2F→`/`)、`VK_SEPARATOR`(0x6C→`l`)，以及 **0xA0–0xFF 全部**（Latin-1 keysym 区，`VK_BROWSER_*` / `VK_MEDIA_*` / `VK_LSHIFT`–`VK_RMENU` 都在里面）。

## 2. 修法

`should_send_to_rime(vk)`：`librime::vk_to_xk(vk) == vk as i32` 即视为"librime 不认识"，交还宿主；只有空格、主键盘数字 0–9 这两个合法身份映射与内部协议键 `VK_F24` 例外。

## 3. 证据

| 平台 | 命令或步骤 | 实际输出 | 覆盖范围 |
| --- | --- | --- | --- |
| Windows 11 / nightly-2026-07-03 | 读 `libimedesktop/crates/librime/src/key.rs` 的 `vk_to_xk` | 分支表止于 `0x41..=0x5A` / `0x30..=0x39`，其余 `_ => vk as i32`；无 0x5B–0x5F / 0x2C–0x2F / 0x6C / 0xA0+ 分支 | 原值回退确实存在且覆盖上述键 |
| 同上 | `rustc +nightly-2026-07-03 --edition 2021 -Zunpretty=ast-tree crates/winxime-tsf/src/text_input_processor.rs` | 退出码 0，无 `error` | 改动后文件语法有效 |
| 同上 | 独立复刻 `vk_to_xk` 映射表的探针程序（临时 crate，用完即删） | 判据拦下 178 个 VK，含 `0x5b 0x5c 0x5d 0x5f 0x2c 0x2d 0x2f 0x6c` 与 `0xa0–0xff`；字母/数字/空格/编辑键/标点/小键盘/F24 全部放行；断言失败 0 | 判据逻辑与预期一致 |
| 同上 | 新增单测 `unmapped_vk_keys_are_not_sent_to_rime` / `typing_and_composition_keys_still_reach_rime` / `rime_only_receives_keys_it_can_interpret` | `cargo test -p winxime-tsf` → **9 passed / 0 failed**（含这三个）；`cargo test --workspace` → 205 passed / 1 ignored | 回归防线生效 |

## 4. 未做 / 待用户

- `cargo build --quiet` 退出码 0，`cargo clippy --workspace --all-targets` 本仓代码 0 lint（见 [2026-12-12-shared-cargo-target.md](2026-12-12-shared-cargo-target.md)）。
- **实机验收**（禁止我自己运行程序）：中文态、wubi86，分别单按左 Win / 右 Win / 菜单键 / Sleep / PrintScreen / Insert——编辑框不应出现任何字符，也不应弹出候选栏；随后正常打字、选字、方向键、小键盘数字、`;` `.` `/` 输入标点必须不受影响；`F24` 上屏链路（候选栏 🎙️ 语音上屏、粘贴提交）仍需正常。
- 未处理：Win 组合键（Win+D 等）中 Win 本身被挡后，其后续字母仍带 `mods=0` 进 rime；是否"Win 按下期间整体放行"另议。
