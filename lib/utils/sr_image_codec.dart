import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';

import '../pages/reader/reader_ncnn_sr_engine.dart';
import '../pages/reader/reader_restore_engine.dart';

enum SrDecodeStatus { ok, skippedHighRes, tooLarge, tooSmall, error }

class SrDecodeResult {
  final SrDecodeStatus status;
  final int width;
  final int height;
  final String? error;

  const SrDecodeResult({
    required this.status,
    this.width = 0,
    this.height = 0,
    this.error,
  });

  bool get isOk => status == SrDecodeStatus.ok;
}

class SrEncodeResult {
  final bool ok;
  final int bytes;
  final String format;
  final String? outputPath;
  final String? error;

  const SrEncodeResult({
    required this.ok,
    this.bytes = 0,
    this.format = 'webp',
    this.outputPath,
    this.error,
  });
}

/// 超分原生离屏编解码接口。
///
/// Android 生产环境走独立解码/编码线程池 `MethodChannel('io.github.caolib.kira/sr_image_codec')`，
/// 直接在磁盘原图、临时 raw RGBA 与落盘 JPEG/WebP 间转换，完全不占用 UI Isolate 内存。
/// 非 Android 平台与主机侧单测使用纯 Dart 回退实现。
abstract interface class SrImageCodec {
  Future<SrDecodeResult> decodeToRawFile({
    required String inputPath,
    required String rawOutPath,
    required int scale,
    required bool onlyLowRes,
    int lowResThreshold = kReaderSrLowResShortEdgeThreshold,
    int? maxInputPixels,
    int? maxOutputPixels,
    int maxDimension = kReaderRestoreMaxDimension,
  });

  Future<SrEncodeResult> encodeRawFile({
    required String rawInPath,
    required String outputPath,
    required int width,
    required int height,
    String format = 'jpeg',
    int quality = 92,
    bool deleteRawAfter = true,
  });

  Future<SrEncodeResult> encodeRawFileToWebp({
    required String rawInPath,
    required String outputPath,
    required int width,
    required int height,
    int quality = 90,
    bool deleteRawAfter = true,
  }) => encodeRawFile(
    rawInPath: rawInPath,
    outputPath: outputPath,
    width: width,
    height: height,
    format: 'webp',
    quality: quality,
    deleteRawAfter: deleteRawAfter,
  );
}

class PlatformSrImageCodec implements SrImageCodec {
  static const MethodChannel _channel = MethodChannel(
    'io.github.caolib.kira/sr_image_codec',
  );

  final DartSrImageCodec _fallback = const DartSrImageCodec();

  const PlatformSrImageCodec();

