/// Only explicitly registered preferences may leave this device or be restored.
/// Add new portable settings here with their actual SharedPreferences type.
enum BackupCategory {
  settings,
  readingHistory,
  readingStatistics,
  bookmarks,
  account;

  bool get isSensitive => this == account;
}

abstract final class BackupSchema {
  /// 已移除功能的遗留键，导入旧备份时静默跳过，不阻断其余分类恢复。
  static const retiredKeys = {
    'comment_auto_load_all',
    'logo_index',
    'zhipu_api_key',
    'zhipu_base_url',
    'zhipu_api_format',
    'zhipu_model',
    'zhipu_custom_models',
    'zhipu_auto_summary',
    'zhipu_auto_summary_min',
    'zhipu_auto_summary_timing',
    'zhipu_spoiler_analysis',
    'zhipu_spoiler_warn',
    'zhipu_summary_collapsed',
    'zhipu_summary_enabled',
    'zhipu_active_preset',
    'zhipu_prompt_presets',
    'ai_providers',
    'ai_active_provider',
    'reader_floating_next_chapter',
    'reader_floating_next_chapter_x',
    'reader_floating_next_chapter_y',
  };

  static const accountKeys = {
    'user_token',
    'user_username',
    'user_nickname',
    'user_avatar',
    'user_account_id',
    'user_id',
    'saved_username',
    'saved_password',
    'saved_credentials',
    'auto_login',
    'login_source',
    'copy_login_host',
    'copy_login_custom_hosts',
  };

  static const _boolKeys = {
    'amoled_dark',
    'app_logging_enabled',
    'auto_check_clipboard_shared_links',
    'auto_check_update',
    'auto_login',
    'back_exit_confirm',
    'banner_visible',
    'bottom_nav_show_labels',
    'comic_filter_enabled',
    'comment_block_group_spam',
    'comment_block_no_remind',
    'comment_compact_layout',
    'comment_preload',
    'comment_show_avatar',
    'comment_show_time',
    'comment_show_user_name',
    'copy_auto_update',
    'discover_list_view',
    'download_chapter_comments',
    'image_viewer_auto_rotate_landscape',
    'nav_browse_history_local',
    'nav_floating_enabled',
    'nav_swipe_enabled',
    'network_auto_test_enabled',
    'reader_ai_sr_enabled',
    'reader_auto_scroll_enabled',
    'reader_auto_scroll_resume',
    'reader_auto_scroll_smooth',
    'reader_continuous_reading',
    'reader_double_tap_image_viewer',
    'reader_first_page_single',
    'reader_instant_page_turn',
    'reader_keep_screen_on',
    'reader_long_press_zoom_enabled',
    'reader_page_rtl',
    'reader_page_vertical',
    'reader_reading_stats_enabled',
    'reader_reading_stats_novel_show_activity_chart',
    'reader_reading_stats_novel_show_overview',
    'reader_reading_stats_novel_show_tags',
    'reader_reading_stats_show_comics',
    'reader_reading_stats_show_novels',
    'reader_reading_stats_show_activity_chart',
    'reader_reading_stats_show_overview',
    'reader_reading_stats_show_tags',
    'reader_sr_bg_charging_only',
    'reader_sr_bg_pause_low_battery',
    'reader_sr_only_low_res',
    'reader_sr_persist_vulkan_cache',
    'reader_sr_prefetch_next',
    'reader_sr_protect_downloaded_cache',
    'reader_sr_reuse_any_profile',
    'reader_status_overlay',
    'reader_status_overlay_battery',
    'reader_status_overlay_fps',
    'reader_status_overlay_network',
    'reader_status_overlay_page',
    'reader_status_overlay_time',
    'reader_volume_key',
    'novel_status_overlay',
    'novel_status_overlay_battery',
    'novel_status_overlay_chapter',
    'novel_status_overlay_fps',
    'novel_status_overlay_network',
    'novel_status_overlay_page',
    'novel_status_overlay_seeded',
    'novel_status_overlay_follow_theme',
    'novel_status_overlay_time',
    'pica_auto_punch_in',
    'pica_hide_entry',
    'remote_notice_enabled',
    'use_dynamic_color',
    'use_update_mirror',
  };

