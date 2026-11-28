import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../models/user_manager.dart';
import '../../utils/app_logger.dart';
import 'reader_sr_models.dart';

/// 本地已安装超分模型的路径与元数据解析结果。
class InstalledSrModel {
  final ReaderSrModelSpec spec;
  final String paramPath;
  final String binPath;
  final int sizeBytes;

  const InstalledSrModel({
    required this.spec,
    required this.paramPath,
    required this.binPath,
    required this.sizeBytes,
  });
}

/// 管理 ncnn AI 超分模型的按需下载、SHA-256 校验、镜像回退、自定义导入与清理。
class ReaderSrModelManager {
  ReaderSrModelManager._({
    Future<Directory> Function()? rootDirProvider,
    Dio? dio,
  }) : _rootDirProvider = rootDirProvider ?? _defaultRootDirProvider,
       _dio = dio;

  static final ReaderSrModelManager instance = ReaderSrModelManager._();

  /// 测试用构造器，允许注入临时目录与假 Dio。
  factory ReaderSrModelManager.forTest({
    required Future<Directory> Function() rootDirProvider,
    Dio? dio,
  }) => ReaderSrModelManager._(rootDirProvider: rootDirProvider, dio: dio);

  static const String directoryName = 'sr_models';
  static const String _paramFileName = 'model.param';
  static const String _binFileName = 'model.bin';
  static const String _metaFileName = 'meta.json';
  static const String _ncnnParamMagic = '7767517';

  final Future<Directory> Function() _rootDirProvider;
  final Dio? _dio;

  static Future<Directory> _defaultRootDirProvider() async {
    final supportDir = await getApplicationSupportDirectory();
    return Directory(p.join(supportDir.path, directoryName));
  }

