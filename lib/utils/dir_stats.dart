import 'dart:io';
import 'dart:isolate';

/// 单个大文件统计条目（用于缓存详情展示）。
class DirFileStatEntry {
  final String path;
  final String name;
  final int sizeBytes;

  const DirFileStatEntry({
    required this.path,
    required this.name,
    required this.sizeBytes,
  });
}

/// 目录扫描聚合统计结果（文件数、总字节数与体积最大的前 K 个条目）。
class DirScanStats {
  final int fileCount;
  final int sizeBytes;
  final List<DirFileStatEntry> topItems;

  const DirScanStats({
    this.fileCount = 0,
    this.sizeBytes = 0,
    this.topItems = const [],
  });
}

/// 统一字节格式化，供缓存管理、个人页、收藏图库与下载页复用。
String formatStorageBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(kb < 10 ? 1 : 0)} KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(mb < 10 ? 1 : 0)} MB';
  final gb = mb / 1024;
  return '${gb.toStringAsFixed(2)} GB';
}

/// 在后台 Isolate 递归统计单个目录的体积与文件数；启用 [collectItems] 时仅维护
/// 有界 Top-[maxItems] 列表，避免对上万个缓存文件全量建表排序。
Future<DirScanStats> scanDirectoryStats(
  String dirPath, {
  bool collectItems = false,
  int maxItems = 80,
}) => Isolate.run(
  () => _scanDirectoryStatsSync(
    dirPath,
    collectItems: collectItems,
    maxItems: maxItems,
  ),
);

/// 在单次后台 Isolate 调用中统计多个目录总大小及指定临时目录下的 .apk 安装包体积。
Future<int> sumCacheDirectoriesAndApks({
  required List<String> directoryPaths,
  String? apkRootDirPath,
}) => Isolate.run(
  () => _sumDirectoriesAndApksSync(directoryPaths, apkRootDirPath),
);

/// 在后台 Isolate 同时统计目录总大小与一级子目录数（用于离线下载概览）。
Future<({int sizeBytes, int childDirCount})> scanDirectorySizeAndChildDirs(
  String dirPath,
) => Isolate.run(() => _scanDirectorySizeAndChildDirsSync(dirPath));

DirScanStats _scanDirectoryStatsSync(
  String dirPath, {
  required bool collectItems,
  required int maxItems,
}) {
  final directory = Directory(dirPath);
  if (!directory.existsSync()) return const DirScanStats();

  var fileCount = 0;
  var sizeBytes = 0;
  final top = <DirFileStatEntry>[];
  var minTopBytes = -1;
  final sep = Platform.pathSeparator;
  final prefix = dirPath.endsWith(sep) ? dirPath : '$dirPath$sep';

  try {
    for (final entity in directory.listSync(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is! File) continue;
      fileCount += 1;
      var len = 0;
      try {
        len = entity.lengthSync();
        sizeBytes += len;
      } catch (_) {}

      if (collectItems && maxItems > 0) {
        if (top.length < maxItems || len > minTopBytes) {
          final path = entity.path;
          final relative = path.startsWith(prefix)
              ? path.substring(prefix.length)
              : entity.uri.pathSegments.last;
          final entry = DirFileStatEntry(
            path: path,
            name: relative,
            sizeBytes: len,
          );
          if (top.length < maxItems) {
            top.add(entry);
            if (top.length == maxItems) {
              top.sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
              minTopBytes = top.last.sizeBytes;
            }
          } else {
            // 有序插入并淘汰末尾最小项（O(K), K <= 80，远快于万级全量排序）。
            var insertAt = top.length - 1;
            while (insertAt > 0 && top[insertAt - 1].sizeBytes < len) {
              top[insertAt] = top[insertAt - 1];
              insertAt--;
            }
            top[insertAt] = entry;
            minTopBytes = top.last.sizeBytes;
          }
        }
      }
    }
  } catch (_) {}

  if (collectItems && top.length > 1 && top.length < maxItems) {
    top.sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
  }
  return DirScanStats(
    fileCount: fileCount,
    sizeBytes: sizeBytes,
    topItems: top,
  );
}

int _sumDirectoriesAndApksSync(List<String> dirPaths, String? apkRootPath) {
  var total = 0;
  for (final path in dirPaths) {
    total += _scanDirectoryStatsSync(
      path,
      collectItems: false,
      maxItems: 0,
    ).sizeBytes;
  }
  if (apkRootPath != null && apkRootPath.isNotEmpty) {
    final apkDir = Directory(apkRootPath);
    if (apkDir.existsSync()) {
      try {
        for (final entity in apkDir.listSync(followLinks: false)) {
          if (entity is File && entity.path.toLowerCase().endsWith('.apk')) {
            try {
              total += entity.lengthSync();
            } catch (_) {}
          }
        }
      } catch (_) {}
    }
  }
  return total;
}

({int sizeBytes, int childDirCount}) _scanDirectorySizeAndChildDirsSync(
  String dirPath,
) {
  final dir = Directory(dirPath);
  if (!dir.existsSync()) return (sizeBytes: 0, childDirCount: 0);
  var childDirs = 0;
  try {
    for (final entity in dir.listSync(followLinks: false)) {
      if (entity is Directory) childDirs++;
    }
  } catch (_) {}
  final stats = _scanDirectoryStatsSync(
    dirPath,
    collectItems: false,
    maxItems: 0,
  );
  return (sizeBytes: stats.sizeBytes, childDirCount: childDirs);
}
