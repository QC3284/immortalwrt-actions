#!/usr/bin/env bash
# File: install-prebuilt-rust.sh — 用 Rust 官方预编译工具链替换 feeds rust 包的 Host/Compile
# Copyright (c) 2024-2026 QC3284. GPL-3.0-only.
# https://github.com/QC3284/immortalwrt-actions
#
# 背景: ImmortalWrt 的 rust 包设置 --set=llvm.download-ci-llvm=true，编译时从
# ci-artifacts.rust-lang.org 下载宿主 LLVM。该站按 rustc commit 存快照，1.96.0 的
# ac68faa20 快照已被清理，x.py 下载返回 404，导致 rust/host 编译失败。
# static.rust-lang.org 的官方发行包仍在，且 rust 包的 Host/Install 本来就逐个调用
# 官方 tarball 里的 install.sh，因此只需把 Host/Compile 换成「放置预编译包」。
#
# 用法: bash script/install-prebuilt-rust.sh <openwrt源码目录>
# 可选环境变量:
#   RUST_HOST_TRIPLE    覆盖宿主三元组（默认按 uname -m 推断）
#   RUST_TARGET_TRIPLE  覆盖目标三元组（默认从 .config 的 CONFIG_ARCH 推断）
#   RUST_PREBUILT_DIR   覆盖 tarball 缓存目录（默认 <TOPDIR>/dl/rust-prebuilt）
#
# 幂等：重复执行会按当前 PKG_VERSION 重新校验/生成补丁；feeds 结构不符时显式失败，
# 不会静默回退到会 404 的上游编译方式。

set -euo pipefail

TOPDIR="${1:-.}"

log()  { echo "[prebuilt-rust] $*"; }
die()  { echo "::error::[prebuilt-rust] $*" >&2; exit 1; }

[ -d "$TOPDIR" ] || die "OpenWrt 源码目录不存在: $TOPDIR"
TOPDIR=$(cd "$TOPDIR" && pwd)

RUST_MAKEFILE="$TOPDIR/feeds/packages/lang/rust/Makefile"
[ -f "$RUST_MAKEFILE" ] || die "找不到 rust 包 Makefile: $RUST_MAKEFILE（feeds 是否已更新并安装？）"

# ---------------------------------------------------------------------------
# 版本与三元组
# ---------------------------------------------------------------------------
VERSION=$(awk -F':=' '/^PKG_VERSION:=/ {print $2; exit}' "$RUST_MAKEFILE" | tr -d '[:space:]')
[ -n "$VERSION" ] || die "无法从 $RUST_MAKEFILE 解析 PKG_VERSION"
case "$VERSION" in
  *[!A-Za-z0-9._-]*) die "PKG_VERSION 含非法字符: $VERSION" ;;
esac
log "rust 包版本: $VERSION"

if [ -n "${RUST_HOST_TRIPLE:-}" ]; then
  HOST_TRIPLE="$RUST_HOST_TRIPLE"
else
  case "$(uname -m)" in
    x86_64|amd64)   HOST_TRIPLE=x86_64-unknown-linux-gnu ;;
    aarch64|arm64)  HOST_TRIPLE=aarch64-unknown-linux-gnu ;;
    *) die "不支持的构建主机架构: $(uname -m)（可用 RUST_HOST_TRIPLE 覆盖）" ;;
  esac
fi
log "宿主三元组: $HOST_TRIPLE"

if [ -n "${RUST_TARGET_TRIPLE:-}" ]; then
  TARGET_TRIPLE="$RUST_TARGET_TRIPLE"
else
  CONFIG_FILE="$TOPDIR/.config"
  [ -f "$CONFIG_FILE" ] || die "找不到 .config，无法推断目标三元组（应在 make defconfig 之后运行，或用 RUST_TARGET_TRIPLE 覆盖）"
  CONFIG_ARCH=$(sed -n 's/^CONFIG_ARCH="\{0,1\}\([^"]*\)"\{0,1\}$/\1/p' "$CONFIG_FILE" | head -1 | tr -d '\r')
  grep -q '^CONFIG_USE_MUSL=y' "$CONFIG_FILE" || die "目标不是 musl 工具链，本脚本只处理 musl 目标"
  case "$CONFIG_ARCH" in
    aarch64) TARGET_TRIPLE=aarch64-unknown-linux-musl ;;
    *) die "不支持的 CONFIG_ARCH: ${CONFIG_ARCH:-<空>}（当前设备均为 aarch64；可用 RUST_TARGET_TRIPLE 覆盖）" ;;
  esac
fi
log "目标三元组: $TARGET_TRIPLE"

DL_DIR="${RUST_PREBUILT_DIR:-$TOPDIR/dl/rust-prebuilt}"
mkdir -p "$DL_DIR"
BASE_URL="https://static.rust-lang.org/dist"

# 宿主 std 与目标 std 缺一不可：cargo 编译 build script / proc-macro 时用宿主 std,
# 交叉编译设备包时用目标 std（上游 dist 会同时产出两者，Host/Install 全部安装）。
TARBALLS=(
  "rustc-$VERSION-$HOST_TRIPLE.tar.gz"
  "cargo-$VERSION-$HOST_TRIPLE.tar.gz"
  "rust-std-$VERSION-$HOST_TRIPLE.tar.gz"
  "rust-std-$VERSION-$TARGET_TRIPLE.tar.gz"
  "llvm-tools-$VERSION-$HOST_TRIPLE.tar.gz"
  "rust-src-$VERSION.tar.gz"
)

