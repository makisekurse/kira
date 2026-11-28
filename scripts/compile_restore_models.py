#!/usr/bin/env python3
"""Compile upstream MIT-licensed Anime4K (1x/2x) and ArtCNN (2x) GLSL shaders into Vulkan SPIR-V packs (.akv).

No trained weights are modified; only MPV texture-sampling / compute headers
are adapted to Vulkan 1.0 compute shaders with bounded tile-halo clamping.
"""

from __future__ import annotations

import argparse
import base64
import dataclasses
import hashlib
import json
import re
import shutil
import struct
import subprocess
import tempfile
from pathlib import Path

ANIME4K_REPO = "bloc97/Anime4K"
ANIME4K_COMMIT = "7684e9586f8dcc738af08a1cdceb024cc184f426"

ARTCNN_REPO = "Artoriuz/ArtCNN"
ARTCNN_COMMIT = "0837e5326e710f49e2ab0a8d995da0708047442e"

PACK_MAGIC = b"KAKV"


@dataclasses.dataclass(frozen=True)
class ModelSpec:
    key: str
    family: str  # "anime4k_1x" | "anime4k_2x" | "artcnn_2x"
    repo: str
    commit: str
    repo_path: str
    scale: int


@dataclasses.dataclass
class CompiledStage:
    target_slot: int
    wg_x: int
    wg_y: int
    dispatch_scale_x: int
    dispatch_scale_y: int
    input_slots: list[int]
    input_filters: list[int]  # 0 = nearest, 1 = linear
    compute_src: str


MODELS: list[ModelSpec] = [
    # Existing 1x Anime4K Restore / RestoreSoft models (KAKV v1)
    ModelSpec("restore_s", "anime4k_1x", ANIME4K_REPO, ANIME4K_COMMIT, "glsl/Restore/Anime4K_Restore_CNN_S.glsl", 1),
    ModelSpec("restore_m", "anime4k_1x", ANIME4K_REPO, ANIME4K_COMMIT, "glsl/Restore/Anime4K_Restore_CNN_M.glsl", 1),
    ModelSpec("restore_l", "anime4k_1x", ANIME4K_REPO, ANIME4K_COMMIT, "glsl/Restore/Anime4K_Restore_CNN_L.glsl", 1),
    ModelSpec("restore_vl", "anime4k_1x", ANIME4K_REPO, ANIME4K_COMMIT, "glsl/Restore/Anime4K_Restore_CNN_VL.glsl", 1),
    ModelSpec("restore_ul", "anime4k_1x", ANIME4K_REPO, ANIME4K_COMMIT, "glsl/Restore/Anime4K_Restore_CNN_UL.glsl", 1),
    ModelSpec("soft_s", "anime4k_1x", ANIME4K_REPO, ANIME4K_COMMIT, "glsl/Restore/Anime4K_Restore_CNN_Soft_S.glsl", 1),
    ModelSpec("soft_m", "anime4k_1x", ANIME4K_REPO, ANIME4K_COMMIT, "glsl/Restore/Anime4K_Restore_CNN_Soft_M.glsl", 1),
    ModelSpec("soft_l", "anime4k_1x", ANIME4K_REPO, ANIME4K_COMMIT, "glsl/Restore/Anime4K_Restore_CNN_Soft_L.glsl", 1),
    ModelSpec("soft_vl", "anime4k_1x", ANIME4K_REPO, ANIME4K_COMMIT, "glsl/Restore/Anime4K_Restore_CNN_Soft_VL.glsl", 1),
    ModelSpec("soft_ul", "anime4k_1x", ANIME4K_REPO, ANIME4K_COMMIT, "glsl/Restore/Anime4K_Restore_CNN_Soft_UL.glsl", 1),
    # New 2x offline fast upscale models (KAKV v2)
    ModelSpec(
        "upscale_denoise_x2_m",
        "anime4k_2x",
        ANIME4K_REPO,
        ANIME4K_COMMIT,
        "glsl/Upscale+Denoise/Anime4K_Upscale_Denoise_CNN_x2_M.glsl",
        2,
    ),
    ModelSpec(
        "upscale_denoise_x2_l",
        "anime4k_2x",
        ANIME4K_REPO,
        ANIME4K_COMMIT,
        "glsl/Upscale+Denoise/Anime4K_Upscale_Denoise_CNN_x2_L.glsl",
        2,
    ),
    ModelSpec(
        "artcnn_c4f16_dn_x2",
        "artcnn_2x",
        ARTCNN_REPO,
        ARTCNN_COMMIT,
        "GLSL/ArtCNN_C4F16_DN.glsl",
        2,
    ),
    ModelSpec(
        "artcnn_c4f16_x2",
        "artcnn_2x",
        ARTCNN_REPO,
        ARTCNN_COMMIT,
        "GLSL/ArtCNN_C4F16.glsl",
        2,
    ),
]


