part of '../user_manager.dart';

extension UserManagerAppSettingsPart on UserManager {
  Future<void> setUpdateCheckFrequency(UpdateCheckFrequency frequency) async {
    await _writeUpdatePreference(
      (prefs) =>
          prefs.setString(UserManager._keyUpdateCheckFrequency, frequency.name),
    );
    _updateCheckFrequency = frequency;
    _notifyListeners();
  }

  Future<void> recordUpdateCheckSuccess(String channel, {DateTime? at}) async {
    final milliseconds = (at ?? DateTime.now()).millisecondsSinceEpoch;
    await _writeUpdatePreference(
      (prefs) => prefs.setInt(
        '${UserManager._keyUpdateLastSuccessPrefix}$channel',
        milliseconds,
      ),
    );
    _updateLastSuccess[channel] = milliseconds;
  }

  Future<void> _writeUpdatePreference(
    Future<bool> Function(SharedPreferences prefs) write,
  ) async {
    final prefs = await AppStorage.sharedPreferences();
    try {
      if (!await write(prefs)) {
        throw StateError('Failed to save update preference');
      }
    } catch (error, stack) {
      await AppLogger.instance.recordWarning(
        error,
        stackTrace: stack,
        source: 'user_manager.update_settings',
      );
      // The plugin updates its memory cache even when the platform write fails.
      await prefs.reload();
      rethrow;
    }
  }

