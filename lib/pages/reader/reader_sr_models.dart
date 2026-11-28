/// 内置与自定义 ncnn AI 超分辨率模型元数据清单。
///
/// 所有内置模型均锁定上游 Git commit 与 SHA-256 校验值，按需下载至
/// `ApplicationSupportDirectory/sr_models/<id>/`，不计入初始安装包体积。
class ReaderSrModelSpec {
  final String id;
  final String name;
  final String description;
  final String upstream;
  final String license;
  final int scale;
  final int prepadding;
  final bool syncGap;
  final String inputBlob;
  final String outputBlob;
  final String paramUrl;
  final String binUrl;
  final String paramSha256;
  final String binSha256;
  final int paramBytes;
  final int binBytes;
  final bool isCustom;

  const ReaderSrModelSpec({
    required this.id,
    required this.name,
    required this.description,
    required this.upstream,
    required this.license,
    required this.scale,
    required this.prepadding,
    required this.syncGap,
    required this.inputBlob,
    required this.outputBlob,
    required this.paramUrl,
    required this.binUrl,
    required this.paramSha256,
    required this.binSha256,
    required this.paramBytes,
    required this.binBytes,
    this.isCustom = false,
  });

  int get totalBytes => paramBytes + binBytes;

  Map<String, dynamic> toCustomMetaJson() => {
    'id': id,
    'name': name,
    'description': description,
    'scale': scale,
    'prepadding': prepadding,
    'syncGap': syncGap,
    'inputBlob': inputBlob,
    'outputBlob': outputBlob,
    'paramBytes': paramBytes,
    'binBytes': binBytes,
  };

  factory ReaderSrModelSpec.fromCustomMetaJson(Map<String, dynamic> json) {
    final id = (json['id'] as String? ?? '').trim();
    final name = (json['name'] as String? ?? id).trim();
    return ReaderSrModelSpec(
      id: id,
      name: name,
      description: (json['description'] as String? ?? '').trim(),
      upstream: 'local',
      license: 'custom',
      scale: ((json['scale'] as num?)?.toInt() ?? 2).clamp(1, 4),
      prepadding: ((json['prepadding'] as num?)?.toInt() ?? 10).clamp(0, 64),
      syncGap: json['syncGap'] as bool? ?? false,
      inputBlob: (json['inputBlob'] as String? ?? '').trim(),
      outputBlob: (json['outputBlob'] as String? ?? '').trim(),
      paramUrl: '',
      binUrl: '',
      paramSha256: '',
      binSha256: '',
      paramBytes: (json['paramBytes'] as num?)?.toInt() ?? 0,
      binBytes: (json['binBytes'] as num?)?.toInt() ?? 0,
      isCustom: true,
    );
  }
}

/// 固定的上游模型仓库 commit。
const String _kUpscaylCommit = '4b6d2cfa59c7442af115dfc6e50fd8d7d40b96ef';
const String _kRealCuganCommit = '395302c5c70f1bff604c974e92e0a87e45c9f9ee';

