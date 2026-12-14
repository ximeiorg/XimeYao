# 进度（PROGRESS）

> 写法与上限见 `WORKFLOW.md §5`；本文件合计 ≤150 行。历史原文见 completed-legacy-progress.md。

## 接手指南

- 当前阶段：候选栏几何与面板四项（U-9/U-11/U-12/U-13/U-14/U-15/U-16）、首轮实机三修复、品牌栏移除、二级菜单定位修复、U-10 日志治理、U-28 上屏通知修复**全部实机确认通过**（2026-11-11 用户复测）；版本推进 0.5.0；上游 PR #28 已合并（`3473fef`）。2026-11-12 又修好「市场方案装不上/卸不掉」（U-32）与「商店失败提示 4 秒消失、通知与页面文案不一致」（U-31），改动在上游 libximecore，已拆成 PR #7 提交（待合并），实机复核待用户。2026-11-13 新增远程 issue 表单模板（缺陷/功能建议/提问），并把远程 5 个 issue 登记为 U-33~U-37；同日又定位并修了三处真实缺陷：默认构建缺 lua、方案包 custom 补丁落错目录导致「重新部署无效果」、关于页版本号显示 1.0（`D-015`）。
- 下一个功能点：输入功能批次第一批（U-25 简繁转换 → U-18 整句开关 → U-23 反查，schema 配置批；见未决表时机）或 U-8/U-17 关于页文案（等用户给具体文字）。设置页外观两项已在上游 libximecore 落地，待上游 PR。**当前最紧要的是发 0.5.0**（上游 libximecore PR #10 / #11 已合并，本仓 rev 已升到 `64580b5`）。开工前按 `WORKFLOW.md §2` 写 S0。
- 阻断项：本机 cargo 直接编译 C 依赖会报 `D8050`，构建时需 `CC=CXX=C:\Program Files\LLVM\bin\clang-cl.exe` 且 `PATH` 前置 LLVM（见审计文档附录）；CI 不受影响。上游 libximecore 必须用 `cargo +nightly-2026-07-03`（stable 1.89 低于 `ordered-float` 1.90 / `rfd` 1.92 要求）。
- 30 秒读法：本文件 → `DECISIONS.md` 最近 3 条 → `WORKFLOW.md §1`。

## 当前状态

- 版本：0.5.0（`Cargo.toml` 的 `workspace.package.version`；2026-11-11 由 0.4.0 升，本批含候选栏几何 + 面板四项 + 三修复 + 品牌栏移除）
- 分支：`main` 与 `origin/main`（fork `tiengming/XimeYao`）同步于 `a2e5604`；上游 `ximeiorg/XimeYao` 的 `main` 已是 `3473fef`（PR #28 已合并，含候选栏几何等一批与版本 0.5.0）；`tiengming` 对 `ximeiorg/XimeYao` 无 push 权限（只能走 PR）
- 环境：Windows 11 专业版 10.0.26100 / rustc 1.98.0-nightly / node v24.22.1
- 基线：build / clippy / test 三项 2026-11-16 实测通过（libximecore `64580b5` + xime-p2p `ca07a02` + 关于页顺序修复后：192 passed、1 ignored、0 failed，0 warning）
- 依赖：上游仓 `libimedesktop`（原 `libximecore`），8 个 core 依赖钉 **`0cf9d76`**（`D-022`：比 `a4bf08a` 多 12 个上游提交，且含修掉"Windows 编不过"的 PR #13；`698b9a5` 本体在 Windows 上编不过，故钉修复提交）；本地 `[patch]` 指向 `C:\Users\kingz\Documents\GitHub\libimedesktop`（检出在 `fix/xime-rime-windows-key-deps` = `0cf9d76`）；libximep2p 钉 `ca07a02`；`winxime-setup` 已开 `pair-page`（`D-008`）；librime 子模块仍 `d71168e`
- 焦点：候选栏几何与面板四项（U-9/U-11/U-12/U-13/U-14/U-15/U-16）、实机三修复、二级菜单定位、品牌栏移除、U-10 日志治理、U-28 上屏通知——全部编码+机检+**实机确认通过**（2026-11-11），已整理成 PR #28 待上游合并。日志治理后每键收敛为 1 条 trace、无大对象转储；上屏成功不再弹通知。设置页外观两项（候选栏横纵开关、数学计算开关）已在上游 libximecore 落地（`CalculatorConfig` + 外观页两个 switch），随本地 `[patch]` 编译，**尚未提交上游**。P1a、P2、P3a、P3b、P5 已本地提交，全部待实机验证；P3b 的 rev pin 卡在 `b222de2` 尚未推送到 `ximeiorg/libximecore`。

## 进行中

