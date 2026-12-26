part of '../cache_management_page.dart';

extension _CacheEntryFormat on _CacheManagementPageState {
  bool _isAiConfigKey(String key) {
    if (_CacheManagementPageState._aiConfigKeys.contains(key)) return true;
    if (key.startsWith('ai_')) return true;
    return key.startsWith('zhipu_') &&
        !key.startsWith('zhipu_chapter_summary_');
  }

  _CacheCategory _categoryOf(String key) {
    if (key.startsWith(AppPersistentCache.prefix)) {
      return _CacheCategory.persistentCache;
    }
    if (_CacheManagementPageState._accountKeys.contains(key) ||
        key.startsWith('user_') ||
        SecureCredentialStore.logicalKeyForPreference(key) != null ||
        key.startsWith(SecureCredentialStore.preferencePrefix)) {
      return _CacheCategory.account;
    }
    if (key.startsWith('novel_reading_history_') ||
        key.startsWith('novel_bookmarks')) {
      return _CacheCategory.novelHistory;
    }
    if (key.startsWith('reading_history_')) return _CacheCategory.mangaHistory;
    if (key.startsWith('reading_stats_')) return _CacheCategory.mangaHistory;
    if (key.startsWith('comic_bookmarks')) return _CacheCategory.mangaHistory;
    if (key.startsWith('zhipu_chapter_summary_')) {
      return _CacheCategory.aiSummaryCache;
    }
    if (_looksLikeSettingKey(key)) return _CacheCategory.appSettings;
    return _CacheCategory.other;
  }

  String _persistentCacheGroupOf(String key) {
    final normalizedKey = key.startsWith(AppPersistentCache.prefix)
        ? key.substring(AppPersistentCache.prefix.length)
        : key;
    final group = normalizedKey.split('_').first.trim();
    return group.isEmpty ? 'other' : group;
  }

  bool _looksLikeSettingKey(String key) {
    const settingPrefixes = <String>[
      'theme_',
      'custom_theme_',
      'dark_mode_',
      'bottom_nav_',
      'nav_',
      'last_nav_',
      'desktop_font_',
      'bookshelf_',
      'reader_',
      'image_',
      'comment_',
      'comic_filter_',
      'auto_check_',
      'skipped_update_',
      'update_mirror_',
      'use_update_mirror',
      'disclaimer_',
      'discover_',
      'api_route',
      'banner_',
      'download_',
      'local_bookshelf_',
      'backup_',
    ];
    return settingPrefixes.any(key.startsWith);
  }

  bool _isProtectedCredentialKey(
    String key,
  ) => switch (SecureCredentialStore.logicalKeyForPreference(key)) {
    // Removing the rollback key strands a pending encrypted restore. Removing
    // the migration marker can revive already-cleared legacy saved accounts.
    'backup_rollback_key_v1' || 'credentials_migrated_to_secure' => true,
    _ => false,
  };

  bool _isSensitiveKey(String key) {
    if (SecureCredentialStore.logicalKeyForPreference(key) != null ||
        key.startsWith(SecureCredentialStore.preferencePrefix)) {
      return true;
    }
    final normalized = key.toLowerCase();
    return normalized.contains('password') ||
        normalized.contains('token') ||
        key == 'saved_credentials';
  }

  void _toggleSensitive(String key) {
    _setState(() {
      if (!_revealedSensitiveKeys.add(key)) {
        _revealedSensitiveKeys.remove(key);
      }
    });
  }

  static final _whitespaceRe = RegExp(r'\s+');

  Future<String> _resolveEntryValue(_CacheEntry entry) async {
    final path = entry.filePath;
    if (path != null && path.isNotEmpty) {
      final raw = await AppStorage.cache.readFileEntryRaw(path);
      return _formatRawValue(entry, raw ?? entry.value);
    }
    return _formatValue(entry);
  }

  String _formatValue(_CacheEntry entry) => _formatRawValue(entry, entry.value);