  Future<void> _savePrefString(
    String key,
    String? value, {
    bool notify = true,
  }) async {
    if (notify) _notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    if (value == null || value.isEmpty) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, value);
    }
  }

  Future<void> _savePrefBool(String key, bool value) async {
    _notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(key, value);
  }

  Future<void> _savePrefInt(String key, int value, {bool notify = true}) async {
    if (notify) _notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(key, value);
  }

  Future<void> setSkippedUpdateVersion(String? version) async {
    _skippedUpdateVersion = version;
    await _savePrefString(UserManager._keySkippedUpdateVersion, version);
  }

  Future<void> setUpdateMirrorPrefix(String value) async {
    final normalized = UserManager.normalizeUpdateMirrorPrefix(value);
    if (_updateMirrorPrefix == normalized) return;
    _updateMirrorPrefix = normalized;
    await _savePrefString(UserManager._keyUpdateMirrorPrefix, normalized);
  }

  /// 添加自定义镜像源。地址先规范化（去空白 + 补尾斜杠），与内置项或已有
  /// 自定义项重复时返回 false 且不改动任何状态。
  Future<bool> addCustomUpdateMirrorPrefix(String value) async {
    final prefix = UserManager.normalizeUpdateMirrorPrefix(value);
    if (UserManager.updateMirrorPrefixOptions.contains(prefix) ||
        _customUpdateMirrorPrefixes.contains(prefix)) {
      return false;
    }
    _customUpdateMirrorPrefixes = [..._customUpdateMirrorPrefixes, prefix];
    _notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      UserManager._keyUpdateMirrorCustomPrefixes,
      _customUpdateMirrorPrefixes,
    );
    return true;
  }

  /// 删除自定义镜像源。若删的是当前启用项，回落到内置默认。
  /// 已启用的自定义项因此不会被删除后又复活。
  Future<void> removeCustomUpdateMirrorPrefix(String prefix) async {
    final normalized = UserManager.normalizeUpdateMirrorPrefix(prefix);
    if (!_customUpdateMirrorPrefixes.contains(normalized)) return;
    _customUpdateMirrorPrefixes = _customUpdateMirrorPrefixes
        .where((e) => e != normalized)
        .toList(growable: true);
    final resetActive = _updateMirrorPrefix == normalized;
    if (resetActive) {
      _updateMirrorPrefix = UserManager.defaultUpdateMirrorPrefix;
    }
    _notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      UserManager._keyUpdateMirrorCustomPrefixes,
      _customUpdateMirrorPrefixes,
    );
    if (resetActive) {
      await prefs.setString(
        UserManager._keyUpdateMirrorPrefix,
        _updateMirrorPrefix,
      );
    }
  }

  Future<void> setUpdateChannel(String value) async {
    final next = value == 'beta' ? 'beta' : 'stable';
    if (_updateChannel == next) return;
    _updateChannel = next;
    await _savePrefString(UserManager._keyUpdateChannel, next);
  }

  Future<void> setUseUpdateMirror(bool value) async {
    if (_useUpdateMirror == value) return;
    _useUpdateMirror = value;
    await _savePrefBool(UserManager._keyUseUpdateMirror, value);
  }

  Future<void> setDisclaimerAccepted(bool accepted) async {
    _disclaimerAccepted = accepted;
    await _savePrefBool(UserManager._keyDisclaimerAccepted, accepted);
  }

  Future<void> setApiRoute(int route) => network.setApiRoute(route);

  Future<void> setNetworkSelectionMode(NetworkSelectionMode mode) =>
      network.setSelectionMode(mode);

  Future<void> setFixedNodeHost(String? host) => network.setFixedNodeHost(host);

  Future<void> setNetworkProxyMode(NetworkProxyMode mode) =>
      network.setProxyMode(mode);

  Future<void> setManualProxy({
    required String host,
    required int port,
    required NetworkProxyType type,
    bool enable = true,
  }) => network.setManualProxy(
    host: host,
    port: port,
    type: type,
    enable: enable,
  );

  Future<void> setRemoteNoticeEnabled(bool enabled) async {
    if (_remoteNoticeEnabled == enabled) return;
    _remoteNoticeEnabled = enabled;
    await _savePrefBool(UserManager._keyRemoteNoticeEnabled, enabled);
  }

  Future<void> setLocale(String locale) async {
    if (_locale == locale) return;
    _locale = locale;
    await _savePrefString(UserManager._keyLocale, locale);
  }

  Future<void> setBannerVisible(bool visible) =>
      theme.setBannerVisible(visible);

  Future<void> setMangaHomeSource(String source) async {
    if (_mangaHomeSource == source) return;
    _mangaHomeSource = source;
    await _savePrefString(UserManager._keyMangaHomeSource, source);
  }

  /// 「发现」页的数据源与首页独立：在发现页切源不改变首页。
  Future<void> setDiscoverSource(String source) async {
    if (_discoverSource == source) return;
    _discoverSource = source;
    await _savePrefString(UserManager._keyDiscoverSource, source);
  }

  /// 记住搜索页停留的标签，下次冷启动直接回到这一页。
  ///
  /// 不调 [_notifyListeners]：这个值只被 [SearchPage] 初次建
  /// [TabController] 时读一次，切 tab 时通知全体监听者重建没有意义。
  Future<void> setSearchTabIndex(int index) async {
    final next = index.clamp(0, 1);
    if (_searchTabIndex == next) return;
    _searchTabIndex = next;
    await _savePrefInt(UserManager._keySearchTabIndex, next, notify: false);
  }

  Future<void> setCopyApiHost(String value) async {
    final normalized = UserManager.normalizeCopyApiHost(value);
    if (_copyApiHost == normalized) return;
    _copyApiHost = normalized;
    await _savePrefString(UserManager._keyCopyApiHost, normalized);
  }

  Future<void> setCopyLoginHost(String value) async {
    final normalized = UserManager.normalizeCopyLoginHost(value);
    if (_copyLoginHost == normalized) return;
    _copyLoginHost = normalized;
    await _savePrefString(UserManager._keyCopyLoginHost, normalized);
  }

  Future<void> _persistCustomCopyLoginHosts(SharedPreferences prefs) =>
      prefs.setStringList(
        UserManager._keyCustomCopyLoginHosts,
        _customCopyLoginHosts,
      );

  /// 添加自定义登录域名（不做合法性校验，由用户自己负责）。
  /// 空值或与现有条目重复（含内置）返回 false。
  Future<bool> addCustomCopyLoginHost(String value) async {
    final host = value.trim();
    if (host.isEmpty || copyLoginHostChoices.contains(host)) return false;
    _customCopyLoginHosts = [..._customCopyLoginHosts, host];
    _notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await _persistCustomCopyLoginHosts(prefs);
    return true;
  }

  /// 删除自定义登录域名。若删的是当前启用域名，回落到内置默认。
  Future<void> removeCustomCopyLoginHost(String host) async {
    if (!_customCopyLoginHosts.contains(host)) return;
    _customCopyLoginHosts = _customCopyLoginHosts
        .where((e) => e != host)
        .toList(growable: true);
    final resetActive = _copyLoginHost == host;
    if (resetActive) {
      _copyLoginHost = defaultCopyLoginHost;
    }
    _notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await _persistCustomCopyLoginHosts(prefs);
    if (resetActive) {
      await prefs.setString(
        UserManager._keyCopyLoginHost,
        defaultCopyLoginHost,
      );
    }
  }

  /// 修改自定义登录域名（不做合法性校验，由用户自己负责）。
  /// 新值为空或与现有条目重复（含内置）返回 false；
  /// 若旧值是当前启用域名，修改后同步切换到新值。
  Future<bool> updateCustomCopyLoginHost(String oldHost, String next) async {
    if (!_customCopyLoginHosts.contains(oldHost)) return false;
    final host = next.trim();
    if (host.isEmpty) return false;
    if (host == oldHost) return true;
    if (copyLoginHostChoices.where((e) => e != oldHost).contains(host)) {
      return false;
    }
    _customCopyLoginHosts = [
      for (final h in _customCopyLoginHosts)
        if (h == oldHost) host else h,
    ];
    final updateActive = _copyLoginHost == oldHost;
    if (updateActive) {
      _copyLoginHost = host;
    }
    _notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await _persistCustomCopyLoginHosts(prefs);
    if (updateActive) {
      await prefs.setString(UserManager._keyCopyLoginHost, host);
    }
    return true;
  }

  Future<void> setCopyAppVersion(String value) async {
    final normalized = UserManager.normalizeCopyAppVersion(value);
    if (_copyAppVersion == normalized) return;
    _copyAppVersion = normalized;
    await _savePrefString(UserManager._keyCopyAppVersion, normalized);
  }

  Future<void> setCopyVersionCode(String value) async {
    final normalized = UserManager.normalizeCopyVersionCode(value);
    if (_copyVersionCode == normalized) return;
    _copyVersionCode = normalized;
    await _savePrefString(UserManager._keyCopyVersionCode, normalized);
  }

  Future<void> setCopyAutoUpdate(bool enabled) async {
    if (_copyAutoUpdate == enabled) return;
    _copyAutoUpdate = enabled;
    await _savePrefBool(UserManager._keyCopyAutoUpdate, enabled);
  }

  /// 记录「本次启动已尝试自动更新 COPY 高级设置」，内部调用。
  Future<void> markCopySettingsUpdated() async {
    final now = DateTime.now().millisecondsSinceEpoch;
    _copySettingsUpdatedAt = now;
    await _savePrefInt(UserManager._keyCopySettingsUpdatedAt, now);
  }

  Future<void> setCopyHomeSectionCollapsed(String key, bool collapsed) async {
    if (_copyHomeSectionCollapsed[key] == collapsed) return;
    _copyHomeSectionCollapsed = {..._copyHomeSectionCollapsed, key: collapsed};
    await _savePrefString(
      UserManager._keyCopyHomeSectionCollapsed,
      jsonEncode(_copyHomeSectionCollapsed),
      notify: false,
    );
  }
}
