# immortalwrt-actions

[![Build ImmortalWrt](https://github.com/QC3284/immortalwrt-actions/actions/workflows/Build-immortalwrt.yml/badge.svg)](https://github.com/QC3284/immortalwrt-actions/actions/workflows/Build-immortalwrt.yml)
[![Build ImmortalWrt Single](https://github.com/QC3284/immortalwrt-actions/actions/workflows/Build-immortalwrt-single.yml/badge.svg)](https://github.com/QC3284/immortalwrt-actions/actions/workflows/Build-immortalwrt-single.yml)
[![Validate](https://github.com/QC3284/immortalwrt-actions/actions/workflows/Validate.yml/badge.svg)](https://github.com/QC3284/immortalwrt-actions/actions/workflows/Validate.yml)

> [English](README_EN.md)

基于 GitHub Actions 的 OpenWrt 系固件持续集成项目，支持多设备矩阵并行编译、源码变更自动检测、编译失败诊断报告、固件校验、首次启动自动配置（LAN IP / SSH 切换 / 软件源替换）等功能。

> [!NOTE]
> 本仓库只维护 **ImmortalWrt** 编译流程。原 LEDE / OpenWrt / X-Wrt 三个已停更的工作流及其专用脚本、配置已于 2026-11 移除，需要时可在 git 历史中找回。

## 工作流

| 工作流 | 源码 | 状态 | 说明 |
| --- | --- | --- | --- |
| `Build-immortalwrt.yml` | [immortalwrt-mt798x-rebase](https://github.com/chasey-dev/immortalwrt-mt798x-rebase) | ✅ 维护中 | 矩阵并行编译，含变更跳过、失败诊断、SHA256 校验、构建追溯 |
| `Build-immortalwrt-single.yml` | [immortalwrt-mt798x-rebase](https://github.com/chasey-dev/immortalwrt-mt798x-rebase) | ✅ 维护中 | 单设备手动编译，支持指定分支和配置文件 |
| `Clean-old-configs.yml` | — | ✅ 维护中 | 每周日归档旧配置：`config/immortalwrt-mt798x/` 每设备保留最新 1 份，`old_configs/` 每设备滚动保留最近 10 份 |
| `Validate.yml` | — | ✅ 维护中 | PR/推送时自动校验 Shell/Python/YAML/配置文件 |

`Build-immortalwrt.yml` 定时触发：每周三、六 11:00（北京时间），同时支持手动触发 (`workflow_dispatch` / `repository_dispatch`)。
`Clean-old-configs.yml` 定时触发：每周日 23:00（北京时间），同时支持手动触发。
`Build-immortalwrt-single.yml` 仅手动触发，可指定设备名、分支和配置文件。

### 当前编译设备 (ImmortalWrt)

| 设备 | 芯片 | 分支 |
|------|------|------|
| `glinet_gl-mt3000` | mt7981 | 25.12 |
| `konka_komi-a31` | mt7981 | 25.12 |
| `glinet_gl-mt3600be` | mt7987 | 25.12-dev-wifi7 |

## 快速开始 (Quick Start)

### 首次使用 (ImmortalWrt)

1. Fork 本仓库
2. 在仓库 Settings → Actions → General 中确保 Actions 已启用（Fork 后默认禁用）
3. 编辑 `config/immortalwrt-mt798x-enable-configs.txt`，添加需要编译的设备名
4. 将对应 `.config` 命名为 `immortalwrt-actions-<芯片>-<设备名>-<时间戳>.config` 放入 `config/immortalwrt-mt798x/`
5. 如需修改默认分支，编辑 `config/immortalwrt-default-branch.txt`；如需按设备指定分支，编辑 `config/immortalwrt-device-branch.txt`
6. 在 Actions 页面手动触发 `Build-immortalwrt-single.yml` 测试单个设备
7. 确认无误后，`Build-immortalwrt.yml` 将按定时自动执行编译

> 💡 步骤 3~5 也可用一键脚本完成：`bash script/setup-device.sh --config <你的 .config 路径>`，详见下方[一键接入设备配置](#一键接入设备配置)。

### 单设备快速测试 (ImmortalWrt)

在 Actions 页面选择 `Build-immortalwrt-single.yml` → Run workflow：
- `device`：输入设备名（如 `glinet_gl-mt3000`）
- `branch`：留空使用配置文件中的分支，或手动指定（如 `25.12-dev-wifi7`）
- `config`：留空自动选取最新，或手动指定文件名
- `diy_enabled`：留空读取控制文件，或手动指定 `true` / `false` 覆盖

## ImmortalWrt 编译流程

1. **check-source**：定时触发时通过 `git ls-remote` 获取源码远端最新提交，与 `config/immortalwrt-last-commit.txt` 对比；若所有设备源码均未变更则跳过编译，手动触发不检查
2. **prepare**：读取 `config/immortalwrt-mt798x-enable-configs.txt` 中启用的设备，在 `config/immortalwrt-mt798x/` 中按文件名时间戳自动选取每个设备最新的 `.config`，生成编译矩阵
3. **compile**（矩阵并行，每设备独立 job）：
   - 执行 DIY 脚本注入第三方插件（可由 `config/immortalwrt-diy-control.txt` 按设备控制），更新并安装 feeds
   - 运行 `script/install-prebuilt-rust.sh` 把 feeds 中 rust 包的 `Host/Compile` 换成 Rust 官方预编译工具链并校验 sha256（上游 1.96.0 的 LLVM 快照已从 ci-artifacts.rust-lang.org 删除，原流程会 404）
   - 打入 `files/etc/uci-defaults/99-custom.sh`（首次启动自动执行，见下文 uci-defaults）
   - 先 `make -j$(nproc)` 编译，失败自动回退 `make -j1 V=s` 定位错误
   - **成功**：打包 bin 目录 (bin.7z)，生成 `sha256sums.txt` 和 `build-info.txt`（含源码分支/提交等溯源信息），上传 Artifact 并发布 Release；随后把该设备的 `manifest-<设备名>.json` 更新到固定 `ota-channel` Release
   - **失败**：提取关键错误生成 `error_report.md`（输出到 Step Summary），上传日志并创建草稿 Release
   - 支持 `concurrency` 控制：定时触发时自动取消未完成的旧执行，手动触发不受影响
   - `dl` 依赖包目录与 ccache 编译缓存接入 actions/cache：均按哈希校验（文件哈希 / 预处理内容哈希），上游更新自动失效重取，不会产生陈旧固件
   - make.log 超过 10 万行时自动截断为首尾各 3000 行，避免上传失败
   - `summarize` job 在编译结束后汇总所有设备结果，输出报告并清理旧 Release

## 目录结构

> 注：仓库只包含 ImmortalWrt 编译所需的脚本与配置。

```
├── .github/workflows/        # 各源码的编译工作流
├── .github/dependabot.yml     # GitHub Actions 自动更新配置
├── .gitignore
├── config/
│   ├── immortalwrt-mt798x/                    # 各设备编译配置 (按 芯片-设备名-时间戳 命名)
│   ├── immortalwrt-mt798x-enable-configs.txt  # 启用编译的设备列表
│   ├── immortalwrt-device-branch.txt          # 机型与源码分支对应表
│   ├── immortalwrt-default-branch.txt         # 默认源码分支 (未匹配设备时使用)
│   ├── immortalwrt-last-commit.txt            # 各分支上次编译时的远端提交 SHA
│   ├── immortalwrt-diy-control.txt            # DIY 脚本开关 (按设备启用/禁用)
│   ├── immortalwrt-url.txt                    # ImmortalWrt 源码仓库地址
│   └── old_configs/                           # 历史配置存档
└── script/
    ├── immortalwrt-actions-diy1.sh   # feeds update 前：克隆第三方插件与主题 (OpenClash 取官方最新版)
    ├── immortalwrt-actions-diy2.sh   # feeds update 后：强制替换 OpenClash / Argon 主题 (失败即中断)
    ├── immortalwrt-switch-branch.sh  # 按机型切换源码分支
    ├── setup-device.sh             # 一键接入设备配置 (命名/启用/分支/DIY)
    ├── selftest-validate.sh        # 自测 Validate.yml 的配置校验步骤 (CI 中执行)
    ├── selftest-build-guards.sh    # 自测 Build 工作流的静默失败护栏 (CI 中执行)
    ├── selftest-ota-manifest.sh    # 自测 OTA 清单生成器 (CI 中执行)
    ├── gen-ota-manifest.py         # 生成 ota-channel 中的 per-device OTA 清单
    ├── immortalwrt-uci-defaults.sh    # uci-defaults: LAN IP, SSH 切换, mirrors.sh
    ├── install-prebuilt-rust.sh      # 用 Rust 官方预编译包替换 rust 包 Host/Compile (绕过上游 LLVM 快照 404)
    └── prefetch-download.sh          # 预下载依赖并清理残缺包 (编译前调用)
```

## 常用操作 (ImmortalWrt)

### 一键接入设备配置 (setup-device.sh)

- 交互模式：`bash script/setup-device.sh`
- 命令行模式：`bash script/setup-device.sh --config <路径> [--chip mt7981] [--branch 25.12-dev-wifi7] [--diy true|false] [--yes] [--dry-run]`

脚本自动完成：从 `.config` 提取设备名 → 按 `芯片-设备-时间戳` 命名复制 → 加入启用列表 →（非默认分支时）写入分支映射 → DIY 缺省不写控制文件（默认 true），仅 `false` 写入、`true` 时清理旧显式设置。芯片型号优先取该设备历史配置最近使用值，无历史时交互询问或 `--chip` 指定；重复运行幂等（内容与最新配置一致时不会新增副本）；`--dry-run` 只预览不落盘。

### 校验逻辑自测 (selftest-validate.sh)

- 运行：`bash script/selftest-validate.sh`（CI 的 Validate 工作流会自动执行）

直接从 `.github/workflows/Validate.yml` 抽取配置校验步骤的脚本原文（逐字节复用 CI 执行的代码），在临时镜像目录上跑 19 项场景矩阵，断言退出码与 ❌ 消息数量：空启用列表、未知设备、路径穿越绕过、大写设备名、设备名写错致配置丢失、设备目录为空、行尾注释/空白、重复行、必需文件缺失，以及两个正式 Release 清理步骤的 `keep_latest` 额度与 `ota-channel` 保留关键字等 invariant。

为什么需要它：这类校验一旦被改坏，表现是「该红却绿」——推送全绿、定时编译静默跳过设备、数周后才被发现（历史上的 `e70cbc5` 即属此类：编译失败却显示绿色）；而只看 CI 绿不绿，无法区分「护栏生效」与「护栏被摘掉」。

### 编译护栏自测 (selftest-build-guards.sh)

- 运行：`bash script/selftest-build-guards.sh`（CI 的 Validate 工作流会自动执行）

从两个 Build 工作流抽取「生成编译矩阵」「校验本次运行产物」以及 `immortalwrt-actions-diy2.sh` 的原文，跑 22 项检查：空启用列表、部分/全部启用设备缺配置、正常出矩阵、Release 齐全 / 少一台 / 只有日志 / 属其他 run_id、OpenClash 与 Argon 版本覆盖成功 / 版本不符 / 缺 overlay 源。另用哨兵断言关键错误文案仍在脚本里，防止护栏被删或改名后场景矩阵「无步骤可跑」而假绿。

护栏要堵的正是三种静默成功：① 启用设备缺配置时矩阵为空，compile 与 summarize 都被 `if` 跳过，整次运行 0 秒结束且绿色；② 编译报成功但没有输出目录或没有固件文件，Release 仍会被创建（只挂 `bin.7z` 与日志）；③ 全部设备 job 成功但某台设备的 Release 缺失或没有固件资产。现在 ①③ 直接 `::error::` 退出，② 在打包阶段失败，③ 在 summarize 阶段逐台核对 run_id 与资产后缀。

### OTA 清单自测 (selftest-ota-manifest.sh)

- 运行：`bash script/selftest-ota-manifest.sh`（CI 的 Validate 工作流会自动执行）

对 `script/gen-ota-manifest.py` 跑 14 项检查：合法输入（`.bin` 与 `.itb` 两种 sysupgrade 产物）必须产出字段齐全、URL 指向对应 Release、`sha256`/`size` 与资产一致的 JSON；非法设备名、`run_id` 与 tag 不一致、tag 不属于该设备、缺少时间戳、仓库名不合法、资产目录不存在、多个 sysupgrade 资产（含 `.bin`/`.itb` 跨扩展名并存）、非法镜像文件名都必须非 0 退出。插件只相信这份清单，生成器一旦放行非法值，错误地址或校验值会直接推到设备端。

### 新增/更新设备配置

1. 将 `.config` 命名为 `immortalwrt-actions-<芯片型号>-<设备名>-<YYYYMMDDHHMMSS>.config`（如 `immortalwrt-actions-mt7981-glinet_gl-mt3000-20260710202710.config`）放入 `config/immortalwrt-mt798x/`
2. 在 `config/immortalwrt-mt798x-enable-configs.txt` 中添加设备名（每行一个，`#` 为注释）
3. 如需非默认分支，在 `config/immortalwrt-device-branch.txt` 中添加 `<设备名> <分支名>`；要修改全局默认分支则编辑 `config/immortalwrt-default-branch.txt`

工作流会自动选取每个设备时间戳最新的配置文件。

### 停用某个设备 (ImmortalWrt)

在 `config/immortalwrt-mt798x-enable-configs.txt` 中删除或注释对应行即可，无需删除配置文件。

### 控制 DIY 脚本

编辑 `config/immortalwrt-diy-control.txt` 可按设备控制是否执行 DIY 脚本（第三方插件注入）。格式：`<设备名> <true|false>`。未列出的设备默认启用。

关闭 DIY 时不会执行 OpenClash / Argon 主题替换，固件使用 feeds 自带版本。

例如禁用 `glinet_gl-mt3600be` 的 DIY：

```
glinet_gl-mt3000 true
konka_komi-a31 true
glinet_gl-mt3600be false
```

### 自定义编译插件

编辑 `script/immortalwrt-actions-diy1.sh` 可添加或移除编译时集成到固件的第三方插件。新插件按以下格式追加到末尾：`git clone --depth 1 <URL> package/<目录> || { echo "警告: 克隆失败"; }`。当前集成：

| 插件 | 来源 | 说明 |
|------|------|------|
| OpenClash | `vernesong/OpenClash` | 代理工具——强制取官方 master/dev 中 PKG_VERSION 更高者（含测试版） |
| luci-app-quickfile | `sbwml/luci-app-quickfile` | 文件管理 |
| luci-app-harbor-file | `destan19/luci-app-harbor-file` | 文件管理 |
| luci-theme-proton2025 | `ChesterGoodiny/luci-theme-proton2025` | 主题 |
| luci-theme-argon | `jerrykuku/luci-theme-argon` (v3.2.0) | 主题——feed 仍为 3.1.4，按 tag 拷出后整目录替换 |
| luci-app-run | `wukongdaily/luci-app-run` | 运行工具 |
| luci-app-online-upgrade | `QC3284/luci-app-online-upgrade` (v2.1.0) | 固件在线升级——读取 `ota-channel` 的设备清单，只做 check / download / flash |

> **OpenClash 版本策略**：不随 feeds 自带版本编译。每次构建分别探测上游 `master`（稳定）与 `dev`（测试）两条线的 `PKG_VERSION`，取更高者强制替换；两条线都取不到时构建直接失败，不会静默回退到 feeds 旧版。实际使用的版本会写入 Release 资产中的 `build-info.txt` 与 Actions 运行摘要。

> **Argon 版本策略**：不随 feeds 自带版本编译。构建时克隆上游 release tag（当前 `v3.2.0`）并整目录替换 feeds 中的 `luci-theme-argon`；克隆失败、目录结构异常或 `PKG_VERSION` 与预期不符时构建直接失败。上游发新 release 后，修改 `script/immortalwrt-actions-diy1.sh` 中的 `ARGON_TAG` 与 `ARGON_EXPECTED_VER` 即可升级。

### OTA 更新清单 (ota-channel)

每台设备构建成功并发布正式 Release 后，工作流会调用 `script/gen-ota-manifest.py` 生成 `manifest-<设备名>.json`，上传到固定 tag `ota-channel` 的 Release：

```text
https://github.com/QC3284/immortalwrt-actions/releases/download/ota-channel/manifest-<设备名>.json
```

清单字段：`schema`（当前为 1）、`device`、`tag`、`run_id`、`build_ts`、`image`、`url`、`sha256`、`size`。其中 `tag` 是本次正式 Release 的 tag，`url` 指向该 Release 里的 sysupgrade 固件，`sha256`/`size` 由生成器直接对固件文件计算。

设备端插件只请求这一个固定文件，不再枚举 GitHub Actions、Release HTML 或 GitHub API；因此不需要 token，也不受未认证 API 60 次/小时的限制。插件会先比较 `run_id`（与本地 `/etc/firmware-build-info` 的第 3 字段一致即视为同一构建），本地缺少 run_id 时才回退比较时间戳。

`ota-channel` 是清理动作的保留关键字（`releases_keep_keyword: ota-channel`），不会被「清理旧正式 Release」删除。若该 Release 不存在，工作流会自动创建；清单按设备名覆盖写入（`gh release upload --clobber`），文件名必须与插件识别出的设备名一致。

`ota-channel` 以 prerelease 形式创建，不会成为仓库的「最新 Release」，也不参与固件版本的展示排序。

### 自定义 uci-defaults 配置

编辑 `script/immortalwrt-uci-defaults.sh` 顶部的 `LAN_IP` 变量可修改默认管理地址。mirrors.sh 的镜像源列表可在脚本的 `select_mirror()` 函数中增删。

## uci-defaults 首次启动配置

编译时自动打入 `files/etc/uci-defaults/99-custom.sh`，设备首次启动后自动执行：

1. **LAN IP**：设置为 `192.168.5.1/24`（CIDR 格式，适配 OpenWrt 21.02+）
2. **默认密码**：root 密码设为 `password`（避免 sshd 空密码拒登；首次登录后请尽快修改）
3. **SSH 切换**：
   - 检测 openssh-server 已安装后，通过 init.d 禁用 dropbear 并使用 `uci set enabled='0'` 确保 LuCI 状态同步
   - 启用 sshd，直接修改 `/etc/ssh/sshd_config` 允许 root 密码登录 (`PermitRootLogin yes`) 并重启 sshd 使配置生效
   - 迁移 `/etc/dropbear/` 下的密钥和 authorized_keys 至 `/root/.ssh/`
4. **生成 mirrors.sh**：在 `/root/mirrors.sh` 生成交互式换源脚本
   - 支持 7 个镜像源：官方 / 自定义 / USTC / TUNA / 阿里云 / 腾讯云 / vsean
   - 支持命令行参数直接指定（如 `mirrors.sh 3`），无输入则默认自定义镜像
   - 兼容 opkg（24.10 及以前）和 apk（25.12 及以后）
   - 自动去除镜像路径前缀（`/openwrt`、`/immortalwrt`、`/lede`），替换前自动备份
   - 仅依赖 busybox ash + sed，无额外依赖
5. **luci-app-quickfile 检测**：如已安装，自动配置 nginx UCI 并重启 nginx，未安装则静默跳过
6. **wget HSTS 初始化**：检查 `/root/.wget-hsts`，不存在则自动创建，避免 wget https 下载异常
7. **luci-app-online-upgrade 检测**：如已安装，自动启用在线升级功能
   - 通过 `online-upgrade.sh check` 读取固定 `ota-channel` 清单，而不是搜索 Release 列表
   - 下载后校验 `size`、`sha256` 与 `sysupgrade -T`，再调用 `sysupgrade` 刷写
   - 是否保留配置由 `sysupgrade` 自身处理（默认保留，关闭时使用 `-n`），插件不再手工备份/恢复

## 固件默认信息 (ImmortalWrt)

以下信息由 `uci-defaults` 脚本在首次启动时自动配置：

- 管理地址：`192.168.5.1/24`
- 账号/密码：`root` / `password`（默认密码，首次登录后请尽快修改）
- SSH：若编译时选中 `openssh-server`，则自动启用 sshd、允许 root 密码登录，并在默认密码设置成功后禁用 dropbear；否则保持 dropbear 不变
- LuCI：若编译时选中 `luci` 包则默认启用，通过 `http://192.168.5.1` 访问

## 许可证

[GPL-3.0](LICENSE)