def fetch_github_file(repo: str, commit: str, path: str) -> bytes:
    """Fetch raw file content from GitHub via gh CLI (respects environment auth)."""
    out = subprocess.check_output(
        ["gh", "api", f"repos/{repo}/contents/{path}?ref={commit}", "--jq", ".content"],
        text=True,
    )
    return base64.b64decode(out)


def parse_anime4k_graph(
    glsl_source: str, output_scale: int
) -> tuple[list[CompiledStage], list[int], int]:
    """Translate an Anime4K MPV hook shader (1x Restore or 2x Upscale+Denoise) into Vulkan compute stages."""
    sections = re.split(r"(?m)^//!DESC[^\n]*", glsl_source)[1:]
    if not sections:
        raise ValueError("No //!DESC passes found in Anime4K shader")

    slot_of: dict[str, int] = {"MAIN": 0}
    halo_of: dict[str, int] = {"MAIN": 0}
    slot_scales: list[int] = [1]
    stages: list[CompiledStage] = []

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

        offsets = re.findall(r"go_\d+\(\s*(-?[\d.]+)\s*,\s*(-?[\d.]+)\s*\)", body)
        if not offsets:
            offsets = re.findall(r"_texOff\(\s*vec2\(\s*(-?[\d.]+)\s*,\s*(-?[\d.]+)\s*\)\s*\)", body)
        radius = max((max(abs(float(x)), abs(float(y))) for x, y in offsets), default=0.0)
        stage_halo = max(halo_of[b] for b in binds) + int(radius)

        stage_scale = output_scale if is_final else 1
        if is_final and output_scale == 2:
            stage_halo += 1  # Linear resampling of MAIN spans +/- 0.5 source texels

        if output_scale == 1:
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
        else:
            header = [
                "#version 450",
                "layout(local_size_x = 8, local_size_y = 8) in;",
                "layout(push_constant) uniform TileBounds {",
                "    ivec2 extent;",
                "    ivec2 origin;",
                "    ivec2 fullSize;",
                "    int pool_dim;",
                "    int out_scale;",
                "} pc;",
                "ivec2 g_pixel;",
                "ivec2 clampFull(ivec2 localCoord) {",
                "    ivec2 globalCoord = clamp(localCoord + pc.origin, ivec2(0), pc.fullSize - 1);",
                "    return clamp(globalCoord - pc.origin, ivec2(0), pc.extent - 1);",
                "}",
            ]

        input_filters: list[int] = []
        for binding_idx, name in enumerate(binds):
            use_linear = is_final and stage_scale == 2 and name == "MAIN"
            input_filters.append(1 if use_linear else 0)
            out_extent_expr = f"vec2(pc.extent * {stage_scale})" if stage_scale > 1 else "vec2(pc.extent)"
            header.extend(
                [
                    f"layout(set = 0, binding = {binding_idx}) uniform sampler2D uTex{binding_idx};",
                    f"#define {name}_pos ((vec2(g_pixel) + 0.5) / {out_extent_expr})",
                    f"#define {name}_pt (1.0 / vec2(pc.extent))",
                    f"#define {name}_size vec2(pc.extent)",
                    f"vec4 {name}_texOff(vec2 d) {{ return texelFetch(uTex{binding_idx}, clampFull(g_pixel + ivec2(d)), 0); }}",
                ]
            )
            if use_linear:
                header.append(
                    f"vec4 {name}_tex(vec2 p) {{ "
                    f"vec2 tc = clamp(p * vec2(pc.extent), vec2(0.5), vec2(pc.extent) - 0.5); "
                    f"return texture(uTex{binding_idx}, tc / float(pc.pool_dim)); }}"
                )
            else:
                header.append(
                    f"vec4 {name}_tex(vec2 p) {{ return texelFetch(uTex{binding_idx}, clampFull(ivec2(floor(p * vec2(pc.extent)))), 0); }}"
                )

        out_fmt = "rgba8" if is_final else "rgba16f"
        header.append(
            f"layout({out_fmt}, set = 0, binding = {len(binds)}) uniform writeonly image2D uOut;"
        )

        if is_final and stage_scale == 2:
            store_stmt = (
                "vec4 outVal = hook(); "
                "float outAlpha = MAIN_tex(MAIN_pos).a; "
                "imageStore(uOut, g_pixel, vec4(clamp(outVal.rgb, 0.0, 1.0), outAlpha));"
            )
        elif is_final:
            store_stmt = "vec4 outVal = hook(); imageStore(uOut, g_pixel, vec4(clamp(outVal.rgb, 0.0, 1.0), 1.0));"
        else:
            store_stmt = "imageStore(uOut, g_pixel, hook());"

        bound_expr = f"(pc.extent * {stage_scale})" if stage_scale > 1 else "pc.extent"
        compute_src = (
            "\n".join(header)
            + "\n"
            + body
            + "\nvoid main() {\n"
            + "    g_pixel = ivec2(gl_GlobalInvocationID.xy);\n"
            + f"    if (any(greaterThanEqual(g_pixel, {bound_expr}))) return;\n"
            + f"    {store_stmt}\n"
            + "}\n"
        )

        target_slot = idx + 1
        input_slots = [slot_of[b] for b in binds]
        stages.append(
            CompiledStage(
                target_slot=target_slot,
                wg_x=8,
                wg_y=8,
                dispatch_scale_x=stage_scale,
                dispatch_scale_y=stage_scale,
                input_slots=input_slots,
                input_filters=input_filters,
                compute_src=compute_src,
            )
        )
        slot_of[target_name] = target_slot
        slot_scales.append(stage_scale)
        halo_of[target_name] = stage_halo

    total_halo = halo_of["MAIN"]
    if total_halo > 32:
        raise ValueError(f"Unexpected total halo radius: {total_halo}")
    return stages, slot_scales, total_halo