  @override
  Future<SrDecodeResult> decodeToRawFile({
    required String inputPath,
    required String rawOutPath,
    required int scale,
    required bool onlyLowRes,
    int lowResThreshold = kReaderSrLowResShortEdgeThreshold,
    int? maxInputPixels,
    int? maxOutputPixels,
    int maxDimension = kReaderRestoreMaxDimension,
  }) async {
    final resolvedMaxIn =
        maxInputPixels ??
        (scale > 1 ? kReaderUpscaleMaxInputPixels : kReaderRestoreMaxPixels);
    final resolvedMaxOut =
        maxOutputPixels ??
        (scale > 1 ? kReaderUpscaleMaxOutputPixels : kReaderRestoreMaxPixels);

    if (!Platform.isAndroid) {
      return _fallback.decodeToRawFile(
        inputPath: inputPath,
        rawOutPath: rawOutPath,
        scale: scale,
        onlyLowRes: onlyLowRes,
        lowResThreshold: lowResThreshold,
        maxInputPixels: resolvedMaxIn,
        maxOutputPixels: resolvedMaxOut,
        maxDimension: maxDimension,
      );
    }

    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'decodeToRawFile',
        <String, Object?>{
          'inputPath': inputPath,
          'rawOutPath': rawOutPath,
          'scale': scale,
          'onlyLowRes': onlyLowRes,
          'lowResThreshold': lowResThreshold,
          'maxInputPixels': resolvedMaxIn,
          'maxOutputPixels': resolvedMaxOut,
          'maxDimension': maxDimension,
        },
      );
      if (raw == null) {
        return const SrDecodeResult(
          status: SrDecodeStatus.error,
          error: '原生解码返回空结果',
        );
      }
      final status = switch (raw['status'] as String?) {
        'ok' => SrDecodeStatus.ok,
        'skipped_high_res' => SrDecodeStatus.skippedHighRes,
        'too_large' => SrDecodeStatus.tooLarge,
        'too_small' => SrDecodeStatus.tooSmall,
        _ => SrDecodeStatus.error,
      };
      return SrDecodeResult(
        status: status,
        width: (raw['width'] as num?)?.toInt() ?? 0,
        height: (raw['height'] as num?)?.toInt() ?? 0,
        error: raw['error'] as String?,
      );
    } on MissingPluginException {
      return _fallback.decodeToRawFile(
        inputPath: inputPath,
        rawOutPath: rawOutPath,
        scale: scale,
        onlyLowRes: onlyLowRes,
        lowResThreshold: lowResThreshold,
        maxInputPixels: resolvedMaxIn,
        maxOutputPixels: resolvedMaxOut,
        maxDimension: maxDimension,
      );
    } catch (e) {
      return SrDecodeResult(status: SrDecodeStatus.error, error: '$e');
    }
  }

  @override
  Future<SrEncodeResult> encodeRawFile({
    required String rawInPath,
    required String outputPath,
    required int width,
    required int height,
    String format = 'jpeg',
    int quality = 92,
    bool deleteRawAfter = true,
  }) async {
    if (!Platform.isAndroid) {
      return _fallback.encodeRawFile(
        rawInPath: rawInPath,
        outputPath: outputPath,
        width: width,
        height: height,
        format: format,
        quality: quality,
        deleteRawAfter: deleteRawAfter,
      );
    }

    try {
      final raw = await _channel
          .invokeMapMethod<String, dynamic>('encodeRawFile', <String, Object?>{
            'rawInPath': rawInPath,
            'outputPath': outputPath,
            'width': width,
            'height': height,
            'format': format,
            'quality': quality,
            'deleteRawAfter': deleteRawAfter,
          });
      if (raw == null) {
        return const SrEncodeResult(ok: false, error: '原生编码返回空结果');
      }
      final ok = raw['status'] == 'ok';
      return SrEncodeResult(
        ok: ok,
        bytes: (raw['bytes'] as num?)?.toInt() ?? 0,
        format: (raw['format'] as String?) ?? format,
        outputPath: (raw['outputPath'] as String?) ?? outputPath,
        error: raw['error'] as String?,
      );
    } on MissingPluginException {
      return _fallback.encodeRawFile(
        rawInPath: rawInPath,
        outputPath: outputPath,
        width: width,
        height: height,
        format: format,
        quality: quality,
        deleteRawAfter: deleteRawAfter,
      );
    } catch (e) {
      return SrEncodeResult(ok: false, error: '$e');
    }
  }

  @override
  Future<SrEncodeResult> encodeRawFileToWebp({
    required String rawInPath,
    required String outputPath,
    required int width,
    required int height,
    int quality = 90,
    bool deleteRawAfter = true,
  }) => encodeRawFile(
    rawInPath: rawInPath,
    outputPath: outputPath,
    width: width,
    height: height,
    format: 'webp',
    quality: quality,
    deleteRawAfter: deleteRawAfter,
  );
}

/// 非 Android 平台与测试环境回退编解码器。
class DartSrImageCodec implements SrImageCodec {
  const DartSrImageCodec();

