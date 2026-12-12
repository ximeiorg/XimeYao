# 依赖仓更名 libximecore → libimedesktop（`D-018`）

- 日期：2026-12-12
- 范围：`Cargo.toml`（8 个 git 依赖）、`Cargo.lock`（9 行 source）、本地 `.cargo/config.toml` 的 `[patch]`、`rebuild.ps1` / `msi-build.ps1` / `msix-bundle.ps1`（lua 插件目录探测与命名）、`README.md` / `AGENTS.md` / `TEAM.md`（只读目录名）。
- 不改：任何 Rust 源码、上游仓库内容、旧克隆目录。rev 保持 `a4bf08a`（只换门址不换版本）。

## 1. 事实核对

| 项 | 结果 |
| --- | --- |
| 新仓 `git ls-remote --heads` | `698b9a5 refs/heads/main`（无 tag） |
| 旧 rev `a4bf08a` 是否在新仓历史里 | `git cat-file -t a4bf08a…` → `commit`（历史连续，是改名不是新仓） |
| 旧 rev 与新仓 `main` 的差异 | 30 个文件、+2477/−304；关键为 `xime-rime` 新增 `libxime` 后端与 `key` 模块、`xime-config` 新增 `schema_dict`——与"只换门址"无关，故不跟着升 rev |
| 8 个依赖包名在新仓的目录 | `crates/{librime,librime-sys2,xime-config,xime-rime,xime-plugin,xime-infer,xime-speech-service,xime-setup}`，`xime-setup` 的包名仍是 `xime-setup-lib`（8/8 全部对得上） |
| 本地旧克隆状态 | `37b24bd`，工作区干净，`crates/` 里**没有** `xime-infer` / `xime-speech-service`，也认不出 `a4bf08a`——带着旧 `[patch]` 构建等于在编一份更早的代码 |

## 2. 证据

| 平台 | 命令或步骤 | 实际输出 | 覆盖范围 |
| --- | --- | --- | --- |
| Windows 11 / Rust stable | `git ls-remote --heads https://github.com/ximeiorg/libimedesktop.git` | `698b9a5… refs/heads/main`；`--tags` 为空 | 新仓可达、无 tag |
| 同上 | 新克隆内 `git cat-file -t a4bf08a55365a29d63d7c051372c36f23b3c0133` | `commit` | 旧 rev 在新仓可取，改名而非重建 |
| 同上 | `cargo metadata --no-deps` | 退出码 0；8 个依赖 `source` 全为 `git+https://github.com/ximeiorg/libimedesktop.git?rev=a4bf08a…` | 依赖地址已切换 |
| 同上 | 移开 `[patch]` 后 `cargo update -p librime -p librime-sys2 -p xime-config -p xime-rime -p xime-setup-lib -p xime-plugin -p xime-infer -p xime-speech-service` | 退出码 0；日志逐条 `Removing … libximecore.git?rev=a4bf08a…` / `Adding … libimedesktop.git?rev=a4bf08a…` | 锁文件重指到新仓 |
| 同上 | `git diff -U0 Cargo.lock` 过滤掉 URL 行 | 剩余变更 0 行（`cargo update` 顺手把 `os_pipe` 的 `windows-sys` 由 0.101.0 降到 0.48.0、`winapi-util` 由 0.61.2 降到 0.48.0，已手工回退） | 锁文件 diff 只有门址，无版本噪声 |
| 同上 | `Select-String Cargo.lock` 计数 | `libximecore` 0、`libimedesktop` 9、`path+file` 0 | 无旧地址残留、锁里无本地路径 |
| 同上 | `cargo metadata --offline --format-version 1` | 仅报 `failed to download aead v0.6.1`（缓存缺包），**无** `lock file needs update` | 手工回退的两处 `windows-sys` 边被解析器接受 |
| 同上 | `node scripts/doccheck.mjs` / `node scripts/refcheck.mjs` | `doccheck: 通过` / `refcheck: 通过` | 文档结构与引用 |
| 同上 | 按 UTF-8 解码后 `[Language.Parser]::ParseInput` 解析三个 `.ps1` | 解析错误 0 / 0 / 0 | 脚本改动语法有效 |
| 同上 | 新克隆 `git submodule update --init --depth 1 librime` | `Submodule path 'librime': checked out 'd71168e…'`，44 个条目 | 新克隆的 librime 子模块与 `d71168e` 一致 |
| 同上 | `cargo build -p librime-sys2`（新克隆作 `[patch]` 目标） | 先卡 `Error: Boost not found!`、再卡 `deps/glog` 无 `CMakeLists.txt`；补 Boost 1.89 + `git submodule update --init --depth 1`（librime 的 6 个 deps 子模块）后 **退出码 0** | 新克隆的两步必要准备（见遗留） |
| 同上 | `cargo build --quiet` / `cargo test --workspace` / `cargo clippy --workspace --all-targets` | 依次 **0 / 205 passed（1 ignored）/ 0 lint（本仓）** | 依赖切换后端到端可用 |
| 同上 | 带 `[patch]` 跑任意 cargo 后看 `git diff Cargo.lock` | 9 行 `source` **被整行删除**（git source 变成 path），与仓库既有记录一致；已按「移开 `[patch]` → `cargo update -p …` → 移回」复原，脚本里的 `cargo metadata` 也加了 `--frozen` 防止再犯 | 锁文件必须在移开 `[patch]` 时生成 |

## 3. 风险点（本轮唯一真坑）

`[patch."<url>"]` 的 key 必须与 `Cargo.toml` 里的 git URL **逐字一致**。只改 `Cargo.toml`、不改 patch key（或反过来）时，cargo 认为 patch 未使用，**不报错、不警告**地回落到远端仓库——本地编的和 CI 编的不是同一份代码，且完全静默。因此本轮把两处放在同一次改动里，并在 `.cargo/config.toml` 顶部写明这条约束。

## 4. 遗留

- 新克隆的必要两步：① `git submodule update --init --depth 1 librime`（子模块 `d71168e`）——Cargo 的 git 依赖**不会**初始化子模块，所以这个仓必须用本地 `[patch]` 指向一个已 init 子模块的克隆；② `librime` 自己还有 6 个 deps 子模块（glog / googletest / leveldb / marisa-trie / opencc / yaml-cpp），要 `git -C librime submodule update --init --depth 1`；③ Boost 1.89 源码要放在 `librime\deps\boost-1.89.0`（`build.rs` 认 `deps\boost-1.89.0\boost` 这个路径）。
- **锁文件纪律**：带 `[patch]` 跑任何 cargo 命令都会把 `Cargo.lock` 里的 9 行 git `source` 抹成 path。本次已按「移开 patch → `cargo update -p …` → 移回 patch」走了一遍，并在移回后没有再跑 cargo；提交前请勿在带 patch 的状态下跑 cargo。
- `msi-build.ps1` 里 `$librimeRoot` 从未定义（`Join-Path` 收 `$null` → 只会打一条 `rime.dll not found at` 警告，MSI 最终不带 `rime.dll`）。与改名无关的历史缺陷，未擅自改，已登记待用户决定。
- 上游 `main` 已到 `698b9a5`（`xime-rime` 的 `libxime` 后端 + `key` 模块）。升 rev 是独立一件事，需另开功能点。