def parse_artcnn_graph(glsl_source: str) -> tuple[list[CompiledStage], list[int], int]:
    """Translate an ArtCNN C4F16 MPV compute shader into Vulkan 1.0 compute stages (KAKV v2).

    Passes 0..5 output 2x packed RGBA16F feature maps (16 channels packed as 2x2 per 1x pixel).
    Pass 6 combines conv2d + conv2d_5 into a 1x RGBA16F 4-channel subpixel luma map.
    Pass 7 runs Depth-To-Space at 2x resolution and reconstructs RGB via exact BT.709
    constant-chroma luminance replacement while preserving linear-upscaled alpha.
    """
    sections = re.split(r"(?m)^//!DESC[^\n]*", glsl_source)[1:]
    if len(sections) < 2:
        raise ValueError("Unexpected ArtCNN pass count")

    slot_of: dict[str, int] = {"LUMA": 0}
    slot_scales: list[int] = [1]
    halo_of: dict[str, int] = {"LUMA": 0}
    stages: list[CompiledStage] = []

    common_header = [
        "#version 450",
        "layout(local_size_x = 8, local_size_y = 8) in;",
        "layout(push_constant) uniform TileBounds {",
        "    ivec2 extent;",
        "    ivec2 origin;",
        "    ivec2 fullSize;",
        "    int pool_dim;",
        "    int out_scale;",
        "} pc;",
        "ivec2 clampFull(ivec2 localCoord) {",
        "    ivec2 globalCoord = clamp(localCoord + pc.origin, ivec2(0), pc.fullSize - 1);",
        "    return clamp(globalCoord - pc.origin, ivec2(0), pc.extent - 1);",
        "}",
    ]

    for idx, section in enumerate(sections):
        binds = re.findall(r"(?m)^//!BIND\s+(\w+)\s*$", section)
        saves = re.findall(r"(?m)^//!SAVE\s+(\w+)\s*$", section)
        width_lines = re.findall(r"(?m)^//!WIDTH\s+(.+)$", section)
        is_final = idx == len(sections) - 1
        target_name = saves[0] if saves else "OUTPUT"

        if is_final:
            # Final Depth-To-Space pass: reconstruct full 2x RGBA from conv2d_6 luma + linear MAIN.
            if len(binds) != 1 or binds[0] not in slot_of:
                raise ValueError(f"ArtCNN final pass: unexpected binds {binds}")
            conv_slot = slot_of[binds[0]]
            stage_halo = halo_of[binds[0]] + 1
            compute_src = (
                "\n".join(common_header)
                + "\n"
                + "layout(set = 0, binding = 0) uniform sampler2D uTexMain;\n"
                + "layout(set = 0, binding = 1) uniform sampler2D uTexConv;\n"
                + "layout(rgba8, set = 0, binding = 2) uniform writeonly image2D uOut;\n"
                + "void main() {\n"
                + "    ivec2 g_pixel = ivec2(gl_GlobalInvocationID.xy);\n"
                + "    ivec2 outExtent = pc.extent * 2;\n"
                + "    if (any(greaterThanEqual(g_pixel, outExtent))) return;\n"
                + "    ivec2 srcPx = clampFull(g_pixel >> 1);\n"
                + "    int subIdx = (g_pixel.y & 1) * 2 + (g_pixel.x & 1);\n"
                + "    float yNew = clamp(texelFetch(uTexConv, srcPx, 0)[subIdx], 0.0, 1.0);\n"
                + "    vec2 srcCoord = clamp((vec2(g_pixel) + 0.5) * 0.5, vec2(0.5), vec2(pc.extent) - 0.5);\n"
                + "    vec4 baseRgba = texture(uTexMain, srcCoord / float(pc.pool_dim));\n"
                + "    float yOld = dot(baseRgba.rgb, vec3(0.2126, 0.7152, 0.0722));\n"
                + "    vec3 outRgb = clamp(baseRgba.rgb + vec3(yNew - yOld), 0.0, 1.0);\n"
                + "    imageStore(uOut, g_pixel, vec4(outRgb, baseRgba.a));\n"
                + "}\n"
            )
            target_slot = idx + 1
            stages.append(
                CompiledStage(
                    target_slot=target_slot,
                    wg_x=8,
                    wg_y=8,
                    dispatch_scale_x=2,
                    dispatch_scale_y=2,
                    input_slots=[0, conv_slot],
                    input_filters=[1, 0],
                    compute_src=compute_src,
                )
            )
            slot_of[target_name] = target_slot
            slot_scales.append(2)
            halo_of[target_name] = stage_halo
            continue

        if not binds or len(binds) > 16:
            raise ValueError(f"ArtCNN pass {idx}: invalid bind count ({len(binds)})")
        for b in binds:
            if b not in slot_of:
                raise ValueError(f"ArtCNN pass {idx}: unknown binding {b}")

        out_scale = 2 if (width_lines and "2.0 *" in width_lines[0]) else 1

        # Strip MPV directives and float16 extension/ifdef block so Vulkan 1.0 fp32 is used unconditionally.
        body_lines = [
            line
            for line in section.splitlines()
            if not line.startswith("//!")
            and not line.strip().startswith("#extension GL_EXT_shader_explicit_arithmetic_types_float16")
        ]
        body = "\n".join(body_lines)
        body = re.sub(
            r"#ifdef\s+GL_EXT_shader_explicit_arithmetic_types_float16[\s\S]*?#endif",
            "#define V4 vec4\n#define M4 mat4\n#define F float",
            body,
            count=1,
        )
        if "void hook()" not in body:
            raise ValueError(f"ArtCNN pass {idx}: missing void hook()")

        header = list(common_header)
        header.extend(
            [
                "vec4 kiraFetchLuma(sampler2D t, ivec2 c, int lod) {",
                "    vec4 s = texelFetch(t, clampFull(c), lod);",
                "    float y = dot(s.rgb, vec3(0.2126, 0.7152, 0.0722));",
                "    return vec4(y, y, y, s.a);",
                "}",
                "vec4 kiraFetchPacked2x(sampler2D t, ivec2 c, int lod) {",
                "    ivec2 px = clampFull(c >> 1);",
                "    return texelFetch(t, (px << 1) | (c & 1), lod);",
                "}",
            ]
        )

        for binding_idx, name in enumerate(binds):
            header.append(f"layout(set = 0, binding = {binding_idx}) uniform sampler2D uTex{binding_idx};")
            header.append(f"#define {name}_mul 1.0")
            if name == "LUMA":
                body = body.replace(f"texelFetch({name}_raw,", f"kiraFetchLuma(uTex{binding_idx},")
            else:
                body = body.replace(f"texelFetch({name}_raw,", f"kiraFetchPacked2x(uTex{binding_idx},")

        header.append(
            f"layout(rgba16f, set = 0, binding = {len(binds)}) uniform writeonly image2D uOut;"
        )
        bound_expr = "pc.extent * 2" if out_scale == 2 else "pc.extent"
        header.extend(
            [
                "void kiraStoreOut(ivec2 c, vec4 v) {",
                f"    if (all(lessThan(c, {bound_expr}))) {{",
                "        imageStore(uOut, c, v);",
                "    }",
                "}",
            ]
        )
        body = body.replace("imageStore(out_image,", "kiraStoreOut(")

        # Keep barrier() uniform across all invocations in the workgroup; bounds are checked in kiraStoreOut.
        compute_src = "\n".join(header) + "\n" + body + "\nvoid main() {\n    hook();\n}\n"

        target_slot = idx + 1
        input_slots = [slot_of[b] for b in binds]
        stages.append(
            CompiledStage(
                target_slot=target_slot,
                wg_x=8,
                wg_y=8,
                dispatch_scale_x=1,
                dispatch_scale_y=1,
                input_slots=input_slots,
                input_filters=[0] * len(input_slots),
                compute_src=compute_src,
            )
        )
        slot_of[target_name] = target_slot
        slot_scales.append(out_scale)
        halo_of[target_name] = max(halo_of[b] for b in binds) + 1

    total_halo = halo_of["OUTPUT"]
    if total_halo > 32:
        raise ValueError(f"Unexpected ArtCNN total halo radius: {total_halo}")
    return stages, slot_scales, total_halo


