import 'dart:io';

import 'package:flutter/services.dart';

/// Android SAF（`ACTION_CREATE_DOCUMENT`）流式另存为通道。
///
/// 无需申请 `MANAGE_EXTERNAL_STORAGE` 即可把数 GB 的 `.kirapack` 资源包
/// 从应用私有暂存目录以 256 KB 分块流式写入用户通过系统文件选择器指定的任意目录
///（Download / Documents / SD 卡等），零 OOM 且不受 Android 10+ 分区存储限制。
class SafFileExporter {
  SafFileExporter._();

  static const MethodChannel _channel = MethodChannel(
    'io.github.caolib.kira/saf_export',
  );

  static bool get isSupported => Platform.isAndroid;

  /// 调起系统「另存为」文档选择器并将 [sourcePath] 流式写入目标 URI。
  ///
  /// 用户取消时返回 `null`；成功返回目标 `content://` URI 字符串；失败抛出异常。
  static Future<String?> saveFileToSaf({
    required String sourcePath,
    required String suggestedName,
    String mimeType = 'application/octet-stream',
  }) async {
    if (!isSupported) return null;
    final uri = await _channel.invokeMethod<String>('saveFileToSaf', {
      'sourcePath': sourcePath,
      'suggestedName': suggestedName,
      'mimeType': mimeType,
    });
    return (uri == null || uri.isEmpty) ? null : uri;
  }
}
