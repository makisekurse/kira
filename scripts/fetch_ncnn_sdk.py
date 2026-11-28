#!/usr/bin/env python3
"""Fetch and verify pinned Tencent/ncnn prebuilt SDK packages for Android (and Linux host tests).

SDK files are extracted under third_party/ncnn/<platform>/ and intentionally gitignored.
"""

from __future__ import annotations

import argparse
import hashlib
import shutil
import sys
import tempfile
import urllib.request
import zipfile
from pathlib import Path

# Pinned to 20250916 because it is the latest Tencent/ncnn release built with
# android-ndk-r28c, matching Flutter 3.44.2's default ndkVersion (28.2.13676358).
# Newer releases (20260113+) switched to NDK r29/r30 (Clang 20/21 libc++), whose
# static archives reference std::__ndk1::__hash_memory missing from NDK r28c.
NCNN_VERSION = "20250916"

TARGETS: dict[str, dict[str, str]] = {
    "android": {
        "filename": f"ncnn-{NCNN_VERSION}-android-vulkan.zip",
        "url": f"https://github.com/Tencent/ncnn/releases/download/{NCNN_VERSION}/ncnn-{NCNN_VERSION}-android-vulkan.zip",
        "sha256": "27e94224e63a74359e4cbf37b9ad86bdeff9d751f737ab7a32971c01ff048ee8",
        "marker": "arm64-v8a/lib/cmake/ncnn/ncnnConfig.cmake",
    },
    "linux": {
        "filename": f"ncnn-{NCNN_VERSION}-ubuntu-2404-shared.zip",
        "url": f"https://github.com/Tencent/ncnn/releases/download/{NCNN_VERSION}/ncnn-{NCNN_VERSION}-ubuntu-2404-shared.zip",
        "sha256": "e12dd4760b669aa847c59b1308d78a35b38cc26406be322a2cc8637fb5f97ea1",
        "marker": "lib/cmake/ncnn/ncnnConfig.cmake",
    },
}


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def download_file(url: str, dest: Path) -> None:
    req = urllib.request.Request(url, headers={"User-Agent": "kira-build-fetch/1.0"})
    with urllib.request.urlopen(req, timeout=180) as resp, dest.open("wb") as out:
        total = int(resp.headers.get("Content-Length") or 0)
        done = 0
        last_pct = -1
        while True:
            chunk = resp.read(256 * 1024)
            if not chunk:
                break
            out.write(chunk)
            done += len(chunk)
            if total > 0:
                pct = int(done * 100 / total)
                if pct >= last_pct + 20 or pct == 100:
                    last_pct = pct
                    print(f"  downloading {dest.name}: {pct}% ({done / (1024 * 1024):.1f} MiB)", flush=True)


def install_target(platform: str, root_dir: Path, force: bool, mirror_prefix: str) -> None:
    spec = TARGETS[platform]
    target_dir = root_dir / platform
    marker_file = target_dir / spec["marker"]
    version_file = target_dir / ".ncnn_version"

    if (
        not force
        and marker_file.exists()
        and version_file.exists()
        and version_file.read_text(encoding="utf-8").strip() == f"{NCNN_VERSION}:{spec['sha256']}"
    ):
        print(f"ncnn {NCNN_VERSION} ({platform}) already ready at {target_dir}", flush=True)
        return

    url = spec["url"]
    if mirror_prefix:
        url = mirror_prefix.rstrip("/") + "/" + url

    with tempfile.TemporaryDirectory(prefix=f"kira_ncnn_{platform}_") as tmp:
        tmp_dir = Path(tmp)
        zip_path = tmp_dir / spec["filename"]
        print(f"Fetching ncnn {NCNN_VERSION} ({platform}) from {url} ...", flush=True)
        download_file(url, zip_path)

        actual_sha = sha256_file(zip_path)
        if actual_sha.lower() != spec["sha256"].lower():
            raise RuntimeError(
                f"SHA-256 mismatch for {spec['filename']}: expected {spec['sha256']}, got {actual_sha}"
            )

        extract_dir = tmp_dir / "extracted"
        extract_dir.mkdir(parents=True, exist_ok=True)
        with zipfile.ZipFile(zip_path, "r") as zf:
            for info in zf.infolist():
                target_path = extract_dir / info.filename
                mode = info.external_attr >> 16
                if (mode & 0o170000) == 0o120000:
                    target_path.parent.mkdir(parents=True, exist_ok=True)
                    link_target = zf.read(info).decode("utf-8")
                    if target_path.exists() or target_path.is_symlink():
                        target_path.unlink()
                    target_path.symlink_to(link_target)
                else:
                    zf.extract(info, extract_dir)

        # Unwrap single top-level directory inside archive if present.
        entries = list(extract_dir.iterdir())
        src_root = entries[0] if len(entries) == 1 and entries[0].is_dir() else extract_dir

        if target_dir.exists():
            shutil.rmtree(target_dir)
        target_dir.parent.mkdir(parents=True, exist_ok=True)
        shutil.move(str(src_root), str(target_dir))
        version_file.write_text(f"{NCNN_VERSION}:{spec['sha256']}\n", encoding="utf-8")

    if not marker_file.exists():
        raise RuntimeError(f"Expected file missing after extraction: {marker_file}")
    print(f"Installed ncnn {NCNN_VERSION} ({platform}) -> {target_dir}", flush=True)


def main() -> None:
    parser = argparse.ArgumentParser(description="Fetch pinned Tencent/ncnn prebuilt SDK")
    parser.add_argument(
        "--platform",
        choices=["android", "linux", "all"],
        default="android",
        help="Target SDK platform to download",
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=Path("third_party/ncnn"),
        help="Root output directory (default: third_party/ncnn)",
    )
    parser.add_argument("--force", action="store_true", help="Re-download even if already installed")
    parser.add_argument(
        "--mirror",
        type=str,
        default="",
        help="Optional GitHub proxy prefix (e.g. https://gh-proxy.com)",
    )
    args = parser.parse_args()

    platforms = ["android", "linux"] if args.platform == "all" else [args.platform]
    for p in platforms:
        install_target(p, args.output, args.force, args.mirror)


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        sys.exit(1)