- 2026-11-12 方案包安装/卸载 + 通知-UI 统一（U-32 / U-31）：代码与机检已完成，**脚本探针 18 项断言全通过**（`target/tmp/schema-probe/`，一次性产物），改动主体在上游 `libximecore`（`xime-config` + `xime-setup`），本仓经 `[patch]` 引入；**上游 PR #7 已提交（待合并）、实机验证待用户**；顺带把 aes-gcm 弃用与无 feature 编译失败也各开一个 PR（#8 / #9）。见 2026-11-12-schema-package-install-notify.md。
- 候选栏批次（几何+面板四项+三修复+二级菜单定位+品牌栏移除）与 U-10 日志治理、U-28 上屏通知已于 2026-11-11 全部实机确认通过。
- 构建警告已清零（上游 aes-gcm deprecated ×2 改 `Nonce` copy 填充、TSF 链接 LNK4104 ×4 以 `#![allow(linker_messages)]` 说明缘由关闭）；上游 `xime-plugin/src/cipher.rs` 改动已随上游 PR #8 提交。
- 2026-11-13 issue 模板与远程 issue 登记（`D-012`）：`.github/ISSUE_TEMPLATE/` 四份文件已写好（`bug_report.yml` / `feature_request.yml` / `question.yml` / `config.yml`），YAML 解析自检通过；远程 5 个 issue 已映射为 U-33~U-37 进未决表；决策与证据档案已写；**上游 PR `ximeiorg/XimeYao#31` 已合并（`cb111f4`，CI Docs + Build 双绿），三个表单已在仓库 Issues → New issue 页生效**（用户截图确认：功能建议 / 使用问题 / Blank issue / 两个 contact link 均出现）。
- 2026-11-13 issue 表单缺失修复（`D-013`）：PR #31 合并后用户截图显示「缺陷反馈（Bug）」表单整份不出现且仓库无报错；根因是 `logs` 字段的 `placeholder:` 写在了 `attributes:` 外面（元素级），GitHub 整份表单校验后静默丢弃。已把 `placeholder:` 移回 `attributes:`，新增零依赖机检 `scripts/issueform-check.mjs` 并接入 CI `docs` job（负向测试能复现原缺陷）；**上游 PR `ximeiorg/XimeYao#32` 已合并为 `f1f18e3`（CI Docs + Build 双绿），待用户在 New issue 页确认「缺陷反馈（Bug）」出现**。
- 2026-11-13 远程 issue 取证（U-33 ~ U-37）：读代码 + 读本机 `%APPDATA%\Xime\rime` 现场，对 5 个远程 issue 逐条给出取证结论（数字键归属、`/zrm` 的 lua 依赖与 `ENABLE_EXTERNAL_PLUGINS=OFF`、空格/回车由方案自带按键绑定决定），把未决表「处置」列从假设方向改成结论；**第四轮按用户放行，5 条回复与标签已全部发布**（#29 `bug`、#30/#27/#12/#11 `question`）。
- 2026-11-13 默认构建启用 lua + 方案包 custom 补丁平铺 + 关于页版本号修复（`D-015`）：三处都是真实缺陷，**两处在上游 libximecore**（PR #10：`librime-sys2/build.rs` 自动拉 rime-lua + `xime-setup/state.rs` 安装时把 `custom/<schema>.custom.yaml` 平铺到 rime 根目录；PR #11：`xime-config` 元数据允许在读到默认值后再注入），**一处在本仓**（`winxime-setup/src/main.rs` 先注入元数据后初始化日志）+ 依赖 rev 升到上游 main `e813762`；本仓 build/clippy/test 三项全绿（192 passed、0 warning），上游两个 crate 的回归测试全通过。
- 2026-11-16 上游两个 PR 已合并 + 本仓升 rev + 发 PR（`D-015` / `D-016`）：**`ximeiorg/libximecore#10`（lua + custom 平铺）与 `#11`（元数据）均已合并**，上游 main 头为 `64580b5`，本仓 8 个 core 依赖已升到该 rev（`Cargo.lock` 在移走本地 `[patch]` 的状态下重生成，git source 完整）；本仓 build/clippy/test 三项全绿（192 passed、0 warning）；**上游 PR `ximeiorg/XimeYao#34` 已创建**（关于页版本号修复 + rev 升级 + xime-p2p 协议 v2 + docs 首次随代码上上游）。

