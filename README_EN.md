# immortalwrt-actions

[![Build ImmortalWrt](https://github.com/QC3284/immortalwrt-actions/actions/workflows/Build-immortalwrt.yml/badge.svg)](https://github.com/QC3284/immortalwrt-actions/actions/workflows/Build-immortalwrt.yml)
[![Build ImmortalWrt Single](https://github.com/QC3284/immortalwrt-actions/actions/workflows/Build-immortalwrt-single.yml/badge.svg)](https://github.com/QC3284/immortalwrt-actions/actions/workflows/Build-immortalwrt-single.yml)
[![Validate](https://github.com/QC3284/immortalwrt-actions/actions/workflows/Validate.yml/badge.svg)](https://github.com/QC3284/immortalwrt-actions/actions/workflows/Validate.yml)

A GitHub Actions CI/CD project for building OpenWrt-based firmware. Supports multi-device matrix builds, automatic source change detection, build failure diagnostics, firmware checksum verification, and first-boot auto-configuration (LAN IP, SSH migration, mirror switching).

> [!NOTE]
> This repository maintains the **ImmortalWrt** build pipeline only. The discontinued LEDE / OpenWrt / X-Wrt workflows and their dedicated scripts/configs were removed in Nov 2026; they remain recoverable from git history.

> [中文文档](README.md)

## Workflows

| Workflow | Source | Status | Description |
| --- | --- | --- | --- |
| `Build-immortalwrt.yml` | [immortalwrt-mt798x-rebase](https://github.com/chasey-dev/immortalwrt-mt798x-rebase) | ✅ Active | Matrix parallel builds with change-skip, failure diagnostics, SHA256 checksums, build traceability |
| `Build-immortalwrt-single.yml` | [immortalwrt-mt798x-rebase](https://github.com/chasey-dev/immortalwrt-mt798x-rebase) | ✅ Active | Single-device manual build with branch and config override |
| `Clean-old-configs.yml` | — | ✅ Active | Weekly archiving: latest 1 per device in `config/immortalwrt-mt798x/`, rolling latest 10 per device in `old_configs/` |
| `Validate.yml` | — | ✅ Active | Auto-validate Shell/Python/YAML/config on PR/push |

`Build-immortalwrt.yml` schedule: Wed & Sat 11:00 (UTC+8), also supports manual triggers (`workflow_dispatch` / `repository_dispatch`).
`Clean-old-configs.yml` schedule: Sun 23:00 (UTC+8), also supports manual triggers.
`Build-immortalwrt-single.yml` is manual-only with device name, branch, and config inputs.

### Current Build Targets (ImmortalWrt)

| Device | Chip | Branch |
|------|------|------|
| `glinet_gl-mt3000` | mt7981 | 25.12 |
| `konka_komi-a31` | mt7981 | 25.12 |
| `glinet_gl-mt3600be` | mt7987 | 25.12-dev-wifi7 |

## Quick Start

### First-Time Setup (ImmortalWrt)

1. Fork this repository
2. In repo Settings → Actions → General, ensure Actions are enabled (disabled by default after fork)
3. Edit `config/immortalwrt-mt798x-enable-configs.txt` and add the device names to build
4. Name your `.config` as `immortalwrt-actions-<chip>-<device>-<timestamp>.config` and place it in `config/immortalwrt-mt798x/`
5. To change the default branch, edit `config/immortalwrt-default-branch.txt`; for per-device branches, edit `config/immortalwrt-device-branch.txt`
6. Manually trigger `Build-immortalwrt-single.yml` from the Actions tab to test a single device
7. Once verified, `Build-immortalwrt.yml` will run automatically on schedule

> 💡 Steps 3~5 can also be done with one command: `bash script/setup-device.sh --config <your .config path>`. See [One-Click Device Setup](#one-click-device-setup-setup-devicesh) below.

### Single-Device Test (ImmortalWrt)

Select `Build-immortalwrt-single.yml` → Run workflow in the Actions tab:
- `device`: Enter the device name (e.g., `glinet_gl-mt3000`)
- `branch`: Leave blank to use config file, or specify manually (e.g., `25.12-dev-wifi7`)
- `config`: Leave blank for auto-selection (latest), or specify a filename
- `diy_enabled`: Leave blank to read control file, or manually set `true` / `false` to override

## ImmortalWrt Build Pipeline

1. **check-source**: On schedule, fetches the latest upstream commits via `git ls-remote` and compares against `config/immortalwrt-last-commit.txt`. Skips building if no source changes are detected. Manual triggers always proceed.
2. **prepare**: Reads `config/immortalwrt-mt798x-enable-configs.txt` for enabled devices, scans `config/immortalwrt-mt798x/` for the latest `.config` per device (by timestamp), and generates a build matrix.
3. **compile** (matrix, one job per device):
   - Pulls source code and switches branch via `script/immortalwrt-switch-branch.sh` using `config/immortalwrt-device-branch.txt` (falls back to `config/immortalwrt-default-branch.txt`, defaulting to `25.12`)
   - Runs DIY scripts to inject third-party packages (controlled per device by `config/immortalwrt-diy-control.txt`), updates and installs feeds
   - Runs `script/install-prebuilt-rust.sh` to replace the feeds rust package's `Host/Compile` with Rust's official prebuilt toolchain (sha256-verified), because the upstream 1.96.0 LLVM snapshot was removed from ci-artifacts.rust-lang.org (the original flow returns 404)
   - Copies `files/etc/uci-defaults/99-custom.sh` for first-boot auto-configuration (see uci-defaults below)
   - Compiles with `make -j$(nproc)`, falling back to `make -j1 V=s` on failure for detailed diagnostics
   - **Success**: Packages bin directory (bin.7z), generates `sha256sums.txt` and `build-info.txt` (with source branch/commit traceability), uploads Artifact and creates Release; then updates that device's `manifest-<device>.json` in the fixed `ota-channel` release
   - **Failure**: Extracts key errors into `error_report.md` (visible in Step Summary), uploads logs and creates a draft Release
   - Concurrency control: automatically cancels stale in-progress runs on schedule, manual triggers unaffected
   - The `dl` download directory and the ccache compilation cache use actions/cache: both are hash-verified (file hashes / preprocessed content hashes), so upstream updates invalidate and refetch automatically — no stale firmware
   - make.logs exceeding 100,000 lines are truncated to first and last 3,000 lines to prevent upload failures
   - A `summarize` job aggregates all device results, outputs a summary report, and cleans up old Releases

## Directory Structure

> Note: The repository contains only the scripts and configs required by the ImmortalWrt build.

```
├── .github/workflows/        # Workflow definitions
├── .github/dependabot.yml     # Automated GitHub Actions updates
├── .gitignore
├── config/
│   ├── immortalwrt-mt798x/                    # Per-device build configs (chip-device-timestamp)
│   ├── immortalwrt-mt798x-enable-configs.txt  # Enabled device list
│   ├── immortalwrt-device-branch.txt          # Per-device source branch mapping
│   ├── immortalwrt-default-branch.txt         # Default source branch (for unmatched devices)
│   ├── immortalwrt-last-commit.txt            # Last built commit SHA per branch
│   ├── immortalwrt-diy-control.txt            # DIY script toggle (per-device enable/disable)
│   ├── immortalwrt-url.txt                    # ImmortalWrt source repository URL
│   └── old_configs/                           # Historical config archive
└── script/
    ├── immortalwrt-actions-diy1.sh   # Pre-feeds-update: clone third-party packages/themes (OpenClash = upstream latest)
    ├── immortalwrt-actions-diy2.sh   # Post-feeds-update: force-replace OpenClash / Argon theme (fails the build on error)
    ├── immortalwrt-switch-branch.sh  # Switch source branch per device
    ├── setup-device.sh             # One-click device setup (naming/enable/branch/DIY)
    ├── selftest-validate.sh        # Self-test for the config validation steps (runs in CI)
    ├── selftest-build-guards.sh    # Self-test for the build workflows' silent-failure guards (runs in CI)
    ├── selftest-ota-manifest.sh    # Self-test for the OTA manifest generator (runs in CI)
    ├── gen-ota-manifest.py         # Generates the per-device OTA manifest in ota-channel
    ├── immortalwrt-uci-defaults.sh   # uci-defaults: LAN IP, SSH migration, mirrors.sh
    ├── install-prebuilt-rust.sh      # Replace the rust package Host/Compile with Rust's official prebuilt toolchain (bypasses upstream LLVM 404)
    └── prefetch-download.sh          # Pre-download dependencies, clean incomplete files (called before compilation)
```

## Common Operations (ImmortalWrt)

### One-Click Device Setup (setup-device.sh)

- Interactive: `bash script/setup-device.sh`
- CLI: `bash script/setup-device.sh --config <path> [--chip mt7981] [--branch 25.12-dev-wifi7] [--diy true|false] [--yes] [--dry-run]`

The script: extracts the device name from `.config` → copies it as `chip-device-timestamp.config` → adds it to the enabled list → writes the branch mapping (only for non-default branches) → DIY: nothing is written by default (true); only `false` is written, and `true` clears any previous explicit entry. The chip is inferred from the device's most recent historical config, otherwise prompted or given via `--chip`. Re-running is idempotent (no duplicate copy when content is unchanged); `--dry-run` previews without writing.

### Self-Test for Validation Logic (selftest-validate.sh)

- Run: `bash script/selftest-validate.sh` (the Validate workflow runs it automatically)

It extracts the config-validation steps' scripts verbatim from `.github/workflows/Validate.yml` (reusing the exact code CI runs) and replays a 19-case matrix in a temporary mirror directory, asserting exit codes and the number of ❌ messages: empty enable list, unknown device, path-traversal bypass, uppercase device name, missing config for an enabled device, empty config directory, trailing comments/whitespace, duplicate lines, missing required files, plus invariants for both formal-Release cleanup steps (`keep_latest` quota and the `ota-channel` keep keyword).

Why it exists: when such a check breaks, the symptom is a false green — the push passes, scheduled builds silently skip devices, and it surfaces weeks later (as in `e70cbc5`, where a failed build was reported green). A green CI run alone cannot distinguish "the guard works" from "the guard was removed".

### Self-Test for Build Guards (selftest-build-guards.sh)

- Run: `bash script/selftest-build-guards.sh` (the Validate workflow runs it automatically)

It extracts the real scripts of the "generate build matrix" and "verify build artifacts" steps plus `immortalwrt-actions-diy2.sh` from the two build workflows and replays a 22-check matrix: empty enable list, some/all enabled devices missing configs, a healthy matrix, releases complete / one missing / logs only / other run_id, and OpenClash / Argon overlay success / version mismatch / missing overlay. Sentinels assert the key error strings are still present, so removing or renaming a guard cannot pass silently.

The guards close three false-green paths: (1) enabled device without a config makes the matrix empty, so `compile` and `summarize` are both skipped and the whole run ends green in 0 seconds; (2) the build reports success but produced no output directory or no firmware files, and a Release is still created with only `bin.7z` and logs; (3) every device job succeeds yet a release is missing or has no firmware assets. (1) and (3) now exit with `::error::`, (2) fails during packaging, and (3) is cross-checked per device in `summarize`.

### Self-Test for the OTA Manifest (selftest-ota-manifest.sh)

- Run: `bash script/selftest-ota-manifest.sh` (the Validate workflow runs it automatically)

Runs 14 checks against `script/gen-ota-manifest.py`: valid input (both `.bin` and `.itb` sysupgrade images) must produce a full manifest whose URL points at the matching release and whose `sha256`/`size` match the asset; invalid device names, a `run_id` that disagrees with the tag, a tag belonging to another device, a missing timestamp, an invalid repository, a missing asset directory, multiple sysupgrade assets (including mixed `.bin`/`.itb`), and an invalid image name must all exit non-zero. The plugin trusts this manifest, so a generator that accepts bad input would push a wrong URL or checksum to devices.

### Adding / Updating a Device Config

1. Name the `.config` as `immortalwrt-actions-<chip>-<device>-<YYYYMMDDHHMMSS>.config` (e.g., `immortalwrt-actions-mt7981-glinet_gl-mt3000-20260710202710.config`) and place it in `config/immortalwrt-mt798x/`
2. Add the device name to `config/immortalwrt-mt798x-enable-configs.txt` (one per line, `#` for comments)
3. For non-default branches, add `<device> <branch>` to `config/immortalwrt-device-branch.txt`; to change the global default, edit `config/immortalwrt-default-branch.txt`

The workflow automatically selects the latest config by timestamp for each device.

### Disabling a Device (ImmortalWrt)

Delete or comment out the corresponding line in `config/immortalwrt-mt798x-enable-configs.txt`. The config files can remain.

### DIY Script Control

Edit `config/immortalwrt-diy-control.txt` to control whether DIY scripts run per device. Format: `<device> <true|false>`. Unlisted devices default to `true`.

With DIY disabled, neither OpenClash nor the Argon theme is replaced; the firmware uses the feeds versions.

Example — disable DIY for `glinet_gl-mt3600be`:

```
glinet_gl-mt3000 true
konka_komi-a31 true
glinet_gl-mt3600be false
```

### Custom Build Plugins

Edit `script/immortalwrt-actions-diy1.sh` to add or remove third-party packages integrated during compilation. Add new plugins at the end with: `git clone --depth 1 <URL> package/<dir> || { echo "警告: 克隆失败"; }`. Currently included:

| Plugin | Source | Description |
|------|------|------|
| OpenClash | `vernesong/OpenClash` | Proxy tool — forced to the higher PKG_VERSION of upstream master/dev (beta included) |
| luci-app-quickfile | `sbwml/luci-app-quickfile` | File manager |
| luci-app-harbor-file | `destan19/luci-app-harbor-file` | File manager |
| luci-theme-proton2025 | `ChesterGoodiny/luci-theme-proton2025` | Theme |
| luci-theme-argon | `jerrykuku/luci-theme-argon` (v3.2.0) | Theme — feeds still ships 3.1.4; the tag tree replaces the feed package wholesale |
| luci-app-run | `wukongdaily/luci-app-run` | Run utility |
| luci-app-online-upgrade | `QC3284/luci-app-online-upgrade` (v2.1.0) | Online firmware upgrade — reads the per-device manifest from `ota-channel`; check / download / flash only |

> **OpenClash version policy**: never built from the feeds copy. Each build probes `PKG_VERSION` on both upstream `master` (stable) and `dev` (beta), force-replaces the package with the higher one, and fails the build when neither is reachable instead of silently falling back to the feeds version. The version actually used is recorded in `build-info.txt` inside the release assets and in the Actions run summary.

> **Argon version policy**: never built from the feeds copy. Each build clones the upstream release tag (currently `v3.2.0`) and replaces `luci-theme-argon` in the feeds tree wholesale; a failed clone, an unexpected layout, or a `PKG_VERSION` mismatch fails the build. To move to a newer upstream release, update `ARGON_TAG` and `ARGON_EXPECTED_VER` in `script/immortalwrt-actions-diy1.sh`.

### OTA Manifest (ota-channel)

After a device builds successfully and its normal release is published, the workflow runs `script/gen-ota-manifest.py` and uploads `manifest-<device>.json` to the fixed `ota-channel` release:

```text
https://github.com/QC3284/immortalwrt-actions/releases/download/ota-channel/manifest-<device>.json
```

Fields: `schema` (currently 1), `device`, `tag`, `run_id`, `build_ts`, `image`, `url`, `sha256`, `size`. `tag` is the normal release tag, `url` points at its sysupgrade image, and `sha256`/`size` are computed directly from that image.

The device-side plugin fetches only this fixed file — no Actions enumeration, release HTML scraping, or unauthenticated GitHub API calls (and therefore no 60-requests/hour limit). It compares `run_id` first (same value as the third field in `/etc/firmware-build-info` means the same build), falling back to the timestamp only when the local run id is missing.

`ota-channel` is protected from the old-release cleanup by `releases_keep_keyword: ota-channel`. The workflow creates the release if missing and overwrites each device's manifest with `gh release upload --clobber`; the file name must match the device name the plugin derives.

`ota-channel` is created as a prerelease, so it never becomes the repository's "Latest" release or affects firmware release ordering.

### Custom uci-defaults Configuration

Edit the `LAN_IP` variable at the top of `script/immortalwrt-uci-defaults.sh` to change the default LAN address. Mirror sources in `mirrors.sh` can be modified in the `select_mirror()` function.

## uci-defaults First-Boot Configuration

Automatically embedded as `files/etc/uci-defaults/99-custom.sh` during build and executed on the device's first boot:

1. **LAN IP**: Set to `192.168.5.1/24` (CIDR format, OpenWrt 21.02+ compatible)
2. **Default Password**: root password is set to `password` (prevents sshd empty-password lockout; change it after first login)
3. **SSH Migration**:
   - If openssh-server is installed, disables dropbear via init.d and sets `uci set enabled='0'` for LuCI status sync
   - Enables sshd, modifies `/etc/ssh/sshd_config` for root password login (`PermitRootLogin yes`), and restarts sshd
   - Migrates `/etc/dropbear/` keys and authorized_keys to `/root/.ssh/`
4. **mirrors.sh**: Interactive repository mirror switching script at `/root/mirrors.sh`
   - 7 mirror options: Official / Custom / USTC / TUNA / Aliyun / Tencent / vsean
   - Command-line argument support (e.g., `mirrors.sh 3`), defaults to custom mirror with no input
   - Compatible with opkg (24.10 and earlier) and apk (25.12 and later)
   - Strips mirror path prefixes (`/openwrt`, `/immortalwrt`, `/lede`), auto-backs up before replacing
   - Dependency-free: only requires busybox ash + sed
5. **luci-app-quickfile Detection**: If installed, auto-configures nginx UCI and restarts nginx; silently skipped otherwise
6. **wget HSTS Initialization**: Creates `/root/.wget-hsts` if missing, preventing wget HTTPS download errors
7. **luci-app-online-upgrade Detection**: If installed, automatically enables online firmware upgrade
   - Reads the fixed `ota-channel` manifest via `online-upgrade.sh check` instead of scanning releases
   - Verifies `size`, `sha256`, and `sysupgrade -T` after download, then flashes with `sysupgrade`
   - Configuration retention is left to `sysupgrade` (kept by default, `-n` when disabled); no manual backup/restore

## Default Firmware Info (ImmortalWrt)

The following is applied by the uci-defaults script on first boot:

- LAN Address: `192.168.5.1/24`
- Login: `root` / `password` (default password — change it after first login)
- SSH: If `openssh-server` is selected at build time, sshd is enabled with root password login permitted, and dropbear is disabled once the default password is set; otherwise dropbear remains active
- LuCI: Enabled by default if the `luci` package is selected, accessible at `http://192.168.5.1`

## License

[GPL-3.0](LICENSE)