  String _formatRawValue(_CacheEntry entry, Object? rawValue) {
    final revealSensitive = _revealedSensitiveKeys.contains(entry.key);
    final displayValue = _displayValue(
      entry,
      rawValue: rawValue,
      revealSensitive: revealSensitive,
    );
    const encoder = JsonEncoder.withIndent('  ');
    if (displayValue is String) return displayValue;
    if (displayValue is num || displayValue is bool || displayValue == null) {
      return displayValue.toString();
    }
    return encoder.convert(displayValue);
  }

  Object? _displayValue(
    _CacheEntry entry, {
    required Object? rawValue,
    required bool revealSensitive,
  }) {
    final decoded = _decodeValue(rawValue);
    final value = entry.category == _CacheCategory.persistentCache
        ? _decodeCachePayload(decoded)
        : decoded;
    if (!revealSensitive) {
      return _maskSensitiveValue(value, entryKey: entry.key);
    }
    return value;
  }

  Object? _decodeValue(Object? value) {
    if (value is String) {
      final trimmed = value.trim();
      if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
        try {
          return jsonDecode(trimmed);
        } catch (_) {
          return value;
        }
      }
    }
    return value;
  }

  Object? _decodeCachePayload(Object? value) {
    if (value is Map && value.containsKey(AppPersistentCache.dataKey)) {
      return {
        'data': value[AppPersistentCache.dataKey],
        if (value[AppPersistentCache.expiresAtKey] != null)
          'expiresAt': _formatEpochMillis(
            value[AppPersistentCache.expiresAtKey],
          ),
      };
    }
    return value;
  }

  Object? _maskSensitiveValue(Object? value, {String? entryKey}) {
    if (entryKey != null && _isSensitiveKey(entryKey)) {
      return '••••••';
    }
    if (value is Map) {
      return value.map((key, child) {
        final name = key.toString();
        final masked = _isSensitiveField(name)
            ? '••••••'
            : _maskSensitiveValue(child);
        return MapEntry(name, masked);
      });
    }
    if (value is List) {
      return value.map(_maskSensitiveValue).toList(growable: false);
    }
    return value;
  }

  bool _isSensitiveField(String key) {
    final normalized = key.toLowerCase();
    return normalized.contains('password') || normalized.contains('token');
  }

  String _formatEpochMillis(Object? value) {
    final millis = value is int
        ? value
        : value is num
        ? value.toInt()
        : int.tryParse(value?.toString() ?? '');
    if (millis == null) return value?.toString() ?? '';
    final local = DateTime.fromMillisecondsSinceEpoch(millis).toLocal();
    final year = local.year.toString().padLeft(4, '0');
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    final second = local.second.toString().padLeft(2, '0');
    return '$year-$month-$day $hour:$minute:$second';
  }

  String _preview(_CacheEntry entry) {
    final revealSensitive = _revealedSensitiveKeys.contains(entry.key);
    if (entry.sensitive && !revealSensitive) {
      return '••••••';
    }
    final snippet = entry.previewSnippet;
    if (snippet != null && snippet.isNotEmpty) {
      final compact = snippet.replaceAll(_whitespaceRe, ' ').trim();
      if (compact.length <= 80) return compact;
      return '${compact.substring(0, 80)}...';
    }
    final raw = entry.value;
    if (raw is String && raw.length > 512 && !entry.sensitive) {
      final head = raw.substring(0, 240);
      final lower = head.toLowerCase();
      if (!lower.contains('password') && !lower.contains('token')) {
        final compact = head.replaceAll(_whitespaceRe, ' ').trim();
        if (compact.length <= 80) return compact;
        return '${compact.substring(0, 80)}...';
      }
    }
    final value = _formatValue(entry).replaceAll(_whitespaceRe, ' ').trim();
    if (value.length <= 80) return value;
    return '${value.substring(0, 80)}...';
  }

  int _estimateEntrySize(String key, Object? value) {
    return utf8.encode(key).length +
        utf8.encode(_encodeSizeValue(value)).length;
  }

  String _encodeSizeValue(Object? value) {
    if (value is String) return value;
    return jsonEncode(value);
  }

  String _formatBytes(int bytes) => formatStorageBytes(bytes);
}