  static const _intKeys = {
    'api_route',
    'comment_initial_pages',
    'custom_theme_color',
    'download_image_concurrency',
    'image_load_timeout',
    'image_retry_count',
    'image_viewer_landscape_rotation',
    'network_auto_test_interval_hours',
    'network_proxy_mode',
    'network_proxy_port',
    'network_proxy_type',
    'network_selection_mode',
    'pref_display_mode_refresh_rate',
    'reader_mode',
    'reader_preload_count',
    'reader_reading_stats_chart_style',
    'reader_reading_stats_novel_chart_style',
    'reader_scroll_direction',
    'reader_sr_auto_queue_chapters',
    'reader_sr_cache_limit_mb',
    'reader_sr_prefetch_count',
    'reader_status_overlay_foreground',
    'reader_status_overlay_background',
    'reader_status_overlay_position',
    'novel_status_overlay_foreground',
    'novel_status_overlay_background',
    'novel_status_overlay_position',
    'theme_mode',
  };

  static const _doubleKeys = {
    'card_shadow_elevation',
    'comment_font_scale',
    'dark_mode_cover_brightness',
    'default_font_size',
    'reader_auto_scroll_distance',
    'reader_auto_scroll_pause',
    'reader_auto_scroll_resume_delay',
    'reader_auto_scroll_speed',
    'reader_dimming',
    'reader_horizontal_image_scale',
    'reader_image_gap',
    'reader_long_press_zoom_pan_sensitivity',
    'reader_sharpness',
    'reader_sharpness_restore',
    'reader_status_overlay_opacity',
    'reader_vertical_width_ratio',
    'novel_status_overlay_opacity',
  };

  static const _stringKeys = {
    'app_font_family',
    'app_logging_minimum_level',
    'auto_check_update_frequency',
    'bookshelf_ordering',
    'bottom_nav_label_mode',
    'copy_api_host',
    'copy_app_version',
    'copy_version_code',
    'copy_home_section_collapsed',
    'copy_login_host',
    'desktop_font_family',
    'discover_source',
    'locale',
    'login_source',
    'manga_home_source',
    'network_fixed_node_host',
    'network_proxy_host',
    'pica_api_route',
    'pica_custom_api_host',
    'pica_image_quality',
    'pica_last_punch_date',
    'reader_ai_sr_model_id',
    'reader_chapter_end_action',
    'reader_fast_upscale_mode',
    'reader_novel_settings_v1',
    'reader_page_layout',
    'reader_restore_last_mode',
    'reader_restore_level',
    'reader_restore_mode',
    'reader_restore_soft_level',
    'reader_sr_cache_format',
    'reader_sr_performance_mode',
    'saved_credentials',
    'saved_password',
    'saved_username',
    'theme_color',
    'theme_variant',
    'update_channel',
    'update_mirror_prefix',
    'user_avatar',
    'user_account_id',
    'user_id',
    'user_nickname',
    'user_token',
    'user_username',
  };

  static const _listKeys = {
    'comic_filter_blocked_keywords',
    'comic_filter_blocked_themes',
    'comment_blocked_users',
    'comment_blockwords',
    'copy_login_custom_hosts',
    'nav_order',
    'pica_blocked_categories',
    'pica_blocked_tags',
    'pica_hidden_categories',
    'reader_reading_stats_section_order',
    'reader_reading_stats_novel_section_order',
    'reader_status_overlay_order',
    'novel_status_overlay_order',
    'update_mirror_custom_prefixes',
  };

  static BackupCategory? categoryOf(String key) {
    if (key.startsWith('reading_history_') ||
        key.startsWith('novel_reading_history_') ||
        key == 'bookshelf_seen_chapters_v1' ||
        key == 'novel_bookshelf_seen_chapters_v1') {
      return BackupCategory.readingHistory;
    }
    if (key == 'reading_stats_v1') return BackupCategory.readingStatistics;
    if (key == 'comic_bookmarks_v1' ||
        key == 'novel_bookmarks_v1' ||
        key == 'comic_bookmark_groups_v1' ||
        key == 'novel_bookmark_groups_v1') {
      return BackupCategory.bookmarks;
    }
    if (accountKeys.contains(key)) return BackupCategory.account;
    return typeOf(key) == null ? null : BackupCategory.settings;
  }

  static String? typeOf(String key) {
    if (_boolKeys.contains(key)) return 'bool';
    if (_intKeys.contains(key)) return 'int';
    if (_doubleKeys.contains(key)) return 'double';
    if (_listKeys.contains(key)) return 'string_list';
    if (_stringKeys.contains(key) ||
        key.startsWith('reading_history_') ||
        key.startsWith('novel_reading_history_') ||
        key == 'bookshelf_seen_chapters_v1' ||
        key == 'novel_bookshelf_seen_chapters_v1' ||
        key == 'reading_stats_v1' ||
        key == 'comic_bookmarks_v1' ||
        key == 'novel_bookmarks_v1' ||
        key == 'comic_bookmark_groups_v1' ||
        key == 'novel_bookmark_groups_v1') {
      return 'string';
    }
    return null;
  }
}
