#!/usr/bin/env bash
# 自测 OTA 清单生成器: 合法输入产出可被插件消费的 JSON, 非法输入必须硬失败。
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
GEN="$ROOT/script/gen-ota-manifest.py"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
PASS=0
FAIL=0

ok() {
  PASS=$((PASS + 1))
  printf 'ok - %s\n' "$1"
}

bad() {
  FAIL=$((FAIL + 1))
  printf 'not ok - %s\n' "$1"
}

# 生成一条合法清单到 $1；额外参数原样传给生成器
gen() {
  local out=$1
  shift
  python3 "$GEN" \
    --device glinet_gl-mt3000 \
    --tag glinet_gl-mt3000-202612050229-47378508737 \
    --run-id 47378508737 \
    --repo QC3284/immortalwrt-actions \
    --asset-dir "$TMP/assets" \
    --output "$out" "$@"
}

expect_fail() {
  local name=$1
  shift
  if "$@" >"$TMP/out.log" 2>&1; then
    bad "$name (应失败却成功)"
  else
    ok "$name"
  fi
}

mkdir -p "$TMP/assets"
MAIN_IMAGE="immortalwrt-mediatek-filogic-glinet_gl-mt3000-squashfs-sysupgrade_202612050605.bin"
printf 'immortalwrt test image\n' > "$TMP/assets/$MAIN_IMAGE"
# initramfs 不含 sysupgrade，必须被忽略。
printf 'initramfs image\n' > "$TMP/assets/immortalwrt-mediatek-filogic-glinet_gl-mt3000-initramfs-kernel_202612050605.bin"

if gen "$TMP/manifest.json"; then
  ok "合法输入生成清单（带时间戳的 sysupgrade，忽略 initramfs）"
else
  bad "合法输入生成清单（带时间戳的 sysupgrade，忽略 initramfs）"
fi

if python3 - "$TMP/manifest.json" <<'PY'
import json
import sys

path = sys.argv[1]
with open(path, encoding='utf-8') as handle:
    data = json.load(handle)
image = 'immortalwrt-mediatek-filogic-glinet_gl-mt3000-squashfs-sysupgrade_202612050605.bin'
assert data['schema'] == 1
assert data['device'] == 'glinet_gl-mt3000'
assert data['tag'] == 'glinet_gl-mt3000-202612050229-47378508737'
assert data['run_id'] == 47378508737
assert data['build_ts'] == '202612050229'
assert data['image'] == image
assert data['url'] == 'https://github.com/QC3284/immortalwrt-actions/releases/download/' + data['tag'] + '/' + image
PY
then
  ok "合法清单字段与 URL"
else
  bad "合法清单字段与 URL"
fi

if python3 - "$TMP/manifest.json" "$TMP/assets/$MAIN_IMAGE" <<'PY'
import hashlib
import json
import sys

manifest, image = sys.argv[1], sys.argv[2]
with open(manifest, encoding='utf-8') as handle:
    data = json.load(handle)
with open(image, 'rb') as handle:
    body = handle.read()
assert data['size'] == len(body)
assert data['sha256'] == hashlib.sha256(body).hexdigest()
PY
then
  ok "合法清单大小与 sha256"
else
  bad "合法清单大小与 sha256"
fi

# konka_komi-a31 的 sysupgrade 产物是 FIT 镜像 .itb，不是 .bin。
ITB_DIR="$TMP/itb-assets"
ITB_IMAGE="immortalwrt-mediatek-filogic-konka_komi-a31-squashfs-sysupgrade_202612100243.itb"
mkdir -p "$ITB_DIR"
printf 'konka fit image\n' > "$ITB_DIR/$ITB_IMAGE"

if python3 "$GEN" \
  --device konka_komi-a31 \
  --tag konka_komi-a31-202612100244-48347893404 \
  --run-id 48347893404 \
  --repo QC3284/immortalwrt-actions \
  --asset-dir "$ITB_DIR" \
  --output "$TMP/manifest-itb.json"; then
  ok "合法输入生成清单（.itb sysupgrade）"
else
  bad "合法输入生成清单（.itb sysupgrade）"
fi

if python3 - "$TMP/manifest-itb.json" "$ITB_IMAGE" <<'PY'
import json
import sys

manifest, image = sys.argv[1], sys.argv[2]
with open(manifest, encoding='utf-8') as handle:
    data = json.load(handle)
assert data['device'] == 'konka_komi-a31'
assert data['image'] == image
assert data['url'].endswith('/' + image)
PY
then
  ok ".itb 清单字段与 URL"
else
  bad ".itb 清单字段与 URL"
fi

expect_fail "非法设备名" gen "$TMP/bad-device.json" --device '../escape'
expect_fail "run_id 与 tag 不一致" gen "$TMP/bad-run.json" --run-id 1
expect_fail "tag 不属于设备" gen "$TMP/bad-tag.json" --tag other-202612050229-47378508737
expect_fail "tag 缺少时间戳" gen "$TMP/bad-ts.json" --tag glinet_gl-mt3000-47378508737
expect_fail "仓库名缺少 owner" gen "$TMP/bad-repo.json" --repo immortalwrt-actions
expect_fail "资产目录不存在" gen "$TMP/bad-dir.json" --asset-dir "$TMP/missing"

printf 'second\n' > "$TMP/assets/second-sysupgrade.bin"
expect_fail "多个 sysupgrade 资产" gen "$TMP/two-images.json"
rm -f "$TMP/assets/second-sysupgrade.bin"

# 同一目录同时出现 .bin 与 .itb 时不能静默挑一个。
printf 'second\n' > "$TMP/assets/second-sysupgrade.itb"
expect_fail "跨扩展名多个 sysupgrade 资产" gen "$TMP/two-extensions.json"
rm -f "$TMP/assets/second-sysupgrade.itb"

rm -f "$TMP/assets/$MAIN_IMAGE" "$TMP/assets/immortalwrt-mediatek-filogic-glinet_gl-mt3000-initramfs-kernel_202612050605.bin"
printf 'bad\n' > "$TMP/assets/bad name-sysupgrade.bin"
expect_fail "非法镜像文件名" gen "$TMP/bad-image.json"

printf '\npassed: %d, failed: %d\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
