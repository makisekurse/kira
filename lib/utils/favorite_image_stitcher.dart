import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

/// 双页跨页无缝拼接工具：将屏幕视觉上的左页与右页合成为单张无损 PNG 宽图。
///
/// - 两页高度一致时 1:1 像素对齐无缝拼接，零插值失真；
/// - 高度存在轻微差异时按统一高度等比缩放对齐，消除上下锯齿或黑边；
/// - 总像素超出 [maxTotalPixels]（默认 24M 像素，如两张 4K 超分图合拼）时
///   等比温和限幅，防止低内存设备导出 PNG 时 OOM。
abstract final class FavoriteImageStitcher {
  static const int defaultMaxTotalPixels = 24 * 1000 * 1000;

  static Future<Uint8List> stitchSpreadImages({
    required Uint8List leftBytes,
    required Uint8List rightBytes,
    int maxTotalPixels = defaultMaxTotalPixels,
  }) async {
    final leftImage = await _decodeImage(leftBytes);
    ui.Image? rightImage;
    try {
      rightImage = await _decodeImage(rightBytes);
      return await _composeSideBySide(
        left: leftImage,
        right: rightImage,
        maxTotalPixels: maxTotalPixels,
      );
    } finally {
      leftImage.dispose();
      rightImage?.dispose();
    }
  }

  static Future<ui.Image> _decodeImage(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(bytes);
    try {
      final frame = await codec.getNextFrame();
      return frame.image;
    } finally {
      codec.dispose();
    }
  }

  static Future<Uint8List> _composeSideBySide({
    required ui.Image left,
    required ui.Image right,
    required int maxTotalPixels,
  }) async {
    final lw = left.width;
    final lh = left.height;
    final rw = right.width;
    final rh = right.height;
    if (lw <= 0 || lh <= 0 || rw <= 0 || rh <= 0) {
      throw StateError('无法拼接无效尺寸的图片');
    }

    // 高度不同时统一到较大高度（等比计算各自宽度），避免裁剪画面内容。
    var targetHeight = math.max(lh, rh).toDouble();
    var leftDrawWidth = lh == targetHeight
        ? lw.toDouble()
        : lw * (targetHeight / lh);
    var rightDrawWidth = rh == targetHeight
        ? rw.toDouble()
        : rw * (targetHeight / rh);
    var totalWidth = leftDrawWidth + rightDrawWidth;

    final estimatedPixels = totalWidth * targetHeight;
    if (maxTotalPixels > 0 && estimatedPixels > maxTotalPixels) {
      final scale = math.sqrt(maxTotalPixels / estimatedPixels);
      targetHeight = math.max(1.0, (targetHeight * scale).floorToDouble());
      leftDrawWidth = math.max(1.0, (leftDrawWidth * scale).roundToDouble());
      rightDrawWidth = math.max(1.0, (rightDrawWidth * scale).roundToDouble());
      totalWidth = leftDrawWidth + rightDrawWidth;
    }

    final outWidth = math.max(1, totalWidth.round());
    final outHeight = math.max(1, targetHeight.round());
    final leftWidthInt = math.max(1, leftDrawWidth.round());
    final rightWidthInt = math.max(1, outWidth - leftWidthInt);

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(
      recorder,
      ui.Rect.fromLTWH(0, 0, outWidth.toDouble(), outHeight.toDouble()),
    );
    final paint = ui.Paint()..filterQuality = ui.FilterQuality.high;

    canvas.drawImageRect(
      left,
      ui.Rect.fromLTWH(0, 0, lw.toDouble(), lh.toDouble()),
      ui.Rect.fromLTWH(0, 0, leftWidthInt.toDouble(), outHeight.toDouble()),
      paint,
    );
    canvas.drawImageRect(
      right,
      ui.Rect.fromLTWH(0, 0, rw.toDouble(), rh.toDouble()),
      ui.Rect.fromLTWH(
        leftWidthInt.toDouble(),
        0,
        rightWidthInt.toDouble(),
        outHeight.toDouble(),
      ),
      paint,
    );

    final picture = recorder.endRecording();
    ui.Image? composed;
    try {
      composed = await picture.toImage(outWidth, outHeight);
      final byteData = await composed.toByteData(
        format: ui.ImageByteFormat.png,
      );
      if (byteData == null) {
        throw StateError('无法编码拼接后的跨页图片');
      }
      return byteData.buffer.asUint8List(
        byteData.offsetInBytes,
        byteData.lengthInBytes,
      );
    } finally {
      composed?.dispose();
      picture.dispose();
    }
  }
}