  @override
  Future<SrDecodeResult> decodeToRawFile({
    required String inputPath,
    required String rawOutPath,
    required int scale,
    required bool onlyLowRes,
    int lowResThreshold = kReaderSrLowResShortEdgeThreshold,
    int? maxInputPixels,
    int? maxOutputPixels,
    int maxDimension = kReaderRestoreMaxDimension,
  }) async {
    final resolvedMaxIn =
        maxInputPixels ??
        (scale > 1 ? kReaderUpscaleMaxInputPixels : kReaderRestoreMaxPixels);
    final resolvedMaxOut =
        maxOutputPixels ??
        (scale > 1 ? kReaderUpscaleMaxOutputPixels : kReaderRestoreMaxPixels);

    ui.Codec? codec;
    ui.Image? image;
    try {
      final srcFile = File(inputPath);
      if (!await srcFile.exists()) {
        return const SrDecodeResult(
          status: SrDecodeStatus.error,
          error: 'Source image file missing',
        );
      }
      final bytes = await srcFile.readAsBytes();
      if (bytes.isEmpty) {
        return const SrDecodeResult(
          status: SrDecodeStatus.error,
          error: 'Source image file empty',
        );
      }
      codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      image = frame.image;
      final w = image.width;
      final h = image.height;

      if (w < 16 || h < 16) {
        return SrDecodeResult(
          status: SrDecodeStatus.tooSmall,
          width: w,
          height: h,
        );
      }

      if (onlyLowRes && scale > 1 && math.min(w, h) >= lowResThreshold) {
        return SrDecodeResult(
          status: SrDecodeStatus.skippedHighRes,
          width: w,
          height: h,
        );
      }

      final safeScale = scale.clamp(1, 4);
      final outW = w * safeScale;
      final outH = h * safeScale;
      if (w > maxDimension ||
          h > maxDimension ||
          outW > maxDimension ||
          outH > maxDimension ||
          w * h > resolvedMaxIn ||
          outW * outH > resolvedMaxOut) {
        return SrDecodeResult(
          status: SrDecodeStatus.tooLarge,
          width: w,
          height: h,
        );
      }

      final rgba = await image.toByteData();
      if (rgba == null) {
        return const SrDecodeResult(
          status: SrDecodeStatus.error,
          error: 'Failed to read RGBA pixels',
        );
      }
      final outFile = File(rawOutPath);
      await outFile.parent.create(recursive: true);
      final tmp = File(
        '$rawOutPath.${DateTime.now().microsecondsSinceEpoch}.tmp',
      );
      await tmp.writeAsBytes(
        rgba.buffer.asUint8List(rgba.offsetInBytes, rgba.lengthInBytes),
      );
      await _replaceAtomically(tmp, outFile);
      return SrDecodeResult(status: SrDecodeStatus.ok, width: w, height: h);
    } catch (e) {
      return SrDecodeResult(status: SrDecodeStatus.error, error: '$e');
    } finally {
      image?.dispose();
      codec?.dispose();
    }
  }

  @override
  Future<SrEncodeResult> encodeRawFile({
    required String rawInPath,
    required String outputPath,
    required int width,
    required int height,
    String format = 'jpeg',
    int quality = 92,
    bool deleteRawAfter = true,
  }) async {
    final rawFile = File(rawInPath);
    ui.Image? image;
    try {
      if (!await rawFile.exists()) {
        return const SrEncodeResult(ok: false, error: 'Raw RGBA file missing');
      }
      final rgba = await rawFile.readAsBytes();
      final expected = width * height * 4;
      if (rgba.length != expected) {
        return const SrEncodeResult(
          ok: false,
          error: 'Raw RGBA file size mismatch',
        );
      }
      final completer = Completer<ui.Image>();
      ui.decodeImageFromPixels(
        rgba,
        width,
        height,
        ui.PixelFormat.rgba8888,
        completer.complete,
      );
      image = await completer.future;
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      if (png == null) {
        return const SrEncodeResult(ok: false, error: 'PNG encode failed');
      }
      final bytes = png.buffer.asUint8List(
        png.offsetInBytes,
        png.lengthInBytes,
      );
      final outFile = File(outputPath);
      await outFile.parent.create(recursive: true);
      final tmp = File(
        '$outputPath.${DateTime.now().microsecondsSinceEpoch}.tmp',
      );
      await tmp.writeAsBytes(bytes);
      await _replaceAtomically(tmp, outFile);
      return SrEncodeResult(
        ok: true,
        bytes: bytes.length,
        format: format,
        outputPath: outFile.path,
      );
    } catch (e) {
      return SrEncodeResult(ok: false, error: '$e');
    } finally {
      image?.dispose();
      if (deleteRawAfter) {
        try {
          if (await rawFile.exists()) await rawFile.delete();
        } catch (_) {}
      }
    }
  }

  @override
  Future<SrEncodeResult> encodeRawFileToWebp({
    required String rawInPath,
    required String outputPath,
    required int width,
    required int height,
    int quality = 90,
    bool deleteRawAfter = true,
  }) => encodeRawFile(
    rawInPath: rawInPath,
    outputPath: outputPath,
    width: width,
    height: height,
    format: 'webp',
    quality: quality,
    deleteRawAfter: deleteRawAfter,
  );

  static Future<void> _replaceAtomically(File src, File dst) async {
    try {
      await src.rename(dst.path);
    } catch (_) {
      if (await dst.exists()) {
        try {
          await dst.delete();
        } catch (_) {}
      }
      try {
        await src.rename(dst.path);
      } catch (_) {
        await src.copy(dst.path);
        await src.delete();
      }
    }
  }
}
