import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';

import '../models/favorite_image.dart';
import 'app_logger.dart';
import 'app_platform.dart';

/// Photo-library operations shared by the comic and novel image viewers.
abstract final class ReaderImageSaver {
  static String? get _defaultAlbum => AppPlatform.isIOS ? null : 'kira';

  static Future<bool> requestAccess() async {
    final toAlbum = _defaultAlbum != null;
    return await Gal.hasAccess(toAlbum: toAlbum) ||
        await Gal.requestAccess(toAlbum: toAlbum);
  }

  /// 清理路径/文件名中的非法字符并限制长度，确保跨设备 MediaStore 安全。
  static String sanitizeSegment(String raw, {int maxLength = 44}) {
    final cleaned = raw
        .trim()
        .replaceAll(RegExp(r'[\\/:*?"<>|\r\n\t]+'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceAll(RegExp(r'^[.\s_]+|[.\s_]+$'), '');
    if (cleaned.isEmpty) return '';
    if (cleaned.length <= maxLength) return cleaned;
    return cleaned.substring(0, maxLength).trimRight();
  }

  /// 为按作品分相册导出生成 Android 系统相册目录名（iOS 保持默认相册）。
  static String? albumForWork(String workName) {
    if (AppPlatform.isIOS) return null;
    final safe = sanitizeSegment(workName, maxLength: 36);
    if (safe.isEmpty) return _defaultAlbum;
    return 'kira - $safe';
  }

  /// 为收藏图片生成清晰可读的导出文件名（不含扩展名）。
  static String exportBaseNameForFavorite(FavoriteImage image) {
    final parts = <String>[];
    final work = sanitizeSegment(image.displayWorkName, maxLength: 28);
    if (work.isNotEmpty) parts.add(work);
    final chap = sanitizeSegment(image.chapterOrVolumeName, maxLength: 24);
    if (chap.isNotEmpty) parts.add(chap);
    if (image.isSpreadStitch) {
      final a = image.pageNumber;
      final b = image.spreadEndPageNumber!;
      parts.add('P${a <= b ? a : b}-${a <= b ? b : a}');
    } else {
      parts.add('P${image.pageNumber}');
    }
    return parts.isEmpty ? 'kira' : parts.join('_');
  }

  static Future<void> save(
    Uint8List bytes, {
    String? album,
    String? fileBaseName,
  }) async {
    final extension = imageExtension(bytes);
    final targetAlbum = AppPlatform.isIOS
        ? null
        : (album != null && album.trim().isNotEmpty
              ? album.trim()
              : _defaultAlbum);
    final safeBase = fileBaseName != null
        ? sanitizeSegment(fileBaseName, maxLength: 64)
        : '';
    final effectiveBase = safeBase.isNotEmpty ? safeBase : 'kira';

    if (AppPlatform.isIOS && extension == '.webp') {
      // Gal's native file path API force-unwraps PhotoKit's asset request.
      // Convert WebP before crossing that boundary instead of risking a native
      // crash on formats PhotoKit cannot import as a file.
      final codec = await ui.instantiateImageCodec(bytes);
      try {
        final frame = await codec.getNextFrame();
        try {
          final data = await frame.image.toByteData(
            format: ui.ImageByteFormat.png,
          );
          if (data == null) throw StateError('Unable to encode image as PNG');
          await Gal.putImageBytes(
            data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
            name: '$effectiveBase.png',
          );
        } finally {
          frame.image.dispose();
        }
      } finally {
        codec.dispose();
      }
      return;
    }
    if (extension != '.webp') {
      await Gal.putImageBytes(
        bytes,
        album: targetAlbum,
        name: '$effectiveBase$extension',
      );
      return;
    }

    // Keep the existing Android WebP workaround, with an isolated temporary
    // directory so simultaneous viewers cannot overwrite each other's files.
    final directory = await (await getTemporaryDirectory()).createTemp(
      'kira_save_',
    );
    try {
      final file = File('${directory.path}/$effectiveBase.webp');
      await file.writeAsBytes(bytes, flush: true);
      await Gal.putImage(file.path, album: targetAlbum);
    } finally {
      try {
        await directory.delete(recursive: true);
      } catch (error, stack) {
        unawaited(
          AppLogger.instance.recordWarning(
            error,
            stackTrace: stack,
            source: 'reader_image_saver.cleanup',
          ),
        );
      }
    }
  }

  static String imageExtension(Uint8List bytes) {
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return '.webp';
    }
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4e &&
        bytes[3] == 0x47) {
      return '.png';
    }
    if (bytes.length >= 6 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46) {
      return '.gif';
    }
    return '.jpg';
  }
}