- 2026-12-12 托盘图标换版（`D-024`）：状态字形从「中 / EN」改成「中 / 英」（CJK 单字在 16px 下比两个拉丁字母可辨），颜色承担状态+品牌（中文 `#FFC53D`/`#BF6A00`，英文 `#E4E4E7`/`#3F3F46`，深浅主题各一套），每个 `.ico` 从单帧 32px 改为 **6 帧 16/20/24/32/40/48**（4,286 B → 26,054 B）。`cargo build` 0、`winxime-server` 185 passed。**实机效果待看**（任务栏 100%/125%/150% 缩放、深浅主题）。
- 2026-12-12 方案文件 `rime-wubi` 去掉 submodule，改为构建时下载（`D-027`）：新 `scripts/fetch-rime-wubi.ps1` 按固定提交 `a9d394b6` 从 codeload 下 zip 解到 `rime-wubi\`，**两级缓存**（目录里的 `.fetched-commit` 命中即零网络，0.3s；下载过的 zip 落 `%LOCALAPPDATA%\Xime\cache\rime-wubi-<sha>.zip`，目录被删时 0.8s 本地解、不联网），CI 另配 `actions/cache`（键带提交号）；`msix-bundle.ps1` / `msi-build.ps1` 缺目录时以独立进程调用该脚本（避免脚本里的 `exit` 连带结束宿主），CI 去掉 `submodules: recursive` 改用同一脚本；`.gitmodules` 与 gitlink 已删除、`/rime-wubi/` 进 `.gitignore`。顺带修掉两处让 CI 的 MSI 作业必挂的断点：`main.wxs` 删掉早已不存在的 4 个 sherpa 运行库组件（`LGHT0103`）、`msi-build.ps1` 里从未定义的 `$librimeRoot` 改成从 `cargo metadata` 推导。验证：干净状态打包 6.9s（走缓存）→ `Packing 42 file(s)`，第二次 6.5s；包内 21 个方案文件；`msi-build.ps1` 出 MSI 且 `msiexec /a` 解包含 `wubi86.dict.yaml` 等 40 个文件。
- 2026-12-12 修「装好了却用不了」（`D-026`）：根因是 `winxime-server.exe` 每次启动都自注册 TSF，把**自己所在的暂存目录**写进 `InprocServer32`（`DllRegisterServer` 取的是模块路径），清理 `XimeYao\target` 之后注册表就指向一个已删除的 DLL；顺带 `RegisterProfile` 把 `Enable` 重置。改成：System32 里已有安装版 DLL 时**启动完全不碰注册**，注册只由 `rebuild.ps1` Step 3b 做，且 Step 3b 失败即 `exit 1`、成功后再自检 `InprocServer32` 指向的真实文件与 `Enable=1`，并把 `InprocServer32` 显式钉成 System32 路径。实测：重建后 `InprocServer32=C:\WINDOWS\System32\winxime_tsf.dll`、HKLM/HKCU `Enable=1`、server 日志出现「跳过自注册」，语言列表可见。
- 2026-12-12 修打包脚本三处硬故障（`D-025`）：① `rebuild.ps1`/`msix-bundle.ps1` 不再用 `cargo metadata` 算 target 目录（提权实例里算出来是仓库内 `target\`，导致"构建写 D:\cargo-target、暂存去 XimeYao\target 找"），改为读 `CARGO_TARGET_DIR`/`~/.cargo/config.toml` 的 `[build] target-dir` 并在构建前写回环境变量强制给 cargo；② Step 1.5 不再硬依赖 sherpa 运行库（语音后端已是 candle，改成读 exe 导入表判断）；③ `MakeAppx pack` 补 `/o`（否则第二次打包会停下来等"是否覆盖"，脚本里表现为无限挂起）。新增 `scripts/fix-lock.ps1` 复原被 `[patch]` 抹掉的锁文件 git source。
- 2026-12-12 换用「曜」新版图标（远程 #38，`D-023`）：取 issue 附件 `yao-icons.zip`，配色用 `current`（旧版琥珀 `#FFC53D`）。`resources/icon.ico` 重做成 8 帧（16/32/48/64 用设计师原生帧，24/40/128/256 由 1024 缩放为 **DIB 帧**——PNG 压缩帧在 GDI+ 里取不到 256，会静默回落 64）；MSIX 三个 logo 由 1024 重生成；`icon_dark.svg` 换成新矢量源；`winxime-setup/build.rs` 补 `rerun-if-changed`（否则换图标后 cargo 复用旧 exe，图标"改了不生效"）。**托盘图标未动**：新包素材是 macOS 模板图，16px 下字形糊且不带中/英状态，需要设计师补一版。见 2026-12-12-icon-v1.md。
- 2026-12-12 依赖 rev 升级（`D-022`）：`a4bf08a` → **`0cf9d76`**。`main` 的 `698b9a5` 在 Windows 上编不过（`xime-rime` 新增 `key.rs` 用 `windows::Win32::...` 却没声明依赖），已按用户要求**修在上游**：一行 target-gated 依赖，推送分支并开 **`ximeiorg/libimedesktop#13`**；本仓先钉修复提交。`cargo build` / `test`（205 passed）/ `clippy`（本仓 0 lint）全绿，`Cargo.lock` 只动 9 行 `source` + 3 行依赖边。见 2026-12-12-dep-rev-upgrade.md。**PR #13 合并后需把 rev 改钉 main 的合并提交，并同步本地克隆。**
- 2026-12-14 实机故障「装好了却只能打英文」（`D-028`）：TSF 前端完好、引擎进程不在（`Run\XimeServer` 指向已删除的 `C:\Program Files\Xime\`，暂存目录 12/12 11:35 被改名），重启后无人启动 server。修法：TSF 侧自愈（后台拉起 + 注册表权威路径 `HKLM\SOFTWARE\Xime\ServerPath` + 单飞/冷却 + 按键路径不再每键阻塞 1 秒），`rebuild.ps1` 与 `main.wxs` 补写该值。见 2026-12-14-engine-missing-self-heal.md。**机检全绿（build 0 / clippy 本仓 0 lint / test 209 passed、1 ignored），实机四条验收待用户。**
- 2026-12-14 双引擎构建（`D-029`）：`winxime-server` 63 处、`winxime-tsf` 7 处直连 `librime::` 全部改走 `xime_rime::`（键码用 `xime_rime::key`），删掉两个 C++ 直接依赖；三个 crate 加 `librime`/`libxime` 三件套 feature，workspace 依赖统一 `default-features = false`；`dict_op_reason` 改 `impl Debug` 关键字分类；依赖 rev 升 `64d82d05`、锁文件同步（getrandom 0.4.4 / rusqlite 0.44）。**两个 flavor 均 `cargo check`/`cargo test`（各 209 passed）通过，libxime 下 `cargo tree -i librime` 已无该包（C++ 彻底甩掉）**；新增 `build-matrix.ps1`（CPU 两条线实跑成功，产物在 `<target>\matrix\`）；CI 新增 `libxime` job（独立 target + 按 libxime 跑测试 + 断言无 C++ 引擎，**未在 GitHub 上跑过**）。打包按 flavor 拆分未做。
- 2026-12-12 依赖升到 `a4bf08a` 后**本仓其实编译不过**（上游 `AppMetadata` 新增必填字段 `data_dir_name`，本仓两处构造都没给），已补 `data_dir_name: "Xime"`（`D-021`）。顺带补齐本机构建链：Boost 1.89 解到 `libimedesktop\librime\deps\boost-1.89.0`、`librime` 的 6 个 deps 子模块已 init。**现在 `cargo build --quiet` = 0、`cargo test --workspace` 205 passed（1 ignored）、`cargo clippy --workspace --all-targets` 本仓 0 lint。**
- 2026-12-12 cargo 目标目录统一（`D-020`）：全局 `~/.cargo/config.toml` 加 `[build] target-dir = "D:\cargo-target"`，本机所有 Rust 仓库共用一个目标目录（相同依赖只存一份；实测 `ximed`/`libimedesktop`/`spot`/`xime-wayland` 全部解析到该目录）；CUDA 分包用兄弟目录 `D:\cargo-target-cuda`。5 个打包/卸载脚本里的发布产物路径（`release`/`wix`/`msix-pkg`）改为向 `cargo metadata` 要 `target_directory`，无全局配置时回落仓库内 `target\`（CI 不用改）。见 2026-12-12-shared-cargo-target.md。**旧的分散 target 约 108 GB 待用户决定是否删除**；`cargo build` 目前仍卡在既有环境缺口「Boost 1.89 未安装」。
- 2026-12-12 远程 #42「按 Win 键打出中文标点」定位并修复（`D-019`）：根因是 `librime::vk_to_xk` 对未登记 VK **原值回退**，`0x5B`–`0x5F` 恰好是 X11 的 `[ \ ] _`，被方案 punctuator 转成中文标点；同类还有 `VK_SNAPSHOT`/`VK_INSERT`/`VK_HELP`/`VK_SEPARATOR` 与 0xA0–0xFF 整段（Latin-1 keysym 区）。修法不是补黑名单，而是加**能力判据** `should_send_to_rime()`：只送 librime 真认识的键（身份映射仅放行空格与数字 0–9，另显式放行内部协议键 `VK_F24`），其余交还宿主。三个新单测钉住「该挡的挡住 / 该送的送进 / 送进去的必须可解释」。见 2026-12-12-win-key-punct.md。**`cargo build`/`test` 未在本会话执行**（沙箱禁止构建脚本在 workspace 外写），待用户跑。
- 2026-12-12 上游仓更名 `libximecore` → `libimedesktop`（`D-018`）：8 个 core 依赖 URL 换新仓、**rev 不动**（`a4bf08a`）；`Cargo.lock` 只改 9 行 `source`（`cargo update -p` 逐个重指后，手工回退 `cargo update` 顺手做的两次 `windows-sys` 降级，保证 diff 无版本噪声）；本地 `.cargo/config.toml` 的 `[patch]` **key 同步换新 URL**（key 与 `Cargo.toml` 不逐字一致时 cargo 静默回落远端），路径指向新克隆并检出同 rev，删掉已不存在的 `xime-ipc` / `xime-speech`、补 `xime-infer` / `xime-speech-service`；`rebuild.ps1` / `msi-build.ps1` 的 lua 插件目录探测改为「先 `libimedesktop` 后 `libximecore`」，未改名旧 clone 仍可用。见 2026-12-12-dependency-repo-rename.md。

## 已完成

历史记录（含 2026-11-09 审计整改批次、2026-11-10 P5/P1b/P2P 链路、2026-11-11 候选栏几何与面板四项、U-10/U-28）不再在本文件逐条罗列，历史验证档案已按用户要求于 2026-12-14 删除，不再单独归档。

## 未决

| 编号 | 问题 | 状态 | 处置 | 下一步 |
| --- | --- | --- | --- | --- |
| U-2 | CI 只有构建，test/clippy 未进流水线 | 已登记 | 评估构建时长后决定 | 先让 docs job 跑通 |
| U-3 | 历史验证证据只在旧 PROGRESS 与提交信息里 | 已登记 | 不追溯回填 | 新功能点按 `WORKFLOW.md §3` 落档 |
| U-4 | DECISIONS 旧条目无 D-nnn | 已裁定 | 不溯改（`D-001`） | 引用旧条目用日期加标题 |
| U-5b | 导出/导入/恢复词典接受客户端任意路径（审计 F2） | 已修（部分实机通过） | 服务端生成导出路径；导入/恢复只收白名单内真实文件（`D-007`）。2026-11-11 实机：备份通过；导出因引擎锁占用失败（未走到路径校验）；导入/恢复未走。导出失败文案「导出用户词典失败：ExportUserDict」不说原因（U-29） | 择机重走导出（空闲时）与导入/恢复；U-29 文案随下一轮词典功能修复 |
| U-6 | 插件备份恢复解压无体积上限、无回滚、目录错误被吞（审计 F3） | 已修（未接线；`8284a4b`） | 三重限额 + 暂存目录 + 失败回滚（`D-003`） | 接线后拿真实备份包做端到端恢复 |
| U-7a | 语音模型包无体积上限、失败留半成品（审计 F4） | 已修（`eac49f0`） | 下载 512 MiB、解压单文件 512 MiB / 合计 1 GiB、失败清理 | 发布前用真实模型包下载一次 |
| U-7b | 语音模型包无 sha256 校验（审计 F4） | 已修（`eac49f0` + core `b222de2`；rev pin 待推送） | 注册表加 `ModelChecksum`，下载流式校验、暂存后替换（`D-005`） | 合入 `ximeiorg/libximecore` 后钉 `rev`，再用真实包下载一次 |
| U-8 | 产品关于页信息需修改（改哪几行尚未定） | 已登记 | 只改文案/字段动本仓 `set_app_metadata`（`winxime-setup`、`winxime-server` 各一处）；改版式必须动上游 `xime-setup` 的 `about.rs`，该仓只读，只能走上游 PR。版本号已随 `CARGO_PKG_VERSION`（0.5.0）、主页已指向 `ximeiorg/XimeYao`，面板内版权栏已按用户要求移除 | **时机：用户给出具体要改的文字/字段那一轮**；不阻塞候选栏工作 |
| U-16b | 设置页修改面板快捷键（`panel.hotkey`） | 已登记 | 属上游 `xime-config`/外观页 PR；本仓热键链路已按 Ctrl+` 落地 | 与 U-8/U-17 上游 PR 一并处理 |
| U-17 | 关于页信息与项目匹配（具体文案待定） | 已登记 | 元数据改本仓 `set_app_metadata`（`winxime-setup`、`winxime-server` 各一处）；版式动上游 `about.rs` 走 PR | **时机：用户给出要改的具体文字/字段那一轮** |
| U-18 | 五笔整句输入开关（用户 2026-11-11 建议 1） | 已登记 | 引擎层：先确认 librime 五笔 schema 是否原生支持整句（未验证），再定设置页开关形态 | **时机：输入功能批次 ①——候选栏几何实机确认后** |
| U-19 | 支持码表导入（建议 2） | 已登记 | 需先定码表格式与校验规则；导入路径安全复用 `D-007` 白名单思路 | **时机：输入功能批次 ②——U-18 之后单独一轮** |
| U-20 | 造词快捷键（如 Ctrl+=，建议 3） | 已登记 | 快捷键复用 U-16 TSF 保留键链路；rime 造词能力未验证，先查证 | **时机：与 U-16b 设置页改键同批（上游 PR）** |
| U-21 | 多功能按键：分号/反引号触发计算、日期输入、重复上屏（建议 4） | 已登记 | 重复上屏已有 F24 自注入通道（paste.rs）、计算已有 calculator 可复用；日期需新增；先出交互方案再实现 | **时机：U-10 打字链路优化之后** |
| U-22 | emoji 输入编码：打「开心」出表情候选（建议 5） | 已登记 | 需词库/schema 层支持，数据源（emoji 表）待查证 | **时机：词库批次——U-19 码表导入落地后** |
| U-23 | 拼音与五笔反查（建议 6） | 已登记 | schema 反查可能 librime 原生支持（未验证），主在 schema 配置与部署 | **时机：与 U-18 同批（schema 配置批）** |
| U-24 | 字词调频，可设置 emoji/符号不参与调频（建议 7） | 已登记 | 调频走 librime 用户词典；排除规则需自研配置项 | **时机：输入功能批次** |
| U-25 | 简繁转换（建议 8） | 已登记 | librime opencc 大概率原生支持（未验证），加设置开关，十项中成本最低 | **时机：输入功能批次第一批** |
| U-26 | 候选右键置顶字词、删除词条（建议 9） | 已登记 | 候选栏右键菜单 + IPC 新命令 + librime 用户词典操作，横跨 UI 与引擎 | **时机：候选栏实机确认后的下一个候选栏功能点** |
| U-27 | 候选注释：拼音/英文翻译/五笔拆字编码（建议 10） | 已登记 | librime comment 字段是否随候选返回未验证；英文翻译需额外数据源 | **时机：与 U-26 同批** |
| U-29 | 词典操作失败文案不说明原因：导出报「导出用户词典失败：ExportUserDict」（Debug 格式直出），引擎锁占用时也不提示「正在输入，请稍后重试」 | 已修（自动验证通过） | `ipc_server.rs`：librime 失败经 `dict_op_reason` 转人话（发生了什么/为什么/下一步，附原始 Display 供排查）；引擎锁 `WouldBlock` 对词典命令回「输入法正在处理其它任务…请稍后重试」；备份失败此前连 error 字段都没带，已补。六条失败/成功路径探测脚本实测通过（`target/tmp/u29-probe/`） | 日常使用中各走一次导出/导入/恢复补 U-5b 证据；引擎锁占用分支留待出现时确认 |
| U-30 | 模型下载 403 失败后留空目录，且「已下载」判定只查目录存在（`scan_dir_ids`），空目录被判为已下载、之后安装永远失败无处自愈（模型侧未对齐方案侧的压缩包过滤） | 已登记 | 上游 `xime-setup`：`get_cached_model_ids` 改为过滤目录内确有文件的项（对齐 `downloaded_schema_ids` 的做法）；403 源头是 modelscope CDN auth_key 过期，属模型源问题 | 随上游 PR 一并修；模型源链接由模型发布方更新 |
| U-32 | 市场方案「装不上 / 卸不掉」：缓存目录名（历史三种写法）被当方案 id，界面 id ≠ 索引 id ≠ 注册表 key ⇒ 卸载报「方案包未安装」（文件其实已删）；`local` 被当冲突占用方 ⇒ `rime-wanxiang` 因 README.md 冲突装不上；冲突预检把所有其它包都算冲突 ⇒ 装第二个市场包必被要求卸载第一个 | 已修（上游 `xime-config` + `xime-setup`，PR #7 已提交待合并 + 实机） | id 归一化（`normalize_package_id` / `same_package_id` / `resolve_package_key`）+ 缓存目录解析层 `package_cache_dir`；`local` 与内置包不算冲突；冲突只列真正占用文件的第三方包（`D-011`）。脚本探针 18 项断言全通过（含遗留目录名归一、别名卸载、local 不阻塞） | 等上游合并 #7；实机按档案第 9 节六步复核 |
| U-31 | 商店下载失败提示 4 秒自动消失（`expire_install_messages`），用户错过即「无提示」（墨奇方案下载实测无提示） | 已修（上游 `xime-setup`，PR #7 已提交待合并 + 实机） | `expire_install_messages` 只回收模型/插件消息，方案结果常驻页面；通知与页面文案改由同一处 `MarketNotice` 构造（`D-011`）。脚本探针已验证页面文案与 toast 同文、方案结果不自动消失、失败文案含「下一步」 | 等上游合并 #7；实机确认失败提示不消失且与系统通知同文 |
| U-33 | 远程 #30「数字选字问题」（ztff，2026-11-12）：数字键应只在小键盘区做混合输入，字母区数字应选候选字词；本输入法行为相反 | 已回复（远程 #30，`question` 标签） | 取证结论：候选态下数字选字由 librime selector 承担，字母区数字与小键盘数字**都能**选第 N 个候选（`index = ((ch - XK_0) + 9) % 10`，小键盘同式）；被抢的是**非组词态**——组词串为空时，内置计算器的「数字开头影子缓冲」默认开启（`calculator::auto_detect_enabled` 缺键即 true，设置页「外观 → 数学计算」可关），且 `is_shadow_starter` **不区分主键盘数字与小键盘数字**，两者都被当成算式起点 | 已按「预期 / 动作 / 实际」在 #30 追问三个问题（哪个应用 / 是否有候选栏 / 主键盘还是小键盘数字）；等用户回复后按 `WORKFLOW.md §4` 定档（若需区分数字区归属，动手前写 `D-nnn`） |
| U-34 | 远程 #29「万象拼音不能切双拼」（ztff，2026-11-12）：输入 `/zrm` 无切换选项；改 `wanxiang.custom.yaml` 重新部署后无效果 | 已回复（远程 #29，`bug` 标签） | 取证结论：`/zrm` 选方案**不是 rime 内置能力**，靠方案自带的 lua 脚本（万象 `lua_translator@*wanxiang.set_schema`，`set_schema.lua` 里 `["/zrm"] = "自然码"`），而默认构建**没把 lua 编进去**（librime 的 `plugins/` 不在 git 跟踪内，rime-lua 是独立仓）；另一路是 rime 只在**方案同目录**找 `<schema>.custom.yaml`，包内 `custom/` 那份是模板，改它不生效 | **已在上游 libximecore 修并合并**：PR #10（默认构建自动拉 rime-lua + 安装时把 `custom/<schema>.custom.yaml` 平铺到 rime 根目录且不覆盖用户已改文件）已合并，本仓 rev 已升到 `64580b5`；待 0.5.0 发布后请用户复测 `/zrm` 与「改 custom 后重新部署」；用户已确认改的是 `<rime>\custom\wanxiang.custom.yaml`、万象 18.1.4、客户端 0.4.0 |
| U-35 | 远程 #27「0.4 版本的万象无法上屏」（illidanplus，2026-11-11）：已打出候选，按空格变成码后加 1，按回车把源码上屏，只能鼠标点击上屏 | 已回复（远程 #27，`question` 标签） | 取证结论：鼠标点选走 `eng.select_candidate(index)`，与键盘路径本就不同；空格/回车行为由**方案自带按键绑定**决定——本仓内置方案 `rime-wubi/default.yaml` 绑定空格=选第一候选、数字 1–9 选候选、回车=提交当前编码（非选词）；方案若自带 default.yaml 而未绑这些键，空格/回车就落到普通输入路径把编码原样上屏。另：组词串为空时数字会被内置「数学计算」接管 | 已在 #27 按「预期 / 动作 / 实际」追问版本（0.4.0 / 0.5.0）、方案名、原始编码与期望上屏的词、候选栏亮着时按空格是否立刻消失；等用户补充后本机复现再定档 |
| U-36 | 远程 #12「还不能正常用吗」（dadadafafafa，2026-09-08）：询问何时出正式版 | 已回复（远程 #12，`question` 标签） | 非缺陷，是发布节奏提问；已有维护者回复「等待ing」。取证补充：对外最新正式版仍是 v0.4.0（2026-11-10），仓库开发版本已到 0.5.0 但**尚未发 release** | 0.5.0 发布后在本 issue 同步发版说明；节奏未定前不再重复回帖 |
| U-37 | 远程 #11「好期待呀，快出一版我们用用吧！」（chenxin0397，2026-08-27） | 已回复（远程 #11，`question` 标签） | 期待类反馈，无具体问题；开发版 0.5.0、正式版 v0.4.0，节奏未定 | 与 U-36 合并到同一次发布答复（进度统一在 #12 同步） |
| U-38 | 客户端关于页版本号显示 1.0（远程 #29 反馈者报，客户端 0.4.0） | 已修（本仓落地 + 上游 PR #11 已合并） | 根因：上游 `xime-config` 元数据用 `OnceLock`，设置页「先初始化日志、后注入元数据」的顺序让日志初始化提前读走默认值（`version: "1.0"`），后续注入失败；本仓 `crates/winxime-setup/src/main.rs` 已改为先注入后初始化日志，上游改为 `MetadataCell` 允许后注入（PR #11 已合并，本仓 rev 已升到 `64580b5`） | 实机打开设置页「关于」确认版本号显示 0.5.0 |
| U-39 | 远程 #42「按 Win 键 / 菜单键会打出中文标点」（nianshuiRolly，0.5.1，wubi86）：左 Win 出「【」、右 Win 出「、」、菜单键出「】」、Sleep 出「——」；英文态不复现 | 已修（本仓 TSF，`D-019`；未编译、未实机） | 根因：`librime::vk_to_xk` 对未登记 VK 走 `_ => vk as i32`，`0x5B`–`0x5F` 恰是 X11 的 `[ \ ] _`；同类还有 `VK_SNAPSHOT`/`VK_INSERT`/`VK_HELP`/`VK_SEPARATOR` 与 0xA0–0xFF。改为能力判据 `should_send_to_rime()`：只送 librime 认识的键，其余交还宿主（`D-019`） | `cargo build` + `cargo test -p winxime-tsf` 跑一遍；实机验左/右 Win、菜单、Sleep、PrintScreen、Insert 不出字且不弹候选栏，并回归字母/标点/方向键/小键盘上屏 |
| U-40 | 引擎进程缺失时输入法静默退化成英文（2026-12-14 实机）：TSF 前端与注册表都在，`winxime-server.exe` 未运行且无人启动，按键全部原样交还宿主 | 已修（`D-028`；机检全绿，实机待验收） | TSF 侧自愈：`activate_impl` / `process_key_event` 连不上 → 后台线程按 `HKLM\SOFTWARE\Xime\ServerPath` → `Run\XimeServer` → `%ProgramFiles%\Xime` 顺序拉起；拉起前 2 秒复查管道（服务端会关掉已有引擎再接管）、独占锁文件单飞、30 秒冷却、就绪轮询 ≤15 秒；按键路径在恢复中/3 秒退避窗口内直接放行，不再每键阻塞 1 秒。`rebuild.ps1` 与 `main.wxs` 补写 `ServerPath` | 实机四条：① 杀 server 后打字 1~3 秒自愈；② 只留 `ServerPath` 也能拉起；③ exe 改名时打字不卡且 WARN 列出查过的路径；④ 连按 50 键只拉起一个引擎 |

