/// 历史版本超分/修复临时磁盘缓存目录名常量。
///
/// 现役缓存已迁移至 `SrDiskCache`（`lib/utils/sr_disk_cache.dart`）；
/// 保留本常量仅供缓存管理与统计页清理旧版残留目录。
abstract final class ReaderSrDiskCache {
  static const String dirName = 'kira_sr_disk_cache';
}
