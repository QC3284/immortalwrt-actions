#!/usr/bin/env python3
"""Generate the per-device OTA manifest uploaded to the ota-channel release."""

import argparse
import glob
import hashlib
import json
import os
import re
import sys


def fail(message):
    print(f"gen-ota-manifest: {message}", file=sys.stderr)
    return 1


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--device", required=True)
    parser.add_argument("--tag", required=True)
    parser.add_argument("--run-id", required=True)
    parser.add_argument("--repo", required=True)
    parser.add_argument("--asset-dir", required=True)
    parser.add_argument("--output", required=True)
    args = parser.parse_args()

    device = args.device
    if not re.fullmatch(r"[a-z0-9._-]+", device):
        return fail(f"invalid device: {device}")
    if not re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", args.repo):
        return fail(f"invalid repository: {args.repo}")
    if not re.fullmatch(r"[0-9]+", str(args.run_id)):
        return fail(f"invalid run id: {args.run_id}")
    match = re.search(r"-(\d{12})-(\d+)$", args.tag)
    if not match:
        return fail(f"tag does not end with <build_ts>-<run_id>: {args.tag}")
    build_ts, tag_run_id = match.groups()
    if str(args.run_id) != tag_run_id:
        return fail(f"run id {args.run_id} does not match tag {args.tag}")
    if not args.tag.startswith(device + "-"):
        return fail(f"tag {args.tag} does not belong to {device}")

    # 实际构建产物名为 *-sysupgrade_<YYYYMMDDHHMM>.bin 或 .itb（如 konka_komi-a31
    # 的 FIT 镜像）；用 *sysupgrade* 兼容带时间戳与不带时间戳两种命名，再按后缀过滤，
    # 避免 .bin 与 .itb 并存时静默挑中其中一个。
    images = sorted(
        path
        for path in glob.glob(os.path.join(args.asset_dir, "*sysupgrade*"))
        if os.path.isfile(path) and os.path.splitext(path)[1] in (".bin", ".itb")
    )
    if len(images) != 1:
        return fail(
            f"expected exactly one *sysupgrade*.{{bin,itb}} in {args.asset_dir}, got {len(images)}"
        )
    image_path = images[0]
    image = os.path.basename(image_path)
    if not re.fullmatch(r"[A-Za-z0-9._+-]+", image):
        return fail(f"invalid image name: {image}")
    size = os.path.getsize(image_path)
    if size <= 0:
        return fail(f"empty image: {image_path}")
    digest = hashlib.sha256()
    with open(image_path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)

    payload = {
        "schema": 1,
        "device": device,
        "tag": args.tag,
        "run_id": int(args.run_id),
        "build_ts": build_ts,
        "image": image,
        "url": f"https://github.com/{args.repo}/releases/download/{args.tag}/{image}",
        "sha256": digest.hexdigest(),
        "size": size,
    }
    output_dir = os.path.dirname(os.path.abspath(args.output))
    os.makedirs(output_dir, exist_ok=True)
    tmp = args.output + ".tmp"
    with open(tmp, "w", encoding="utf-8") as handle:
        json.dump(payload, handle, ensure_ascii=False, indent=2, sort_keys=True)
        handle.write("\n")
    os.replace(tmp, args.output)
    print(f"wrote {args.output}: {image} {size} bytes {payload['sha256']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
