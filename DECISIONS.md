# 曦码·曜 (Xime Yao) 五笔输入法 - 架构决策

> 2026-11-09 起启用 `D-nnn` 编号与固定字段（写法见 `WORKFLOW.md §6`）；新条目写在下方、按编号从新到旧。
> 此前的日期标题条目保持原样、不溯改编号；引用旧条目用日期加标题。

## D-030 Release 出双引擎 flavor 包：CI matrix 四格，CUDA 格构建期现装 toolkit

- 日期：2026-12-15
- 状态：生效
- 背景：v0.6.0 的 release 只有 4 个资产（MSI/MSIX + sha256 各一，且都叫 0.5.0——`workspace.package.version` 没随 tag 升）：`release.yml` 写死下载 `Unsigned Installer (MSI)` 与 `MSIX Package` 两个 artifact，只有 build job（librime × CPU）产出；libxime job 只传裸二进制（`libxime-binaries`），没打包也没人消费；CUDA 线根本不在 CI（`D-029` 遗留）。用户 2026-12-15 定案：四条线全进 release，CUDA 不挡路——windows-2022 托管镜像不带 CUDA，但 `Jimver/cuda-toolkit` 能构建期装 toolkit；cudarc 的版本表恰好覆盖该 action 的 Windows 版本表。
- 决策：① build job 改 matrix（engine × accel 四格），每格带 `target-dir` / `cargo-features` / `flavor` / `with-rime-dll`，打包步骤（heat/candle/light + makeAppx）只写一份、由 matrix 参数化；② libxime 格不拷也不打 `rime.dll`：`main.wxs` 加 `WithRimeDll` 预处理开关（默认 1，libxime 格传 0，仿 `WithCudaDlls`），保留「Assert C++ engine absent」回归线（`cargo tree` 用 `--workspace` 而非 `-p winxime-server`：cargo-features 里有 winxime-tsf / winxime-setup 的限定 feature，`-p` 单包下 cargo 报 exit 101「does not contain these features」，首跑踩到），librime 格测试前把 release 目录前置进 PATH（test exe 运行时要 rime.dll）；③ `WithCudaDlls` 拆成两个：它只管「GPU 包」语义（完成页 CUDA_NOTE），CUDA EP dll 组件拆到新开关 `WithCudaProviderDll`（默认 0）——candle 时代产物里没有 `onnxruntime_providers_cuda.dll`（sherpa-onnx 时代的东西），声明了文件又不在，light 报 LGHT0103；④ CUDA 格用 `Jimver/cuda-toolkit` 钉 `13.2.0` 装 toolkit：cudarc 0.19 只认支持表里的版本（11.4~13.4，缺 12.7 与 13.5+），candle-core 给 cudarc 开了 `cuda-version-from-build-system`，build.rs 跑 `nvcc --version` 对表、不在表里直接 panic；**不需要 cuDNN**（candle-core 的 `cudnn` 是 opt-in feature，xime-infer 只开 `cuda`）；**runner 不需要 GPU**（只编不跑，CUDA 13 运行库的要求留在目标机）；job env 另钉 `CUDA_COMPUTE_CAP=80`——candle-kernels 的 build.rs 用 nvidia-smi 探测 compute capability 编 .cu 内核，runner 无 GPU 时直接 `ComputeCapDetectionFailed`（首跑踩到）；80 是 candle-kernels 探测失败时的自身回落默认，主内核走 PTX、新卡 JIT 覆盖；job env 再钉 `_CL_=/Zc:preprocessor`（仅 CUDA 格）——CUDA 13.2 的 CCCL 头要求 MSVC 标准兼容预处理器，nvcc 宿主编译默认传统模式 → C1189（二跑踩到；cl.exe 读 `_CL_` 追加到命令行，nvcc 子进程继承；CPU 格不吃，已知好的线零回归）；⑤ artifact 命名 `XimeYao-MSI/MSIX-<engine>-<accel>`，`release.yml` 按 `pattern: XimeYao-*` + `merge-multiple` 全量下载、逐文件出 sha256；⑥ 包文件名带 flavor 后缀，裸名 = librime（沿用 `build-matrix.ps1` 的格命名）：`ximeyao-<ver>-x86_64[-cuda][-libxime][-cuda-libxime].msi/.msix`；⑦ `workspace.package.version` 升 0.6.0；⑧ `AppPackageAutoUpdate` 的 MSIX 下载改 `XimeYao-MSIX-librime-cpu`（商店只发默认引擎线）。
- 理由：两条线的打包是 ~100 行步骤，抄进第二个 job 必然漂移，matrix 写一份、以后加线只动 include。cudarc 的要求按一手源码核实（cudarc-0.19.10 `build.rs` + candle-core-0.11.1 `Cargo.toml`）：candle-core 给 cudarc 开 `cuda-version-from-build-system` + `dynamic-linking`——构建期跑 `nvcc --version` 并链接 cuda/cublas/cublasLt/curand/nvrtc 的 import lib（从 `CUDA_PATH\lib\x64` 找），运行期 dlopen，所以构建机只要 toolkit。flavor 开关沿用 `WithCudaDlls` 既有模式，`msi-build.ps1` 还没传参、吃默认值不受影响。
- 影响与代价：每次 tag push 编四遍全 workspace（每格 build + test 各一次），CUDA 格每格多 ~5-15 分钟装 toolkit；两个 MSIX flavor 同包身份，同机只能装一个（release 资产并存没问题）；两个 MSI 同 UpgradeCode，一个 flavor 盖另一个算升级（flavor 切换，符合预期）；ci.yml 的 `workflow_call` outputs（`unsigned-msi-id` / `unsigned-msix-id`）无消费者，随 matrix 去掉（matrix 格本来也歧义）。
- 遗留：CUDA 格未验收（试跑三轮踩了三个坑：compute-cap 探测、Assert 步 `cargo tree -p` exit 101、CCCL 的 C1189 要 `/Zc:preprocessor`，均已修，待收）；本机 nvcc minor 未对 cudarc 表核对（`build-matrix.ps1` parity，且本机跑 CUDA 线同样会撞 C1189，需同样 `_CL_`）；本地脚本 flavor 化未做（`rebuild.ps1 -Engine`、`msi-build.ps1` / `msix-bundle.ps1` 按 flavor 的目标目录与命名，`-Gpu` 还带 sherpa 时代残留）；商店发布线只覆盖 librime；`AppPackageAutoUpdate` / `AppMetadataAutoUpdate` 在 v0.6.0 败于「Reconfigure store credentials」（secrets 未配，另一回事）。

## D-029 引擎后端二选一（librime / libxime），构建 CPU/CUDA × 双引擎四条线

- 日期：2026-12-14
- 状态：生效
- 背景：上游 `xime-rime` 早把两套后端抽象好了（`backend/{librime,libxime}.rs` 同名同签名的 15 个函数；`xime_rime::key` 是后端无关的纯 Rust 键码表），macOS 的 XimeYi 就是按这套接入的——全仓 0 处直连 `librime::`，构建脚本用 `XIME_BACKEND=libxime` 切后端。本仓相反：`winxime-server`（63 处）与 `winxime-tsf`（7 处）绕过 facade 直接 `use librime::`，于是「libxime 版」既甩不掉 C++（`librime` 仍是直接依赖），词典管理还会写到 C++ 的 userdb，而引擎读的是 libxime 的存储。用户 2026-12-14 要求构建出 librime 与 libxime 两个引擎版本，加上 CPU/CUDA 共四条线。
- 决策：① 引擎访问只经 `xime-rime`——server/tsf 的 `librime::*` 全部换成 `xime_rime::*`（键码/修饰位用 `xime_rime::key`），删除对 `librime`/`librime-sys2` 的直接依赖；② 每个 crate 用同一套三件套 feature（`default = ["librime"]` / `librime = [...]` / `libxime = [...]`），逐层转发到 `xime-rime`、`xime-config`、`xime-setup-lib`；③ workspace 依赖统一 `default-features = false`——Cargo 会**忽略**成员侧对 workspace 依赖的 `default-features`，必须写在 workspace 那一层，否则默认的 librime 会被无条件编进 libxime 版（本轮实测踩到）；④ 词典失败文案改为只约束 `Debug`，用错误原文关键字分类（两套后端的错误枚举不同），保留 U-29 的「发生了什么 / 为什么 / 下一步」；⑤ 依赖 rev 升到 `64d82d05`（含 PR #13 合并、libxime 钉 `c9fdb34`、getrandom/rusqlite 升级），锁文件同步。
- 理由：XimeYi 已经在 macOS 上用同一套分层跑通，Windows 侧没有新设计；把「用哪个引擎」变成 feature 而不是两份代码，四条线共用一份源码。纯 Rust 版能彻底甩掉 rime.dll——实测在 `--no-default-features --features <pkg>/libxime` 下 `cargo tree -i librime` 已报「没有这个包」。
- 影响与代价：构建命令变长（`--no-default-features --features winxime-server/libxime,...`）；`dict_op_reason` 不再按枚举精确匹配，靠 Debug 文本分类，文案精度略降；libxime 后端的用户词典走自己的存储，与 C++ 版的 userdb 文件不互通——**两版不能混用同一个用户数据目录**。
- 遗留：四条线的**打包**未做（`rebuild.ps1 -Engine`、暂存目录与 MSIX/MSI 清单按 flavor 生成、libxime 版不打包 rime.dll）；CUDA 两条线未实跑（需 CUDA 工具链）；实机（输入、候选、词典页）未验证。CI 已加 `libxime` job（构建 + 按该 flavor 跑测试 + 断言无 C++ 引擎），但尚未在 GitHub 上跑过。

## D-028 TSF 在引擎缺失时自己把 server 拉起来（路径以注册表为权威）

- 日期：2026-12-14
- 状态：生效
- 背景：实机故障「输入法装好了，却只能打英文」。TSF 前端完好（`C:\Windows\System32\winxime_tsf.dll` + CTF 注册 `Enable=1` + 语言列表可见），坏的是引擎：`Run\XimeServer` 指向早已删除的 `C:\Program Files\Xime\winxime-server.exe`，开发暂存目录又在 2026-12-12 11:35 被改名成 `msix-pkg.old-…`，12/12 18:08 重启之后没有任何人启动 server。取证：进程与命名管道都不存在；`tsf.log` 在 12/14 20:19 只有一条 `Activate`、没有 `start_session` 响应；`server.log` 停在 12/12 10:08Z。TSF 连不上管道时 `process_key_event` 直接 `return false`，键原样交给应用——这就是「只能打英文」。
- 决策：① 自愈入口放在 TSF 侧（故障就在那里被观察到的）：`activate_impl` 与 `process_key_event` 一旦发现连不上，就在**后台线程**里拉起引擎；② 路径优先**注册表权威值** `HKLM\SOFTWARE\Xime\ServerPath`（MSI 与 `rebuild.ps1` 都写、卸载一并删），回落到 `Run\XimeServer`（HKCU/HKLM，值里可能带引号与参数），再回落到 `%ProgramFiles%\Xime\winxime-server.exe`；③ **拉起前先单独探测一次**（2 秒口径），因为服务端启动时若发现已有引擎，会先关掉它再接管，误判一次就打断用户正在打的字；④ **单飞 + 冷却**：`%LOCALAPPDATA%\Xime\run\engine-launch.lock` 以 `share_mode(0)` 独占打开做跨进程串行化，30 秒冷却，拉起后轮询就绪 ≤15 秒；⑤ 按键路径不再为「引擎不在」付出每次 1 秒的 `CreateFile` 挂起：恢复在飞或 3 秒退避窗口内直接放行。
- 理由：失败发生在一台「前端已装好」的机器上，用户唯一能看到的信号是「打不出中文」，而 TSF 正好是唯一还能跑起来的那段代码——让它在失败现场自愈，比增加看门狗进程（第三个会死的东西）或让用户重装更直接。路径选择用注册表而不是「猜目录」，是因为**安装布局属于安装程序的知识**：MSI 与 `rebuild.ps1` 各自写自己那份真实路径，TSF 只读，不参与推断。
- 影响与代价：`winxime-tsf` 多一个模块（约 300 行含单测），后台线程在失败时才起；`IpcClient::connect()` 的 1 秒阻塞被退避窗口挡住，引擎长期不存在时打字不再卡顿；`rebuild.ps1` 多一步写 `ServerPath`（写不进去只警告、不中断，Run 键仍可兜底）；`main.wxs` 的 `RunStartup` 组件多一条 `RegistryValue`。
- 遗留：① 「服务未启动」的**可见**提示未做——没有 server 就没有托盘与通知通道，要另设计 TSF 侧的 UI 线程/Shell_NotifyIcon，单独一轮；② AppContainer（UWP）宿主里 TSF 起不了进程，这类宿主只能等引擎在别处起来，日志里会是一条 WARN；③ `full-uninstall.ps1` 仍硬依赖 `winxime-tsf-register.exe`（该 exe 不在时第一步就 `exit 1`，卸载路径要单独修）；④ 实机四条验收待用户跑。

## D-027 方案文件（rime-wubi）改为构建时下载，不再用 submodule

- 日期：2026-12-12
- 状态：生效
- 背景：`rime-wubi` 是方案文件（`.schema.yaml` / `.dict.yaml` / `lua/`），只需要**打进安装包**，没有一行被编译。它却以 submodule 形式挂在仓库里，带来三个实际问题：① 任何一次克隆 / CI checkout 忘了 `--recursive`，它就是个空目录，打包不报错但**装完没有输入方案**；② 多一层 `.git/modules` 状态，打包过滤还得专门排除 `.git`；③ 本地开发时它会带着 `build/`（rime 部署产物）一起被拷进包，把陈旧的编译结果发出去。
- 决策：删掉 submodule（`.gitmodules` + gitlink + `.git/modules/rime-wubi`），改成 `scripts/fetch-rime-wubi.ps1`：按**固定提交** `a9d394b6`（原 submodule 指向的 `2.1.2-8-ga9d394b`）从 `codeload.github.com` 下 zip、解到仓库根 `rime-wubi\`、写 `.fetched-commit` 标记做缓存与幂等。`msix-bundle.ps1` / `msi-build.ps1` 发现目录里没有 `default.yaml` 就自动下载；CI 用**同一条脚本**（`checkout` 不再 `submodules: recursive`）。`rime-wubi/` 进 `.gitignore`。
- 理由：它是**打包内容**，不是源码——那就该在打包时取、按提交号取、取不到就失败。钉提交保证「同一份源码 ⇒ 同一份方案文件」，codeload 的 zip 不需要 git 客户端，CI 与本地走的是同一条路径，不会出现"本地有、CI 空"这种只在发布时才暴露的差异。
- **缓存（不许每次构建都下载）**：两级——① `rime-wubi\.fetched-commit` 与固定提交一致就直接返回（零网络，实测 0.3s）；② 下载过的 zip 存到 `%LOCALAPPDATA%\Xime\cache\rime-wubi-<sha>.zip`（可用 `RIME_WUBI_CACHE` 覆盖），目录被 `git clean -xfd` 删掉时从本地 zip 解（实测 0.8s、不联网）。CI 另配 `actions/cache` 缓存 `rime-wubi` 目录，键里带提交号——同一提交命中缓存，换 `PINNED_COMMIT` 自然失效。
- 影响与代价：首次打包要联网（约 5 MB，之后命中 `.fetched-commit` 直接跳过；`-Force` 强制重下）；升级方案文件是改脚本里的 `PINNED_COMMIT` 一行。顺带修正了两处与 candle 后端不一致的打包断点：`main.wxs` 删掉已不存在的 4 个 sherpa 运行库组件（否则 `light` 报 `LGHT0103` 打不出 MSI），`msi-build.ps1` 里从没定义过的 `$librimeRoot` 改成从 `cargo metadata` 推导 rime.dll 路径。
- 遗留：CI 未实跑（本地已按 CI 的等价步骤验证：干净状态自动下载、打包产物含 21 个方案文件、MSI 管理安装解出 40 个文件）；`rime-wubi` 上游若有 tag 变更，需要人工改 `PINNED_COMMIT`。

## D-026 服务器不再自注册 TSF（否则注册表被钉在暂存目录，清目录=输入法消失）

- 日期：2026-12-12
- 状态：生效
- 背景：实机故障「装好了却用不了」的根因链：① `winxime-server.exe` 每次启动都调 `register::ensure_registered()` → `register_profile()` → `register_dll()`，后者把**服务器自己所在目录**里的 `winxime_tsf.dll` 加载后调 `DllRegisterServer`，于是 `InprocServer32` 被写成「暂存目录路径」；② 服务器通常从 `<cargo target>\msix-pkg` 跑，一旦那个目录被清理/搬迁，注册表就指向一个不存在的 DLL（本轮清理 `XimeYao\target` 后正是此病：语言列表里有输入法，DLL 却已经被删）；③ 顺带 `RegisterProfile` 会把 `Enable` 重置，语言列表里又变回未启用。
- 决策：`ensure_registered()` 先看 `%SystemRoot%\System32\winxime_tsf.dll` 是否存在——**存在就认定注册表由安装程序维护，启动时完全不碰注册**（日志写「安装版 TSF DLL 已在 System32，跳过自注册」）；不存在（开发机首次跑）才走原来的自注册。
- 理由：注册是**安装动作**，不该由常驻进程每次启动重做。安装版放在 System32、路径稳定；暂存目录天生是临时的，把它写进注册表等于把「能不能输入」绑在构建产物目录上。让服务器在"已经装好"的机器上完全不写注册，比在程序里做十种路径兜底都可靠。
- 影响与代价：`rebuild.ps1` 的 Step 3b 成为**唯一**的注册入口，注册失败必须让脚本失败（已改成 `exit 1`，并自检 `InprocServer32` 指向的文件真实存在、`Enable=1`）；`InprocServer32` 还被显式钉成 System32 路径，不再依赖加载器「同名模块已加载」时的行为。
- 遗留：`%APPDATA%\Xime\logs\setup.log` 已经 963 MB、`server.log` 73 MB，日志没有轮转——单列一件事处理。实机输入体验（打字/候选/图标）仍待用户确认。

## D-025 打包脚本自己算 target 目录并强制给 cargo，不再问 `cargo metadata`

- 日期：2026-12-12
- 状态：生效
- 背景：`D-020` 把 target 目录统一到 `D:\cargo-target` 后，`rebuild.ps1` / `msix-bundle.ps1` 改成跑 `cargo metadata` 取 `target_directory`。实机踩中：**提权实例里这个子进程算出来的目录是仓库内 `target\`**（`cargo` 不在其 PATH、或它那套 HOME/CARGO_HOME 与调用者不一致），于是构建写进 `D:\cargo-target`、脚本却去 `XimeYao\target\release` 找产物，报四条「找不到 winxime-server.exe」。`2>$null` 还把这些失败全吞了。
- 决策：① 目标目录**不再问 cargo**，改为读同一份权威配置——`CARGO_TARGET_DIR` → `%CARGO_HOME%/config.toml` 或 `~/.cargo/config.toml` 的 `[build] target-dir` → 仓库内 `target\`（并打印实际用的来源）；② 构建前把结果**写回 `CARGO_TARGET_DIR`** 再调 cargo，让「脚本找的目录」与「cargo 写的目录」在机制上不可能分叉；③ 构建后校验产物存在，缺失就报出 `cargo` 路径与目标目录，而不是一路跑到暂存才炸；④ 提权重启时用新参数 `-CargoTarget` 把父实例算好的目录带过去。
- 理由：目录是**机器级事实**，读配置文件是确定性的；`cargo metadata` 是另一个进程，它的环境（PATH/HOME/提权令牌）未必与被调用方一致——用它当唯一真源，等于把"环境一致性"变成隐式契约。环境变量优先级最高，写回它就是把这个契约显式化。
- 影响与代价：`rebuild.ps1` / `msix-bundle.ps1` 各多一段解析逻辑（约 25 行，含中文注释）；CI 上没有全局配置，解析回落仓库内 `target\`，行为不变。
- 遗留：`Cargo.lock` 仍会被 `[patch]` 抹掉 git source（见 `D-018`）；已加 `scripts/fix-lock.ps1` 一键复原（跑 `cargo fetch` 前后自动挪开/放回 `[patch]`）。实机注册（`Add-AppxPackage -Register`）仍必须管理员，我这边点不了 UAC。

## D-024 托盘图标改用「中 / 英」单字形 + 品牌色，并出多尺寸帧

- 日期：2026-12-12
- 状态：生效
- 背景：`D-023` 换应用图标时没动托盘，因为 #38 给的托盘素材是 macOS 模板图（单色、靠系统模板机制反色、**不带中/英状态**），16px 下「曜」字形糊成一团。旧托盘是 `zh/en × dark/light` 四个 `.ico`，每个只有**一帧 32px**（靠系统缩放），125%/150% DPI 下发虚，且英文态是「EN」两个字母——16px 下挤成一团白块。
- 决策：① 状态字形从「中 / EN」改成 **「中 / 英」**（同为 CJK 单字，同一字族同一光学尺寸）；② 颜色承担状态 + 品牌：中文 = `#FFC53D`（深色任务栏）/ `#BF6A00`（浅色任务栏，保证对比度），英文 = `#E4E4E7` / `#3F3F46`；③ 每个 `.ico` 出 **6 帧 16/20/24/32/40/48**（32bpp DIB），替换原来的单帧 32px。
- 理由：托盘图标的唯一硬指标是「一眼看出当前是中还是英」，在 16px 下这是极小画布，任何带笔画的 CJK 字都比两个拉丁字母更容易辨认（微软拼音托盘也是 中/英）。用颜色同时表达状态与品牌，不必再加底板或徽标，视觉上也与新的琥珀主色一致。
- 影响与代价：四个 `.ico` 从 4,286 B 变成 26,054 B（多帧的代价）；`tray.rs` 用 `include_bytes!` 嵌入，改图必须重新编译（`cargo build` 会因文件变化自动重编）。
- 遗留：实机效果待用户看（任务栏 100%/125%/150% 缩放、深/浅主题切换时是否都清楚）；#38 的托盘模板素材本轮未采用，留在 issue 里备查。

## D-023 换用「曜」新版图标（远程 #38「icon 第一版」），托盘暂不动

- 日期：2026-12-12
- 状态：生效（载体全部接好；托盘图标保持原样，见「遗留」）
- 背景：远程 #38（作者本人）挂了 `yao-icons.zip`：`yao-icon.svg`（1024 主图）、`favicon.ico`（16/32/48/64 原生帧）、`icon-16/64/256/1024.png`、`tray-template*.png` + `yao-tray.svg`（macOS 模板图，单色）、`color-options/` 五套配色备选（current/旧版 琥珀 `#FFC53D`、a 亮金、b 珊瑚橙、c 天蓝、d 玫瑰粉）。目的明确写着「为了和其他版本区分」。
- 决策：① 采用 **`current`（旧版 琥珀 `#FFC53D`）**——与 `a` 同色，即包内主图本身；② `resources/icon.ico` 重做成 **8 帧**（256/128/64/48/40/32/24/16）：16/32/48/64 直接用设计师给的 `favicon.ico` 原生帧（像素级手调过），24/40/128/256 由 1024 主图高质量缩放生成；**256 帧用 DIB 而不是 PNG 压缩**；③ MSIX 三个 logo 由 1024 主图重生成（四周内缩 6% 透明边）；④ `resources/icon_dark.svg` 换成 `yao-icon.svg`（矢量源）；⑤ `crates/winxime-setup/build.rs` 补 `cargo:rerun-if-changed`——之前换图标后 cargo 认定构建脚本没变、直接复用旧 exe，图标「改了不生效」且毫无提示。
- 理由：图标只有一份真正的出口（`resources/icon.ico`），它同时被 setup.exe 资源、MSI 的 `ARPPRODUCTICON`、安装后的 `icon.ico`、TSF `-copy-and-register` 四处引用，所以换一处就全部生效，不需要改任何 Rust 代码。帧格式选 DIB 是因为实测 `System.Drawing.Icon` 对 PNG 压缩的 256 帧会静默回落到 64（`LookupIconId` 的限制），DIB 帧全程没有这个坑；代价只是文件大一点（379 KB，旧版 367 KB）。
- 影响与代价：`icon.ico` 367 KB → 379 KB；exe 必须**重新构建**才换图标（`build.rs` 已声明依赖，之后改图标会自动触发重编）；MSIX 三个 PNG 重新生成（44/150/50）。
- 遗留：① **托盘图标已按 `D-024` 换掉**（中/英 单字形 + 品牌色 + 6 帧多尺寸），不再沿用旧的「中/EN」单帧 32px；② 配色备选 a–e 里若最终选别的颜色，只需替换 `icon-1024.png` 重跑本次的生成步骤；③ 实机未验（我只确认了 exe/MSIX 资源里是新图，Explorer、任务栏、开始菜单的显示效果要你重建后看）。

## D-022 依赖 rev 升到上游 main 之前，先补上游的 Windows 编译缺口（PR #13）

