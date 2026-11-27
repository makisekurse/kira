#!/usr/bin/env python3
"""Compile upstream MIT-licensed bloc97/Anime4K Restore CNN graphs into Vulkan SPIR-V packs (.akv).

No trained weights are modified; only MPV texture-sampling headers are adapted
to Vulkan 1.0 compute shaders with bounded tile-halo clamping.
"""

from __future__ import annotations

import argparse
import base64
import hashlib
import json
import re
import shutil
import struct
import subprocess
import tempfile
from pathlib import Path

UPSTREAM_REPO = "bloc97/Anime4K"
UPSTREAM_COMMIT = "7684e9586f8dcc738af08a1cdceb024cc184f426"
PACK_MAGIC = b"KAKV"
PACK_VERSION = 1

MODELS: list[tuple[str, str]] = [
    ("restore_s", "glsl/Restore/Anime4K_Restore_CNN_S.glsl"),
    ("restore_m", "glsl/Restore/Anime4K_Restore_CNN_M.glsl"),
    ("restore_l", "glsl/Restore/Anime4K_Restore_CNN_L.glsl"),
    ("restore_vl", "glsl/Restore/Anime4K_Restore_CNN_VL.glsl"),
    ("restore_ul", "glsl/Restore/Anime4K_Restore_CNN_UL.glsl"),
    ("soft_s", "glsl/Restore/Anime4K_Restore_CNN_Soft_S.glsl"),
    ("soft_m", "glsl/Restore/Anime4K_Restore_CNN_Soft_M.glsl"),
    ("soft_l", "glsl/Restore/Anime4K_Restore_CNN_Soft_L.glsl"),
    ("soft_vl", "glsl/Restore/Anime4K_Restore_CNN_Soft_VL.glsl"),
    ("soft_ul", "glsl/Restore/Anime4K_Restore_CNN_Soft_UL.glsl"),
]


def fetch_github_file(repo: str, commit: str, path: str) -> bytes:
    """Fetch raw file content from GitHub via gh CLI (respects environment auth)."""
    out = subprocess.check_output(
        ["gh", "api", f"repos/{repo}/contents/{path}?ref={commit}", "--jq", ".content"],
        text=True,
    )
    return base64.b64decode(out)


def parse_mpv_graph(glsl_source: str) -> tuple[list[tuple[int, list[int], str]], int]:
    """Translate an Anime4K MPV hook shader into Vulkan compute stages.

    Returns:
      (stages, total_halo)
      where each stage is (target_slot, input_slots, compute_glsl_source).
      Slot 0 is always the original input image (MAIN).
    """
    sections = re.split(r"(?m)^//!DESC[^\n]*", glsl_source)[1:]
    if not sections:
        raise ValueError("No //!DESC passes found in Anime4K shader")

    slot_of: dict[str, int] = {"MAIN": 0}
    halo_of: dict[str, int] = {"MAIN": 0}
    stages: list[tuple[int, list[int], str]] = []

    for idx, section in enumerate(sections):
        binds = re.findall(r"(?m)^//!BIND\s+(\w+)\s*$", section)
        saves = re.findall(r"(?m)^//!SAVE\s+(\w+)\s*$", section)
        target_name = saves[0] if saves else "MAIN"
        is_final = idx == len(sections) - 1

        if not binds or len(binds) > 16:
            raise ValueError(f"Pass {idx}: invalid bind count ({len(binds)})")
        for b in binds:
            if b not in slot_of:
                raise ValueError(f"Pass {idx}: unknown binding {b}")
        if (target_name == "MAIN") != is_final:
            raise ValueError(f"Pass {idx}: only the final pass may write MAIN")

        body_lines = [line for line in section.splitlines() if not line.startswith("//!")]
        body = "\n".join(body_lines)
        if "#include" in body or body.count("vec4 hook()") != 1:
            raise ValueError(f"Pass {idx}: unexpected shader body structure")

        # Determine convolution sampling radius from go_N(dx, dy) calls or texOff offsets.
        offsets = re.findall(r"go_\d+\(\s*(-?[\d.]+)\s*,\s*(-?[\d.]+)\s*\)", body)
        if not offsets:
            offsets = re.findall(r"_texOff\(\s*vec2\(\s*(-?[\d.]+)\s*,\s*(-?[\d.]+)\s*\)\s*\)", body)
        radius = max((max(abs(float(x)), abs(float(y))) for x, y in offsets), default=0.0)
        stage_halo = max(halo_of[b] for b in binds) + int(radius)

        header = [
            "#version 450",
            "layout(local_size_x = 8, local_size_y = 8) in;",
            "layout(push_constant) uniform TileBounds {",
            "    ivec2 extent;",
            "    ivec2 origin;",
            "    ivec2 fullSize;",
            "} pc;",
            "ivec2 g_pixel;",
            "ivec2 clampFull(ivec2 localCoord) {",
            "    ivec2 globalCoord = clamp(localCoord + pc.origin, ivec2(0), pc.fullSize - 1);",
            "    return clamp(globalCoord - pc.origin, ivec2(0), pc.extent - 1);",
            "}",
        ]
        for binding_idx, name in enumerate(binds):
            header.extend(
                [
                    f"layout(set = 0, binding = {binding_idx}) uniform sampler2D uTex{binding_idx};",
                    f"#define {name}_pos ((vec2(g_pixel) + 0.5) / vec2(pc.extent))",
                    f"#define {name}_pt (1.0 / vec2(pc.extent))",
                    f"#define {name}_size vec2(pc.extent)",
                    f"vec4 {name}_texOff(vec2 d) {{ return texelFetch(uTex{binding_idx}, clampFull(g_pixel + ivec2(d)), 0); }}",
                    f"vec4 {name}_tex(vec2 p) {{ return texelFetch(uTex{binding_idx}, clampFull(ivec2(p * vec2(pc.extent))), 0); }}",
                ]
            )

        out_fmt = "rgba8" if is_final else "rgba16f"
        header.append(
            f"layout({out_fmt}, set = 0, binding = {len(binds)}) uniform writeonly image2D uOut;"
        )

        if is_final:
            store_stmt = "vec4 outVal = hook(); imageStore(uOut, g_pixel, vec4(clamp(outVal.rgb, 0.0, 1.0), 1.0));"
        else:
            store_stmt = "imageStore(uOut, g_pixel, hook());"

        compute_src = (
            "\n".join(header)
            + "\n"
            + body
            + "\nvoid main() {\n"
            + "    g_pixel = ivec2(gl_GlobalInvocationID.xy);\n"
            + "    if (any(greaterThanEqual(g_pixel, pc.extent))) return;\n"
            + f"    {store_stmt}\n"
            + "}\n"
        )

        target_slot = idx + 1
        input_slots = [slot_of[b] for b in binds]
        stages.append((target_slot, input_slots, compute_src))
        slot_of[target_name] = target_slot
        halo_of[target_name] = stage_halo

    total_halo = halo_of["MAIN"]
    if total_halo > 32:
        raise ValueError(f"Unexpected total halo radius: {total_halo}")
    return stages, total_halo


