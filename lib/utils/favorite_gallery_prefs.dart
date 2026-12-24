import 'package:flutter/services.dart' show MissingPluginException;

import 'app_storage.dart';

/// 图片列表排序方式。
enum FavoriteImageSortOrder { newest, oldest, workName, chapterPage }

/// 「按作品查看」列表排序方式。
enum FavoriteWorkSortOrder { recent, mostImages, workName }

/// 「图片收藏」画廊浏览偏好快照（键名统一归入 `image_` 偏好前缀族）。
class FavoriteGalleryPrefs {
  static const _keyIsMasonry = 'image_favorite_is_masonry';
  static const _keyImageSort = 'image_favorite_sort_order';
  static const _keyWorkSort = 'image_favorite_work_sort_order';
  static const _keyWorkCompact = 'image_favorite_work_compact';

  final bool isMasonry;
  final FavoriteImageSortOrder imageSort;
  final FavoriteWorkSortOrder workSort;
  final bool workCompact;

  const FavoriteGalleryPrefs({
    this.isMasonry = true,
    this.imageSort = FavoriteImageSortOrder.newest,
    this.workSort = FavoriteWorkSortOrder.recent,
    this.workCompact = true,
  });

  static Future<FavoriteGalleryPrefs> load() async {
    try {
      final prefs = await AppStorage.sharedPreferences();
      final isMasonry = prefs.getBool(_keyIsMasonry) ?? true;
      final imageSortName = prefs.getString(_keyImageSort);
      final workSortName = prefs.getString(_keyWorkSort);
      final workCompact = prefs.getBool(_keyWorkCompact) ?? true;
      return FavoriteGalleryPrefs(
        isMasonry: isMasonry,
        imageSort: FavoriteImageSortOrder.values.firstWhere(
          (e) => e.name == imageSortName,
          orElse: () => FavoriteImageSortOrder.newest,
        ),
        workSort: FavoriteWorkSortOrder.values.firstWhere(
          (e) => e.name == workSortName,
          orElse: () => FavoriteWorkSortOrder.recent,
        ),
        workCompact: workCompact,
      );
    } on MissingPluginException {
      return const FavoriteGalleryPrefs();
    }
  }

  static Future<void> saveIsMasonry(bool value) async {
    try {
      final prefs = await AppStorage.sharedPreferences();
      await prefs.setBool(_keyIsMasonry, value);
    } on MissingPluginException {
      // 精简测试环境忽略。
    }
  }

  static Future<void> saveImageSort(FavoriteImageSortOrder value) async {
    try {
      final prefs = await AppStorage.sharedPreferences();
      await prefs.setString(_keyImageSort, value.name);
    } on MissingPluginException {
      // 精简测试环境忽略。
    }
  }

  static Future<void> saveWorkSort(FavoriteWorkSortOrder value) async {
    try {
      final prefs = await AppStorage.sharedPreferences();
      await prefs.setString(_keyWorkSort, value.name);
    } on MissingPluginException {
      // 精简测试环境忽略。
    }
  }

  static Future<void> saveWorkCompact(bool value) async {
    try {
      final prefs = await AppStorage.sharedPreferences();
      await prefs.setBool(_keyWorkCompact, value);
    } on MissingPluginException {
      // 精简测试环境忽略。
    }
  }
}
