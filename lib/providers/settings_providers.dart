import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/comment_settings.dart';
import '../models/theme_settings.dart';
import '../models/user_manager.dart';
import 'app_providers.dart';

/// Provides the [CommentSettings] sub-store from [UserManager].
final commentSettingsProvider = Provider<CommentSettings>((ref) {
  return ref.watch(userManagerProvider).comment;
});

/// Provides the [ThemeSettings] sub-store from [UserManager].
final themeSettingsProvider = Provider<ThemeSettings>((ref) {
  return ref.watch(userManagerProvider).theme;
});