def compile_glsl_to_spirv(compiler: str, glsl_src: str, work_dir: Path, stem: str) -> bytes:
    glsl_file = work_dir / f"{stem}.comp"
    spv_file = work_dir / f"{stem}.spv"
    glsl_file.write_text(glsl_src, encoding="utf-8")
    res = subprocess.run(
        [compiler, "-V", "--target-env", "vulkan1.0", "-S", "comp", "-o", str(spv_file), str(glsl_file)],
        capture_output=True,
        text=True,
    )
    if res.returncode != 0:
        raise RuntimeError(f"glslangValidator failed for {stem}:\n{res.stdout}\n{res.stderr}")
    return spv_file.read_bytes()


def pack_model(
    spec: ModelSpec,
    stages: list[CompiledStage],
    slot_scales: list[int],
    halo: int,
    compiler: str,
    work_dir: Path,
) -> bytes:
    version = 1 if spec.scale == 1 else 2
    pack = bytearray()
    if version == 1:
        pack += struct.pack("<4sIIII", PACK_MAGIC, 1, halo, len(stages), len(slot_scales))
    else:
        pack += struct.pack("<4sIIIII", PACK_MAGIC, 2, spec.scale, halo, len(stages), len(slot_scales))
        pack += struct.pack("<" + "I" * len(slot_scales), *slot_scales)

    for pass_idx, st in enumerate(stages):
        spv = compile_glsl_to_spirv(compiler, st.compute_src, work_dir, f"{spec.key}_{pass_idx}")
        if version == 1:
            pack += struct.pack("<II", st.target_slot, len(st.input_slots))
            pack += struct.pack("<" + "I" * len(st.input_slots), *st.input_slots)
        else:
            pack += struct.pack(
                "<IIIIII",
                st.target_slot,
                st.wg_x,
                st.wg_y,
                st.dispatch_scale_x,
                st.dispatch_scale_y,
                len(st.input_slots),
            )
            pack += struct.pack("<" + "I" * len(st.input_slots), *st.input_slots)
            pack += struct.pack("<" + "I" * len(st.input_filters), *st.input_filters)
        pack += struct.pack("<I", len(spv))
        pack += spv

    return bytes(pack)