/// 官方推荐的 4 款轻量 2× 漫画/二次元 ncnn 模型。
const List<ReaderSrModelSpec> kBuiltInSrModels = <ReaderSrModelSpec>[
  ReaderSrModelSpec(
    id: 'compact_2x',
    name: 'Real-ESRGAN Compact 2×',
    description: 'realesr-animevideov3-x2 · 体积小速度快，适合日常彩漫与通用清晰化',
    upstream: 'xinntao/Real-ESRGAN (via upscayl/custom-models)',
    license: 'BSD-3-Clause',
    scale: 2,
    prepadding: 10,
    syncGap: false,
    inputBlob: 'data',
    outputBlob: 'output',
    paramUrl:
        'https://raw.githubusercontent.com/upscayl/custom-models/$_kUpscaylCommit/models/realesr-animevideov3-x2.param',
    binUrl:
        'https://raw.githubusercontent.com/upscayl/custom-models/$_kUpscaylCommit/models/realesr-animevideov3-x2.bin',
    paramSha256:
        'b88ff4f00ebf019a7fdac17fdd45a7fd3665d37509efc5baf2e4da2e24420a04',
    binSha256:
        '548a36f9c3f4ab8da56cd3b13badf23968bee207b396dad14d04b830e5f2ab2d',
    paramBytes: 3173,
    binBytes: 1247368,
  ),
  ReaderSrModelSpec(
    id: 'cugan_pro_conservative_2x',
    name: 'Real-CUGAN Pro 保守 2×',
    description: 'up2x-conservative · 保留黑白网点与细线质感，几乎不涂抹',
    upstream: 'nihui/realcugan-ncnn-vulkan',
    license: 'MIT',
    scale: 2,
    prepadding: 18,
    syncGap: true,
    inputBlob: 'in0',
    outputBlob: 'out0',
    paramUrl:
        'https://raw.githubusercontent.com/nihui/realcugan-ncnn-vulkan/$_kRealCuganCommit/models/models-pro/up2x-conservative.param',
    binUrl:
        'https://raw.githubusercontent.com/nihui/realcugan-ncnn-vulkan/$_kRealCuganCommit/models/models-pro/up2x-conservative.bin',
    paramSha256:
        '0ce323af8f840a68f7d43df195cb413184583f8ee3c43a3c1fdcb1c7b7f56821',
    binSha256:
        '087b4f1836a084f432752503c9e12246a4f8446cfa2c5c919fcf490961b5b4f1',
    paramBytes: 4765,
    binBytes: 2573648,
  ),
  ReaderSrModelSpec(
    id: 'cugan_se_denoise2x_2x',
    name: 'Real-CUGAN SE 均衡降噪 2×',
    description: 'up2x-denoise2x · 漫画压图去噪与线条锐利度均衡推荐',
    upstream: 'nihui/realcugan-ncnn-vulkan',
    license: 'MIT',
    scale: 2,
    prepadding: 18,
    syncGap: true,
    inputBlob: 'in0',
    outputBlob: 'out0',
    paramUrl:
        'https://raw.githubusercontent.com/nihui/realcugan-ncnn-vulkan/$_kRealCuganCommit/models/models-se/up2x-denoise2x.param',
    binUrl:
        'https://raw.githubusercontent.com/nihui/realcugan-ncnn-vulkan/$_kRealCuganCommit/models/models-se/up2x-denoise2x.bin',
    paramSha256:
        '4b3b5c5710ad1d00503c8243417aa75f13fe497723e8b4952e8b1abfc08f9b84',
    binSha256:
        '47427a52badebfbd7bb6db97196a2844c553f7f2bb93c9527b26347bea0430e7',
    paramBytes: 4761,
    binBytes: 2573648,
  ),
  ReaderSrModelSpec(
    id: 'cugan_pro_denoise3x_2x',
    name: 'Real-CUGAN Pro 强力降噪 2×',
    description: 'up2x-denoise3x · 针对重度 JPEG 块效应与低清老漫画扫图',
    upstream: 'nihui/realcugan-ncnn-vulkan',
    license: 'MIT',
    scale: 2,
    prepadding: 18,
    syncGap: true,
    inputBlob: 'in0',
    outputBlob: 'out0',
    paramUrl:
        'https://raw.githubusercontent.com/nihui/realcugan-ncnn-vulkan/$_kRealCuganCommit/models/models-pro/up2x-denoise3x.param',
    binUrl:
        'https://raw.githubusercontent.com/nihui/realcugan-ncnn-vulkan/$_kRealCuganCommit/models/models-pro/up2x-denoise3x.bin',
    paramSha256:
        '0ce323af8f840a68f7d43df195cb413184583f8ee3c43a3c1fdcb1c7b7f56821',
    binSha256:
        '815fe3bf3f14f010f4f7a26ab6d2c47330d80c789720639088ccfaf013cec651',
    paramBytes: 4765,
    binBytes: 2573648,
  ),
];

ReaderSrModelSpec? findBuiltInSrModel(String id) {
  for (final model in kBuiltInSrModels) {
    if (model.id == id) return model;
  }
  return null;
}