def compile_glsl_to_spirv(compiler: str, glsl_src: str, work_dir: Path, stem: str) -> bytes:
    glsl_file = work_dir / f"{stem}.comp"
    spv_file = work_dir / f"{stem}.spv"
    glsl_file.write_text(glsl_src, encoding="utf-8")
    subprocess.run(
        [compiler, "-V", "--target-env", "vulkan1.0", "-S", "comp", "-o", str(spv_file), str(glsl_file)],
        check=True,
        stdout=subprocess.DEVNULL,
    )
    return spv_file.read_bytes()


def main() -> None:
    parser = argparse.ArgumentParser(description="Compile Anime4K Restore models to .akv packs")
    parser.add_argument(
        "--output",
        type=Path,
        default=Path("assets/reader_restore"),
        help="Output directory for compiled .akv packs",
    )
    parser.add_argument(
        "--source-dir",
        type=Path,
        default=None,
        help="Optional local directory containing Anime4K_Restore_CNN_*.glsl and LICENSE",
    )
    parser.add_argument(
        "--compiler",
        type=str,
        default=shutil.which("glslangValidator") or "glslangValidator",
        help="Path to glslangValidator binary",
    )
    args = parser.parse_args()

    out_dir: Path = args.output
    out_dir.mkdir(parents=True, exist_ok=True)

    provenance: dict[str, object] = {
        "upstream": f"https://github.com/{UPSTREAM_REPO}",
        "commit": UPSTREAM_COMMIT,
        "license": "MIT",
        "models": {},
    }

    with tempfile.TemporaryDirectory(prefix="kira_akv_") as tmp:
        work_dir = Path(tmp)

        if args.source_dir is not None:
            license_bytes = (args.source_dir / "LICENSE").read_bytes()
        else:
            license_bytes = fetch_github_file(UPSTREAM_REPO, UPSTREAM_COMMIT, "LICENSE")
        (out_dir / "LICENSE.txt").write_bytes(license_bytes)

        models_meta: dict[str, dict[str, object]] = {}
        for key, repo_path in MODELS:
            filename = Path(repo_path).name
            if args.source_dir is not None:
                raw_bytes = (args.source_dir / filename).read_bytes()
            else:
                raw_bytes = fetch_github_file(UPSTREAM_REPO, UPSTREAM_COMMIT, repo_path)

            source_text = raw_bytes.decode("utf-8")
            src_sha = hashlib.sha256(raw_bytes).hexdigest()
            stages, halo = parse_mpv_graph(source_text)

            pack = bytearray(
                struct.pack("<4sIIII", PACK_MAGIC, PACK_VERSION, halo, len(stages), len(stages) + 1)
            )
            for pass_idx, (target_slot, input_slots, compute_src) in enumerate(stages):
                spv = compile_glsl_to_spirv(args.compiler, compute_src, work_dir, f"{key}_{pass_idx}")
                pack += struct.pack("<II", target_slot, len(input_slots))
                pack += struct.pack("<" + "I" * len(input_slots), *input_slots)
                pack += struct.pack("<I", len(spv))
                pack += spv

            pack_file = out_dir / f"{key}.akv"
            pack_file.write_bytes(pack)
            pack_sha = hashlib.sha256(pack).hexdigest()
            models_meta[key] = {
                "sourceFile": repo_path,
                "sourceSha256": src_sha,
                "packSha256": pack_sha,
                "passes": len(stages),
                "halo": halo,
                "packBytes": len(pack),
            }
            print(f"  compiled {key}.akv: {len(stages)} passes, halo={halo}, {len(pack) / 1024:.1f} KiB")

        provenance["models"] = models_meta
        (out_dir / "PROVENANCE.json").write_text(
            json.dumps(provenance, indent=2, ensure_ascii=False) + "\n",
            encoding="utf-8",
        )


if __name__ == "__main__":
    main()