def main() -> None:
    parser = argparse.ArgumentParser(description="Compile Anime4K & ArtCNN models to .akv packs")
    parser.add_argument(
        "--output",
        type=Path,
        default=Path("assets/reader_restore"),
        help="Output directory for compiled .akv packs",
    )
    parser.add_argument(
        "--only",
        nargs="*",
        default=None,
        help="Optional subset of model keys to compile (preserves existing PROVENANCE entries for others)",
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

    provenance_path = out_dir / "PROVENANCE.json"
    existing_models: dict[str, dict[str, object]] = {}
    if args.only and provenance_path.exists():
        old_data = json.loads(provenance_path.read_text(encoding="utf-8"))
        existing_models = dict(old_data.get("models", {}))

    selected_keys = set(args.only) if args.only else {m.key for m in MODELS}
    unknown = selected_keys - {m.key for m in MODELS}
    if unknown:
        raise SystemExit(f"Unknown model keys: {sorted(unknown)}")

    with tempfile.TemporaryDirectory(prefix="kira_akv_") as tmp:
        work_dir = Path(tmp)

        anime4k_license = fetch_github_file(ANIME4K_REPO, ANIME4K_COMMIT, "LICENSE").decode("utf-8").strip()
        artcnn_license = fetch_github_file(ARTCNN_REPO, ARTCNN_COMMIT, "LICENSE").decode("utf-8").strip()
        combined_license = (
            "=== bloc97/Anime4K (MIT) ===\n\n"
            + anime4k_license
            + "\n\n=== Artoriuz/ArtCNN (MIT) ===\n\n"
            + artcnn_license
            + "\n"
        )
        (out_dir / "LICENSE.txt").write_text(combined_license, encoding="utf-8")

        models_meta: dict[str, dict[str, object]] = {}
        for spec in MODELS:
            if spec.key not in selected_keys:
                if spec.key in existing_models:
                    entry = dict(existing_models[spec.key])
                    entry.setdefault("upstream", spec.repo)
                    entry.setdefault("commit", spec.commit)
                    entry.setdefault("scale", spec.scale)
                    entry.setdefault("packVersion", 1 if spec.scale == 1 else 2)
                    models_meta[spec.key] = entry
                continue

            raw_bytes = fetch_github_file(spec.repo, spec.commit, spec.repo_path)
            source_text = raw_bytes.decode("utf-8")
            src_sha = hashlib.sha256(raw_bytes).hexdigest()

            if spec.family == "anime4k_1x":
                stages, slot_scales, halo = parse_anime4k_graph(source_text, output_scale=1)
            elif spec.family == "anime4k_2x":
                stages, slot_scales, halo = parse_anime4k_graph(source_text, output_scale=2)
            elif spec.family == "artcnn_2x":
                stages, slot_scales, halo = parse_artcnn_graph(source_text)
            else:
                raise ValueError(f"Unknown model family: {spec.family}")

            pack = pack_model(spec, stages, slot_scales, halo, args.compiler, work_dir)
            pack_file = out_dir / f"{spec.key}.akv"
            pack_file.write_bytes(pack)
            pack_sha = hashlib.sha256(pack).hexdigest()
            models_meta[spec.key] = {
                "upstream": spec.repo,
                "commit": spec.commit,
                "scale": spec.scale,
                "packVersion": 1 if spec.scale == 1 else 2,
                "sourceFile": spec.repo_path,
                "sourceSha256": src_sha,
                "packSha256": pack_sha,
                "passes": len(stages),
                "halo": halo,
                "packBytes": len(pack),
            }
            print(
                f"  compiled {spec.key}.akv (v{1 if spec.scale == 1 else 2}, {spec.scale}x): "
                f"{len(stages)} passes, halo={halo}, {len(pack) / 1024:.1f} KiB",
                flush=True,
            )

        provenance = {
            "upstreams": {
                ANIME4K_REPO: {
                    "url": f"https://github.com/{ANIME4K_REPO}",
                    "commit": ANIME4K_COMMIT,
                    "license": "MIT",
                },
                ARTCNN_REPO: {
                    "url": f"https://github.com/{ARTCNN_REPO}",
                    "commit": ARTCNN_COMMIT,
                    "license": "MIT",
                },
            },
            "models": models_meta,
        }
        provenance_path.write_text(
            json.dumps(provenance, indent=2, ensure_ascii=False) + "\n",
            encoding="utf-8",
        )


if __name__ == "__main__":
    main()