- 日期：2026-12-12
- 状态：生效
- 背景：`libimedesktop` 的 `main` 已到 `698b9a5`（比 `a4bf08a` 多 12 个提交：`xime-rime` 的 `Drop` 不再 finalize、`rime_init_with` 支持指定日志目录、部署成功后自动重启输入法、「恢复默认方案」改成显式按钮、`xime-config` 改为依赖 `xime-rime` 并引入 librime/libxime 双后端 feature 等）。但**这个 rev 在 Windows 上根本编不过**：`2fb5d89` 给 `xime-rime` 新增的 `src/key.rs` 在 `#[cfg(target_os = "windows")]` 下调用 `GetAsyncKeyState` / `GetKeyState`，而 `crates/xime-rime/Cargo.toml` 从未声明 `windows` 依赖——上游在 macOS 开发、`xime-rime` 又不在 `default-members` 里，这段 cfg 永远不生效，所以一直没暴露。
- 决策：**不在宿主里绕**（在 `winxime-tsf` 里加 `windows` 是无效的：缺的是 `xime-rime` 自己那份依赖），去上游补一行 target-gated 依赖并提 PR（`ximeiorg/libimedesktop#13`，提交 `0cf9d76`，feature 集合与 `crates/librime` 里同一段 key 映射代码完全一致）。本仓 8 个依赖 rev 暂时钉到**修复提交** `0cf9d760f606956a8661ad858dd1cd7d6ac04a16`，等 PR 合并后再改钉 `main` 上的合并提交。
- 理由：钉一个"Windows 编不过"的 rev 等于把升级变成坏账；而修复只有一行，属于上游的真实缺陷（Windows 端整条链被它卡住），修在上游能让所有 Windows 宿主受益，也不会让本仓的 `[patch]` 从"本地联调"变成"长期携带私有补丁"。
- 影响与代价：`Cargo.lock` 只动 9 行 `source`（门址 + rev）与 3 行依赖边（`xime-config` 的 `librime`→`xime-rime`、`xime-rime` 新增 `thiserror` / `windows`），没有别的版本漂移；`winxime-tsf` / `winxime-server` / `winxime-setup` 源码零改动（上一轮补的 `data_dir_name` 已经覆盖了这次的字段变化）。
- 遗留：`ximeiorg/libimedesktop#13` 待合并；本地克隆当前停在分支 `fix/xime-rime-windows-key-deps`（`0cf9d76`），与 `[patch]` 指向同一个提交。PR 合并后要做两件事：① rev 改成合并提交；② 克隆 `git checkout` 到同一个合并提交，否则 `[patch]` 会让本地编的和 CI 编的不是同一份代码（见 `D-018` 的 key 逐字一致约束）。

## D-021 适配上游新增的 `AppMetadata::data_dir_name`（填 `"Xime"`，不跟上游默认值）

- 日期：2026-12-12
- 状态：生效
- 背景：依赖升到 `a4bf08a` 后，`xime-config::AppMetadata` 多了一个必填字段 `data_dir_name`（数据根目录名：macOS 是 `~/Library/Application Support/<name>`，Windows 是 `%APPDATA%\<name>`）。本仓两处构造——`crates/winxime-server/src/main.rs` 与 `crates/winxime-setup/src/main.rs`——都没有这个字段，`cargo build` 直接报 `E0063 missing field data_dir_name`。也就是说这个仓在钉那个 rev 之后**从没编译通过过**（提交信息只改了 rev 和锁文件）。
- 决策：两处都填 `data_dir_name: "Xime"`（大写 X），**不用**上游的默认值 `"xime"`。
- 理由：本仓的数据根历来是 `%APPDATA%\Xime`（日志、`rime/`、`speech.toml`、`models/` 全在它下面，代码与文档里到处这么写）；Windows 大小写不敏感，写 `"xime"` 在 Windows 上恰好也落到同一处，所以不会在 Windows 上出错——但一旦这段代码跑到 macOS/Linux（`xime-rime` 是跨端共用实现），`"xime"` 与 `"Xime"` 就是两个目录，用户数据会"凭空消失"。显式写死成本为零，所以不依赖大小写不敏感这个巧合。
- 影响与代价：Windows 上无行为变化（同一目录）；数据目录从此由这一个字段统一算出来，设置页与 server 不会再各算一份。
- 遗留：未实机确认设置页「关于」与用户数据路径（需重建后打开设置页看一眼）；`cargo build` / `clippy` / `test` 已通过（见验证记录）。

## D-020 所有仓库共用一个 cargo target 目录（本机 `D:\cargo-target`）