  Future<Directory> rootDirectory() async {
    final dir = await _rootDirProvider();
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<Directory> _modelDir(String modelId) async {
    final root = await rootDirectory();
    return Directory(p.join(root.path, modelId));
  }

  /// 返回全部可用模型（内置 4 款 + 本地已导入的自定义模型）。
  Future<List<ReaderSrModelSpec>> listAllModels() async {
    final custom = await listCustomModels();
    return [...kBuiltInSrModels, ...custom];
  }

  /// 扫描并返回所有自定义导入的 ncnn 模型。
  Future<List<ReaderSrModelSpec>> listCustomModels() async {
    final root = await _rootDirProvider();
    if (!await root.exists()) return const [];
    final results = <ReaderSrModelSpec>[];
    await for (final entity in root.list(followLinks: false)) {
      if (entity is! Directory) continue;
      final id = p.basename(entity.path);
      if (findBuiltInSrModel(id) != null) continue;
      final paramFile = File(p.join(entity.path, _paramFileName));
      final binFile = File(p.join(entity.path, _binFileName));
      if (!await paramFile.exists() || !await binFile.exists()) continue;

      final metaFile = File(p.join(entity.path, _metaFileName));
      ReaderSrModelSpec? spec;
      if (await metaFile.exists()) {
        try {
          final decoded = jsonDecode(await metaFile.readAsString());
          if (decoded is Map<String, dynamic>) {
            spec = ReaderSrModelSpec.fromCustomMetaJson(decoded);
          }
        } catch (e, st) {
          unawaited(
            AppLogger.instance.recordWarning(
              e,
              stackTrace: st,
              source: 'sr_models.read_meta',
            ),
          );
        }
      }
      spec ??= ReaderSrModelSpec(
        id: id,
        name: id,
        description: '',
        upstream: 'local',
        license: 'custom',
        scale: 2,
        prepadding: 10,
        syncGap: false,
        inputBlob: '',
        outputBlob: '',
        paramUrl: '',
        binUrl: '',
        paramSha256: '',
        binSha256: '',
        paramBytes: await paramFile.length(),
        binBytes: await binFile.length(),
        isCustom: true,
      );
      if (spec.id.isNotEmpty) {
        results.add(spec);
      }
    }
    results.sort((a, b) => a.name.compareTo(b.name));
    return results;
  }

  /// 返回所有本地已安装（含内置已下载和自定义导入）的模型及实际磁盘大小。
  Future<List<InstalledSrModel>> listInstalledModels() async {
    final all = await listAllModels();
    final installed = <InstalledSrModel>[];
    for (final spec in all) {
      final item = await resolveInstalled(spec.id, specOverride: spec);
      if (item != null) installed.add(item);
    }
    return installed;
  }

  Future<bool> isInstalled(String modelId) async {
    if (modelId.isEmpty) return false;
    final dir = await _modelDir(modelId);
    final paramFile = File(p.join(dir.path, _paramFileName));
    final binFile = File(p.join(dir.path, _binFileName));
    return await paramFile.exists() &&
        await binFile.exists() &&
        await paramFile.length() > 0 &&
        await binFile.length() > 0;
  }

  Future<InstalledSrModel?> resolveInstalled(
    String modelId, {
    ReaderSrModelSpec? specOverride,
  }) async {
    if (modelId.isEmpty) return null;
    final dir = await _modelDir(modelId);
    final paramFile = File(p.join(dir.path, _paramFileName));
    final binFile = File(p.join(dir.path, _binFileName));
    if (!await paramFile.exists() || !await binFile.exists()) return null;

    final paramLen = await paramFile.length();
    final binLen = await binFile.length();
    if (paramLen <= 0 || binLen <= 0) return null;

    var spec = specOverride ?? findBuiltInSrModel(modelId);
    if (spec == null) {
      final metaFile = File(p.join(dir.path, _metaFileName));
      if (await metaFile.exists()) {
        try {
          final decoded = jsonDecode(await metaFile.readAsString());
          if (decoded is Map<String, dynamic>) {
            spec = ReaderSrModelSpec.fromCustomMetaJson(decoded);
          }
        } catch (_) {}
      }
      spec ??= ReaderSrModelSpec(
        id: modelId,
        name: modelId,
        description: '',
        upstream: 'local',
        license: 'custom',
        scale: 2,
        prepadding: 10,
        syncGap: false,
        inputBlob: '',
        outputBlob: '',
        paramUrl: '',
        binUrl: '',
        paramSha256: '',
        binSha256: '',
        paramBytes: paramLen,
        binBytes: binLen,
        isCustom: true,
      );
    }

    return InstalledSrModel(
      spec: spec,
      paramPath: paramFile.path,
      binPath: binFile.path,
      sizeBytes: paramLen + binLen,
    );
  }

  List<String> _candidateUrls(String rawUrl) {
    final user = UserManager();
    if (!user.useUpdateMirror) {
      return [rawUrl];
    }
    final prefixes = UserManager.updateMirrorFallbackChain(
      user.updateMirrorPrefix,
      user.customUpdateMirrorPrefixes,
    );
    return [for (final prefix in prefixes) '$prefix$rawUrl', rawUrl];
  }

  Future<void> _downloadVerifiedFile({
    required Dio dio,
    required String rawUrl,
    required String expectedSha256,
    required File partFile,
    required void Function(int received, int total)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final urls = _candidateUrls(rawUrl);
    Object? lastError;

    for (final url in urls) {
      if (cancelToken?.isCancelled ?? false) {
        throw DioException.requestCancelled(
          requestOptions: RequestOptions(path: url),
          reason: 'cancelled',
        );
      }
      if (await partFile.exists()) {
        await partFile.delete();
      }
      try {
        await dio.download(
          url,
          partFile.path,
          cancelToken: cancelToken,
          onReceiveProgress: onProgress,
          options: Options(
            receiveTimeout: const Duration(minutes: 3),
            sendTimeout: const Duration(seconds: 30),
          ),
        );
        if (expectedSha256.isNotEmpty) {
          final actual = await _sha256File(partFile);
          if (actual.toLowerCase() != expectedSha256.toLowerCase()) {
            throw FormatException(
              'SHA-256 校验失败（期望 ${expectedSha256.substring(0, 8)}，实际 ${actual.substring(0, 8)}）',
            );
          }
        }
        return;
      } catch (e) {
        lastError = e;
        if (await partFile.exists()) {
          try {
            await partFile.delete();
          } catch (_) {}
        }
        if (e is DioException && e.type == DioExceptionType.cancel) {
          rethrow;
        }
      }
    }
    throw lastError ?? StateError('模型下载失败');
  }

  /// 下载并校验指定的内置模型。
  Future<InstalledSrModel> downloadModel(
    ReaderSrModelSpec spec, {
    void Function(double progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    if (spec.isCustom || spec.paramUrl.isEmpty || spec.binUrl.isEmpty) {
      throw ArgumentError('自定义模型不支持在线下载: ${spec.id}');
    }
    final dir = await _modelDir(spec.id);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    final dio =
        _dio ??
        Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 20),
            followRedirects: true,
          ),
        );
    final paramPart = File(p.join(dir.path, '$_paramFileName.part'));
    final binPart = File(p.join(dir.path, '$_binFileName.part'));
    final paramTarget = File(p.join(dir.path, _paramFileName));
    final binTarget = File(p.join(dir.path, _binFileName));

    try {
      onProgress?.call(0.02);
      await _downloadVerifiedFile(
        dio: dio,
        rawUrl: spec.paramUrl,
        expectedSha256: spec.paramSha256,
        partFile: paramPart,
        cancelToken: cancelToken,
        onProgress: null,
      );
      onProgress?.call(0.08);

      final expectedBinTotal = spec.binBytes > 0 ? spec.binBytes : 1;
      await _downloadVerifiedFile(
        dio: dio,
        rawUrl: spec.binUrl,
        expectedSha256: spec.binSha256,
        partFile: binPart,
        cancelToken: cancelToken,
        onProgress: (received, total) {
          final denom = total > 0 ? total : expectedBinTotal;
          final ratio = (received / denom).clamp(0.0, 1.0);
          onProgress?.call(0.08 + ratio * 0.90);
        },
      );

      // 校验 param magic，防止上游错误页通过。
      if (!await _isValidNcnnParamFile(paramPart)) {
        throw const FormatException('下载的 .param 文件不是有效的 ncnn 模型');
      }

      if (await paramTarget.exists()) await paramTarget.delete();
      if (await binTarget.exists()) await binTarget.delete();
      await paramPart.rename(paramTarget.path);
      await binPart.rename(binTarget.path);
      onProgress?.call(1.0);

      final installed = await resolveInstalled(spec.id, specOverride: spec);
      if (installed == null) {
        throw StateError('模型写入后校验失败');
      }
      return installed;
    } catch (_) {
      for (final f in [paramPart, binPart]) {
        if (await f.exists()) {
          try {
            await f.delete();
          } catch (_) {}
        }
      }
      rethrow;
    }
  }

  /// 导入用户本地的自定义 ncnn `.param` + `.bin` 模型。
  Future<InstalledSrModel> importCustomModel({
    required String displayName,
    required File paramFile,
    required File binFile,
    int scale = 2,
    int prepadding = 10,
    bool syncGap = false,
  }) async {
    if (!await paramFile.exists() || !await binFile.exists()) {
      throw const FileSystemException('选择的模型文件不存在');
    }
    if (!await _isValidNcnnParamFile(paramFile)) {
      throw const FormatException('所选 .param 文件缺少 ncnn 魔数 7767517');
    }
    final binLen = await binFile.length();
    final paramLen = await paramFile.length();
    if (binLen <= 0 || paramLen <= 0) {
      throw const FormatException('所选模型文件为空');
    }

    final cleanName = displayName.trim().isEmpty
        ? p.basenameWithoutExtension(paramFile.path)
        : displayName.trim();
    final slug = _sanitizeId(cleanName);
    final id = 'custom_${slug}_${DateTime.now().millisecondsSinceEpoch}';

    final dir = await _modelDir(id);
    await dir.create(recursive: true);

    final paramTarget = File(p.join(dir.path, _paramFileName));
    final binTarget = File(p.join(dir.path, _binFileName));
    final metaTarget = File(p.join(dir.path, _metaFileName));

    await paramFile.copy(paramTarget.path);
    await binFile.copy(binTarget.path);

    // 若 .param 内含 gap0..gap3 则自动启用 Real-CUGAN syncGap，提升兼容性。
    final paramText = await paramTarget.readAsString();
    final hasCuganGaps =
        paramText.contains('gap0') &&
        paramText.contains('gap1') &&
        paramText.contains('gap2') &&
        paramText.contains('gap3');

    final spec = ReaderSrModelSpec(
      id: id,
      name: cleanName,
      description: '本地导入的 ncnn $scale× 模型',
      upstream: 'local',
      license: 'custom',
      scale: scale.clamp(1, 4),
      prepadding: hasCuganGaps ? 18 : prepadding.clamp(0, 64),
      syncGap: syncGap || hasCuganGaps,
      inputBlob: '',
      outputBlob: '',
      paramUrl: '',
      binUrl: '',
      paramSha256: '',
      binSha256: '',
      paramBytes: paramLen,
      binBytes: binLen,
      isCustom: true,
    );
    await metaTarget.writeAsString(jsonEncode(spec.toCustomMetaJson()));

    return InstalledSrModel(
      spec: spec,
      paramPath: paramTarget.path,
      binPath: binTarget.path,
      sizeBytes: paramLen + binLen,
    );
  }

  /// 删除单个已下载/导入的模型。
  Future<void> deleteModel(String modelId) async {
    if (modelId.isEmpty) return;
    final dir = await _modelDir(modelId);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }

  /// 删除全部已下载/导入的 AI 超分模型。
  Future<void> deleteAllModels() async {
    final root = await _rootDirProvider();
    if (await root.exists()) {
      await root.delete(recursive: true);
    }
  }

  static Future<bool> _isValidNcnnParamFile(File file) async {
    try {
      final raf = await file.open();
      try {
        final header = await raf.read(32);
        final firstLine = utf8
            .decode(header, allowMalformed: true)
            .split(RegExp(r'[\r\n]'))
            .first
            .trim();
        return firstLine == _ncnnParamMagic;
      } finally {
        await raf.close();
      }
    } catch (_) {
      return false;
    }
  }

  static Future<String> _sha256File(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString();
  }

  static String _sanitizeId(String name) {
    final cleaned = name
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    return cleaned.isEmpty ? 'model' : cleaned;
  }
}