输入功能批次（U-18~U-27 十条用户建议）的前置（候选栏几何实机确认、U-10 日志治理）均已完成，按上表时机分批：schema 配置批（U-18/U-23/U-25）→ 码表与词库批（U-19/U-22）→ 候选栏交互批（U-26/U-27）→ 快捷键批（U-20 随上游 PR）。开工前每条先查证 librime 原生能力，避免自研重复造轮子。

候选栏几何与面板四项（U-9/U-11/U-12/U-13/U-14/U-15/U-16）、首轮实机三修复、二级菜单定位、品牌栏移除、U-10 日志治理、U-28 上屏通知：2026-11-11 用户实机复测**全部通过**（见 2026-11-11-candidate-geometry.md），不再逐条占表。

## 验证记录

> 2026-12-14 起不再单独归档验证文档（`docs/verify/` 已按用户要求删除）；证据随对话与提交说明给出。

## 下一步

- **双引擎四条线的打包收尾（`D-029`）**：`build-matrix.ps1` 已能产出四条线二进制（`<target>\matrix\<engine>-<accel>\`）；还差 `rebuild.ps1 -Engine`、暂存目录/MSIX/MSI 清单按 flavor 生成、libxime 版不打 `rime.dll`；CUDA 两条线未实跑（需 CUDA 环境）。
- **U-40 实机验收（`D-028`）**：`.\rebuild.ps1`（管理员，会写 `ServerPath` 并重注册 System32 DLL）后按 2026-12-14-engine-missing-self-heal.md 第 5 节四条走；通过后把本机改成 MSI 安装版（`.\msi-build.ps1` → `msiexec /i`），顺带覆盖两条指向死路径的 `Run` 键。
- 输入功能批次第一批：U-25 简繁转换（librime opencc 大概率原生）→ U-18 五笔整句开关 → U-23 反查（schema 配置批）；或 U-8/U-17 关于页文案（等用户给具体文字）。
- **0.5.0 发布**：上游 `ximeiorg/libximecore#10`（lua + custom 平铺）与 `#11`（元数据）**已合并**，本仓 rev 已升到 `64580b5`，发布包会带 lua；上游 PR `ximeiorg/XimeYao#34` 的 **CI 已双绿（Build + Docs success）**，等上游合并后即可打 `v0.5.0` tag 触发 Release Build 流水线。关于页版本号显示 0.5.0 需用户实机确认。
- 本批代码与文档改动走 PR 送上上游 `ximeiorg/XimeYao`（本机账号对上游有 push 权限，但按约定仍走 PR）；PR 合入后再按上面的条件升一次 rev 发 0.5.0。
- 剪贴板直连与设备关联因 xime-p2p 升级需要实机复测一次（两台机器）。
- 远程 issue 回复已发出，等用户回话：#30 等三个问题的答案、#27 等版本与「预期/动作/实际」、#29 等万象版本与复测结果。
- U-18~U-27 十条输入功能建议已登记（见未决表批次时机），前置（候选栏实机、U-10 日志治理）已完成，开工前先查证 librime 原生能力。
- 2026-11-11 实机新遗留：U-29 词典失败文案（本轮已修，待实机）、U-30 模型下载 403 后空目录误判已下载（属上游 `xime-setup`，随上游 PR）。U-31（商店失败提示 4 秒消失）与 U-32（方案装不上/卸不掉）已在上游 `libximecore` 修好并提交 PR #7（待合并），实机复核待用户（`D-011`）。
- U-10 剩余项：绘制重建与 506ms 离群值随后单独一轮；`DECISIONS.md` 2026-09-30 条「每键重读三份 yaml」的说法已过时（日志治理本身已实机通过并从未决表移除）。
- 已开 PR：`ximeiorg/XimeYao#28`（`tiengming:feat/candidate-geometry-and-dict-msgs` → `main`，候选栏几何与面板四项 + U-10 日志治理 + U-28 上屏通知 + U-29 词典文案 + 版本 0.5.0；**按约定不含 docs/**，证据档案只留本地）**已于 2026-11-13 合并为 `3473fef`**；core 侧 `ximeiorg/libximecore#6` 已合并为 `04d6ca9`，等 CI 转绿后把 #26 转 ready；本轮又提交 core 侧 `ximeiorg/libximecore#7`（方案包 id 归一化 + 通知/UI 同源）、`#8`（aes-gcm 弃用）、`#9`（clipboard-page 门控修复无 feature 编译失败），三者均待上游合并。上游同步同理走 PR（本机账号对 `ximeiorg` 无 push 权限）。
- 本轮待办：`ximeiorg/XimeYao#31` 已合并，issue 表单模板已生效；**PR #32（缺陷表单修复 + issueform-check）已合并为 `f1f18e3`，请到仓库「Issues → New issue」页确认「缺陷反馈（Bug）」已出现**，再逐个走查三个表单的必填项校验与下拉可提交。
- 本轮文档改动（PROGRESS / DECISIONS / 验证档案）随本批代码改动一并提交。
- P3b 收尾（暂缓：按要求不推远程）：把 libximecore 的 `b222de2` 推到 `ximeiorg/libximecore` 后再钉 `rev`，并用真实模型包走一次下载。
- 本机构建先设 `CC=CXX=clang-cl` 与 LLVM `PATH`，再跑 `cargo build --quiet`。