- 日期：2026-12-12
- 状态：生效
- 背景：本机同时有 XimeYao / libimedesktop / libximecore / ximed / spot / xime-wayland 等 Rust 仓库，每个仓库各有一个 `target\`，合计约 108 GB，其中 windows / iced / candle / tokio / wgpu 这些依赖在每个仓库里各存一套完全相同（同名同版同 feature 的 rlib 互相是同一份字节）。
- 决策：在**全局** `~/.cargo/config.toml` 写 `[build] target-dir = "D:\\cargo-target"`（机器本地配置，不入库、不影响 CI 与他人），所有仓库的 cargo 共用这一个目录；CUDA 分包继续与 CPU 分包物理隔离，用的是它的兄弟目录 `D:\cargo-target-cuda`（`CARGO_TARGET_DIR` 优先级高于 config，脚本里显式指定）。
- 理由：共享目录是 cargo 原生支持的做法，相同包装配键相同，只会编译一份、存一份；而"每个仓库一个 target + 删掉重建"永远省不掉这份重复。放在 D: 是因为源码在 C:，D: 余量更大（448 GB 可用）。
- 影响与代价：**脚本不能再写死 `target\`**。`rebuild.ps1` / `msi-build.ps1` / `msix-bundle.ps1` / `full-uninstall.ps1` / `install-msi.ps1` 里的发布产物路径（`release` / `wix` / `msix-pkg`）改为向 `cargo metadata --no-deps --frozen` 要 `target_directory`；没有全局配置时（CI、别人的机器）它返回仓库内 `target\`，行为与以前一致，所以 CI 的 `ci.yml` 不用改。**`--frozen` 不能省**：带 `[patch]` 时普通 `cargo metadata` 会把 `Cargo.lock` 的 9 行 git `source` 改写成 path（实测 `0 insertions / 9 deletions`），脚本每次运行都会脏锁。首次切换后各仓库要全量重编一次（旧的 `target\` 不再被使用，可删）。
- 遗留：旧的分散 target 目录（`libximecore\target` 31.1 GB、`XimeYao\target` 46.8 GB、`ximed\target` 18.8 GB、`spot\target` 5.9 GB、`xime-wayland\target` 2.9 GB、`ochwpro\target` 1.2 GB、`i18nify\target` 0.5 GB、`ximecgen\target` 0.6 GB，另有两个 `target-cuda*` 共 2.6 GB）还在原处，删不删由用户定；本机 `librime` 构建缺 Boost 1.89（`install-boost.bat` 未拉下来），这是与本次改动无关的既有环境缺口，切到共享目录后第一次编译会卡在这里。

## D-019 TSF 只把 librime 认识的键交给 rime（远端的 Win 键打出「【」）

- 日期：2026-12-12
- 状态：生效（代码 + 单测；本会话无法编译验证，见「遗留」）
- 背景：远程 #42（0.5.1，nianshuiRolly）：中文态单独按左 Win 键会在编辑框里多出「【」，右 Win 出「、」，菜单键出「】」，Sleep 键出「——」。根因链：`process_key_event` 只过滤 `VK_SHIFT` / `VK_CONTROL` / `VK_MENU` → `vk_to_xk_with_shift` 把 `0x5B`–`0x5F` 原样交给 `librime::vk_to_xk` → 该函数对未登记 VK 走 `_ => vk as i32` 原值回退 → 91/92/93/95 在 X11 里正是 `[` `\` `]` `_` 的 keysym → 被方案 punctuator 转成中文标点。出厂 wubi86 的 `[` 是列表型，症状表现为"凭空弹出候选栏"。
- 决策：不加"再补几个键号"的黑名单，而是在 `process_key_event` 增加一道**能力判据** `should_send_to_rime(vk)`：`librime::vk_to_xk(vk)` 返回值若与 `vk` 相同，即认定"librime 不认识这个键"，交还宿主；身份映射里只放行真正合法的两处——空格（`XK_SPACE = 0x20 = VK_SPACE`）与主键盘数字 0–9（`XK_0 = 0x30 = VK_0`）；内部上屏协议键 `VK_F24`(0x87) 显式放行，否则 paste 提交链断掉。
- 理由：黑名单只能治报告里出现的那四个键。同一根因还影响 `VK_SNAPSHOT`(0x2C→`,`)、`VK_INSERT`(0x2D→`-`)、`VK_HELP`(0x2F→`/`)、`VK_SEPARATOR`(0x6C→`l`)，以及 **0xA0 以上全部**（Latin-1 keysym 区 `0xA0–0xFF` 同样是可打印字符，`VK_BROWSER_*` / `VK_MEDIA_*` / `VK_LSHIFT` 这些都落在里面）。能力判据一次覆盖整类，且不依赖"人肉枚举 VK"这种必然漏的维护方式——新增键只要 librime 没映射就自动放行给宿主。
- 影响与代价：所有 **librime 未登记** 的 VK 从"送进 rime 当假字符"变成"交还宿主"。宿主侧行为是恢复系统默认（截屏、Insert 改写、浏览器键），比现在被输入法吞掉更正确。对已映射的字母/数字/标点/编辑键/小键盘零影响（单测钉住）。
- 遗留：本会话的进程沙箱禁止 cargo 构建脚本在 workspace 外写文件，`librime-sys2` 的 build.rs 跑不起来，因此**本轮只用 `rustc -Zunpretty=ast-tree` 做了语法校验 + 独立复刻映射表的逻辑核对，没跑 `cargo build` / `cargo test`**；已在 Windows 侧留待用户执行。另：Win 组合键（Win+D 之类）里 Win 本身被挡后，字母键仍会带 `mods=0` 进 rime——是否整体放行"Win 按下期间的按键"另议，不在本次范围。

## D-018 上游仓更名 libximecore → libimedesktop：依赖地址、锁文件与本地 patch 同步切换

- 日期：2026-12-12
- 状态：生效
- 背景：上游仓由 `ximeiorg/libximecore` 更名为 `ximeiorg/libimedesktop`（同一份历史，旧 rev `a4bf08a` 在新仓仍可取到）。本仓 8 个 workspace git 依赖仍指向旧地址；本地 `.cargo/config.toml` 的 `[patch]` 也指向旧克隆（停在 `37b24bd`，里面还没有 `xime-infer` / `xime-speech-service`，也认不出钉住的 `a4bf08a`）。
- 决策：① `Cargo.toml` 8 个依赖 URL 换成新仓，**rev 不动**（仍是 `a4bf08a`）——只换门牌不换代码版本，出问题时能干净区分「改名引起」与「上游改动引起」；② `Cargo.lock` 只允许改 `source` 行：用 `cargo update -p <8 个包>` 重指，再把 `cargo update` 顺手降级的 `os_pipe` / `winapi-util` 的 `windows-sys` 边手工回退，最终 diff 恰好 9 行 source；③ `.cargo/config.toml` 的 patch key 同步改成新 URL，路径指向新克隆并检出到 `a4bf08a`，删掉已不存在的 `xime-ipc` / `xime-speech` 条目、补上 `xime-infer` / `xime-speech-service`；④ `rebuild.ps1` / `msi-build.ps1` 的 lua 插件目录探测改为「先找 `..\libimedesktop`、再退 `..\libximecore`」，未改目录名的旧 clone 仍可用；`msix-bundle.ps1` 只改变量名与提示文案（路径本来就由 `cargo metadata` 的 `manifest_path` 上溯推导，与仓名无关）。
- 理由：`[patch]` 的 key 必须与 `Cargo.toml` 里的 git URL **逐字一致**，否则 cargo 判定「patch 未使用」并静默回落到远端——不报错、不警告，本地与 CI 编的是两份不同代码。这是本次唯一有真实风险的坑，所以 patch 与 URL 必须同一次改完。rev 不跟着升，是为了让这次改动可二分。
- 影响与代价：无功能改动；`Cargo.lock` 9 行 source 变更；旧克隆目录 `C:\Users\kingz\Documents\GitHub\libximecore` 原样保留（不删、不动），新克隆在 `C:\Users\kingz\Documents\GitHub\libimedesktop`。历史文档里的 `libximecore` 属于当时事实，不溯改。
- 遗留：Windows 侧 build/clippy/test 结论待本轮跑完补记；`msi-build.ps1` 里 `$librimeRoot` 从未定义（`Join-Path` 收 `$null` → 只会打一条 `rime.dll not found` 警告），是与本次改名无关的历史缺陷，未擅自改；上游 `main` 已到 `698b9a5`（`xime-rime` 新增 `libxime` 后端与 `key` 模块），升 rev 是另一件事。

## D-017 适配 libximecore 的新结构：语音改本地占位、xime-rime 成为唯一引擎、xime-ipc 移除

- 日期：2026-12-04
- 状态：生效（仓内改动已提交；本机是 macOS，未做 Windows 构建验证）
- 背景：libximecore 这段时间做了三处结构调整：① `xime-speech`（sherpa-onnx）在 `75d815d` 被删除，推理改走 candle；② `xime-rime` 与 XimeYi 里那份私有 `RimeEngine` 合并成一份实现（`a5eee25`），API 是两边的并集；③ `xime-ipc`（104 行契约草案）被删除（`d86ee27`），因为三端都没有使用者——本仓实际用的一直是自己仓里的 `winxime-ipc`。
- 决策：① 新增本地 crate `crates/winxime-speech`：`registry.rs` 沿用旧 `xime-speech` 的模型注册表，「识别器」直接接到 candle 内核——`xime-speech-service::engine::load()`（内部走 `xime-infer`）+ `StreamSession`（分块编码 + 窗口重解码）。对外保留旧 `StreamingRecognizer` 的 API（`open` / `accept_pcm16` / `accept_pcm32f` / `partial_text` / `finalize` / `reset` / `is_endpoint`），所以 `winxime-server` 的 worker、IPC、设置页不改。**进程形态按 macOS 的思路但不另起守护进程**：`winxime-server` 本来常驻且持有麦克风，内核直接进程内用。② 依赖从 `xime-speech` 换成 `winxime-speech`，`speech-cuda` feature 映射到 `winxime-speech/cuda`（转发 `xime-speech-service/cuda`）。③ 删除 `xime-ipc` 依赖（代码里从未使用，全是 `winxime_ipc`）。④ `xime-rime` 调用点无需改动：新实现保留旧方法名，还补了 `full_deploy` 等 macOS 侧别名。
- 理由：把「模型清单」和「推理后端」解耦后，语音功能的界面/下载/IPC 可以继续工作，缺失的只有识别本身；用一个明确错误比删掉整条链路更诚实，也给后续移植留了单一改动点（只换 `recognizer.rs`）。
- 行为差异（有意）：旧 sherpa 是**真流式** transducer、静音 1.2 秒即结束会话；新内核是「1 秒块 + 窗口重解码」，静音只**定稿当前段**、会话由用户停止结束，因此 `is_endpoint()` 恒为 false。`partial` 返回「已定稿 + 未定稿预览」，视觉上与旧实现等价。
- 待办：`registry.rs` 里的 encoder/decoder/joiner/tokens 是 sherpa 的目录布局，candle 模型是 `config.json + model.safetensors + tokenizer`；下载/校验流程要改成 `xime-speech-service::Registry`（按目录扫描）。
- 影响与代价：`Cargo.lock` 未在本机重生成（缺 Windows 工具链与 nightly；且 XimeYao 锁文件里的 sha2 与 libximecore main 的 0.11.3 冲突，需要 `cargo update -p sha2` 才能构建），CI/Windows 开发者首次构建时会更新。
- 验证方式：`winxime-speech` 单独检出到临时目录、以 path 依赖指向本地 libximecore，`cargo +stable check` 与 `cargo +stable test` 通过（10 项）；`cargo +stable metadata --no-deps` 解析通过（workspace 含 `winxime-speech`，`winxime-server` 依赖里已无 `xime-speech` / `xime-ipc`）；`grep` 确认无 `xime_speech::` 残留、`RimeEngine` 用到的方法都在新 `xime-rime` 中存在。
- 遗留：`registry.rs` 仍是 sherpa 的四件套布局（encoder/decoder/joiner/tokens），candle 模型是 `config.json + model.safetensors + tokenizer`，下载与校验流程待改到 `xime-speech-service::Registry`；本次未做 Windows 构建验证（本机当时是 macOS）。

## D-016 xime-p2p 升到协议 v2，与 libximecore 保持同一份实例

- 日期：2026-11-16
- 状态：生效（本仓已提交并通过 build/clippy/test；上游 PR `ximeiorg/XimeYao#34` 已创建，CI 双绿待合并）
- 背景：`D-015` 把 8 个 libximecore 依赖升到上游 main `e813762` 后，锁文件里出现**两份 xime-p2p**：libximecore 内部用 `ca07a02`，本仓直钉 `b19ecdec`。类型不跨界所以编译能过，但剪贴板直连与设置页「设备关联」可能各持一套身份与端口——公告端口的 `SO_REUSEADDR` 改动正是为此，说明多实例共存是需要处理的事实，不是理论风险。
- 决策：① 本仓 `xime-p2p` 从 `b19ecdec2c0336669897cafe909541906024dc29` 升到 `ca07a02c73edcb56fefb4aaf7eda45d6c720a24f`，与 libximecore 内部一致，进程内只剩一份实例。② `ca07a02` 引入 `Event::Message { topic, payload }`（协议 v2 的通用 topic 消息，帧类型 `MsgType::Message = 0x20`），`handle_p2p_event` 的 `match` 因此不完整（编译报 `E0004`）；Windows 端只用剪贴板通道（`ClipboardSet 0x08`）、没有订阅任何 topic，故新增分支只记 `trace!` 日志不处理，行为不变。③ `Cargo.lock` 在**移走本地 `.cargo/config.toml`** 的状态下用 `cargo update --precise` 重生成，保证 git source 行完整（libximecore 7 处、xime-p2p 2 处，无 `path+file`），CI 可复现。
- 理由：两份 p2p 实例意味着同一台机器上的剪贴板通道与配对通道可能用不同身份密钥和端口，表现为「一台能连一台连不上」这类难查的问题；统一到一份实例是唯一的根治办法。新增的 `Event::Message` 只记日志不处理，是因为 Windows 端没有订阅方，硬解析一个自己不发的主题只会引入误处理风险。
- 影响与代价：锁文件里的 `xime-p2p` 与 `xime-sync-domain` 两条目换源，并新增 `socket2` 依赖（`bind_reuse` 用它设 `SO_REUSEADDR`）；`os_pipe` 与 `winapi-util` 的 `windows-sys` 从 0.61.2 降到 0.48.0，是上游锁文件本身的差异，非本仓主动降级。协议 `PROTOCOL_VERSION` 仍为 1（上游约定发布前字段增删不加版本号），故与旧端互通未验证。
- 遗留：剪贴板直连与设备关联的实际连通性未实机复测（需两台机器）；与旧版本客户端的互通未验证。
- 验证方式：`cargo +nightly-2026-07-03 build --quiet` exit 0、`clippy --workspace --all-targets` 0 warning、`test --workspace` 192 passed / 0 failed / 1 ignored；锁文件用 `Select-String` 核对 git source 计数（libximecore 7、xime-p2p 2、`path+file` 0）。

## D-015 默认构建启用 lua、方案包 custom 补丁平铺到 rime 根目录、关于页版本号修复

- 日期：2026-11-13
- 状态：生效（本仓改动已落地并通过 build/clippy/test；两处上游加固 `ximeiorg/libximecore#10` 与 `#11` **已合并**，本仓 rev 已升到 `64580b5`）
- 背景：本轮由两条外部输入驱动——用户要求「默认构建时需要 lua」，并要求自证「改 `wanxiang.custom.yaml` 后重新部署无效果」是不是 bug；远程 #29 的反馈者补充「改的是 `<rime>\custom\wanxiang.custom.yaml`，客户端 0.4.0 但关于页显示 1.0」。三件事都指向真实缺陷：① librime 的 `plugins/` 目录不在 git 跟踪内，rime-lua 是独立仓，默认构建根本不会带上 lua，本仓内置方案（`wubi86` / `wubi98` / `pinyin_simp` / `wubi86_pinyin` 都引用 `lua_translator@*uuid`）的 lua 功能**一直是静默失效的**；② librime 只在**方案同目录**（rime 根目录）找 `<schema>.custom.yaml`，而方案包把补丁模板放在 `custom/` 子目录，用户改那份自然不生效；③ 关于页版本号显示 1.0，根因是 `xime-config` 的元数据用 `OnceLock`，被日志初始化提前读走默认值后再也覆盖不了。
- 决策：① 上游 `crates/librime-sys2/build.rs` 增加 `ensure_lua_plugin()`——构建前探测 `<librime>/plugins/lua/CMakeLists.txt` 与 `<librime>/plugins/lua/thirdparty/lua5.4/lua.h`，缺失则 `git clone --depth 1` 拉 `hchunhui/librime-lua`，再 `git clone --depth 1 --branch thirdparty` 拉 lua 源码；**失败时删掉半个插件目录**，宁可退回「没有 lua」也不让 CMake 的 `FATAL_ERROR "Lua not found"` 打断整个构建。② 上游 `crates/xime-setup/src/state.rs` 增加 `flatten_schema_custom_templates()`——安装释放后把**本包自带方案**的 `custom/<schema>.custom.yaml` 平铺到 rime 根目录，根目录已有同名文件则不覆盖（保护用户已改内容），`custom/` 下副本保留（万象的 lua 把它当模板来源）。③ 本仓 `crates/winxime-setup/src/main.rs` 把 `set_app_metadata(...)` 移到 `init_logging_with_console("setup")` 之前；上游 `xime-config` 另把元数据持有者从 `OnceLock` 换成 `MetadataCell`，允许「读到默认值之后再注入一次」。④ 本仓 8 个 libximecore 依赖 rev 由 `04d6ca9` 升到上游 main `e813762`（含方案包 id 归一化、aes-gcm 弃用、clipboard-page 门控三项已合并修复）。⑤ 两个缺陷各自写回归测试：custom 平铺两个用例、 元数据注入两个用例。
- 理由：lua 与 custom 平铺都必须在**上游 libximecore** 修——librime 是上游 core 的子模块、方案包安装逻辑在 `xime-setup` crate，本仓只有宿主壳子，改本仓等于打补丁掩盖根因；而上游 core 的 `plugins/` 不跟踪第三方插件，只能由构建脚本负责拉取（librime 自带的 `action-install-plugins-windows.bat` 需要人先设 `RIME_PLUGINS` 环境变量，CI 与发布流水线不会设）。关于页那条优先改本仓顺序，因为本仓立刻能生效且成本最低，上游加固是防同类顺序问题再犯。关于页与 lua 两处都属「用户看得见的功能静默失效」，比崩溃更隐蔽，所以宁可多写一段构建期探测，也要保证默认构建出来的 rime.dll 带 lua。
- 影响与代价：构建期多一次 git clone（首次约几十 MB，拉不满时退回无 lua 并打 `cargo:warning`）；CI 与本机打包流程因此依赖能访问 github；方案包安装后 rime 根目录会多出 `<schema>.custom.yaml`，这是**新增文件**，用户若手动删掉再「重新部署」，安装器不会自动补回（只有重装方案包才会平铺）。本仓依赖 rev 上移带入 core 的行为变更（方案包 id 归一化会改变市场页显示的 id），需要实机复核一次。
- 遗留：上游 PR #10（lua + custom 平铺）与 #11（元数据允许后注入）**已于 2026-11-16 合并**，本仓 8 个 core 依赖 rev 已升到上游 main `64580b5`，0.5.0 发布包会带 lua，#29 的 `/zrm` 应当可用——**待用户实机复测确认**。关于页版本号改动尚未实机确认（需用户打开设置页「关于」查看）。U-33 / U-35 的实机复现仍未做。
- 验证方式：本仓 `cargo +nightly-2026-07-03 build --quiet` exit 0、`clippy --workspace --all-targets` 0 warning、`test --workspace` 192 passed / 0 failed / 1 ignored；上游 `cargo +1.95 test -p xime-setup-lib` 50 passed（含两个 custom 平铺用例）、`cargo +1.95 test -p xime-config metadata` 4 passed（含两个元数据注入用例）、`clippy -p xime-config --all-targets` 无本次引入的新告警。

## D-014 远程 issue 先本地取证，回复与标签由用户放行

- 日期：2026-11-13
- 状态：生效
- 背景：`D-012` 把远程 5 个 issue 登记为 U-33 ~ U-37 时，「处置」列写的是**假设方向**——当时只读到代码片段，没有把每个 issue 的行为路径走通，远程用户的真实场景（哪个应用、是否组词中、按哪个数字区、用哪个方案）也还没问到。按 `WORKFLOW.md §4` 的三档处置要求，假设不能当结论。2026-11-13 本轮把 5 个 issue 逐条做了只读取证，并把回复草稿备好。
- 决策：① 本轮**只读代码与本机配置文件**完成 U-33 ~ U-37 取证，结论写进 `PROGRESS.md` 未决表的「处置」列与验证档案第 6 节；② 远程 issue 的**回复与打标签一律不自动执行**——草稿只存本地，等用户过目后再发；③ 本轮文档改动**不 commit、不 push**，提交时机由用户定；④ 需要用户提供才能定档的三个 issue（#30 / #27 / #29），先按「预期 / 动作 / 实际」追问再动手。
- 理由：远程 issue 是外部用户写的，回复一旦发出就是公开承诺，措辞里给出的技术判断必须站得住；本轮取证虽然把机制查清了，但没有一台实机跑过用户场景，直接下结论等于把「读代码得出的推断」当「复现结论」。用户也明确要求先解决真实存在的问题、暂不打标签。回复与标签分开放行，是因为两者代价不同——回帖不可撤回，而标签事后可改。
- 影响与代价：远程 issue 从登记到有实质回应的周期变长，用户短期内拿不到答复；`D-012` 遗留里「U-33 ~ U-35 根因只是假设」这一句已被本轮取代，但未决表里的取证结论仍属**代码层面推断**，实机复现前不作最终结论。
- 遗留：#30 的「哪个应用 / 是否组词中 / 哪个数字区」、#27 的「版本 + 方案名 + 预期动作实际」、#29 的「是否需要 rime-lua」都待用户答复；U-36 / U-37 的发布节奏答复待正式版排期确定；「缺陷反馈（Bug）」表单在 New issue 页的渲染仍待用户人工确认。
- 验证方式：取证证据含每个结论对应的代码位置与本机配置证据；本轮 `node scripts/doccheck.mjs`、`node scripts/refcheck.mjs`、`node scripts/issueform-check.mjs` 三机检全绿；远程未回复与未打标签由取数脚本确认（issues 仍为 5 个 open、labels 仍为空）。

## D-013 issue 表单结构由机检守住，坏表单不许静默消失

- 日期：2026-11-13
- 状态：生效（上游 PR `ximeiorg/XimeYao#32` 已合并为 `f1f18e3`，CI 双绿；渲染待用户确认）
- 背景：`D-012` 的三份表单随 PR #31 合并后，用户在 Issues → New issue 页只看到「功能建议」「使用问题」「Blank issue」，**「缺陷反馈（Bug）」整份表单不出现**，而仓库里没有任何报错。根因是 `bug_report.yml` 的 `logs` 字段把 `placeholder:` 写在了 `attributes:` 外面（元素级）；GitHub 的 issue form 是**整份表单一起校验**，任一 body 元素不合法就整份表单被静默丢弃——另外两个表单正常，更像「文件没推上去」，排查绕了不少弯路。
- 决策：① 把 `placeholder:` 移回 `attributes:` 内；② 新增 `scripts/issueform-check.mjs`，按缩进做结构检查（顶层键白名单 `name`/`description`/`body`/`assignees`/`labels`/`title`/`type`/`projects`；body 元素键白名单 `type`/`id`/`attributes`/`validations`；各元素类型对应的 attributes 必填与允许键；validations 只允许 `required`/`min_length`；id 只能含字母数字与 `-`/`_` 且唯一；label 唯一；`config.yml` 顶层键），**不引第三方 YAML 依赖**，CI 与本机都能直接跑；③ `.github/workflows/ci.yml` 的 `docs` job 增加 `issueform-check` 步骤。
- 理由：GitHub 对不合法的 issue form 不给任何反馈（页面不显示、仓库无报错），这种「静默失败」只能靠机检兜住，别的地方同理——凡是外部系统只消费不出声的接口，本仓都要自己留一道可执行的校验。检查器不引 YAML 依赖，是因为 `scripts/` 下现有两个机检（`doccheck.mjs`、`refcheck.mjs`）都是零依赖手写解析，再引入 `js-yaml` 会让 CI 多一次依赖安装，也和既有风格不一致。
- 影响与代价：`scripts/` 多一个文件、CI docs job 多一步（秒级）；手写的缩进解析只覆盖本仓自己写模板时的写法（属性块固定 6 空格缩进、元素键 4 空格），换一种 YAML 排版可能漏检，但对本仓模板够用；真正的官方校验仍以 GitHub 自身为准。
- 遗留：机检只能证明结构合法，**不能证明 GitHub 会渲染该表单**——「缺陷反馈（Bug）」在 New issue 页出现与否仍需合并后由用户在网页上确认；三个表单各自的必填项校验与下拉提交尚未逐个走查；远程 issue U-33 ~ U-37 的根因仍未本机复现。
- 验证方式：`node scripts/issueform-check.mjs` 对四份表单通过；对合并前的旧版 `bug_report.yml` 跑同一脚本，报 `第 124 行：body 元素下出现非法键 placeholder`，即原缺陷可被复现（负向测试）；`node scripts/doccheck.mjs` 与 `node scripts/refcheck.mjs` 同批通过；上游 PR #32 的 CI `Docs` 与 `Build` 均 success。

## D-012 远程 issue 走表单模板，本地未决表登记远程编号

- 日期：2026-11-13
- 状态：生效
- 背景：本仓对上游 `ximeiorg/XimeYao` 只有 PR 权限，远程 issue 一直由外部用户直接自由填写，已经出现描述不可复现的情况（#27 反馈「0.4 版本的万象无法上屏」，维护者只能回帖要求补「预期 / 动作 / 实际」）。同时远程 5 个 issue 在本仓 `PROGRESS.md` 里完全没有对应记录，维护者本地排期看不到外部反馈，存在重复劳动与漏排期的风险。
- 决策：① 在 `.github/ISSUE_TEMPLATE/` 用 issue form（YAML）写三份模板——`bug_report.yml`（缺陷）、`feature_request.yml`（功能建议）、`question.yml`（提问），外加 `config.yml` 模板选择器；缺陷模板必填「客户端版本、系统类型与版本号、所用输入方案、问题模块、预期实现、实际问题、复现路径、复现频率」，可选「日志片段（`%APPDATA%\Xime\logs\server.log`）」「补充信息」；功能建议模板必填「想解决的问题、期望的使用方式、涉及模块」；提问模板必填「客户端版本、问题」。② `config.yml` 设 `blank_issues_enabled: true`（保留自由格式入口，避免把「先说说想法」的讨论卡在模板外），并用两个 `contact_links` 指向 README 与本仓 `PROGRESS.md`。③ 模板 label 只用仓库已有的 `bug` / `enhancement` / `question`，不新造标签。④ 远程已有 issue 逐条映射为本仓未决编号：#30→U-33、#29→U-34、#27→U-35、#12→U-36、#11→U-37，在 `PROGRESS.md` 未决表登记问题、状态、处置方向与下一步（排期），证据随对话与提交说明给出。
- 理由：模板的价值不在于「收集更多字段」，而在于让反馈**在提交那一刻就具备可复现性**——版本、系统、方案、逐步路径四项缺失时，排查只能靠来回追问，这是远程 #27 已经发生的成本。功能建议与提问分开，是因为二者的信息需求不同：建议要的是「问题场景」，提问要的是「版本 + 环境」，混在一个模板里两边都填不全。label 复用已有值，避免维护者再多记一套标签体系。远程 issue 进本地未决表，是因为本仓的排期与验收都围绕 `PROGRESS.md` 未决表转（`WORKFLOW.md §4` 三档处置），外部反馈不进表就等于不存在；编号用 U-33 起、承接 U-32，避免与既有编号冲突。
- 影响与代价：远程 issue 模板一旦随 PR 合并即刻生效，用户提交界面变化；`config.yml` 的 `contact_links` 指向本仓 `PROGRESS.md`，该文件随维护更新而变化，是「已知问题与排期」的唯一去处，后续维护者须保持它可用。代价是外部反馈若不经 GitHub 提交（微信/邮件等），本表不会自动收录，仍需人工搬运。本仓账号对上游无 push 权限，模板须走 PR 才能生效。
- 遗留：U-33 ~ U-35 的根因方向目前只是假设（U-33 指向内置计算器「数字开头影子缓冲」吞掉候选选字键，U-34 指向托盘方案开关未暴露多选一 option，U-35 指向候选点选与空格/回车提交路径不一致），尚未本机复现，取证前不得当结论；模板在 GitHub 网页上的实际渲染效果需合并后人工确认；#27 附带的两张截图未细看。
- 验证方式：四份 YAML 的解析结果、`node scripts/doccheck.mjs` 与 `node scripts/refcheck.mjs` 双绿输出、以及远程 issue 快照的取数方式与原始条目。

## D-011 方案包 id 归一化，通知与页面文案同源

- 日期：2026-11-12
- 状态：生效（上游 PR #7 已提交待合并；实机验证待用户执行）
- 背景：用户反馈市场方案「装不上、卸不掉」，且系统通知与设置页文案不一致。日志显示三处根因：① 缓存目录按索引 id 命名，但「已下载」页把**目录名**当方案 id 返回，界面 id ≠ 索引 id ≠ 注册表 key（本机同时存在 `Moqi Wan Flypymo` / `Moqi Wan Flypymo 1.2.0` / `moqi_wan_flypymo` 三种历史目录名），卸载时按目录名查注册表就报「方案包未安装」，而文件其实已删；② `local`（用户自放的兜底记录）被当作冲突占用方，`rime-wanxiang` 因 README.md 冲突装不上；③ 成功只弹 WinRT toast、失败是 4 秒后消失的红字，两套文案两套生命周期，用户错过即「无提示」（U-31）。
- 决策：① 引入方案包 id 归一化口径——`normalize_package_id`（忽略大小写、分隔符与版本号尾巴）+ `same_package_id`（同包判定）+ `resolve_package_key`（注册表别名查找）；索引 id 为唯一规范 id，历史目录名按归一匹配回索引 id，缓存目录定位统一走 `package_cache_dir`。② `local` 与内置方案包都不算冲突方，安装冲突只列真正占用文件的第三方包。③ 通知与页面文案同源：新增 `MarketNotice { title, body }`，在后台任务里一次性构造，toast 与页面 `install_message` 用同一份文本；失败文案按「发生了什么 / 为什么 / 下一步」组织。④ 方案结果不再自动消失（`expire_install_messages` 只回收模型/插件消息）。⑤ 下载临时文件名由 `x.zip.part.part.<pid>` 改回 `x.zip.part.<pid>`，并在索引刷新时清理遗留 `.part`。
- 理由：id 是贯穿「索引 → 缓存目录 → 注册表 → 界面」的唯一句柄，任何一处用另一种写法都会表现为「装不上/卸不掉」；归一化放在 `xime-config`（注册表的唯一所有者）比在 UI 层打补丁更彻底。通知与文案同源是因为二者本应描述同一件事，现状是同一件事写了两遍、还各有生命周期，所以「不一致」不是文案问题而是结构问题。冲突判定收紧，是因为「一个 rime 目录只留一个包」的真实约束是**文件重叠**，不是「注册表里有别的包」。
- 影响与代价：`xime-config` 公开面新增三个函数（`normalize_package_id` / `same_package_id` / `resolve_package_key`）；`xime-setup` 的 `MarketTaskResult` 三个变体改为携带文案，所有匹配处同步改；界面多了「安装/卸载」按钮与人类可读包名。代价是历史遗留的三种目录名要在扫描时归一，索引未加载时只能退回目录名。为便于自动化验证脚本，上游另开放了一组只读诊断入口（`set_market_schema_index` / `market_schema_display_name` / `canonical_schema_id` / `package_cache_dir` / `cleanup_stale_download_parts` / `downloaded_schema_ids` / `schema_install_conflict` / `set_market_task_result`，`MarketNotice` 字段改为 pub），它们只读或仅供注入状态，不改变业务路径。
- 验证方式：除单元用例外，另写一次性探针脚本 `target/tmp/schema-probe/`（数据目录重定向到临时目录，不触碰真实 `%APPDATA%`，不调用 `deploy_all()`），18 项断言覆盖 id 归一、缓存目录解析、别名卸载、`local` 不阻塞、冲突过滤、页面与 toast 同文、方案结果不自动消失、失败文案含「下一步」等，全部通过；
- 遗留：上游改动已拆分提交为 `ximeiorg/libximecore` PR #7（`feat/schema-package-id-and-notify`，提交 `c813f89` + `40c4327`），待上游合并；顺带把 aes-gcm 弃用与「不带 features 编译 `xime-setup-lib` 失败」分别开成 PR #8、#9（后者即 `D-008` 遗留里提到的 `pair-page` 组合缺口）；`xime-config` 两个预存失败用例（`calculator::tests::parses_explicit_false_only`、`schema_manifest::tests::refresh_builtin_tracks_scheme_files_and_skips_user_data`）与本次改动无关，未擅自修；实机验证待用户执行。

## D-010 依赖钉到 libximecore 合并提交，版本升 0.4.0

- 日期：2026-11-10
- 状态：生效（CI 待重跑）
- 背景：`D-005` 留下的 rev pin 一直卡在「core 改动没进上游」；本批 core 的 PR #6（`ModelChecksum` + 词典回调 Result）已合并为 `04d6ca9`，可以钉了。同时 `Cargo.toml` 的 8 个 core 依赖此前没有 rev，`Cargo.lock` 里又因本地 `[patch]` 记成 path，发布不可复现。
- 决策：① 8 个 core git 依赖统一钉 `rev = 04d6ca9ee558f5f2b57df5f00ffb7aa77607ecee`；② `Cargo.lock` 在临时移开本地 `[patch]` 后重新生成，core crate 记为 `git+…libximecore.git?rev=04d6ca9e…#04d6ca9e`；③ `workspace.package.version` 由 `0.3.2` 升 `0.4.0`，各 crate 随 workspace 继承。
- 理由：rev 钉住后 CI、发布包与本地三处取的是同一份 core 源码，`D-005` 的摘要闸门才有稳定锚点；版本走次版本号，是因为本批含用户可见的新功能（剪贴板局域网直连、设置页「设备关联」），补丁号不足以表达能力变化。
- 影响与代价：core 每有新提交都要手动升 rev（此前是隐式跟随 main）；本地 `[patch]` 与成品锁互斥——本地构建会把锁文件改回 path，提交前要还原；`cargo update` 顺带把 `crc32fast`、`sqlite-wasm-rs` 各升一个补丁版。
- 遗留：`xime-p2p` 仍钉 `b19ecdec…`，等 libximep2p 的协议 v2 合入上游后再升；版本号升了但 MSI/MSIX 打包与实机验证未走（需管理员构建）。

## D-009 局域网直连接进宿主剪贴板线程

- 日期：2026-11-10
- 状态：生效（两台设备互传待实机）
- 背景：`D-008` 让设置页能配对、能把 `channels` 写成 `["p2p"]`，但 Windows 的剪贴板工作线程只实现了 JS 插件通道，`channels` 字段没被读取；于是「配对成功、设置页显示设备互传、复制却不过去」。xime-p2p 库本身是完整的（`Node::start/set_clipboard/poll_event`），缺的只是宿主接线。
- 决策：① `xime-p2p` 作为 `winxime-server` 的直接依赖，`rev` 跟随 core 已锁的 `b19ecde`；② `ClipboardSyncSelection` 读 `channels`：含 `"p2p"` 起节点、含非 `"p2p"` 值起同步插件、旧配置（无 `channels`）沿用「有插件就同步」；③ `Node` 与插件运行时都活在工作线程里，选型键（插件 id + 是否 P2P）变化时整条线程重建；④ 远端 `Event::Clipboard` 交给宿主原有的三态去重（当前内容 / 上次推送 / 自写回显），写回剪贴板与入历史走与插件通道相同的两个函数；⑤ 节点起不来只记 warn，不拖垮历史与插件通道。
- 理由：Node 自带后台运行时，放进已有工作线程即可，不必再开一条线程或给宿主加异步运行时；通道判定放在宿主，设置程序与 Android daemon 写的是同一份 `clipboard_sync.toml`，语义只在这一处解释。去重复用三态，是因为「远端写回本地 → 本地监听再触发一次」的回声必须由同一个状态机挡掉，另起一套去重会与插件通道互相打架。
- 影响与代价：依赖图多一个 git 包（构建期要能拉到 `libximep2p`）；工作线程生命周期多一个维度，切换通道会短暂停掉插件运行时（几百毫秒内重建）；「自动」模式目前两条通道都发，不判断 P2P 是否真的连上，靠 hash 去重兜底。
- 遗留：只同步文本，图片/附件条目与插件通道一样跳过；`Event` 在 `b19ecde` 只有 `Clipboard/Peer/Warning` 三个变体，上游新增变体要在升 rev 时同步匹配臂；P2P 端口 `47821` 被占时由库自动顺延，跨机互通仍依赖同局域网与防火墙放行；配对、互传的运行时行为待两台设备实机。

## D-008 设置页启用「设备关联」页，接上 libximep2p

- 日期：2026-11-10
- 状态：生效（待两台设备实机）
- 背景：上游 `libximecore` 在 `ea8e300` 把 `xime-p2p` 拆到独立仓 `libximep2p`，并给设置库加了 `pair-page` feature 门控的「设备关联」页；XimeYao 之前没开这个 feature，所以 `libximep2p` 根本不在依赖图里，剪贴板页的局域网直连模式（`sync_plugin` 的 `p2p_peers`）也就没有配对入口。
- 决策：① 给 `winxime-setup` 的 `xime-setup-lib` 依赖加 `pair-page`（与 `clipboard-page` 同开）；② 不另钉 `rev`，跟随 `libximecore` 已锁的 `libximep2p` rev `b19ecde`；③ 不改上游 `xime-p2p` / `xime-setup` 代码，宿主要补的只有 `AppMetadata` 字段。
- 理由：`pair-page` 与 `clipboard-page` 必须同开——`pair-page` 的匹配臂引用 `Message::SyncModeChanged`，而这个变体与 `sync_plugin` 字段由 `clipboard-page` 门控（`xime-setup` 的 feature 组合缺口）。XimeYao 本来就要剪贴板页，同开无额外成本。跟上游 `rev` 是因为 `b19ecde` 是 `libximecore` 自己测过的组合，宿主擅自换 rev 会把两仓的测试结论作废。
- 影响与代价：构建期要从 GitHub 拉 `libximep2p`，离线环境会失败（`Cargo.lock` 已锁 `b19ecde`，首次要联网）；设置页多一个侧栏页，用户数据目录同级多一个 `p2p/`（身份与配对表）；安装包体积略增。
- 遗留：`pair-page` 单独开启仍编不过（`xime-setup` 的 `app.rs` 里「配对消息」的匹配臂没加与变体一致的 `cfg` 门控）——已在上游 PR #9 修复，待合并；上游 `b19ecde` 落后 `libximep2p` 四个提交（含协议 v2），是否升级要上游决定；配对、互传的运行时行为待两台设备实机。

## D-007 词典导出路径由服务端生成，导入/恢复只收白名单内文件

- 日期：2026-11-10
- 状态：生效（设置页三种操作待实机验证）
- 背景：审计 F2——`ExportUserDict` / `ImportUserDict` / `RestoreUserDict` 把客户端送来的路径原样交给 librime，同机任意进程都能发同样消息，等于「任意文件读 / 任意文件写」。设置页的文件选择框又允许用户从任意位置挑文件，两边需求直接冲突。
- 决策：① 导出方向收敛协议：客户端不再传目标路径，服务端在系统临时目录生成唯一文件名并随 `DictResponse.exported_path` 回传，客户端只读；② 导入/恢复保留路径字段，但服务端按「canonicalize 后位于用户数据目录或系统临时目录之下、且是普通文件」白名单校验，拒绝时把原因放进 `DictResponse.error`；③ 设置页宿主负责适配：用户选的文件先复制进临时目录再发请求，导出则把服务端文件复制到用户选的目标位置；④ 宿主与设置库的回调统一返回 `Result`，失败文案直接用服务端给的原因。
- 理由：服务端没有「用户意图」上下文，只能按位置判断；设置页有文件选择框，知道用户想操作哪个文件。把「跨目录搬运」放在有 UI 的一侧，服务端就只处理受限路径，不用信任客户端。导出方向直接把路径生成权收到服务端，是该方向唯一不需要信任客户端的做法。
- 影响与代价：`ExportUserDict` 的 `data` 变体变了（旧客户端发 `UserDictFile` 会被当成缺少词典名而报错，两端同版本发布即可）；导出多一次临时文件复制；`DictResponse` 多了两个字段，靠 `#[serde(default)]` 保持旧客户端可解析。
- 遗留：服务端仍是「一问一答、无请求 id」的协议（审计 F5），本批未拆；导出临时文件在客户端异常退出时会留在 `%TEMP%`，依赖系统清理。

## D-006 托盘状态跨线程只走原子量

- 日期：2026-11-10
- 状态：生效
- 背景：托盘窗口在消息循环线程创建，但显隐与图标刷新由 IPC 连接线程发起；原实现直接读 `static mut TRAY_HWND`、写 `static mut TRAY_IS_ASCII`，属未同步的跨线程访问（审计 F7 的托盘部分）。
- 决策：`TRAY_HWND_RAW: AtomicIsize` 作为唯一的跨线程句柄来源，`TRAY_IS_ASCII` 改为 `AtomicBool`；`TRAY_HWND` / `TRAY_MENU` / `TRAY_ON_ACTION` 等 `static mut` 只允许窗口线程访问。
- 理由：句柄与布尔状态都是可原子化的标量，换原子量成本最低，也不必给整块托盘状态加锁；菜单项等复杂结构留在窗口线程，避免把 GUI 生命周期搬进锁里。
- 影响与代价：跨线程调用方必须记得走 `TRAY_HWND_RAW`；`WM_DESTROY` 只清 `TRAY_HWND`、原子量留到 `cleanup` 清零，销毁后投递消息会失败并被忽略（写进证据档案的已知限制）。
- 遗留：`TRAY_ON_ACTION` / `TRAY_MENU` 等仍是 `static mut`，仅靠「只用窗口线程访问」的约定；若以后有别的线程调菜单命令，需要一并改同步原语。托盘 GUI 行为（显隐、右键菜单、主题切换、气泡）待实机点一遍。

## D-005 语音模型包以「内置摘要」为安装闸门

- 日期：2026-11-09
- 状态：生效（rev pin 与真实包端到端未完成）
- 背景：审计 F4 后半——下载地址是 ModelScope 的 `resolve/master/...`，master 可变，同名换包后 URL 不变；P3a 只限制了包的大小，没有任何内容锚点。
- 决策：① `AsrModelProfile` 加 `checksum: Option<ModelChecksum { sha256, size_bytes }>`，回退 profile 清空 `checksum` 与 `download_url`；② 宿主下载时流式算摘要（`Sha256Writer`，不二次读盘），先比字节数再比 SHA-256，不符即删包、不解压；③ 无摘要一律拒绝安装；④ 解压先写暂存目录，成功后整体替换 `models/<id>/`，失败保留原模型；⑤ 只留 sha256（已隐含字节数），`size_bytes` 仅作廉价预检；⑥ 文案不得断言「被篡改」。
- 理由：摘要把可变分支钉成确定内容，威胁模型覆盖「master 被换包 / 镜像或代理投毒 / 截断错包」，不覆盖注册表被改（摘要与包同源）。fail-closed 的理由是产物是本地 ONNX，进进程即攻击面；但回退 profile 若继承默认摘要，会把 A 的锚点套到未知 id 上，比没有校验更糟，所以源头清空。文案用「与内置校验值不一致」而不是「被篡改」：上游正常重打包也会不符，断言篡改等于撒谎。
- 影响与代价：上游重打包后旧版本会装不上，只能升级程序；暂存目录让替换期峰值磁盘占用多一个解压体积；摘要值成为发布事实，改它必须走 `D-nnn`。
- 遗留：`Cargo.toml` 的 8 个 libximecore git 依赖仍未钉 `rev`——本批改了 `xime-speech` 的公开结构体，`rev` 必须指向包含该字段的提交，该提交目前只在本机（`b222de2`，2026-11-10 变基到上游 `b4714f6` 之后的本地提交、未 push），需先推到 `ximeiorg/libximecore` 才能钉住；存量模型没有 TOFU 基线，本地改写解压产物不在防护范围；真实包端到端下载待用户验证。

## D-004 语音模型包按「不可信输入」处理：下载与解压都设硬上限

- 日期：2026-11-09
- 状态：生效（待发布前用真实模型包走一次下载）
- 背景：审计 F4——`download_archive` 按 `Content-Length` 算进度但从不拒绝超大包，`extract_tar_bz2` 解压无体积上限，失败还会留下半解压文件。注册表是编译内置的，但下载源在网络另一端，包内容不可控。
- 决策：下载上限 512 MiB（声明超限不下、实际超限中途中止并删包）；解压单文件 512 MiB、合计 1 GiB；失败清理本次已写出的文件。
- 理由：现有模型包约 132 MB、解压后 300 MB 量级，512 MiB / 1 GiB 留了 3~4 倍余量，既不误伤未来更大的模型，又能挡住写满磁盘的包。声明值与实际字节双查，是因为 `Content-Length` 可以撒谎，tar 头部也可以。
- 影响与代价：超限包会以「下载源可能被篡改」的明确文案失败，而不是慢慢写完；`extract_tar` 从「只认 bz2 文件」改为泛型 `Read`，纯粹为了可测。
- 遗留：sha256 校验属 P3b，要改 `libximecore` 的 `xime-speech` 注册表，需先专家评审再报用户。

## D-003 备份恢复改为「限额 + 暂存 + 可回滚」

- 日期：2026-11-09
- 状态：生效（功能尚未接线，待发布前实机验证）
- 背景：审计 F3——`restore_backup` 直接把远端 zip 解压进 rime 目录：条目数/体积无上限（远端插件给的包，等同外部输入），替换到一半失败就留下半新半旧的数据，`create_dir_all` 错误被 `let _ =` 吞掉。另发现 `_xime_backup/` 元数据跳过判定在 Windows 上永不命中（`enclosed_name()` 给反斜杠），元数据被写进用户目录。
- 决策：① 三重上限（条目 20,000 / 解压合计 512 MiB / 单文件 128 MiB），预扫描看声明值、解压时按实际字节复核；② 先解到 rime 目录同级暂存目录，全部成功后才逐个 `rename` 覆盖；③ 被覆盖的旧文件先挪进回滚目录，任一步失败整体倒回；④ 元数据判定改为按首个路径组件比较。
- 理由：远端备份是不可信输入，「先验证后落地」比「边解边覆盖」多一次磁盘占用，换来的是失败时用户词典仍然可用。暂存目录放 rime 同级而非 `%TEMP%`，是为了同卷 `rename`（跨卷不是原子替换）。上限取 512 MiB：整份 rime 用户数据正常在几十 MB 量级，留 10 倍余量仍能挡住撑爆磁盘的包。
- 影响与代价：恢复峰值磁盘占用最多多一个包的解压体积；超限包会被拒绝（此前是慢慢写完）。单文件上限 128 MiB 对 `*.userdb.txt` 这类文本词典足够。
- 遗留：尚未接 IPC/设置页，`#[allow(dead_code)]` 仍在；接线后要补一次真实备份包的端到端恢复验证。

## D-002 命名管道 ACL 收紧为「当前用户 + SYSTEM」

- 日期：2026-11-09
- 状态：生效（待实机连通性验证）
- 背景：审计 F1——管道安全描述符是 `D:(A;;GA;;;WD)`（Everyone、全部权限），本机任何进程都能连进来发 `ShutdownServer`，再借 `ExportUserDict`/`ImportUserDict`（审计 F2）读写用户可写路径；多用户机器上其他会话同样能连。
- 决策：SDDL 改为 `D:P(A;;GA;;;<当前用户 SID>)(A;;GA;;;SY)`；取不到 SID 时退 `D:P(A;;GA;;;OW)(A;;GA;;;SY)`；SID 读取或描述符解析失败则拒绝启动监听，不降级放行。
- 理由：只有三个客户端以当前用户身份连管道（TSF 内嵌 server、`winxime-setup`、诊断工具），最小权限即可；`SY` 保留给系统维护与安全软件扫描。`P` 屏蔽父对象继承的更宽 ACE。失败即拒启动：起不来是立刻可见的故障，宽松 ACL 是静默安全洞；不用「失败退回 Everyone」以免悄悄回到原状。`OW` 退路只依赖对象所有者，不依赖 token 查询。
- 影响与代价：跨会话/跨用户连接断掉（本机单会话无影响）；RDP 多会话若需互通，得另做每会话管道名。单测覆盖两条 SDDL 字符串与真实 SID 解析；实机连通性交用户验证。
- 遗留：F2 路径白名单（P1b）未做，导出/导入/恢复仍接受客户端任意路径；多会话命名空间未做。

## D-001 采用「规则文件 + 机检」治理仓库

- 日期：2026-11-09
- 状态：生效
- 背景：仓库只有 AGENTS 与 PROGRESS/DECISIONS，PROGRESS 3378 行把状态与历史混在一起，DECISIONS 无编号与状态字段，规则无法机检。分析见「yanshu 规则借鉴」（该文档 2026-12-14 随 docs 目录一并删除，未入库）。
- 决策：规则拆五文件（AGENTS / WORKFLOW / RULES / VISUAL / TEAM）；PROGRESS ≤150 行；新决策用 `D-nnn`；`scripts/doccheck.mjs` 与 `scripts/refcheck.mjs` 双机检；CI 增加 `docs` job。
- 理由：文档漂移与「自述完成」是本项目两类高发问题，可判定的部分交给脚本比每次通读三千行可靠。yanshu 的经验是 e2e 700+ 全绿仍漏 9 项界面缺陷，故 VISUAL 单独列肉眼复核项。
- 影响与代价：后续会话的打卡、提交、验收走新流程；旧 PROGRESS 原文曾整档归档（该归档目录已按用户要求于 2026-12-14 删除）；旧 DECISIONS 条目不溯改；每次提交多花一次机检。
- 遗留：test/clippy 尚未进 CI（待评估构建时长）；历史验证证据未逐条回填；规则首次实战后按 `RULES.md §4` 复审一次。

## 2026-05-06 Workspace 架构决策

### 决策
采用 5 个 crate 的 workspace 架构

### Crate 分离方案
1. **winxime-tsf** - TSF (Text Services Framework) 集成
   - Windows TSF 接口实现
   - 输入法注册与管理
   - 与应用程序通信

2. **winxime-rime** - rime 引擎封装
   - librime FFI 绑定
   - rime API 封装
   - 方案管理

3. **winxime-ui** - GUI 渲染
   - winit 窗口管理
   - skia-safe 候选词渲染
   - 窗口样式与交互

4. **winxime-core** - 核心逻辑
   - 输入法状态机
   - 候选词处理
   - 配置管理

5. **winxime** - 主入口
   - 整合所有组件
   - 应用程序入口点

### 技术选型理由
- **TSF**: Windows 官方输入法框架，兼容性好
- **rime**: 开源输入法引擎，五笔支持完善
- **winit**: 跨平台窗口管理，Rust 生态成熟
- **skia-safe**: 高性能 2D 渲染，Skia 的 Rust 绑定

### 依赖关系
```
winxime (主入口)
├── winxime-core
├── winxime-tsf
├── winxime-rime
└── winxime-ui
    └── winxime-core (共享类型定义)
```
## 2026-09-11 Windows 端 rime 数据目录：单目录模型（对齐 Xime）

### 决策
Windows release 环境下 `user_data_dir == shared_data_dir == %APPDATA%\Xime\rime`，
方案部署采用 Xime 语义：首装（目录内无 *.schema.yaml）全量复制安装目录自带 data/ +
user-data/；升级仅覆盖内容有变化且文件名不含 "custom" 的文件。

### 理由
- Xime（Android）与 ximed 均已迁移到单目录模型（旧 shared/user 分离导致方案来源混乱）
- 旧双目录模型下 shared 是 MSIX 只读包目录，且 `ensure_user_config_files` 被"有任意 yaml
  即跳过"条件永久短路，导致升级/修复部署无从发生
- MSIX 同时声明 `unvirtualizedResources`，保证包内外进程看到同一份真实 %APPDATA%\Xime

### 插件
插件框架复用 libximecore 的 `xime-plugin`（2026-09 起为 QuickJS 运行时，契约对齐
xime 3.0 Android `JsScriptRuntime`：manifest.json / main.js / `globalThis.plugin`）。
宿主做重活（打包/监听/去重），插件只做协议传输。插件与配置都放 `%APPDATA%\Xime\plugins`。

### 插件运行时线程模型（2026-09-29，PluginRuntime 非 Send）
QuickJS 的 Context 持有裸指针，`PluginRuntime` 不再实现 `Send`，必须活在创建线程内：
- backup 类操作「一操作一实例」：调用线程内 load → call_on_load → 执行 → 即弃
  （onLoad 幂等；对齐 libximecore setup 侧模式）
- 剪贴板同步由专用工作线程独占运行时，宿主经 mpsc 投递命令，去重状态归线程所有

### 下载数据目录映射（安卓 filesDir ↔ Windows %APPDATA%\Xime）
- 方案市场包 `files/market/{id}/` ↔ `market\<id>\`
- 插件 `files/plugins/{id}/` ↔ `plugins\<id>\`（注册表：安卓 plugins.xml / Windows registry.yaml）
- 模型 `files/models/{modelId}/` ↔ `models\<modelId>\`（独立于插件，用到才建，文件如实命名）
- 方案市场注册表在数据根（`.registry.json` / `.registry.yaml`），不放 market/ 内
- 下载临时文件用应用缓存（安卓 cache/ ↔ Windows %TEMP%\xime_plugin_*），即用即删

## 2026-09-30 输入方案安装隔离：内置方案包（builtin）+ 一次只装一个方案包

### 决策
方案包的**文件归属**由数据根 `.registry.yaml` 一处权威管理（`xime_config::schema_manifest`，
Windows 侧把安卓的 `.manifests/<pkg>.json` + `.registry.json` 收敛成一份），语义逐条对齐
安卓 `SchemaManifestManager`：

1. **builtin 包**：rime 目录里不属于任何市场包的方案文件自动归入 `builtin`（内置方案包），
   并备份到 `market/builtin/`；注册表记录每个文件的 sha256。
2. **安装隔离（一次只存在一个方案包）**：安装市场包前，若 rime 目录已有其他方案包
   （含 builtin），先弹「文件冲突：需要先卸载冲突方案，是否继续？」，确认后逐个精确卸载再安装
   （对齐 `SchemaLocalViewModel.installPackage` + `confirmInstallWithUninstall`）。
   第三方方案的文件因此不会与内置方案文件混在同一份 rime 根目录里。
3. **冲突检测**：目标文件已被其他包声明且内容不同 → 拒绝（同内容视为共享依赖放行；
   同包重装/升级放行），对齐 `detectConflicts`。
4. **卸载按 claimedBy**：仍有其他包声明该文件则只撤声明不删文件（对齐 `uninstallWithManifest`），
   并清理 `<id>.custom.yaml` / `<id>_merged.dict.yaml` / `build/<id>.*`。
5. **用户数据与宿主自有配置永不入清单**：`*.custom.yaml`、`*.userdb/`、`build/`、`themes/`、
   `sync/`、`installation.yaml`、`custom_phrase.txt`、`default.yaml`、`xime.yaml`、其他平台
   前端配置（squirrel/weasel）——卸载不会碰用户输入记录与配置。
6. **可还原**：内置方案包被卸载后，设置程序「已安装」列表提供「还原内置方案」（从
   `market/builtin/` 恢复）；`ensure_rime_data` 在 rime 目录无任何 `*.schema.yaml` 时仍会全量重部署。

### 理由
- 旧实现只有「按包文件列表」，内置方案文件无人认领：第三方包可静默覆盖内置文件
  （本机历史数据：rime-ice 覆盖了 `custom_phrase.txt`、`lua/date_translator.lua`），
  卸载又连带删除；且「已安装」列表用磁盘上全部 `*.schema.yaml`，装完第三方方案后
  内置 wubi86/wubi98/pinyin_simp 与第三方方案同屏混排。
- 安卓已是这套模型；Windows 与安卓共用同一份注册表语义（字段、备份目录、确认流程），
  两端才能共享方案包与排障结论。

### 遗留
- ~~server 侧旧 `schema_manager.rs`（IPC `InstallSchema`/`UninstallSchema`，`packages:` 包裹的
  旧注册表格式、只拷 `.schema.yaml`）与设置程序实现重复，当前无 UI 调用入口；待统一到
  `xime_config::schema_manifest` 或删除。~~
  → **2026-10-23 已删除**：`schema_manager.rs` 连同 6 个市场 IPC 命令、`SchemaMarketResponse`
  与 `IpcResponse.market_response` 一并移除；方案包注册表只剩 `xime_config::schema_manifest`
  一套实现（扁平 `包id -> {files, sha256}`）。

## 2026-09-30 选中方案的唯一记录：rime 的 user.yaml

- 选中方案**不另存文件**：librime 已在用户目录 `rime/user.yaml` 记
  `var/previously_selected_schema`（每次选择走 `RimeSelectSchema` → `Engine::ApplySchema`
  → `Switcher::SetActiveSchema` 即写盘，`Switcher::CreateSchema` 建会话时读回）。
  Windows 侧删除历史数据根 `selected_schema.txt`，启动恢复改为读该字段。
- **暂时保留**启动时按 id 的显式恢复：rime 建会话只从 `schema_list` 内恢复，而设置程序允许
  选中未启用（不在 `schema_list`）的方案——`RimeSelectSchema` 按 id 直选不受列表限制。
  若将来「选中方案即写入 schema_list」，这个显式恢复可一并删除。

## 2026-09-30 方案来源互斥是不变量，不只是安装时的一次确认

- **不变量**：rime 目录同一时刻只允许存在一个方案来源（内置方案包 **或** 某一个第三方包）。
  据此三条路径都必须收敛：①装第三方包（预检 → 确认 → 卸掉其余来源再装，已有）；
  ②还原内置包（同样预检 → 确认 → 先卸第三方再还原，本次补上）；
  ③历史混装数据（`schema_sources` 多于一个 → 「已安装」页告警卡片 + 「卸载其余，只保留 X」）。
- **不做混装提示界面**（曾实现「混装告警卡片 + 一键只保留某来源」，已按要求删除）：
  安卓只在安装那一刻提示一次，没有常驻的混装告警页；不变量由动作保证——
  装包与还原内置都会先卸掉其余来源，卸载市场包时又会把无主方案文件登记回内置包，
  于是任何一次安装/卸载之后 rime 目录里都只剩一个来源。
  代价：已经存在的历史混装不会主动提示，只在下一次安装/卸载/还原时收敛。
- **卸载语义严格对齐安卓**（曾走弯路，记录以正视听）：安卓 `uninstallWithManifest`
  （`SchemaManifestManager.kt` 276-377 行）删的是「清单文件（按 claimedBy 判共享）
  + 该方案的 `<id>.custom.yaml`、`<id>_merged.dict.yaml`、方案短语表、`build/<id>.*`」，
  并且短语表名要在删文件**之前**读好。Windows 侧一开始把未登记的 `<id>.custom.yaml`
  当用户数据保留，导致切到第三方方案后 rime 目录里还留着上一个方案的补丁——与
  「只保留当前方案包内容」冲突，已改回删。
  真正保留的只有 `*.userdb/` 输入记录、`default.yaml`/`xime.yaml`/`themes/` 等宿主文件。
- 安卓 `cleanRimeDir`（清空 rime/ 只留 default.yaml/xime.yaml/保护项/themes）只在其
  `uninstall()` 且「卸载后没有任何方案包」时触发，**安装流程不走它**；Windows 侧不做
  无条件清空，所有删除都由清单驱动（避免误删未入清单的文件）。
- 历史混装的来源归属无法追溯：修复前被第三方包覆盖的内置文件内容已丢失，
  builtin 备份要重新/修复安装后才完整（同上一条遗留）。

## 2026-09-30 设置程序「打开慢」的定位以实测为准：不是业务冻结

- **实测（读用户实机 `setup.log` 时间戳还原，不跑程序）**：托盘→设置的一次冷启动里，
  `SettingsState::new()`（librime 初始化、方案/配置/剪贴板/同步加载）只占 **2~5ms**；
  从 `run()` 到首帧 **约 1.12 秒**，几乎全部是 iced/wgpu 的图形初始化——
  建 Vulkan/DX12/**GL** 三套实例 232ms、枚举适配器 214ms、选定适配器 212ms、
  surface 配置 84+367ms、字体图集 60ms。
- **结论**：历史上那类「UI 冻结」（全量部署、daemon 重载跑在 UI 线程）已经不在
  启动路径上；再优化「打开慢」要动的是图形初始化（收敛 wgpu 后端 / 固定适配器）
  或让设置进程常驻（关窗不退出、托盘唤起即 ShowWindow），而不是业务加载。
  这两条都还没做——先按实测数据决定，不凭感觉改。
- **保持长期可见**：冷启动分段计时（server 记启动时间戳 + setup 记日志就绪 /
  state 初始化 / 首帧）与「单帧或后台轮询 > 50ms 就 warn」的埋点保留在代码里，
  以后任何一次「变慢了」都能在日志里定位，不再靠猜。
- **日志默认过滤**从 `debug` 收紧为「三方库 info、本项目 crate debug」：
  三方库（wgpu/winit/glyphon/fontdb/hyper）的 debug 日志实测 12.9MB/22.5 万行，
  且 tracing 的格式化发生在**写日志的线程**（设置程序里就是 UI 线程），
  属于白送的每帧开销；排障需要时 `RUST_LOG=debug` 覆盖即可。

## 2026-09-30 UI 冻结面审计（xime-setup / winxime-server / winxime-tsf / libximecore）

- **复核结论**（用户重启后的实测日志）：托盘→设置的开窗时间线是
  「日志就绪 +1ms → 回调注册 +2ms → `SettingsState::new()` 完成 **50ms** →
  首帧 `run()+1119ms`（本帧 view 133µs）」。**业务加载 50ms，开窗慢来自图形初始化**，
  这个判断已被第二次实测确认，不再需要讨论。
- **审计方法**：按「是否跑在 UI/消息线程」判定，分四路（setup state 层、setup
  pages/组件层、server 托盘+候选栏消息线程、TSF 热路径）读源码 + 追调用链
  （含 `xime_config`/`xime_plugin`/`librime` 与宿主 IPC 实现），全程只读、不跑程序。
- **核心判断：UI 冻结几乎全部来自「handler 里同步做重活」，而不是启动路径或页面
  view**。启动慢是图形初始化（保持现状或另议）；页面层唯一每帧磁盘 I/O 是
  `input_schema.rs:372 scan_market_dir()`（仅「已下载」tab）。
- **P0 四处（点击后秒级冻结）已定位并决定要修**，顺序：
  ① `save_schema()` 回退 `deploy_all_schemas()`（服务未运行**或引擎锁忙**时点方案行）；
  ② `RimeSyncNow` 同步 IPC（服务端 join 维护线程）；
  ③ 安装/还原冲突预检里的 `refresh_builtin_package()`（缺 `reload_schemas` 那样的
  「已有 builtin 就跳过」短路）；
  ④ 250ms 轮询里 `poll_market_task → reload_schemas()`。
  修法统一是既有模式：**丢后台线程 + 结果槽 + `poll_background` 回收**
  （`start_deploy()` 就是范本，其注释已写明「IPC 同步等待绝不能进 UI 线程」）。
- **IPC 的两条硬约束（新发现的系统性风险，不只是慢）**：
  ① `IpcClient::connect()` 用 `interprocess` 的默认 `ConnectWaitMode::Unbounded`，
  管道实例忙时 `WaitNamedPipeW(FOREVER)`，**连接没有超时**；应答读取的
  `READ_TIMEOUT_MS = 100` **实际上不生效**——它只在两次 `read` 之间检查，而底层
  `ReadFileEx` + `SleepEx(INFINITE)` 的单次调用永不超时（write/flush 同理，
  `FlushFileBuffers` 会阻塞到对端读完）→ 调 IPC 的线程（含 TSF 的宿主 UI 线程）
  **可以永久挂住**，不是「最多 100ms」；
  ② 服务端 `ipc_server.rs:174` 在请求开头取引擎锁并**整个请求都持锁**，
  网络（`FetchSchemaIndex`）、解压（`download_schema`）、维护（`SyncUserData`/
  `ReloadConfig`）、插件重载都在锁内 → 这些操作进行时，TSF 每次按键拿到
  `success:false`（**按键被丢**），托盘 `try_lock` 路径静默无操作。
  决定：IPC 连接改为 `ConnectWaitMode::Timeout(..)`、读写加总截止时间且超时只丢
  本次响应（保留连接，避免下次按键再赌一次无界连接）；引擎锁范围收敛到
  「只包引擎调用」。
- **TSF 侧最要命的一处不是「慢」而是「锁住宿主文档」**：
  `text_input_processor.rs:669`（`start_composition` 的 `DoEditSession`，
  会话按 `TF_ES_READWRITE` 申请）→ 587 `ipc.update_position(...)`——
  **IPC 往返发生在持有宿主文档写锁的编辑会话内**。服务端一慢，宿主程序直接
  无响应。决定：编辑会话内零 IPC（坐标改为会话外采样 + 后台发送 + 去重），
  这是 TSF 侧修复的第一优先级。
- **输入法激活路径有盘 IO 与最多约 1.1s 的等待**：`activate_impl` 每次都
  `init_logging("tsf")`（建目录/文件），并覆盖 `LOG_GUARD` 从而 drop 旧
  `WorkerGuard`——`tracing_appender` 的 drop 是 100ms + 1000ms 两个
  `send_timeout`（日志积压时最坏约 1.1s），跑在宿主 UI 线程上。
  决定：日志初始化只做一次（Once / 不覆盖 guard），并移出 Activate。
- **候选栏（打字链路）的每按键开销**：`ui/view.rs:258 → ui/model.rs:96
  XimeConfig::load()` 无缓存（每次按键重读+解析三份 yaml）、按键路径上 13 条
  `info!/debug!`、`ui/paint.rs:249-260` 每次绘制无条件 `ResizeBuffers`+重建位图、
  用 WARP 软件光栅、每帧重建文本格式/画刷。这些决定按 P1 处理（打字卡顿类）。
- **不做什么**：不为了「顺手」重构 `pages/`（除 `scan_market_dir` 缓存外页面层干净）；
  不改 `rfd` 原生模态对话框（设计如此）；不在本次审计里动 wgpu 后端收敛与进程常驻
  （那两条属「开窗慢」，等用户定优先级）。

## 2026-09-30 输入方案页的「进行中」状态由 `market_schema.installing` 驱动

- 方案包类的三个动作（安装 / 卸载 / 还原内置）**共用一个 `installing: Option<String>`**
  （值是方案包 id，还原时是 `builtin`）。页面不再自己维护 busy 标志，只按两个事实渲染：
  「`installing` 就是本卡片的包」→ 进行中文案 + 禁用；「有任务在跑」→ 保留原标签但禁用。
  这样以后再加方案包类操作，只要沿用这个字段就自动有 loading。
- 按钮文案/可用性/颜色收敛到一个**纯函数** `action_button(...) -> ActionButton`，
  用单测固定三种组合（空闲 / 本卡在忙 / 其它任务在忙），而不是散在 `view` 里的
  三元表达式——UI 结构没法测，纯函数可以。
- **进行中一律用禁用按钮 + 文案**（`安装中…`/`卸载中…`/`还原中…`），不加转圈动画：
  与扩展商店页既有做法一致；而且安装过程没有可上报的进度（`do_install` 没有进度回调），
  只有「开始/结束」，所以不给百分比，改在卡片副标题说明正在做什么（解压/部署、删除文件）。
- `install_message` 在**两个 tab 都渲染**：点「安装」的入口在「已下载」，错误提示不该只
  出现在「已安装」上。这是上一次审计里「失败看不见」的直接修补。
- `disabled_button` 从 `pages/store.rs` 提到 `components/widgets.rs`（公共
  `button_disabled`）：两个页面共用同一种禁用态按钮，避免复制粘贴出两套样式。
- **本次只做 UI 状态（用户明确选 B）**：预检短路（审计 P0 #3，让 `安装中…` 能立刻出现
  而不是等同步扫描跑完）**没有**一起做，留作下一个独立功能点——所以现在仍会有
  「点下去先卡一下、然后才显示安装中…」的中间态，这是已知且已被记录的边界。

## 2026-09-30 方案包「整包启用」；切换方案＝先落盘 → 通知 → 未部署才后台补部署

- **`schema_list` 是「启用」的唯一事实源，而 librime 只编译它（+ `dependencies`）**。
  由此推出两条硬规则：
  1. 安装 / 还原内置 / 卸载最后一个来源后的自动还原，都必须把该包的**全部**顶层方案
     写进列表（默认方案置顶），不能只写一个——只写一个的话包内其余方案永远拿不到
     `build/` 产物，用户切过去会被守卫判「未部署」。这就是四处写入收敛到同一个纯函数
     `package_schema_ids` 的原因（此前是「启用新方案的第一个」的单项语义）。
  2. 想让某个方案可切换，唯一的正路是**让它进列表并部署**；不能靠 librime 的
     `select_schema`（它对新旧 librime 版本会接受未部署方案，产出「所有按键不组词」的
     死会话——上一节已加守卫）。
- **切换方案的顺序固定为：先写启用列表 → 再通知宿主 `SelectSchema` → 失败才部署。**
  先通知是为了保住「已部署方案毫秒级切换、零部署」的快路径；先落盘是因为宿主的判据是
  `build/<id>.schema.yaml`，列表不落盘的话兜底部署也编不出目标方案。
- **未部署方案的兜底必须三步，少一步都是「部署了但没切过去」**：
  `deploy_all()`（产出产物）→ `notify_daemon_reload()`（宿主重建会话——注意宿主会优先
  恢复它记住的旧方案，所以这步还不够）→ 再 `notify_select_schema()`（补一次显式选中）。
- **整段兜底必须后台**（全量维护 + redeploy 数秒），结果写进 `deploy_result` 由
  `poll_deploy` 统一提示——顺手修掉审计 P0 #1 里「点方案行冻设置窗口」那一处；
  这条路径不再有 UI 线程上的同步部署。
- **设置页不自己触盘判断「有没有产物」**：`reload_schemas` 扫一次 `build/` 存进
  `deployed_schema_ids`，页面只读状态（保持「页面层零磁盘 IO」的既有约定）；
  没产物的方案标「未启用」badge 但**仍可点**——点它就是「启用并部署」。
- **保留「安装即切换」语义**：整包启用后仍把该包默认方案（内置包 = wubi86）置顶，
  宿主新建会话回落到列表第一位，用户装完即可用。

## 2026-10-01 候选栏「剪切板」子页：进页读一次库，点击经「自注入触发键」直接上屏

- **面板子页的数据只在「进页」时读一次**：`PanelClipboard` 是内存快照，
  `reload_clipboard_page()`（点菜单卡片时）执行一次 SQLite 查询，绘制路径只读快照。
  绘制跑在 UI 线程，逐帧触盘会连累候选栏——这条约定对面板同样有效。
- **面板高度按页面算，几何与命中同源**：`panel_height(page)` 是唯一来源，
  `calculate_client_rect` / `window_to_panel` / `panel_hit` / `draw_panel` 都走它。
  子页比菜单页高（剪切板 304 vs 菜单 198），窗口尺寸随页面变化重算。
- **展示文本与复制文本分离**：条目单行显示（换行折空格、40 字截断 + 省略号），
  `panel_clipboard.items` 里存的始终是全文。
- **点击 = 直接上屏**（第一版「只写回剪贴板 + 让用户按 Ctrl+V」被否掉：那不是 IME
  该有的手感）。上屏通道 = **server 自注入触发键 VK_F24**（`src/paste.rs`）：
  登记待上屏文本 → `SendInput` 触发键 → 宿主 TSF 照常把它上报给 server →
  server 认出后把文本当 `commit` 回包 → 宿主用提交文本替换 composition 并结束它。
  - 为什么不是模拟 Ctrl+V：粘贴发生在「候选栏正开着 = 正在组词」的时刻，
    模拟粘贴会把文本插进半成品编码串里，且留下宿主与文档不一致的 composition；
    走 commit 回包则是把编码串**替换**成要上屏的文本，宿主与 rime 状态天然一致
  - 为什么不是扩 IPC 协议 / 让宿主轮询：请求驱动是既有架构（宿主只在按键/焦点事件
    时找 server），为一条面板功能给宿主加热路径轮询或新协议，性价比远低于复用它
    已有的「按键 → commit 回包」通道；这也是**唯一不需要改宿主**的直上屏方案
  - 触发键必须是「用户键盘上没有、且不是可打印字符 keysym」的键：漏给应用无副作用，
    万一漏进 rime 也不会被当成一次输入（单测钉住 `vk_to_xk(VK_F24) == 0x87`）
  - 待上屏文本带 1.5 s 有效期；`SendInput` 被拒（UIPI）时回退到
    「已复制到剪贴板，按 Ctrl+V 粘贴」的提示，绝不假装成功
- **`if borrow_mut()…` 不再允许**：`if` 条件的临时值会延续到整个 `if` 体，体内再次
  借用即 RefCell panic；凡「借可变后要在体内再借用」的写法，先把结果落到局部变量
  （本次在翻页分支踩到并修掉）。

## 2026-10-01 候选栏「快捷发送」子页：与剪切板共用一套列表版式

- **列表子页只留一套实现**：「剪切板」与「快捷发送」是同一个 UI（条目列表 +
  翻页条），差别只有数据来源与「有没有触发编码列」。因此模型收敛为
  `PanelList`（条目 `PanelListItem { text, code }`）、几何收敛为 `list_*`，
  两个页面共用命中与绘制；**不复制第二套翻页/绘制代码**。剪切板条目的 code 恒为空
  → 不占编码列，行为与上一功能点逐像素一致（12 项面板单测全绿）。
- **数据必须自证归属**：`PanelList.source` 记下这份数据是哪个子页的，`panel_hit` /
  `draw_panel` 只在 `source == page` 时使用条目。进页即 reload 是正常路径，
  这条是「忘记 reload / 页面回退」时的兜底——宁可画空态，也不能把上一个子页的条目
  画出来还点得动。有单测钉住。
- **编码列只在真的需要时占位，且按整份列表判断**：按页判断会让翻页时正文左右跳动；
  按整份列表判断则一页之内对齐稳定（宽度固定 64px，正文右移避让）。
- **快捷发送不主动写系统剪贴板**：剪切板条目点了先放回剪贴板（它本来就是剪贴板内容，
  也顺带留 Ctrl+V 兜底）；快捷发送是「模板」，点它只上屏，只有上屏注入失败时才退化
  成复制 + 提示——不因为点个模板就把用户当前剪贴板冲掉。
- **面板只消费、不编辑**：快捷发送的录入/删除继续留在设置程序
  （「剪贴板 → 快捷发送」），面板只负责展示与上屏；空态文案里直接指路到设置程序。
- **触发编码前缀进候选栏（安卓端行为）不在本期**：那要接 librime 的自定义候选源，
  是独立功能点，不与「面板子页」混做；本期先把编码**显示**出来（用户能看到自己配的
  编码），为下一步铺路。

## 2026-10-01 候选栏「计算器」是**模式**而不是子页：算式走组词串，结果走候选栏

> **状态（同日更新）：这条路按用户决定「暂时去除」——`calculator.rs` 与全部接线已整段删除，
> 不留注释、不留开关。** 本节保留的是**设计过程与教训**（尤其下面那条「接管键盘的模式」
> 红线，它对以后任何接管键盘的模式都生效），不是现存实现；文中出现的
> `calculator.rs` / `handle_calculator_key` / `ToggleCalculator` / `fasteval2` 等
> 在代码里已经不存在了。重新做之前先回答「模式怎么才能不隐形、怎么随时无声退出」。

- **用户定的语义（返工的依据）**：「计算器模式，应该是直接在调出来后，直接在输入框输入
  在候选栏显示计算结果」+「这里的菜单的计算器只是一个触发入口而已」。第一版做成了
  「面板内 4×5 数字键盘子页」——那是把安卓端的**数字软键盘**错当成了计算器本身。
  Windows 没有那个软键盘，于是算式只能借输入法本来就有的组词串通道，菜单卡片只负责开关模式。
- **算式为什么不能自己开窗口收键盘**：候选栏/面板窗口是 `WS_EX_NOACTIVATE`（点了不抢焦点，
  这是面板能存在的根本），**它永远拿不到键盘焦点**，也没有「把光标放进自绘输入框」这回事。
  所以「用户直接在输入框敲算式」只有一条路：把算式当成输入法的 composition——
  宿主看到 `status.composing = true` + `preedit` 就在光标处画下划线串，候选栏由
  `candidates` 承载结果。**两条都是现成协议，零宿主改动、零新 IPC 命令**。
  这与「点候选栏上屏」串起来才完整：算式在输入框、结果在候选栏、上屏走 commit。
- **模式归属服务端**：开关与算式是 `calculator.rs` 里的进程级 `AtomicBool` + `Mutex<String>`
  （与 `paste.rs` 的上屏触发文本、托盘的 ascii 状态同款）。面板点击在 server 内，
  按键判定也在 server 内，宿主不需要知道这个模式存在——**刻意不让宿主参与**，
  否则要把状态同步进零散的 TSF 生命周期里，得不偿失。
- **按键判定放在英文态检查之前，但实际只在中文态生效**：算式是 IME 自己的组词串，
  语义上不该受「英文态」影响，所以分支顺序在 ascii 检查之前。但英文态下宿主**根本不发键**
  （TSF 里 `ascii_mode` 直接 return false），而切英文又会 `window.hide()` 收起候选栏、
  ⋮ 菜单随之点不到，所以这个模式天然只在中文态被打开。**没有**为了「英文态也能算」
  去放开宿主的英文态短路：那会让英文打字路径平白多一次 IPC 往返 + 一次 caret 同步
  （`TF_ES_ASYNCDONOTHCARE` 的 edit session 请求），为一个便捷功能拖慢最常用的输入路径不划算。
  真要做，正确做法是给 `winxime_ipc::Status` 加一个计算器标志、由宿主缓存后再决定放不放行——
  列为后续功能点，不与本期混做。
- **待命态（算式为空）只留算式输入键**：`idle_action()` 在算式为空时把上屏/退格都升级成
  `ExitAndDelegate`，只有数字、`.`、四则运算符（和 Esc）还归计算器。理由是上屏完结果之后
  计算器并没在算任何东西——那时敲空格、敲退格都该照常输入。
  （初版这里写的是「还原成 Passthrough＝交还前台应用」，那正是事故的一半原因：
  键绕过了 rime，中文自然打不出来。现在一律「退出模式 + 交给 rime」，见下面那条红线。）
- **候选栏里只放「能上屏的结果」或「明确的错误」**：算式没输完就不显示候选栏
  （而不是显示一个不可上屏的占位），错误（「⚠ 不能除以 0」）显示但不可上屏。
  候选的 `label` 给**空串**：计算器模式下数字键是往算式里输入数字用的，画上「1.」这种
  选字键会误导用户以为按 1 能选中它——为此让 `CandidateModel` 尊重 IPC 的 `labels`
  （为空才回退默认 1..5），这是候选栏本来就该有的行为。
- **点候选栏结果上屏，但只对计算器模式生效**：通用「点候选上屏」是独立功能点
  （`IpcCommand::SelectCandidate` 早已存在但 TSF 从未调用，涉及选词/翻页/hover 一整套），
  不混做。命中矩形抽成 `layout::candidate_item_rect` 与 `paint.rs` 的递推**同源**
  （首项 `MARGIN` + 前项宽度 + `COL_SPACING`，窗口坐标减 `BLUR_RADIUS`，与 ⋮ 按钮同一约定），
  并有单测钉住——「画得出来却点不到」是这类自绘 UI 最典型的 bug。
  点击上屏后**同样退出模式**（与空格/回车/`=` 一致），并且**主动 `window.hide()`**：
  退化到「复制到剪贴板」那条路没有 F24 回包，不主动收就会在屏幕上留一条看着还能点的旧结果。
- **上屏即退出模式**：空格 / 回车 / `=` / 点候选栏上屏之后模式关闭。计算器是「叫出来用一下」
  的工具，⋮ 里的卡片随时能再叫出来；留着模式只增加「忘记它开着」的风险（就是 10-01 那次事故）。
- **`fasteval2` 只负责算**：MIT、0 运行期依赖、纯 f64（`7/2=3.5`）。否掉 `evalexpr`
  （AGPL + 整数除法 `7/2=3`，计算器显示 3 是 bug 不是取舍）、`meval`（2018 停更、拖 nom 1.x）、
  `fasteval` 0.2.4（API 别扭）、`exmex`（regex+smallvec 偏重）、以及手写解析器
  （优先级/一元负号/`12.`/`.5`/`1/0` 的边界不值得自己重造）。库只算，
  「没输完不给结果」「除零怎么说」「显示几位小数」这些**领域语义留在自己手里**，
  且**上屏的文本与显示的文本是同一份**（用户看到什么就上屏什么）。
- **菜单卡片文案随状态变**（模式开着时显示「退出计算器」）：用户得能一眼看出它还开着、
  以及再点一下会发生什么。但**不能只靠它**——卡片要点开菜单才看得到，而通知条几秒就消失，
  所以模式本身还要做到「不用看也知道会退出」（打字即退出，见下面那条红线）。
- **`PanelPage::Calculator` / `Settings` 变体删除**：它们是动作入口不是页面，
  留在枚举里意味着 `from_id` 能解析出一个永远不会被绘制的空子页。菜单点击按 id 分派
  （`"calculator"` → `MenuAction::ToggleCalculator`，`"settings"` → `OpenSettings`），
  补了「这两条 id 必须解析失败」与「7 张卡片 id 顺序」两项测试。

## 2026-10-01 红线：会让输入法「接管键盘」的模式，必须能随时无声退出、且不能隐形

实机事故：计算器模式打开后没关，用户敲什么都被模式拦下 → 「连中文都输入不了了」。
日志定位见 PROGRESS 同日条目（`ProcessKeyEvent` 之后再也没有 `Key:` 行）。这一节把**规则**
写死，避免以后为了让模式「更顺手」又把输入法堵上。**计算器本身已经下掉了（见上一节的状态
说明），但这条红线是给以后任何接管键盘的模式看的**——不是计算器的实现细节。

- **模式不能独占键盘超过一次输入**。任何会接管按键的模式，都必须满足两条：
  1. **任何「开始打字」的键（字母/标点/未知键）都退出模式、并把键交给正常流程（rime）**。
     「吞掉」和「原样交回前台应用」**都是错的**：前者让键凭空消失，后者让字母直接落进文档
     ——用户看到的都是「中文打不出来」，而真正的问题是模式没退。
     实现上就是 `handle_calculator_key` 返回 `Option<IpcResponse>`：`None` = 「不归我管 + 已退出」，
     调用方继续往下走。**不允许**为了少写两行而把它就地吞掉。
  2. **完成一次动作（上屏）后自动退出**。计算器是「叫出来用一下」的工具，不是常驻状态；
     ⋮ 里的卡片随时能再叫出来，留着模式只增加「忘记它开着」的风险。
- **模式必须有可见的痕迹**。候选栏只在有可上屏结果时显示、通知条几秒就消失、菜单卡片文案
  要点开菜单才看得到——本次事故里用户全程不知道自己在模式里。所以：
  进出模式**都写一行日志**（`计算器模式：进入/退出（原因）`）便于事后定位；
  进入时的通知条把退出方式写在正文里（「一开始打中文自动退出」）。
  「常驻可见提示」（候选栏放提示项/托盘加标记）留作独立功能点，本期先用自动退出压掉风险。
- **只有「真正属于模式的键」才留在模式里**（这里是数字、`.`、四则运算符、Esc），
  且**待命态（算式为空）只留算式输入键**——上屏键与退格都退出去做它们本来该做的事。
  Ctrl/Alt 组合键与 Tab/方向/翻页/功能键任何时候都放行：**移动光标和快捷键是用户的基本能力，
  不能被一个便利功能拿走**。
- **诊断顺序（这次有效，记住）**：用户报「打不出中文」时，先看
  `%APPDATA%\Xime\logs\server.log`（内容是 UTC，本地 = +8）里**最后一个 `Key: ` 行**之后
  还有没有 rime 处理日志：没有 → 按键被某个上游分支（上屏触发键/模式/英文态）拦下了，
  再对着分支顺序往回找；有日志但没候选 → 才是 rime/词典/方案的问题。
  **不要靠猜，也不要先怀疑 IPC 断线**（那是另一类现象：连 `Received request` 都没有）。

## 2026-10-01 工具操作红线：PowerShell `Set-Content -NoNewline` 不能传数组

- **事故**：本次收尾时为了把测试模块里 13 处 `panel_hit(` 批量改成 `hit(`，写了
  `Set-Content -Value ($head + $body) -NoNewline`，其中 `$head`/`$body` 是
  `Get-Content` 出来的**数组**。`-NoNewline` 对数组的含义是「数组元素之间不写任何
  分隔符」——整个 1638 行的 panel.rs 被压成了一行。更糟的是紧接着用
  `git checkout -- <file>` 想还原，而这个仓库**禁止提交**（功能代码从未 commit），
  于是把「快捷发送 + 计算器」两个功能点的改动一起清掉了。
- **红线**：`-NoNewline` 只能配合**单个字符串**（`Get-Content -Raw` 的结果、或自己
  拼好的字符串）。要按行写回数组，去掉 `-NoNewline`（或 `[IO.File]::WriteAllLines`）。
  批量文本替换一律走 `Get-Content -Raw` → `String.Replace` → `Set-Content -Raw`。
- **未提交改动的还原手段（记住，能救命）**：DSH 会在
  `%TEMP%\dsh-workspace-changes-*\captures\` 下**按每次编辑存一份改动前的整份文件
  快照**（文件名是哈希，没有扩展名；用首行 + 是否含某个标识符就能认出是哪个文件）。
  本次就是从这里取回 1490 行的 panel.rs（快捷发送版本，换行与中文都完好），再把
  计算器那批编辑重放一遍。
- **还原后必须做等价性证明**，不能靠「看起来差不多」：本次另有一条幸存证据——工具
  输出把压平后的全文落到了 spill 文件（`%TEMP%\dsh-spill-*\...\*.txt`，用 UTF-8 读
  才不乱码）。于是把**还原结果与那份「压平的真实内容」都去掉所有空白字符后逐字符
  比对**：非测试区 30397 字符完全一致、测试区函数集合 = 原来的 15 项 + 我新增的
  3 项 → 才算还原完成。这与单测全绿互相印证（比对能发现 `D2_RECT_F` 少打一个 `D`
  这种单测覆盖不到的笔误——本次真的抓到一个）。
- **教训**：批量替换前先想清楚「这条命令失败会不会毁掉文件」，能不用脚本就不用；
  非用不可时先在临时副本上跑一遍，并且**绝不**在未提交的工作树上用
  `git checkout -- <file>` 做「还原」。

## 2026-10-01 候选栏「表情」子页：内置表 + 分类网格，点击即上屏

> 注（2026-10-01 续）：本节提到的 `EMOJI_PANEL_HEIGHT` / `emoji_category` /「每类必须一页
> 放得下」都已被下一节取代（表情页与符号页现在共用 `ui::glyph` 的网格版式，超页自动翻页）。
> 保留本节是因为「内置常量表、不依赖 rime 方案」「列宽算出来行高写死」「上屏复用自注入触发键」
> 这几条权衡仍然有效。

- **数据用内置常量表，不读文件、不接方案**：`ui/emoji.rs` 里 6 类（常用/人物/手势/自然/
  食物/符号）× 32 个，正好一页。理由是**离线与零配置**：不依赖 rime 方案是否部署了 emoji
  词典（那随用户的方案包变化，且格式不统一），也不怕用户删掉配置文件。
  本期的功能边界是「面板点一下就上屏」，**不做输入编码联想**（那是 rime 侧的事）。
- **每个分类必须一页放得下**：分类切换不做二级翻页（标签栏 + 翻页条两层导航在小面板里
  既挤又难用）。这条不变量由单测守住——数据加多了会先炸在
  `categories_are_non_empty_and_fit_one_page`，而不是静默画到面板外面去；
  `count_in()` 再把上限夹一次作为产线兜底。
- **表情页不是列表页**：`is_list_page()` 仍然只含「剪切板 / 快捷发送」。网格是「一格一个
  表情」的正方形阵列，跟「文本行 + 编码列 + 翻页条」不是一套版式；硬套列表版式会得到
  一页只能放 6 个表情的面板。因此表情页有独立的 `EMOJI_PANEL_HEIGHT` 与命中分支
  （`EmojiTab` / `EmojiCell`），但**几何依然与绘制同源**：`panel_hit` 与 `draw_panel` 都调
  同一组 `emoji_tab_rect` / `emoji_cell_rect`（面板一直以来的规矩，见剪切板那条决策）。
- **列宽算出来、行高写死**：面板宽度 = `max(候选行宽, PANEL_MIN_WIDTH)`，可能远宽于 320
  （候选行很长时）。所以格子**行高固定 36**、**列宽按可用宽度均分并夹在 26~44**，
  网格整体居中——窄面板不溢出、宽面板不把格子拉成长条。面板高度因此不随宽度变，
  是常量 244。
- **上屏复用「自注入触发键」通道，一点就收起面板**：与剪切板条目完全同一条路
  （`paste::request_commit` → 宿主回包 commit；失败退化成写剪贴板 + 通知条）。
  收起面板不是可选项：上屏成功时 server 自己会 `window.hide()`，不收起反而会留下
  一个「点了没反应」的旧网格。**代价**是连点多个表情要重新打开菜单——本期接受
  （与剪切板条目行为一致）；「连点」要单独设计上屏后保持面板可见的方案。
- **字形只用 Segoe UI Emoji，且避开 ZWJ 组合序列**：中文字体没有 emoji 字形（会画成方框），
  必须 `Segoe UI Emoji` + `D2D1_DRAW_TEXT_OPTIONS_ENABLE_COLOR_FONT`（与菜单卡片图标同法）；
  数据单测另钉两条：每个条目 1~2 个 char（变体选择符是第 2 个）、不含空白，
  且不用 👨‍👩‍👧 这种 ZWJ 序列（格子里挤成一团、宽度不稳）。取值也不追新
  （Unicode 14+ 的新表情在旧 Win10 上是方框）。
- **面板绘制状态收成一个结构体**：`Option<(PanelPage, Option<usize>)>` →
  `PanelPaintState { page, hovered_item, emoji_category }`。三样是同一次绘制的同一份状态，
  表情页又需要多一个下标；再往元组里塞会散，于是打包传递（`panel_paint_state()` 一处生产）。
- **分类下标是唯一的 UI 状态，且必须容错**：数据是编译期常量，所以只有「当前看第几个分类」
  需要记（`CandidateWindow::emoji_category: Cell<usize>`），进页面**不需要**
  `reload_panel_list`（那不是列表页）。下标越界一律夹回第一个分类：绘制、命中、上屏三处
  都不 panic，也不留能点却没有内容的死格（空槽不响应 hover/点击）。
## 2026-10-01（续）表情 / 符号共用网格版式：桌面分页而非滚动、最近使用落盘、符号表移植

- **两页共用一套版式，不为「第二页」复制代码**：表情页做完再做符号页时，最省事的做法是把
  `emoji_*` 那套几何复制一份改个名字——但绘制 / 命中 / 翻页三处都要跟着复制，任何一处漏改
  就会得到「画得出来点不到」的面板（本项目的红线）。所以把版式与数据解析抽成 `ui/glyph.rs`
  （用 `GlyphKind` 参数化），`ui/emoji.rs` / `ui/symbol.rs` 只留常量表；几何、命中、绘制、翻页
  全部只有一份实现，新增同类页面（比如以后的颜文字）只是再加一张表。
- **桌面用翻页条，不照搬安卓的滚动列表**：安卓键盘是 `LazyColumn` 滚动；候选栏窗口**始终不
  获得焦点**（TSF 候选窗靠 `SWP_NOACTIVATE` 显示），`WM_MOUSEWHEEL` 不会送到它手里，滚轮方案
  在这条窗口下根本不成立。改用与「剪切板 / 快捷发送」**同一套翻页条**：既复用了用户已经验证
  过的几何与手感，也保证面板高度稳定（翻页条始终占位，只有一页时也画「共 N 个」，切换分类
  时面板不会忽高忽低）。一页 = 4 行 × 8 列 = 32 格；`PER_PAGE` 正好等于最近使用上限，于是
  「最近使用」页永远不需要翻页——这是把「最近使用容量 32」和「一页 32 格」对齐的好处。
- **「最近使用」不进 `clipboard.db`**：它是面板私有的 UI 记录（每页一份、按时间倒序、上限 32），
  不是用户的数据资产；写进剪贴板库会让「清空剪贴板历史」顺手清掉它，也会让设置程序多一个它
  本来无权管理的概念。落成数据根目录下的独立 JSON（`%APPDATA%\Xime\recent_usage.json`），
  键 `recent_emojis` / `recent_symbols`，**写盘保留另一个键与未知键**（以后加别的记录不会互相
  抹掉）。读取全程容错：坏文件 = 空历史——这个文件每次开面板都要读，不能因为一行坏数据就让
  面板打不开。
- **LRU 32、按时间倒序，且「最近使用」页内点按不重排**（照安卓语义）：按频次排序会让早期高频项
  长期霸榜（安卓注释里的原话），所以只记时间顺序。在「最近使用」页点按**不写记录**，于是位置
  稳定、同一个格子可以连点同一个字形；只有在分类页点按才记录 + 置顶。这条规则**放在 UI 层**
  （`ui::view` 的点击分支）而不是数据层：它是交互语义，数据层只做「记一条」。
- **符号表照安卓移植，但先证明「去重不会丢真数据」**：安卓 `SymbolData.kt` 的 2021 项里有 33 个
  类内重复与 1 个纯空格占位，移植后 **1987** 项。第一版去重脚本用了 PowerShell 的
  `$kept -cnotcontains $it`——它是**文化相关**比较，把 ⚾/⚽、ˆ/＾、ゞ/ゝ 这类**码点不同但排序权重
  相同**的字符判成同一个，静默丢了 10 个真数据。改成用「码点序列」当键（顺序、大小写都精确），
  再独立做一次交叉核对：`保留 + 丢弃 == 2021`，且与另一份按码点统计的结果一致。
  教训：**凡是「去重 / 包含」这类判断，先确认比较语义是不是自己以为的那个**。
- **表情页旧的「每个分类必须 ≤ 32」不变量取消**：那是为「分类切换不做二级翻页」定的；现在
  分类内翻页存在了，数据加多了会自动多一页，单测改守「字形非空、类内不重复、无空白、标签
  唯一且 ≤ 2 字」。代价是表情页高度从 244 变成 282（多了翻页条），换来的是表情 / 符号两页
  同一套版式、同一套命中、同一套翻页。
- **字形字体按页分叉，仍与命中几何无关**：表情必须用 `Segoe UI Emoji` +
  `D2D1_DRAW_TEXT_OPTIONS_ENABLE_COLOR_FONT`（中文字体里没有表情字形，会画成方框）；符号用
  候选字体（①②③、⇌、δ、ㄎ 这类字形中文字体都有），字号比表情小一档（`font_size + 2` vs
  `+4`）。字体只影响绘制，命中与几何完全共用——两页的格子是同一组 `grid_cell_rect`。
- **符号分类标签只有一个代表字**（照安卓）：18 个标签排两行（每行 9 个），标签位很窄，写
  「标点」「序号」这类全名会挤成一团；标签文案与内建表同源（`GlyphKind::tab_label`），
  单测钉住「唯一且 ≤ 2 字符」，以后改表名过长会先炸在单测里。
  另外，符号表里有些罕见字形（`𝒲`、`🆎`、`ㅞ`、`ɠ`）候选字体可能没有：DirectWrite
  的文字布局有系统字体回退，实机目视时要专门看一眼这几类会不会画成方框；真成了方框就
  得给符号页也定一套「按字形挑字体」的规则（那是下一个功能点的事，不在这期偷偷做掉）。

## 2026-10-02 菜单去掉「计算器」；网格页标签栏移到底部、网格铺满宽度

- **「计算器」从菜单里去掉，不留点得出反馈的死卡片**：该功能此前已按用户决定整段下线（见上面
  那条状态说明），菜单里那张 🧮 卡片点下去只会弹一句「暂未开放」。用户要求移除，于是
  `MENU_DEFS` 从 7 张变 **6 张**（2 列 × 3 行：📋 剪切板 / 🚀 快捷发送 / 😀 表情 / 🔣 符号 /
  🎙️ 语音输入 / ⚙️ 设置），菜单页高度 198 → **162**（10 + 3×36 − 4 + 8 + 32 + 8）。
  菜单里现在**每张卡片都能落地**（5 张开子页 + 1 张设置），所以 `ui::view` 里那条「既没有子页
  也没有动作就弹一句反馈」的分支暂时不可达——**保留**它当以后新增卡片的兜底，不是死代码。
- **网格页的标签栏放到面板最底部**：照系统表情面板的习惯（内容在上、分类在下），切分类时视线
  不用从网格上挪开。表情 / 符号两页共用一套版式，所以**两页一起改**，不按页分叉出第二种排法。
  自上而下：标题栏 → 网格 →（翻页条）→ 标签栏，标签栏贴面板底边。
- **表情页不再留翻页条**（新增 `GlyphKind::needs_paging()`）：表情每类恰好 32 个 = 正好一页，
  「最近使用」上限（`recent_usage::MAX_COUNT = 32`）也正好一页，所以**表情页任何标签都不可能
  多页**，那条「共 N 个 / 上一页 / 下一页」纯粹是占位；符号页「中」类 83 个（3 页）仍然需要它。
  判据是**页级属性**（有没有哪个内置分类超过一页），不是「当前标签有几页」——否则同一页里切
  分类，面板会忽高忽低。面板高度：表情 282 → **242**（36+8+156+8+26+8）、符号 **312** 不变
  （36+8+156+8+32+8+56+8）。
- **网格铺满可用宽度，不再「列宽封顶 + 整体居中」**：用户看到的「内容两边 padding 过大」，
  根因就在这条——面板宽度跟着候选栏走，候选行一宽（> 380）列宽就顶到 44 的上限、网格整体居中，
  两边各空出一大块，而标签栏却是铺满的，两块内容左右对不齐。现在列宽直接按可用宽度均分
  （两边只留 `PANEL_H_INSET = 10`，与标签栏、菜单卡片一致）。**代价**是超宽面板下格子会被拉宽
  （表情仍在格子里居中，一格一个）——这是用户明确要的方向：宁可格子宽，不要两边空白。
- **「打开面板给最小宽度、关掉恢复随候选词」本来就是这样，这次没有改**：窗口宽度在
  `ui/layout.rs` 里已经是「面板展开时 `max(候选行宽, PANEL_MIN_WIDTH = 320)`、收起时就是
  候选行宽」。网格铺满之后，这条最小宽度不再是「防网格被挤扁」的手段，而只是「菜单卡片 /
  标签栏放得下」的下限，所以 320 保持不变（要更宽的话是另一个决定：那等于给表情页定一个
  专属最小宽度）。
- **滚动列表仍然不做**（用户这次又问「能不能用滚动条显示所有」）：原因与 2026-10-01 那条决策
  完全相同——候选栏窗口靠 `SWP_NOACTIVATE` 显示、**始终不获得焦点**，`WM_MOUSEWHEEL` 不会送到
  它手里。真要滚动，得先解决「无焦点窗口收不到滚轮」这件事（例如自己 `SetCapture` 拖拽、
  或让宿主 TSF 侧把滚轮转发过来），那是独立的功能点，不在这次版式调整里顺手做。

## 2026-10-02 设置「词典」页：词条浏览走 librime 导出通道，UI 用页内子视图

- **按"数据归谁管"分块，不照搬安卓的 hub 外壳**：安卓「词库管理」hub 有四块（用户词库 /
  快捷短语 / 方案词表 + 词库同步）。在 Windows 上，**整本词典操作**（列表/备份/恢复/导出/
  导入，对齐 weasel DictManagementDialog）与**多设备同步**（「同步与备份」页 + rime 原生
  `sync_user_data`，快照目录与桌面 rime 同构）都已经有等价物——照搬安卓那套 SAF / 下载目录 /
  云备份插件只会多出一层不属于桌面的概念。真正缺的是**看得见词条**，所以本期只做
  「用户词库浏览/搜索（只读）」；词条增删、方案词表、快捷短语各留一个独立功能点。
  （这与安卓把「方案词表」放进「输入方案」、把「词库同步」放进「同步与备份」是同一个思路：
  按"数据落在哪个文件/归谁管"分块，而不是让用户先认识文件名。）
- **读词条走 `export_user_dict` 临时文件往返，不写 JNI/native**：librime 的 C API（levers）
  只有 list/backup/restore/export/import，**没有"遍历词条"**。安卓为此写了 JNI（内部
  `DbSource` 遍历，为的是"不落盘"）；Windows 这边接受**一次临时文件往返**：server 导出 →
  读回 → 解析 → 删临时文件。代价是每次搜索都是一次全库扫描（所以 UI 侧防抖 + 单飞），
  换来的是不动 librime、不加 native 构建链。文本格式与安卓、与桌面小狼毫/鼠须管完全一致
  （`# Rime user dictionary export` 头 + `词⇥码⇥频率`）。
- **IPC 回传必须有硬上限**：命名管道单帧上限 1MB（`ipc_server::MAX_BUFFER_SIZE`），上万条的
  用户词库全量回传会直接超限。所以请求**带关键词**、服务端过滤、最多回 `MAX_DICT_ENTRIES = 500`
  条，同时**如实报出词条总数与命中总数**（`total` / `count`），设置页据此提示"命中超过 500 条，
  请补充关键词"。**不在 UI 侧先拉全量再本地过滤**——那等于把词库大小同时推给管道和每帧构建；
  截断的判据也必须是"回传条数 < 命中总数"，不能写成"回传条数 == 上限"（那会把"正好 500 条命中"
  误报成被截断）。
- **读取是"单飞 + 防抖"，不是"每键一线程"**：关键词每次变化都打一次 IPC 会白扫词库，
  且多线程结果会互相覆盖（后写的结果可能被先写的覆盖掉）。做法：关键词变化只记 `pending`，
  `BackgroundPoll`（已有 250ms 节拍）在**防抖 300ms 到点且没有在途读取**时才发线程；
  结果回灌时若 `pending` 还在就再补一次；查询期间关掉子视图 → 结果直接丢弃（`browse` 为 None）。
- **UI 用页内子视图，不加侧栏项、不引入导航栈**：本仓库设置页是"扁平侧栏 + 一页一 view"，
  iced 也没有路由；为一个浏览页新增侧栏项会让「词典」与「用户词库」两个入口互相竞争。
  所以按剪贴板页 tab 的写法做**页内切换**（`browse: Option<DictBrowseState>`，`None` = 词典
  列表），"返回词典列表"是本仓库第一个详情→列表的返回控件。**子视图里不嵌套滚动容器**：
  页面外层已经是 `scrollable`（`pages::scrollable_content`），内层滚动没有可约束的高度；
  几百行整页铺开又会让每帧构建变慢（本仓库已有"view 构建偏慢"告警）。于是沿用剪贴板页的
  **分页**做法（每页 50 条 + 上一页/下一页）。
- **启动就拉一次词典列表**（`DictManageState::default` 里 `start_refresh()`）：词典列表为空时
  页面上连「浏览词条」按钮都没有——功能不该藏在"先点一次刷新"后面。失败只在状态行留一句
  提示、用户仍可手动刷新（与剪贴板页在 `Default` 里 `start_schema_load()` 同款）。
- **本期不做"操作前关闭用户词典"，但写路径必须做**：librime `user_dict_manager.h` 有明确
  CAVEAT（Backup/Restore/Export/Import 前 user dict 应当处于关闭状态），安卓用
  `withUserDictClosed`（销毁会话 → 操作 → 重建会话）绕开。**用户实测在输入法运行时导出是
  成功的**（导出的 `rime_ice` 文件里有 4 条真词条），所以**读路径**先按"直接导出 + 失败给一句
  人话"处理，不引入会话销毁（它会在设置窗开着、用户正在别处打字时丢掉 composition）。
  **增删词条（P2）不能这么将就**：写进去的变化可能被运行中的会话覆盖，那个功能点必须先把
  "关会话 / 重建会话"做进 server，并单独定"什么时候允许关会话"的策略。

## 2026-10-02 词典页三件套（P2 词条增删 / P3 方案词表 / P4 快捷短语）

- **写词条 = 销毁会话 → 导入一行 → 重建会话，不做"空闲才写"的门禁**：上一条决策留的
  问题这次落地为 `RimeEngine::with_user_dict_closed(op)`（对齐安卓同名函数）。关于
  "什么时候允许关会话"，选的是**最简单且诚实的策略：随时可以写，但把代价说出口**——
  UI 提示「写入会打断正在输入的句子」，server 重建后照 FocusOut 清 composition /
  候选窗 / suggestion。备选方案"只在无活动 composition 时放行"被否：用户在设置窗里
  点「添加」时无法预知别处是否在打字，门禁只会把失败变成一个静默的"稍后再试"，
  不如直接做完（写入毫秒级，打断的只是当前这一个句子）。重建失败两级兜底
  （`recreate_session` → `redeploy`），都失败报"输入法服务需要重启"。
- **删除是频率 −1 的 tombstone，文案如实说**：librime 导入是**合并**语义——同词条
  取较大频率、删除后再次输入并选中会复活。所以 UI 不写「删除词条」而写「标记删除」，
  确认后的提示说明复活语义。同理频率只能调高不能调低（导出的旧频率会赢），新增对话框
  也就不给"改频率"的入口（只在新词条时给初值）。
- **三个信箱，不是一个**（`DICT_WRITE_OUTCOME` / `SCHEMA_DICT_OUTCOME` /
  `PHRASE_OUTCOME`）：P1 的单信箱够用是因为词典页同一时刻只有一个在途操作；这次
  浏览 + 写入、方案词表防抖重读、短语读取 + 保存都可能同帧在途，共用一个槽会出现
  "读取结果被写入结果顶掉、状态行永远停在 loading"的竞态。信箱里带 schema_id，
  回灌时对不上（在途期间换了方案/关了子视图）就丢弃。
- **不碰引擎的 IPC 命令在拿引擎锁之前执行**（`process_request` 开头预分发）：
  `ListSchemaEntries` / `ListCustomPhrases` / `SaveCustomPhrases` 是纯文件操作，
  不需要 `RimeEngine`。方案词表首次解析大码表要几百毫秒（pinyin_simp 39 万条），
  若持锁执行，期间 TSF 键事件 `try_lock` 失败会**直接丢键**（本 IPC 服务的既有
  语义）。`ImportDictEntry` 要动会话，仍留在锁内。这条是通则：**新命令先问"要不要
  引擎"，不要的在锁外处理**。
- **方案词表在 server 侧解析 + 签名缓存**：解析 `.dict.yaml`（主表 + `import_tables`
  递归 + `translator.packs`）是纯读文件，设置进程不该自己猜 rime 目录布局（它连
  rime_dir 都没有——debug 构建下 server 用 `target/debug/user-data`，设置进程重推
  会指向 %APPDATA%，历史 bug）。缓存签名 = dict_name + packs + 每个文件（含缺失
  文件）的 name@len@mtime：大表只在文件变化时重解析。**词条无频率概念**，回传时
  commits 恒 0（UI 不显示频率列）。
- **快捷短语整表覆盖写，patch 注入后永不摘除**（对齐安卓 Xime）：表式用户词典没有
  单条追加 API，每次增删改 = UI 改本地整表 → `SaveCustomPhrases` 整表写回 → echo
  回读（server 返回保存后的表，两端不漂移）。首次保存**非空表**时往 `<id>.custom.yaml`
  注入 `engine/translators/+: table_translator@custom_phrase` 块（librime
  `CustomSettings` 只有 int/bool/string，没有列表追加，所以是**文本级 YAML patch**，
  安卓同款做法）。**注入后不摘除**：清空短语表只清文件内容、patch 留着——摘掉会让
  下次再加短语时"看起来保存了却打不出来"，保留的代价只是 custom.yaml 里多一个
  永久块（对 librime 是幂等的）。
- **短语改动不自动部署，给显式按钮**：短语表内容与 patch 都要**重新部署方案**后才被
  运行中的会话看到（stabledb 在部署时装载）。自动部署会在用户连改十条时连跑十次
  全量部署（rime-ice 级别的方案要数秒）；所以子视图固定渲染「部署方案」按钮（复用
  `Message::DeploySchemas`），保存成功提示里点名"重新部署后生效"。首次注入 patch
  的保存用更重的提示（「输入方案页 → 部署方案」）。
- **方案词表放「输入方案」页第 3 个 tab，不进词典页**：它浏览的是**方案包自带的
  码表**（改不得），数据归属是"方案"；词典页管的是**用户产生的数据**（造词、短语）。
  这与安卓把「方案词表」放方案设置里是同一个分法。tab 栏从 2 标签扩到 3
  （已安装 / 已下载 / 方案词表），进 tab 或换选中方案自动读一次
  （`schema_dict_ensure`，同方案读过不重读）。
- **快捷短语入口在词典页列表模式加一行**（不是新侧栏项）：短语表是按方案存的
  **用户数据**，归词典页管；入口行标「当前方案：<名>」，子视图里再给 `pick_list`
  换方案（换目标即重读该方案的表）。不做成侧栏项的理由与 P1 相同：词典概念不再拆。

## 2026-10-02 词典页版式重做（数据管理页 ≠ 设置表单）

- **教训：数据管理页不能用 `settings_item` 表单行渲染**。表单行的信息结构是
  「一个设置项 = label + 描述 + 一个控件」，把它套在「词典列表/词条表/短语表」上，
  得到的是编码变成小字说明、频率和删除按钮飘在右侧、每本词典一行四个按钮——
  功能都在，但页面像三张设置表单叠起来。**判断依据**：页面的数据是一对多集合
  （词条列表）还是单值配置（一个设置项）；集合用表格（列头对齐 + 斑马纹行 +
  行内操作），单值才用表单行。以后新页面先问这一句。
- **词典 = 下拉选择，不是「每本词典一行按钮」**（对齐小狼毫词典管理对话框）：
  浏览/备份/导出/导入都作用于"当前词典"这一个概念，四个按钮 × N 本词典是把这个
  单概念摊成了 N 行。列表到达且未选中时自动选第一本——空列表状态下拉里连内容
  都没有，"先选一下"是多余的一步（与 P1「启动即拉词典列表」同一条原则）。
- **导航层级：能删就删**。原来「词典列表 → 浏览词条子视图 → （另一个入口）短语
  子视图」三层，两个子视图各带返回按钮和工具行；Tab 化后「用户词典 / 快捷短语」
  两个 Tab 平铺，`browse` 状态从 `Option`（子视图开关）变成常驻字段——**Tab 页的
  状态不该跟着导航开关走**，切 Tab 不丢已加载的数据（短语 Tab 离开再回来还在）。
- **在途结果按目标丢弃（泛化）**：P3/P4 用 schema_id 回显防串台，这次给词条读取
  和写词条也补上词典名回显（`Entries{dict}` / `DictWriteResult{dict}`）——切下拉
  的瞬间正在途的读写，结果回来不能贴到新词典的视图上。`writing` 标志例外：无论
  结果属于哪本词典都要复位，否则旧词典的写入结果会把新词典的按钮永久禁死。
  规则：**每个后台信箱都携带它写向的目标标识，poll 按标识过滤**。
- **表格页的操作永远放表格上方**（用户实测反馈：整本操作放表格下面"等于埋掉"）：
  词条表每页 50 行，任何跟表格平级的操作行放在表格**后**面都沉到两屏之外。顺序
  固定为：工具行（选择器 + 搜索 + 新增）→ 操作行（备份/恢复/导出/导入）→ 结果
  消息 → 表格 → 页脚（统计 + 翻页）→ 静态参考信息（语义说明 / 快照目录）。
  同时补了在途互斥：整本操作与词条写的是**同一本用户词典**（server 侧要引擎），
  任一在途时按钮全部禁用——此前 busy 时点击只是 `start_backup` 里静默早退，
  用户看到的是"点了没反应"。

- **表格实现（iced 无 Table 控件）**：列头行与数据行用同一组列宽（首列
  `Length::Fill`、编码/频率/权重等短内容列 `Fixed` 定宽、操作列定宽右对齐）
  天然对齐；斑马纹 = 隔行 `surface_variant` 底色的容器（卡片底色 surface 与之
  一档之差，可见但不吵）；行内按钮复用 `text_button`/`button_danger` 覆盖
  `padding([4,10])` 压扁。**不做**单侧分隔线（iced Border 是四边同参）与
  真滚动（外层 scrollable 已有，翻页继续用）。

## 2026-10-02 语音转文本（本地 sherpa-onnx 推理，跨端 crate + GPU 可选包）

- **用 sherpa-onnx 官方 Rust crate，不复刻 Android 的自研 C++ 解码器**：Android Xime
  在 jni 里手写了 zipformer2 流式解码（onnxruntime + kaldi-native-fbank，为省体积）；
  Windows 复刻 = 数天移植 + 自背解码正确性，换省一个成熟依赖。sherpa-onnx 有官方
  crate（1.13.8，与 C 库同步发版）、流式 + VAD + 后续 SenseVoice/标点全在框架内。
  **跨端通用的对齐点是模型文件与交互语义，不是代码**：Android 注册表里两个模型
  （ModelScope 的 streaming zipformer tar.bz2）就是 sherpa 导出格式，同一份文件
  直接吃；语义对齐 `accept_pcm16 → partial、stop → final、keep-alive`。
- **libximecore 新 crate `xime-speech` 只放纯推理**（配置/识别器封装/模型注册表）：
  音频采集归宿主（Windows = server 的 WASAPI，Android = AudioRecord），下载归宿主
  （server 已有 ureq/tar/zip 基建）——core 不碰麦克风、不发网络请求，才配叫跨端核心。
  识别器归 worker 线程独占（PluginRuntime 同款线程纪律），**绝不碰 RimeEngine 锁**；
  上屏只在 final 时走 `paste::request_commit`（F24 自注入）既有通道——**零 TSF、
  零 IPC 协议改动**，partial 走通知条。WinRT SpeechRecognizer 语音页保留为
  「系统后端」，本地模型设为默认。
- **默认模型 = X-ASR 中英+标点**（有意与 Android 默认不同，Android 默认
  zipformer-zh-int8）：IME 听写要的是「直接可用的文本」——带标点、中英混输比
  纯中文字级无标点省一次人工整理；注册表两个都进（同 Android 两张表），随时可换。
- **GPU = 编译期 feature 分包（CPU 包 / CUDA 包），不做运行时换库**（2026-10-02
  用户定案）：xime-speech 暴露 `cuda` feature——CPU 包不启用（`SpeechProvider::Cuda`
  变体不存在，编译期挡下误用）；CUDA 包启用，并用 `SHERPA_ONNX_LIB_DIR` 指向
  官方 CUDA 预编译包（cuda-13.x + cudnn 9.x + onnxruntime 1.28.2，456MB，与
  CPU 包同 ABI 同导出符号）解压后的 lib 目录链接。**两 flavor 的 DLL 同名**
  （onnxruntime.dll 等），必须用独立 target 目录构建，否则后构建的运行库覆盖
  先构建的；打包脚本按包型选 target（`rebuild.ps1 -Gpu` 走 target-cuda），CUDA
  版安装包自带全家桶——原「运行时换 DLL」方案里的 MSIX 只读目录问题就此消失。
  CUDA 包里 provider 仍可运行时选 Cpu（onnxruntime CUDA 版自带 CPU EP）；
  反方向（CPU 包选 Cuda）编译期即无此变体。sherpa-onnx 无 DirectML（AMD/Intel
  核显出局，如实告知用户）；int8 流式 zipformer CPU 本就实时，GPU 收益 =
  识别不吃 CPU + 大模型余量。
- **CUDA 包必须自证 CUDA 运行库就绪，再建 GPU 会话**（2026-10-01 实测，见 PROGRESS
  「CUDA 分包验证」）：onnxruntime 的 CUDA EP 缺 CUDA 运行库时**不是返回错误，
  而是 abort 进程**（`onnxruntime_providers_cuda.dll` 缺依赖 → C++ 异常穿过 FFI →
  Rust 兜不住，实测 `STATUS_STACK_BUFFER_OVERRUN`）。所以「建会话失败回退 CPU」
  这条兜底在缺库场景下**根本不执行**，必须在建会话前探测（`cuda_runtime_ready()`
  用 LoadLibrary 探 cublasLt64_13 / cublas64_13 / cudnn64_9，缺则直接用 CPU 并 warn）。
  另外官方 CUDA 预编译包的 lib 目录**没有 `onnxruntime.lib`**（CPU 包有），而
  sherpa-onnx-sys 的 shared 链接固定发 `dylib=onnxruntime`；同 ABI 下拿 CPU 包的
  import lib 顶上即可，P4 打包脚本按需现生成（`dumpbin /exports` + `lib /def:`）。
  CUDA 运行库（cuBLAS/cuDNN ≈ 1GB）**不随包分发**（2026-10-02 定案）：CUDA 包只
  多带 `onnxruntime_providers_cuda.dll`（255MB），要求机器已装 CUDA 13 运行库；
  缺了由 `cuda_runtime_ready()` 探针回退 CPU（不是 abort、不是报错）。

## 2026-10-02 语音模型管理：server 持有，设置页只做「镜子 + 按钮」

- **IME 后端只用本地 sherpa-onnx；WinRT 听写降级为「仅设置页试听」，两条链路
  不合并**。理由不只是「先做哪个」：本地引擎在 **server 进程**（与候选栏 🎙️ 共用
  一条会话，麦克风所有权唯一），WinRT 在 **设置进程**——同一个 `SettingsState`
  里塞两个引擎镜像已经很乱，再让设置进程也去抢麦克风，就会出现「面板正在听写 +
  设置页点了开始听写」两头抢同一设备的局面。所以设置页只用回调**驱动 server 的
  引擎**（试听也走它），WinRT 那块保持原样并明说「不参与上屏」。
- **选中模型存 `<数据根>/speech.toml`，server 每次开会话前现读**（不缓存、不发
  通知）：换模型因此**零 IPC、零重启、零状态同步**——设置页写完文件就完事，
  server 下次 warmup/开麦时自然读到。文件缺失/损坏 → 默认模型；**未知 id 原样
  保留**（对齐 Android `profileOrDefault`：跨端同步来的 id 不能被悄悄改写，
  否则用户永远看不出为什么"切了没变"）。
- **下载/删除归 server，接口是「异步开始 + 轮询进度」**，不是同步 RPC：IPC 客户端
  的读超时是「字节静默 >100ms」，132MB 的模型包不可能骑在一次阻塞请求上；而且
  下载线程不能占识别器工作线程（用户会一边听写一边下模型）。设置页只发「开始」，
  进度/错误/`models_rev` 从 `GetSpeechStatus` 里取。**会话进行中拒绝下载**（同一
  模型的四件套可能正被识别器占着，Windows 下写同名文件会失败）。
- **状态搭 `Status.speech` 的顺风车，不给 `IpcResponse` 加字段**：`IpcResponse`
  的 9 个字段有 71 处逐字段字面量构造（没有一处用 `..Default::default()`），加一个
  字段 = 71 处改动 + 后续每次都要抄一遍；`Status` 只有 1 处构造点。代价是语义上
  「Status 里混了语音」，用 `Option` + 只在语音命令里填来买单：**按键热路径
  `get_ipc_status` 显式填 `None`**（填它要查模型目录，不能每个键事件都查盘）。
- **设置页只在语音页在前台时发 IPC**（`Message::PageSelected` → 按标题反查页下标
  → `set_active`）：250ms 轮询一个后台窗口没人看的页面，纯属白占 IPC 与磁盘
  stat。**按标题反查下标而不是写死数字**——侧栏分组顺序会变（这页现在在「智能」
  组），写死会静默错位（轮询挂到别的页上，比崩了更难查）。
- **试听不上屏**（新增 `StartPreview` 命令 + `preview` 标志）：用户在设置页试听时
  光标在哪个窗口是不确定的，识别结束时往那儿塞一段文字是最糟的交互；所以试听
  模式 `finish_session` 只把最终文本留在快照里给页面显示，**不 commit、不弹 toast**。
- **解压只取条目的文件名铺平**（`file_name()`，拒绝 `.`/`..`/空名）：模型包里有
  一层顶层目录（`x-asr-.../encoder.int8.onnx`），我们只要平铺的四件套——顺带把
  目录穿越这条路径彻底堵死，不依赖 tar 实现的路径校验。

## 2026-10-02 CUDA 包：构建与分发（`msi-build.ps1 -Gpu`）

- **CUDA 包与 CPU 包必须分开构建、分开分发，文件名也要分开**：两者
  `onnxruntime.dll` 同名不同体（CUDA 版 15.5MB / CPU 版 17MB），装进同一目录会
  互相覆盖；产物名带 `-cuda` 后缀，避免同版本号的两个包分不清。
- **`-Gpu` 一定要同时切 `CARGO_TARGET_DIR=target-cuda`**：不是洁癖，是必须——
  cargo 会把 sherpa 运行库拷进目标目录，共用 `target\release` 时最后一次构建的
  flavor 会覆盖前一次的 DLL，打出来的包可能"CPU 包的 exe + CUDA 包的字面"。
- **`-Gpu` 同时要改 `$TargetDir`，而不是只改 cargo 命令**：MSI 的其它资源
  （rime.dll / data / user-data / resources）由 `msi-build.ps1` 自己暂存，原来写死
  `target\release`；只切 cargo 不切暂存，CUDA 包会漏拷 rime.dll 而打出个起不来的
  安装包（而且 candle 会照常成功）。
- **`WithCudaDlls` 必须有 XML 里的默认值**（`<?ifndef ?>`）：预处理器变量没定义时
  `<?if $(var.WithCudaDlls) = 1 ?>` 直接编不过——手工跑 candle 的人会撞上一个与
  他无关的报错。三种传法（不传 / `=1` / `=0`）都实测 exit 0。
- **`onnxruntime_providers_tensorrt.dll` 不进包**：实测它导 `nvinfer_10` /
  `nvonnxparser_10` / `cudnn64_9`，我们既不用 TensorRT，也不会为了它去要求 cuDNN；
  带进去只会在缺库机器上多一个能被加载探测撞见的雷。
- **选 shared 链接而非默认 static**：静态把 ~90MB onnxruntime 打进 exe；shared
  的 DLL（onnxruntime 17MB + sherpa-onnx-c-api 4.4MB）随 exe 旁置，每个分包带
  自己的运行库集合——exe 目录在 DLL 搜索顺序里永远第一。**本机实坑**：
  `C:\Windows\System32\onnxruntime.dll` 是别家软件放的 1.17.1，cargo test 的
  测试二进制在 `target\debug\deps\`，其依赖解析先撞 System32 旧版 → API 版本
  不匹配 → 访问冲突崩溃；本地跑测试须把 4 个 DLL 拷进 deps\（正式 exe 不受
  影响，DLL 与 exe 同目录优先）。CI（GitHub runner）无此坑。

## 2026-10-02 语音页产品化（用户反馈「做得不够产品化」「不应该是下拉切换吗」）

- **单值配置一律用下拉，不用「每项一个按钮」**：语音页原来是「一个模型一行 +
  每行一个『使用』按钮」，用户第一反应就是"这不该是下拉吗"。规则落定：
  **当前用哪个模型 = 单值配置 → `pick_list`**；集合型数据（词典词条、市场列表、
  已安装方案）才用表格/卡片列表。同一条原则词典页已经踩过（「词典 = 下拉选择，
  不是每本词典一行按钮」），这里第二次印证 → 以后新页面直接照此判据。
- **一个页面上只让用户看一套引擎，第二套必须自己退下去**：本地 sherpa 模型
  （输入法真正用的）是主角，WinRT 系统听写降级为「系统听写（仅本页试听）」，
  标题里就写明它不参与上屏。两套引擎并排成两张同等分量的表单卡，用户会以为
  「我该配哪个」——那是把实现结构暴露成了产品结构。
- **顶部先给结论，再给操作**：状态大卡一眼回答「能不能用、用哪个、走 CPU 还是
  GPU、现在该干什么」，主操作只有一个（试听）；下载/删除这类**有副作用、需要
  选对象**的动作，收进选中模型的详情里，不铺在首页。
- **状态分类写进状态层（`SpeechStatusKind`），页面只选颜色**：`label()` /
  `hint()` / `is_problem()` 全在 `speech_models.rs`，页面不再各写一遍
  if/else 文案——否则同一种状态在两个页面会有两种说法。
  另外**「还没拿到状态」必须与「管道不通」分开**（`Connecting` vs `Offline`），
  否则刚进页面会闪一下「服务未运行」的假故障。
- **面向用户的模型名是人话，工程 id 只做小字**：`X-ASR 中英文语音识别（带标点）`
  → `中英混输（自动标点）`；`x-asr-480ms-zh-en-punct-int8` 退到详情里 12px。
  首个内置模型挂「推荐」徽标（新增 `AsrModelRegistry::recommended_id()`，
  `recommended` 一路透传 server → IPC → 设置页），省得用户对着两个陌生名字猜。
- **`picker`/进度这类控件的样式也要与主题同源**：iced 默认 `pick_list` 用 iced
  主题色、`progress_bar` 用默认轨道色，放进本应用自定义的 `ThemeColors` 卡片里
  像"借来的控件"；统一在 `components/widgets.rs` 出 `pick_list_style()` /
  `progress()`（6px 细条，尺寸走 `length/girth` 而不是 `width/height`）。
- **改模型文件要挡在"引擎正忙"之外**：正在听写/装载时模型目录可能被识别器占着，
  此时「重新下载/删除」按钮换成禁用的「正在使用中…」，而不是让用户点了看到 IO 错误。

## 2026-10-02 候选栏 🎙️ 语音页：动效与状态要落在"看得见"上

- **语音界面必须有输入电平**：对着面板说话时，用户唯一的问题是"它到底听到没有"。
  没有电平反馈，用户只能靠猜（或者干脆以为坏了）。为此：
  - 电平在**采集侧**算（`LevelEnvelope`：RMS → -50dBFS 静音 / -10dBFS 满格 →
    快起慢落），面板仍只读内存快照。
  - **不给 UI 加平滑状态**：`VoiceView` 参与 `PartialEq`，一旦引入"每拍都在变的
    平滑量"，静默时也会一直重绘；把包络放在工作线程，UI 的"没变化不重绘"纪律
    原样成立。
  - 快照里的电平用 `u8`（0~100）而不是 `f32`：既保住 `Eq`（快照靠它判断变化），
    也天然把重绘压到肉眼能分辨的档位。
- **轮询频率按"最需要动的东西"定**：语音页从 120ms 提到 60ms，只因电平条在 8fps
  下是台阶。提频的前提是"没变化不重绘"已经成立——否则提频等于每秒白重画 8 次。
- **状态 → 色/文案的映射收进状态层**（`VoiceTone` + `VoiceTextKind`）：面板绘制
  代码只做"按语义选画刷/格式"，不再在绘制分支里写 if/else 文案（与设置页
  `SpeechStatusKind` 同一条纪律，两个界面不会各说一套话）。
- **"能不能点"是按钮的一部分**：装载中 / 模型未下载 → 灰底 + 点击被忽略。
  让按钮看起来能点、点下去却只写一句错误到快照（用户侧表现为"闪一下没反应"）
  是比禁用更糟的交互。
- **整行都是点击目标**：主按钮 116×28 只是"看得见的那颗"，命中的是整条状态行
  （`panel_hit` 与绘制侧 hover 底色同源）。桌面鼠标 UI 也没有理由让人瞄准。
- **文本区的语义分档**：实时文本（最大、正文色）/ 已上屏回执（正文色，正常字号）/
  引导语（次级色）/ 错误（红）。**错误信息与"去哪修"分开**：文本区说错在哪，
  底部提示行说去哪里解决（"设置 → 语音转文本：下载模型或检查麦克风"）。

## 2026-10-23 技术债清理：没接线的功能"标注"而不是"删除"

- **云备份簇（插件备份/恢复）保留代码、加 `#[allow(dead_code)]` 并写明原因**：
  `PluginHost` 的 `backup_now/list_backups/restore_backup/delete_backup` 与打包 helper
  是完整实现 + 有单测，只是还没有 IPC 命令和设置页入口。删掉等于把"已经想清楚的数据布局"
  （`rime/` 前缀、`_xime_backup/` 元数据条目、`build/` 不进包）一起丢掉；
  留着则要能一眼看出"它是故意未接线的"——所以整簇收进独立 impl 加一个 allow，
  而不是散落 9 个 allow 或者让警告常年挂着。
- **数据镜像字段同理**：`CompositionInfo.cursor_pos/sel_start/sel_end` 这类来自 TSF 的
  原始数据，面板暂时只画整串 preedit。删字段会让"TSF 已经给到的信息"在 server 侧丢失，
  补回来还得同时改 TSF 侧；所以字段级 `#[allow(dead_code)]` + "面板暂未消费"的注释。
- **反过来，真没人用的东西直接删**：`has_typed_plugin()`、`SharedInputContext` 的
  `dirty`/`with()`/`is_dirty()`、`RenderedMetrics.comment_widths` 都是"写了没人读"，
  没有未来用途可解释，删掉就是净收益。
- **测试夹具必须有唯一入口**：`%TEMP%` 不可写这个坑逼着每个测试模块各写一版目录构造，
  结果三处口径漂移（两份没带 pid、两份 `unwrap_or_default()` 静默吞错）。统一收到
  `test_support::test_root()`：带 pid、预建 `rime/`、失败不吞。以后加测试只准用它。

## 2026-10-23 日志分级与巨函数拆分

- **每帧/每次按键都走的日志降级为 `trace!`，而不是删掉**：候选栏的绘制与候选更新在
  info 级别刷屏，既慢（每帧都要格式化参数）又会把真正的诊断信息淹掉。降级后
  `RUST_LOG=trace` 时字段一个不少，排查排版问题仍然可用。
- **失败就要按失败报**：`show()/update()` 投递失败、视图未初始化原来是 `info!`，
  正常路径看不到、真出问题也不显眼，改 `warn!`；Direct2D 初始化失败改 `error!`。
- **`DllMain` 里不做文件 I/O、不起线程**：TSF 的日志初始化从 `DllMain` 挪到
  `DllGetClassObject` / 注册 / 反注册三个入口，用 `Once` 保证只做一次。
  加载器锁里 `create_dir_all` + `tracing_appender` 起写线程是典型的死锁来源；
  顺带删掉了 `DllMain` 里那段没被 `init_logging` 使用的 TEMP 路径。
- **巨函数拆分只做纯搬移，不顺手改逻辑**：`process_request` 拆出 `handle_key_event` /
  `handle_dict_command` 时一行逻辑没动；搬移用脚本 + 自检（挖掉被搬移区间后两侧代码
  必须逐字一致），比手工复制可靠，也便于复核 diff。
- **视觉代码的拆分要单独一期**：`draw_panel` 这类没有测试、也不能跑起来看的代码，
  拆分收益是"可读性"，代价是"改坏了看不出来"，所以不跟逻辑重构混在一起做。

## 2026-10-23 配置缓存的有效性用 mtime，而不是等通知

- **背景**：`xime_setup_lib::set_notify_reload_style` 这个钩子在 Windows 侧没有注册，
  设置程序改完样式不会给 server 发任何报文。以前"改完立刻生效"其实是因为
  `XimeConfig::load()` 每次按键都从磁盘重读一遍。直接加缓存会把热更新变成"改完要重启"。
- **做法**：缓存条目带上用户配置的 mtime，`get()` 先 `metadata()` 比一下，变了才重解析。
  设置程序所有保存都走 `XimeConfig::save()` → 原子写 `user_config_path()`，mtime 必变，
  所以这条判断覆盖了真实的变更路径；`ReloadConfig` 另调 `invalidate()` 兜底。
- **不接钩子的理由**：为一个空钩子在两仓三处加协议命令，收益远小于"多 stat 一次文件"。

## 2026-10-23 引擎锁：只挪不碰引擎的重活，维护线程留在锁内

- `ReloadPlugins`（扫插件目录 + 起停剪贴板线程）移到拿锁之前，纯收益。
- `SyncUserData`（`sync_user_data` + `join_maintenance_thread`）和 `ReloadConfig`
  （`eng.redeploy()`）**必须**持锁：librime 的维护线程是全局的，正改引擎状态，
  挪出去就是和键事件并发操作同一个引擎。宁可接受"显式同步期间丢键"。

## 2026-10-23 IPC 超时后必须丢弃连接，不能复用

- 协议是「NUL 结尾的 JSON，一问一答」，**没有请求 id**。读超时之后，对端可能还是会把
  那条响应写回管道；如果继续用同一条连接，下一条请求就会把这条迟到的响应当成自己的，
  结果是候选词/提交文本串位——而且完全不报错，比断连难查得多。
- 所以 `IpcClient` 一旦出错就把底层管道丢掉（`Option`），`is_usable()` 随之变 false；
  上层（TSF）看到不可用就重连 + 重建 session。重连成本（~1ms + StartSession）远低于
  一次静默错位的代价。

## 2026-10-23 TSF 编辑会话内不做任何 IPC

- `TF_ES_READWRITE` 的编辑会话期间，文档写锁在输入法手里。在里面同步等另一个进程
  （管道、甚至最坏 1 秒）会把宿主（Office / 浏览器 / 记事本）一起拖住，观感就是输入法卡死。
- 规则：**会话内只做 TSF 调用**（取坐标、SetText、SetSelection），凡是跨进程的一律
  记下来、会话结束后再发。`start_composition` 的插入点上报已按此改造
  （`XimeEditSession.position` + `send_pending_position`）。

## 2026-10-23 CUDA 运行库的探测留在 server，安装器只负责说明

- GPU 包（`msi-build.ps1 -Gpu`）不打包 CUDA 运行库（约 1GB），目标机可能没装。
  探测必须按 exe 目录 → System32 → **PATH** 的顺序找 `cublas64_13.dll` /
  `cublasLt64_13.dll` / `cudnn64_9.dll`（`speech::cuda_runtime_ready()` 就是这么做的）。
- MSI 侧的 `FileSearch` 只能搜固定目录，探不到 PATH 上的 CUDA `bin`，做出来会给出
  「没装」的错误结论——比不检测更糟。所以**安装器不做检测**，只把要求写在用户一定
  会看到的地方（「完成」页的 `CUDA_NOTE` + README 的「GPU 加速包」），
  真正的判断以 `server.log` 为准。
- 缺库不是错误：`onnxruntime` 建 CUDA 会话时缺这些 DLL 会直接 abort 进程（C++ 异常
  穿过 FFI，Rust 兜不住），所以探测是**开会话之前**的硬门禁，缺了就老老实实走 CPU。

## 2026-10-23 用户配置里的数值一律按「无效即回退」处理，不进计算

- `style.candidate_count` 是裸 `i32`，`0` / 负数都能写进 `xime.yaml`。原来
  `CandidateModel` 直接 `as u32` 交给排版，`items_len / cand_per_row` 除零得到 `inf`，
  一路变成窗口高度的 `inf`。
- 规则：用户可写的配置值在**进入计算前**夹到合理区间（`clamp(1, 32)`），
  纯计算函数自己也不能假设输入合法（`row_count` 内部仍按「至少 1 列」兜底）。
  两层都要，因为调用方以后还会增加。

## 2026-10-23 引擎锁的边界：不碰引擎的命令一律在拿锁前处理

- `process_request` 是「`try_lock` 失败就回 `fail`」的模型：锁被占时不排队、直接失败。
  这对打字是对的（宁可丢一个键，也不让宿主 UI 线程等），但副作用是**任何不小心排在
  锁后面的命令都会在锁忙时静默失效**。已经踩过的两例：托盘「退出」
  （`ShutdownServer` 只做 `PostThreadMessageW`）和系统通知（`ShowToast`）。
- 规则：**凡是不读不写 rime 引擎的命令，都放在 `process_request` 开头的预分发里**，
  锁内分支保留同实现只为 match 穷尽。目前预分发集合：词典文件命令
  （`ListSchemaEntries` / 自定义短语）、`ReloadPlugins`、语音命令、
  `ShutdownServer`、`ShowToast`。
- 推论：**锁内不做 IO**。托盘「方案开关」菜单原来在锁里读 + 解析
  `<id>.schema.yaml`，菜单开着的时候键事件全被丢；现在第一段锁只取 schema_id，
  解析在锁外，第二段锁只读几个 option。

## 2026-10-23 单向 IPC 命令是「两端的约定」，不是客户端的习惯

- 协议是「NUL 结尾 JSON、一问一答」，请求与应答靠**顺序**配对、没有请求 id。
  所以「不看回包」不能只在客户端做：服务端也必须**不写**，否则那条应答会留在管道里，
  被下一条请求读成自己的应答——候选词/上屏文本串位，且完全不报错。
- 登记方式只有一处：`IpcCommand::is_one_way()`。服务端 `handle_connection` 依它跳过
  写回包；客户端只能通过 `IpcClient::send_no_reply()` 发这类命令（内部
  `debug_assert` 校验，防止误用）。
- 与此相对，`send_oneway()` 是「写 + 把回包读掉丢弃」，用于 `FocusIn` / `EndSession`
  这类只关心成没成的命令。名字不准确但保留（改名字要动 7 个调用点，收益不值），
  文档里写清区别。
- 新增单向命令的检查清单：① `is_one_way()` 登记；② 服务端确认不回包；③ 客户端改用
  `send_no_reply`；④ 更新 `only_position_update_is_one_way` 单测。

## 2026-10-23 用户配置只写差异，且绝不覆盖用户的其它内容

- `xime.custom.yaml` 是**用户覆盖层**（文档：`xime.yaml` 随升级覆盖，自定义只写 custom）。
  因此保存必须满足三条：
  1. **只写差异**：以「内置 + 系统级」为基线做树级 diff，改回默认就把键删掉；
  2. **保留未知键**：只摘掉我们结构体认识的顶层键，其余（`keyboard:`、`metadata:`…）
     原样保留——按结构体整份序列化会静默吃掉这些段；
  3. **可逆**：每次写前留 `.bak`；第一次改写「用户自己写的文件」前留 `.orig`。
- 加载侧配套：三层按 **YAML 树**深合并（内置 → 系统 → 用户）。不能按结构体字段替换，
  否则用户只写 `style.font_size` 会把 `style` 的其它字段打回硬编码默认，
  系统级配置也会被用户的局部覆盖连坐。
- 判断「文件是不是程序生成的」只看文件头标记 `# xime-user-config`：没有标记 =
  用户自己放的（例如方案包里带的），必须留 `.orig` 才能「恢复为用户提供的版本」。
- 已知取舍：YAML 树合并**不保留注释**（用户文件里的注释会在程序保存时丢失）。
  这是"结构化读写"的固有代价；需要保留注释就只能放弃程序内保存。

## 2026-10-23 `style.candidate_count` 是「显示数量」，必须同步 rime 的 page_size

- 候选来自 librime 的**一页**（`menu/page_size`）。`candidate_count` 只是"最多显示几个"，
  所以它永远受 page_size 压制：想显示 7 个，page_size 必须 ≥ 7，否则候选栏永远只有 5 个，
  用户看到的就是"设置不生效"。
- 因此把 `style.candidate_count` 视为**派生源**：服务端在部署前把
  `patch.menu.page_size` 写进 `default.custom.yaml`（只改这一个键、保留其它 patch），
  再由 `ui/model.rs` 按 `candidate_count` 截断显示。两层都要，缺一不可
  （page_size 不够 → 拉不到；显示不截断 → 超出用户设置）。
- 这类"设置项在 UI 里有、渲染端没读"的问题，排查顺序固定：先 grep 使用点，
  再确认默认值来源。`corner_radius` 就是典型：UI 一直写，`paint.rs` 一直写死。

## 2026-10-23 `default.custom.yaml` 是 Xime 固定配置；候选数量只能走默认层

- 契约（与 Android 侧一致）：`default.custom.yaml` 由 Xime 生成/同步，
  文件头写明"请勿在此手工调整"，部署时 patch 到 `default.yaml`。
  所以 `menu.page_size` 这类全局候选参数写这里，**不要**给每个方案生成
  `<schema>.custom.yaml`（会在用户 rime 目录里堆出一堆机器生成文件，卸载时也说不清归属）。
- 代价与约束：`menu/page_size` 是**方案级**配置，方案包里写死的值会压过默认层。
  约定是"方案不要写 page_size，交给 xime 管"；真遇到写死的，服务端在部署后
  用 `warn!` 点名，而不是悄悄去改别人的方案文件。
- 选字键上限 10（1–9 + 0）：`CandidateModel.selkeys` 固定 10 个，
  显示数量、`page_size`、设置页滑杆三处上限对齐，避免出现"显示了但没有键可选"。

## 2026-10-23 用户可见的通知必须有统一入口、去重与限流

- 系统通知是**用户可见的副作用**，不能像日志那样随手调：
  同一件事常被多条路径触发（设置页 + 服务端），重活时又会一次刷好几条。
  如果不去重，用户会以为出了很多次错。
- 规则：同一内容 10 秒内只弹一次；10 秒内最多 3 条；被挡掉的都留日志
  （去重 `debug`、限流 `warn`）。真正弹出时 `info` 记一条，便于对日志。
- 实现：`winxime-server/src/notify.rs` 是唯一入口，`toast::show_toast` 只允许它调用；
  `Throttle` 用注入的 `Instant` 判定，所以规则本身可单测（不依赖系统通知能力和时间流逝）。
- 通知文案面向普通用户：说"发生了什么 + 下一步"，不写内部术语、不带错误码；
  详细的失败原因留在 `server.log`。

## 2026-10-23 librime 插件只能落在 `librime/plugins/`（用联接，不改源码）

- 上游没有"树外插件"通道：`file(GLOB plugins/*)` + `add_subdirectory` +
  `PARENT_SCOPE` 变量合并，决定了插件必须是 librime 的子目录。官方
  `action-install-plugins-windows.bat` 也是 `git clone ... plugins\<name>`。
- 「librime 目录只读」约束的是**源码/历史**：`librime/build`、`librime/dist` 一直是
  构建产物所在地。插件同理属于构建输入，所以用**目录联接**指向仓库外的 clone，
  源码不进 librime，`git status` 保持干净，删联接即可回退。
- 因此 `rebuild.ps1` / `msi-build.ps1` 增加了插件在位检查：缺插件不会编译失败，
  但会**静默**产出没有 lua 的 `rime.dll`，必须提前提示。

## 2026-10-26 内置计算器：`=` 前缀、模式即缓冲、动态让位

- **为什么是 `=`**：rime 社区计算器（雾凇、白霜等）惯用 `=` 前缀；ASCII 可打、
  与字母编码不冲突、宿主零改动。代价是中文态直接打 `＝` 要先退出计算器——
  这是所有 `=` 前缀计算器的共同取舍，接受。方案自己把 `=` 用作编码字符/触发前缀/
  recognizer 规则/key_binder 无条件绑定时，内置自动让位（见下），所以不会抢方案功能。
- **模式即缓冲**：`Mutex<Option<String>>`，**没有独立开关**。这不是省一个 bool：
  结构上消灭「模式开着却忘了关」——2026-10-01 那次「输入法接管键盘、连中文都打不出来」
  的根因就是模式独立于输入状态存在。任何「开始打字」的键（字母/未知键）都先清缓冲、
  再把键交回正常流程；上屏、退格删空前缀、Esc 也退出。红线条目逐条满足。
- **组词串的 `composing` 必须由 server 补**：宿主 TSF 的 `RimeOutput::from_response`
  只读 `status.composing` 决定开/关 `ITfComposition`；计算器不经过 rime，
  `eng.is_composing()` 恒 false。因此计算器回包统一用 `calculator_status()`
  把 `composing` 置 true，否则就是「候选栏有结果、光标处却没有算式」。
  这是本次实现最容易漏、且只靠单测发现不了的一处（要读宿主代码才知道）。
- **候选 label 留空，不画选字键**：计算器模式下数字是往算式里输入，画「1.」会
  误导用户按 1。为此让 `CandidateModel` 尊重 IPC `labels`：`labels` 为空 vec 时
  沿用 rime 的 1–9 + 0（向后兼容），非空时按项取首字符、空串映射 0；绘制层以
  `selkey == 0` 表示「不占宽也不画」。
- **让位检测只认四类明确占用，且按方案 id 记忆**：`calculator.trigger` 以触发字符
  开头 / `recognizer.patterns` 有 `^=` / `key_binder` 无条件 `accept: equal` /
  `speller.alphabet` 含 `=`。不做模糊猜测（不像「出现过 `=` 就让位」那样把方案里
  普通 punctuator 的 `＝` 也算进去）；`SelectSchema` / `ReloadConfig` 使缓存失效。
  moqi 是 `V` 触发 + uppercase recognizer，因此两套计算器可同时可用。
- **上屏键只在有结果时动作**：空格 / 回车 / `=` 遇到空算式 = 收掉组词串退出；
  遇到未成形（结尾是运算符、括号未配平）或有错的算式 = **保持打开**、不动缓冲。
  第一版是「没有结果就退出并放行」，放行会让宿主在旧组词串还开着时收到空格/回车，
  既可能把已输入的数字静默丢掉，又会留下没人收的 composition。裸数字（`5`）算
  有效结果，`=` `5` 空格上屏 5——避免「明明输入了、按空格却什么也没发生」。
- **求值器选 `fasteval2` 2.1**：MIT、零运行期依赖、纯 f64（`7/2 = 3.5`）；
  `ez_eval` 每次一个 Slab——计算器是逐键求值、表达式很短，不值得上编译复用。
  领域语义（没输完、括号未配平、除零、显示几位小数）留在 `calculator.rs`，
  且**上屏文本与显示文本同源**。否掉 `evalexpr`（AGPL + 整数除法）与手写解析器
  （优先级/一元负号/`12.`/`.5`/`1/0` 的边界不值得重造）。
- **不做点选上屏**：通用「点候选上屏」是独立功能点（`IpcCommand::SelectCandidate`
  早已存在但 TSF 从未调用）；B1 用空格/回车/`=` 上屏已满足「候选栏出结果」。
- **不改宿主**：计算器状态与按键判定全在 server（与 `paste.rs` 同一模式），
  TSF 不需要知道它存在；后续若要英文态也能算，再给 IPC `Status` 加标志，
  不在本期为一个便捷功能给英文打字热路径加往返。

## 2026-10-26 TSF 与引擎对账：被拒回包只在「明确失配」时收 composition

- 宿主 TSF 的 composition 是 rime 状态的**显示镜像**。`success=false` 只表示「这键不归
  输入法、键要交还应用」，**本身不代表**引擎没有组词。原先只在 `success=true` 时处理
  回包，于是「引擎已退出/清空、宿主还挂着」的失配会一直留在屏幕上——计算器按方向键
  退出时那条「=1+2」就是一例。
- 对账判据必须同时满足：key-down（`!is_up`）、回包带 status、`status.composing=false`、
  本地 `is_composing()==true`。缺任何一条都不收：
  - 抬起事件不参与——很多键的 key-up 都会被引擎拒绝，按它们收 composition 会抹掉
    刚画出的内容（计算器激活时尤其明显：每个松键都会触发一次）；
  - 无 status 不判——`RimeOutput::from_response` 在无 status 时把 `composing` 默认成
    `false`，拿默认值当证据会把「正常组词中被拒的键」误判成失配，导致显示与 rime
    内部状态脱节（rime 还留着编码，宿主却把组词串收了）。
- **只修宿主、不改协议**：服务端本来就为每个按键回包带 status，缺的是宿主对「被拒 +
  不在组词」这一组合的解释。这条规则对计算器之外的失配（服务重启、会话被重建）
  同样生效，不是为某个功能开的特例。
- 判定抽成纯函数 `rejected_key_ends_composition(...)` 并用单测钉住四个门条件，
  避免以后为了「顺手收一下」把 key-up 或无 status 的情况放进来。

## 2026-10-26 日志初始化不得成为宿主启动的前置条件；Agent 终端不是运行环境

- **事故**：`tracing-appender` 的便捷构造 `rolling::never()` 内部是
  `expect("initializing rolling file appender failed")`。数据根日志文件建不出来时，
  server / setup / TSF 会在**日志系统就绪之前** panic；GUI 进程没有 stderr，
  于是外部只看到「进程没起来、日志一行没有」。本次在 Agent 文件沙箱里就踩中了，
  且 TSF 的 `DllRegisterServer` 是在 `extern` 边界内 panic，直接
  `panic in a function that cannot unwind` → abort。
- **规则**：日志是**诊断设施**，不能决定宿主能不能启动。统一用可失败构造
  （`RollingFileAppender::builder().build()`）+ 降级链：
  数据根 `logs/` → `%TEMP%/<config>/logs` → 仅 stderr；每次降级都往 stderr
  打出**路径 + 错误 + pid/user/APPDATA**。`xime-config` 一处实现，server/setup/tsf 共用。
- ~~**Agent/DSH 的终端可能带文件沙箱（workspace-write）**：编译能过，但 server 写
  `%APPDATA%\Xime` 一律 `拒绝访问`。因此 `rebuild.ps1` 先探测 `%APPDATA%` 可写。~~
  **更正（2026-10-26 晚）**：真正原因是**工作区目录的 Low 完整性标签**被 exe 继承，
  进程以 Low IL 启动、写不了 `%APPDATA%`；终端本身不一定有沙箱。`rebuild.ps1` 的
  APPDATA 探针在 shell 里跑，探不出「exe 是 Low」这种情况——真正的兜底是
  `msix-bundle.ps1` 注册后把 exe 抬回 Medium（见「Low 完整性标签」条）。
- **rebuild 的最后一步必须可诊断**：`Start-Process` 用 `-PassThru`，进程立刻退出时打印
  退出码（`0x…`）；`0xC0000409`/`0xC0000135`/`101` 分别对应 abort / loader / panic，
  一眼能分流，不用再靠猜。
- **运行与构建分离**：Agent 终端负责编辑/构建/测试；**运行输入法（以及任何需要写
  `%APPDATA%` 的验证）由用户在非沙箱终端或资源管理器执行**，与「禁止 Agent 自己运行
  程序」的既有规矩一致。

## 2026-10-26 计算器候选区：结果 + 原式，点选走自注入通道

- **候选区必须实时有东西**：初版只在「算式完整」时才弹候选，普通用户不知道空格能上屏。
  现在从算式的第一个字符起就持续显示，运算符键也不再 hide/show（顺带消掉了闪烁）。
- **两条候选的语义**：结果（默认高亮；空格/回车/`=` 上屏）与原式（鼠标点击上屏）。
  结果与原式相同（裸数字）只留一条；未成形只显示原式、不画高亮；错误提示不可点。
  用户要的是「能选择」，不是「只有一条结果」。
- **为什么不用 1/2 选、也不改方向键**：计算器里数字键是算式输入，用它们当选项键会打断
  输入；方向键是用户的光标移动能力（2026-10-01 红线），计算器里保持「方向键=退出并
  交给正常流程」。选择用**鼠标点**——用户明确选的 C 方案，也是通用点选的第一步。
- **点选不改宿主**：复用剪贴板面板的 F24 自注入通道（`paste::request_commit`）：
  server 回 commit，宿主替换 composition 并收起候选栏。不需要新 IPC，也不需要 TSF
  知道计算器存在。
- **候选顺序即契约**：`COMMITTABLE`（`Vec<Option<String>>`）与 `CandidateInfo` 由
  `build_candidates` 同一处生成、同步写入；UI 点第 i 条只提交 `COMMITTABLE[i]`，
  错误提示写 `None`，避免把提示文本当内容上屏。
- **命中几何必须与绘制同源**：`layout::candidate_item_at` 用与 `paint.rs` 完全相同的
  MARGIN/COL_SPACING/ROW_SPACING/换行递推，窗口坐标统一减 `BLUR_RADIUS`；单测钉住
  三行两列的命中和间距/面板区不命中。
- **通用点选当时未接**：rime 候选的点击涉及选词/翻页/悬停/学习，当时只拦
  `calculator::is_active()` 的点击，普通候选无动作。→ **2026-10-26 后续已接**
  （见「通用候选点选」条）。
- **结果高亮按主题**：保留选中高亮（用户确认需要），颜色继续用配置的
  `highlight_bg/fg`，不写死。

## 2026-10-26 计算器方向键：按布局取轴，另一根轴仍然退出

- **规则**：横向候选（`style.horizontal = true`）用 `←/→` 在结果/原式间切换；
  纵向候选用 `↑/↓`。**另一根轴保持原语义**（退出计算器、把键交给正常流程），
  Esc / 字母 / 退格删空也退出。这样既符合两种布局各自的直觉，也没有把整组方向键
  都拿走（2026-10-01 红线：移动光标是用户基本能力）。
- **只在「≥2 条可上屏候选」时启用切换**：裸数字（结果=原式）、未成形（只有原式）、
  错误（只有原式可上屏）时方向键照旧退出，避免「按了没反应」的死键。
- **选中重置为结果**：任何输入/退格都回到默认结果，避免「上一步选了原式，又打了一个
  数字，空格却上屏旧原式」；空格/回车/`=` 上屏的是**当前高亮项**。
- **key-up 不能落到普通路径**：普通路径在「引擎不在组词」时会 `window.hide()`，
  计算器每个松键都会把候选栏收掉（实机表现「只闪一下」）。激活期间的 key-up 直接回
  被拒应答，既不调度编辑会话也不 hide。
- **点选与选中并存**：点击提交被点的那条（不需要先改选中态）；键盘选择只影响空格/
  回车/`=` 上屏哪一条。两条路径共用 `COMMITTABLE`，不会出现「看到的和上屏的不一致」。

## 2026-10-26 候选 hover 的视觉规则（启用在计算器，后推广到全部候选）

> 状态：通用点选已接，`calculator::is_active()` 门控已去掉，hover/手型现在对所有候选生效；
> 下面「只在计算器启用」的段落是当时的分期理由，视觉规则仍然有效。

- **只在计算器（`calculator::is_active()`）启用**：普通 rime 候选的点击还没接，hover
  会暗示「可点」却点不动。等通用点选做完，再把 hover 推广到普通候选。
- **两种状态视觉必须区分**：选中 = 主题实心高亮（`highlight_bg/fg`）；悬停 = 同色
  **18% 透明**的圆角底，另配手型光标。悬停不叠加在选中项上（避免双层色块）。
- **状态放在模型里**：`CandidateModel.hovered: Option<usize>`，`WM_MOUSEMOVE` 命中后
  只改它并重绘，不重建候选（键路径仍由 `WM_UPDATE_CANDIDATE` 整份替换模型，悬停自然
  失效——手在键盘上时不需要 hover）。

## 2026-10-26 通用候选点选：载荷是「下标」，交给 rime 选中

- **不提交候选文本**：文本提交会绕过 rime——不学习词频，词组/联想候选的语义也会丢。
  点击普通候选只登记**下标**，由 server 调 `eng.select_candidate(index)`，再把 rime
  产出的 commit 回给宿主。计算器没有 rime 组词串，仍走文本提交（由 `is_active()` 分流）。
- **同一 F24 通道两种载荷，必须互斥**：登记文本就清下标、登记下标就清文本；两种都带
  1.5s TTL。否则迟到的旧载荷会截胡下一次点击（例如面板上屏后 1.5s 内点候选）。
- **只点当前页**：候选栏没有翻页按钮，翻页仍走键盘；显示的下标与 rime 当前页一致，
  不涉及跨页偏移。
- **hover 门控取消**：通用点选落地后，「能点」的暗示与真实行为一致，`CandidateModel
  .hovered` 对全部候选生效；手型光标同一判断。
- **失效候选不假装成功**：`select_candidate` 返回 false 时宿主收到 `success:false`，
  不提交任何内容（候选已在两次绘制之间失效的边界情况）；日志留 `select result: false`。

## 2026-10-26 开发目录的 Low 完整性标签会把 exe 连带降为 Low IL

- **机制**：NTFS 目录的 mandatory label 会被**新建/复制的可执行文件继承**；从 Low 镜像
  启动的进程是 **Low IL**（即使父进程是 High）。Low 进程能读 `%APPDATA%`，但
  **写不了**（Medium 标签），于是日志、`.registry.yaml`、用户词典全部「拒绝访问」，
  `DllRegisterServer` 写 HKLM 也会失败——表现和「终端沙箱」几乎一样，极易误判。
- **排查顺序**：先 `icacls <exe>` 看 `Mandatory Label`，再看进程 token 的
  `TokenIntegrityLevel`（Low=4096 / Medium=8192 / High=12288），**最后**才怀疑终端或
  杀软。本次的 `D:\project\XimeYao` 就带着 Low `(OI)(CI)(NW)`，所有构建产物全中。
- **开发布局的兜底**：`msix-bundle.ps1` 在 `Add-AppxPackage -Register` **之后**把
  `winxime-server.exe`、`winxime-setup.exe`、`winxime-tsf-register.exe` 用
  `icacls /setintegritylevel Medium` 抬回去——松散文件注册会给包目录重新打 Low，
  所以顺序必须是「注册之后」而不是「复制之后」。
- **真实安装不受影响**：Program Files / MSIX 激活的 exe 不带开发目录的标签；这是
  开发布局专属坑。
- **没有直接改工作区根目录的标签**：那可能是 DSH/工具设置的隔离，属于用户环境决策；
  脚本只兜底 staged exe。`cargo run` 的 debug exe 仍是 Low，需要时单独抬。
- **日志降级仍是第一道保险**：即便再遇到 Low/权限问题，`xime-config` 的降级链会把原因
  打到 stderr（或 TEMP），而不是 panic。

## 2026-10-26 B2 自动识别原型：影子缓冲 + 回放，先验证再转正

- **为什么先做原型/开关**：「吞掉数字、非算式再补发」是本项目风险最高的交互（可能丢键），
  默认必须关闭。原型用 `%APPDATA%\xime\auto_detect.flag`（或环境变量）启用，启动时读一次。
- **回放路线（不改宿主）**：F24 提交暂存数字 + `SendInput` 重新注入当前键。可打印字符用
  `VkKeyScanW` 反查 VK 与 Shift（布局相关），控制键/方向键单独映射。**代价**是编辑会话
  是异步的：当前键的「结束影子组词串」响应、F24 提交、注入键三者顺序需要实机验证。
- **`=` 在影子里 = 结束输入**：用户打完数字按 `=` 的期待是「算一下」，所以把已有数字
  当完整算式接管，而不是当成标点回放。
- **失败兜底优先保数字**：F24 失败就在当前回包里提交数字（当前键保不住，提示重按）；
  数字已提交但键注入失败则提示重按，不重复提交。
- **已知缺口**：`FocusOut` 丢暂存数字、Ctrl/Alt 回放依赖物理修饰键、数字输入行为改变。
  转正前必须解决「失焦/超时」的提交策略；若回放时序无法稳定，则退回「只保留 `=` 模式」
  或改宿主协议（先 commit 再继续处理当前键），不在原型上硬撑。
- **评估标准**：`12a`/`12空格`/`12,`/`12退格`/`12Esc` 不丢不重不乱序；`12+34` 正常出结果；
  任一场景失败即视为 no-go，不进入正式实现。
- **验证结果（2026-10-26 17:50）**：关键序列实机通过——`12+`（主键盘/小键盘）都触发
  `识别为算式`；`12` + 空格/回车/逗号/Ctrl+C 的 2 字回放成功；退格/Esc 正常。小键盘
  数字原先不能作为影子起点，已修。结论 **go**，但只以「**默认关闭、用户手动开启**」
  的正式形态转正。
- **转正前置（硬条件）**：
  1. 失焦/超时不能丢数字——优先 commit-on-blur（需确认 TSF 的 FocusOut 回包能否带
     commit），否则用空闲超时提交（并接受「慢速输入可能被拆开」的取舍）；
  2. Ctrl/Alt 回放依赖物理修饰键，需要更稳的方案或明确的限制说明；
  3. 开关进 `xime.yaml`（默认 false），设置页后续再接；
  4. 数字输入行为改变必须在文档/设置里说清楚，默认不打扰普通用户。
  以上任一不满足则不转正，保留 `=` 模式。

## 2026-10-26 B2 转正：默认关，失焦提交走旧 context，空闲 2.5s 兜底

> 2026-10-26 19:xx 用户实测后明确要求「默认就开」；本节「默认关闭」已由后面的
> 「B2 默认开启」条取代，其余机制（失焦/空闲/去重）仍然有效。

- **默认关闭**：`calculator.auto_detect` 默认 false。自动识别会改变所有裸数字的输入
  行为，只能由用户显式开启；开关读原始 `xime.custom.yaml`，不扩展 `xime-config`
  的 typed struct（XimeYao CI 用 upstream，字段不一致会编译失败）。
- **失焦必须由宿主提交**：server 无法在失焦后往旧窗口写文字（F24 会去新焦点）。
  所以 `FocusOut` 改成同步请求，server 把影子数字放进回包；TSF 用
  `pdimprevfocus.GetTop()` 在**旧 context** 上排编辑会话提交。`XimeEditSession`
  因此必须能指定 `target_context`，不能无条件 `thread_mgr.GetFocus()`。
- **顺序**：先同步取回 commit、再排编辑会话；排上就不 `abort_composition`（旧组词串
  由提交会话收尾），排不上才 abort。反过来会先把带数字的组词串收掉，数字就丢了。
- **空闲 2.5s 兜底**：只覆盖「打完数字既不按键也不切窗口」；用 F24 自动上屏。这是
  取舍：打字慢的人在数字中间停超过 2.5s 会被拆开（之后按运算符不再进计算器）。
  真正的退出仍优先靠非算式键回放 / 失焦提交。
- **注册责任**：server 跑 Medium，不能写 HKLM；TSF 的 DLL 复制/注册由
  `rebuild.ps1` Step 3b 以管理员显式执行，`winxime-tsf-register.exe` 抬到 High。
- **风险**：旧 context 可能已断开，`RequestEditSession` 失败时数字会丢（日志留痕）；
  失焦同步 IPC 最坏等 1 个 QUICK_TIMEOUT；空闲计时与用户按键的边界可能拆开一组数字。
  这些在默认关闭的前提下可接受，后续可换「宿主协议级 flush」。
- **失焦 flush 必须幂等**：TSF 在 `OnSetFocus` 之前就会 `OnCompositionTerminated`，
  且组词串文本通常**原样留在文档**。这时再插一遍 commit 就是两份数字（实机已复现）。
  因此：
  - `OnSetFocus` 只在 composition 仍存在时排 flush；
  - flush 会话在 `DoEditSession` 里发现 composition 已终止时跳过提交；
  - server 仍然取走影子缓冲（幂等由宿主侧保证，server 不重复返回同一串）。
  代价是「终止时文本被宿主清掉」的极端情况会丢数字——日志可辨，默认关闭可控。
  以后要彻底严谨，应在旧 context 里读回组词串文本再决定是否提交。
- **验收（2026-10-26 18:14）**：失焦后只剩一份 `12`（TSF `flush skipped`），空闲
  2.5s 一份，`12+` 正常接管；默认关闭的正式形态通过。

## 2026-10-26 B2 默认开启（用户确认）

- **默认值改为开启**：`calculator.auto_detect` 缺省、类型不对、甚至配置文件不存在
  都按开启；只有显式 `auto_detect: false` 才关。
- **理由**：用户在实机上确认 `12+5`/小键盘路径、失焦提交、空闲提交都正常，并明确
  要求「默认就开」。自动识别从此是正式默认行为，不再是实验开关。
- **已知代价**（用户已接受）：所有裸数字先进影子缓冲，文档里会短暂出现下划线组串，
  直到运算符/空格/字母/失焦；Esc 放弃。失焦由旧 context 提交兜底，空闲 2.5s 提交。
- **回滚**：`xime.custom.yaml` 写 `calculator: { auto_detect: false }` 即恢复纯数字输入；
  用户当前配置已写 `true`（备份 `xime.custom.yaml.bak-20261026`）。
- **旧决策的关系**：本节取代「B2 转正」条里的「默认关闭」；失焦/空闲/去重设计不变。

## 2026-10-27 设置页方案列表：后台快照 + 冲突预检短路

- **安装/卸载后的重扫不能在 UI 线程**：`get_schema_list()` 要逐 `*.schema.yaml`
  读盘解析，装完一个包后正好在消息循环里跑，表现为设置窗口卡一下。改成后台线程
  算 `SchemaSnapshot`，UI 下一次 poll 一次性替换；`schema_loaded` 的语义仍是「已有
  一份可用列表」，不阻塞页面。
- **冲突预检不再无条件递归扫**：注册表已有 `builtin` 时跳过
  `refresh_builtin_package()`；只有首次运行/没有 builtin 时才扫。这样「安装中…」
  能在点击后立刻出现。
- **`RimeSyncNow` 保持后台**：同步是 DBus + 快照导出，不能进 UI 线程；已有
  `start_sync`/`poll_sync` 机制，本次审计确认无需改。
- **命中与绘制同源**：hover 命中复用 `layout::candidate_item_at`，与点击、绘制共用
  同一套几何；不会出现「高亮了一个格子、点到的却是另一个」。

## 2026-10-27 方案来源、内置清理与导入

- **builtin = 安装包 seed**：只认 `install/data` + `install/user-data`；历史/用户手放文件
  归 `local`，不删除；`.custom.yaml.bak` 等配置备份不进入任何包清单。
- **清理内置**：先切换并部署剩余非内置方案，再删文件并写 `.builtin-removed`；marker
  让 server 不再注入 seed，恢复时清除。
- **坏包不能先删旧方案**：安装冲突确认改为先 `validate_package_archive()`，通过后才
  卸载旧包；解压根自动下钻单层/多层同名目录。
- **导入方案**：本地包/URL/拖入/剪贴板统一落到 `market/<名称>/`，走正常安装与来源隔离；
  名称面向用户，允许中文/空格，冲突不覆盖。
- **切换通知**：未部署方案先提示「正在部署，请等待」，ReloadConfig 后重试选中；只有
  重试仍失败才报错，避免把引擎异步重建误报成失败。
- **文件对话框后台化**：`rfd` 不能在 UI 线程同步打开大目录，否则整窗卡死；移到后台线程
  并轮询结果。
- **schema_list 写入**：已有 `patch` 时插入同一 patch，禁止重复顶层 `patch`；否则
  librime 只取第一个 patch，列表丢失→无 build→全部「未启用」。

## 2026-10-27 上游决定：librime 默认方案不分发

- cangjie5 / luna_pinyin / essay.txt 是 librime 内部默认方案，上游明确要求**完全屏蔽**，不作为内置 seed 分发或注入。
- 因此 `builtin-extra/` 不进入仓库/安装包；`msix-bundle.ps1` 与 `msi-build.ps1` 只复制 rime-wubi。
- `data/` 继续不分发；旧用户数据里已有的 cangjie/luna 文件留在本地方案，不主动删除。

## 2026-10-27 托盘 owner 与 F 键/自动识别收尾

- **托盘只由 server 持有，TIP 只上报 owner**：每个 TIP 实例带 session id；非 owner
  的 Hide 忽略，避免后台实例的 Deactivate 藏掉前台图标。
- **1.5s 延迟隐藏**：Chrome 输入框/页面切换会短暂 Deactivate→Activate，必须让
  Show 取消 Hide；真正切到其他输入法产品才隐藏。
- **旧 TSF 的 session_id=0 必须忽略**：宿主进程里已加载的旧 DLL 会把 owner 抢成 0，
  导致新实例失去控制；兼容枚举位置保留命令，但服务端不再接受它的显隐。
- **F1–F23 不进 rime**：`vk_to_xk` 的兜底会把 F2 当字母 q；直接交还宿主。
  **F24 例外**：它是 `request_commit()` 的 paste trigger（0x87），不能被
  F 键映射覆盖，否则空闲/失焦自动上屏失效。
- **数字后 Enter 用当前回包提交**：不注入 Enter；注入路径既不稳又会误报
  “该按键无法重放”。