# 下载并以官方 .sha256 校验；已存在且校验通过则跳过（缓存恢复时省去重复下载）
fetch_verified() {
  local name="$1"
  local url="$BASE_URL/$name"
  local dest="$DL_DIR/$name"
  local sha_file="$DL_DIR/$name.sha256"
  local expected

  curl -fsSL --retry 3 --retry-delay 2 --connect-timeout 20 -o "$sha_file.tmp" "$url.sha256" \
    || die "下载校验文件失败: $url.sha256"
  expected=$(awk '{print $1; exit}' "$sha_file.tmp")
  [ "${#expected}" -eq 64 ] || die "校验文件格式异常: $url.sha256"
  mv "$sha_file.tmp" "$sha_file"

  if [ -f "$dest" ] && printf '%s  %s\n' "$expected" "$dest" | sha256sum -c --status -; then
    log "已缓存且校验通过: $name ($(du -h "$dest" | cut -f1))"
    return 0
  fi

  log "下载: $url"
  curl -fsSL --retry 3 --retry-delay 2 --connect-timeout 20 -o "$dest.tmp" "$url" \
    || { rm -f "$dest.tmp"; die "下载失败: $url"; }
  printf '%s  %s\n' "$expected" "$dest.tmp" | sha256sum -c --status - \
    || { rm -f "$dest.tmp"; die "sha256 校验失败: $name"; }
  mv "$dest.tmp" "$dest"
  log "已下载: $name ($(du -h "$dest" | cut -f1))"
}

for tarball in "${TARBALLS[@]}"; do
  fetch_verified "$tarball"
done

# ---------------------------------------------------------------------------
# 替换 Host/Compile
# ---------------------------------------------------------------------------
# 官方 tarball 的 install.sh 由 rust 包原有 Host/Install 调用，无需改动。
# 目标文件路径用 $(DL_DIR)，与脚本缓存目录保持一致（默认即 dl/rust-prebuilt）。
python3 - "$RUST_MAKEFILE" "$VERSION" "$HOST_TRIPLE" "$TARGET_TRIPLE" "$DL_DIR" <<'PY'
import re
import sys

path, version, host, target, dl_dir = sys.argv[1:6]

with open(path, encoding="utf-8") as fh:
    text = fh.read()

MARKER = "# [prebuilt-rust]"

block = f"""{MARKER} 使用 Rust 官方预编译工具链：ci-artifacts.rust-lang.org 已删除
# rustc {version} 的 LLVM 快照，上游 x.py 下载会 404；官方发行包仍可用。
# 本段由 script/install-prebuilt-rust.sh 生成，勿手改。
define Host/Compile
\t@echo \"[prebuilt-rust] 使用官方预编译工具链 $(PKG_VERSION) (host={host}, target={target})\"
\tmkdir -p $(HOST_BUILD_DIR)/build/dist
\tcp $(DL_DIR)/rust-prebuilt/rustc-{version}-{host}.tar.gz $(HOST_BUILD_DIR)/build/dist/
\tcp $(DL_DIR)/rust-prebuilt/cargo-{version}-{host}.tar.gz $(HOST_BUILD_DIR)/build/dist/
\tcp $(DL_DIR)/rust-prebuilt/rust-std-{version}-{host}.tar.gz $(HOST_BUILD_DIR)/build/dist/
\tcp $(DL_DIR)/rust-prebuilt/rust-std-{version}-{target}.tar.gz $(HOST_BUILD_DIR)/build/dist/
\tcp $(DL_DIR)/rust-prebuilt/llvm-tools-{version}-{host}.tar.gz $(HOST_BUILD_DIR)/build/dist/
\tcp $(DL_DIR)/rust-prebuilt/rust-src-{version}.tar.gz $(HOST_BUILD_DIR)/build/dist/
endef
"""

# 已打过补丁：仅当版本/三元组一致时跳过，否则重新生成
patched = re.search(r"^# \[prebuilt-rust\].*?^endef\n?", text, re.M | re.S)
if patched:
    same = all(x in patched.group(0) for x in (version, host, target))
    if same:
        print(f"[prebuilt-rust] 补丁已是 {version}/{host}/{target}，跳过")
        sys.exit(0)
    text = text[:patched.start()] + block + text[patched.end():]
else:
    original = re.search(r"^define Host/Compile\n(?:.*\n)*?^endef$", text, re.M)
    if not original:
        sys.exit("[prebuilt-rust] 未找到 rust 包的 Host/Compile 块（feeds 结构已变化），拒绝静默跳过")
    text = text[:original.start()] + block + text[original.end():]

with open(path, "w", encoding="utf-8") as fh:
    fh.write(text)

print(f"[prebuilt-rust] 已写入补丁: {path}")
PY

grep -qF '# [prebuilt-rust]' "$RUST_MAKEFILE" || die "补丁写入后未找到标记，无法确认替换结果"
log "Host/Compile 已替换，预编译包就绪: $(find "$DL_DIR" -maxdepth 1 -name '*.tar.gz' | wc -l) 个"