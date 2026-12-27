// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class AppLocalizationsZh extends AppLocalizations {
  AppLocalizationsZh([String locale = 'zh']) : super(locale);

  @override
  String get historyModeOnline => '在线';

  @override
  String get historyModeLocal => '本地';

  @override
  String get localReadingHistoryTitle => '本地阅读记录';

  @override
  String get localHistorySearchHint => '搜索作品名';

  @override
  String get localHistorySearchEmpty => '没有匹配的作品';

  @override
  String localHistoryTotal(int count) {
    return '共 $count 条阅读记录';
  }

  @override
  String localHistoryPageProgress(int page, int total) {
    return '第 $page / $total 页';
  }

  @override
  String localHistoryRemoveConfirm(String name) {
    return '确定移除《$name》的本机阅读进度和已读标记吗？不会删除下载内容、书签或在线记录。';
  }

  @override
  String localHistoryClearConfirm(String type) {
    return '确定清空本机所有$type阅读进度和已读标记吗？不会删除下载内容、书签或在线记录。';
  }

  @override
  String get browseHistorySeenLabel => '看到';

  @override
  String browseHistoryUpdatedAt(String time) {
    return '更新于 $time';
  }

  @override
  String get comicTabLabel => '漫画';

  @override
  String get novelTitle => '轻小说';

  @override
  String get novelDownloadUnavailable => '该卷未下载或本地文件已损坏，请前往下载中心重新下载。';

  @override
  String get cacheCategoryNovelHistory => '轻小说阅读记录';

  @override
  String get cacheNovelTextLabel => '轻小说正文缓存';

  @override
  String get cacheNovelTextDesc => '已阅读分卷的本地正文，清除后重新在线阅读需要重新请求；已下载到本机的分卷不受影响。';

  @override
  String get cacheNovelTextClearConfirm =>
      '清除已缓存的轻小说正文？阅读进度会保留，但离线时将无法继续阅读这些分卷。';

  @override
  String get cacheNovelTextCleared => '已清除轻小说正文缓存';

  @override
  String get searchTabLabel => '搜索';

  @override
  String get discoverTabLabel => '发现';

  @override
  String get searchFilterAll => '全部';

  @override
  String get searchEmptyResults => '没有找到相关漫画，试试其他关键词';

  @override
  String get discoverEmptyResults => '暂无符合条件的漫画，试试其他筛选条件';

  @override
  String get discoverRequestFailed => '漫画加载失败，请重试';

  @override
  String get discoverFiltersFailed => '筛选项加载失败，请重试';

  @override
  String get bookshelfTabLabel => '书架';

  @override
  String get profileTabLabel => '我的';

  @override
  String get disclaimerTitle => '免责声明';

  @override
  String get disclaimerAgreeNote =>
      '继续使用本应用，即表示您已阅读、理解并同意上述说明；如您不同意，请立即停止使用并退出本应用。';

  @override
  String get disclaimerConfirmAgeAndTerms => '我已年满 18 周岁，并已仔细阅读、充分理解且同意上述全部条款';

  @override
  String get disagreeAndExit => '不同意并退出';

  @override
  String get confirmButton => '确认';

  @override
  String get cancelButton => '取消';

  @override
  String get deleteButton => '删除';

  @override
  String get loadingFailed => '加载失败';

  @override
  String get retryButton => '重试';

  @override
  String get startupFailedTitle => '启动失败';

  @override
  String get startupFailedBody =>
      '应用初始化没有完成，通常是安装包与设备环境不匹配。可先重试；若仍失败，请卸载后重新安装，或把下面的错误信息反馈给开发者。';

  @override
  String get startupFailedDetails => '错误信息';

  @override
  String get noContent => '暂无内容';

  @override
  String get copyHomeEmptyResponse => '暂无可显示内容';

  @override
  String get hotRecommend => '热门推荐';

  @override
  String get comicRanking => '漫画排行';

  @override
  String get rankingAuthorWorks => '作者作品';

  @override
  String get rankingThemeWorks => '主题作品';

  @override
  String get rankingNoAuthorWorks => '暂无作者作品';

  @override
  String get rankingNoThemeWorks => '暂无主题作品';

  @override
  String get rankingNoComics => '暂无漫画';

  @override
  String get moreButton => '更多';

  @override
  String get dayRank => '日榜';

  @override
  String get weekRank => '周榜';

  @override
  String get monthRank => '月榜';

  @override
  String get copyRecommend => '推荐';

  @override
  String get copyRanking => '排行榜';

  @override
  String get copyHotUpdate => '热门更新';

  @override
  String get copyNewArrival => '全新上架';

  @override
  String get copyFinished => '已完结';

  @override
  String get copyTopics => '专题';

  @override
  String get copyTopicComics => '专题漫画';

  @override
  String get switchToHotHome => '切换到 HOT 首页';

  @override
  String get switchToCopyHome => '切换到 COPY 首页';

  @override
  String get homeSourceHot => '热辣';

  @override
  String get homeSourceCopy => '拷贝';

  @override
  String get switchToHotSource => '切换到热辣源';

  @override
  String get switchToCopySource => '切换到拷贝源';

  @override
  String get localComicsTitle => '本地漫画';

  @override
  String get noLocalComicsTitle => '还没有本地漫画';

  @override
  String get noLocalComicsSubtitle => '去漫画详情页下载章节后，这里会显示离线内容';

  @override
  String get deleteLocalComicsTitle => '删除本地漫画';

  @override
  String deleteLocalComicsContent(int count) {
    return '确定删除选中的 $count 部本地漫画吗？已下载章节和封面都会被删除。';
  }

  @override
  String selectedCount(int count, String unit) {
    return '已选 $count $unit';
  }

  @override
  String selectedItems(int count) {
    return '已选 $count 部';
  }

  @override
  String downloadedCountUnit(int count, String unit) {
    return '已下载 $count $unit';
  }

  @override
  String localChaptersTitle(int count) {
    return '本地章节 ($count)';
  }

  @override
  String get deleteLocalChaptersTitle => '删除本地章节';

  @override
  String deleteChaptersConfirm(int count) {
    return '确定删除选中的 $count 个章节吗？';
  }

  @override
  String deletedChaptersCount(int count) {
    return '已删除 $count 个章节';
  }

  @override
  String get viewOnlineDetail => '查看在线详情';

  @override
  String get manageChapters => '管理章节';

  @override
  String get selectAll => '全选';

  @override
  String get sortReverse => '逆序（新→旧）';

  @override
  String get sortNormal => '正序（旧→新）';

  @override
  String get openDownloadFolder => '打开下载位置';

  @override
  String get batchManage => '批量管理';

  @override
  String get hasUpdate => '有更新';

  @override
  String refreshedAt(String time) {
    return '刷新于 $time';
  }

  @override
  String get sortByUpdate => '按更新';

  @override
  String get sortByFavorite => '按收藏';

  @override
  String get sortByRead => '按阅读';

  @override
  String get sortMethod => '排序方式';

  @override
  String get sortByUpdateTime => '作品更新时间';

  @override
  String sortByUpdateTimeDesc(String type) {
    return '按$type最新章节的更新时间排序';
  }

  @override
  String get sortByFavoriteTime => '收藏时间';

  @override
  String get sortByFavoriteTimeDesc => '按加入书架的时间排序';

  @override
  String get sortByBrowseTime => '浏览时间';

  @override
  String get sortByBrowseTimeDesc => '按最近浏览的时间排序';

  @override
  String get bookshelfEmpty => '书架空空如也';

  @override
  String goFindSomething(String type) {
    return '去找点好看的$type吧';
  }

  @override
  String get refreshButton => '刷新';

  @override
  String get noComicUpdates => '没有漫画更新';

  @override
  String get noNovelUpdates => '没有轻小说更新';

  @override
  String get backToTop => '回到顶部';

  @override
  String get refreshSuccess => '刷新成功';

  @override
  String get refreshFailed => '刷新失败';

  @override
  String refreshFailedDetail(String detail) {
    return '刷新失败：$detail';
  }

  @override
  String get loginExpiredTitle => '登录已过期';

  @override
  String get loginExpiredBookshelfContent => '书架需要登录后才能继续使用，是否现在重新登录？';

  @override
  String get laterButton => '稍后再说';

  @override
  String get goLoginButton => '去登录';

  @override
  String get loginToViewBookshelf => '登录后可继续查看书架';

  @override
  String searchHint(String mode) {
    return '搜索$mode…';
  }

  @override
  String get searchClearTooltip => '清空搜索内容';

  @override
  String get hotSearchTitle => '热门搜索';

  @override
  String get allTagsTitle => '全部标签';

  @override
  String get tagsExpandAll => '展开';

  @override
  String get tagsCollapseAll => '收起';

  @override
  String get popularOrder => '热度';

  @override
  String get updateOrder => '更新';

  @override
  String get loadMore => '加载更多';

  @override
  String get loadMoreFailed => '加载更多失败，请重试';

  @override
  String loadMoreProgress(int loaded, int total) {
    return '加载更多（$loaded/$total）';
  }

  @override
  String searchResultSummary(String query, int total, String mode) {
    return '搜索 \"$query\" 找到 $total 个$mode结果';
  }

  @override
  String openFolderFailed(String error) {
    return '打开文件夹失败：$error';
  }

  @override
  String get deleteToastPrefix => '已删除 ';

  @override
  String get deleteToastSuffixComic => ' 部本地漫画';

  @override
  String get chapterUnit => '章';

  @override
  String get generalTitle => '通用';

  @override
  String get remoteNoticeTitle => '通知';

  @override
  String get remoteNoticeDesc => '开启后启动时自动检查通知，6小时内不重复检查；进入通知中心始终获取最新通知';

  @override
  String get noticeSettingsTooltip => '通知设置';

  @override
  String get bannerVisibleTitle => '显示Banner';

  @override
  String get autoCheckClipboardSharedLinksTitle => '自动识别剪贴板分享链接';

  @override
  String get backExitConfirmTitle => '返回两次退出应用';

  @override
  String get backAgainToExitToast => '再次返回退出应用';

  @override
  String get languageTitle => '语言';

  @override
  String get languageSystem => '跟随系统';

  @override
  String get languageSimplified => '简体中文';

  @override
  String get languageTraditional => '繁體中文';

  @override
  String get cacheManagementTitle => '缓存管理';

  @override
  String get settingsBackupEmptyFile => '文件里没有可导入的配置';

  @override
  String get settingsBackupInvalidJson => '配置格式不是有效的 JSON';

  @override
  String get settingsBackupInvalidFormat => '配置格式不正确';

  @override
  String get settingsBackupWrongApp => '这不是 Kira 的设置备份';

  @override
  String get settingsBackupUnsupportedVersion => '备份版本不受支持';

  @override
  String get settingsBackupMissingContent => '配置内容缺失或格式不正确';

  @override
  String get settingsBackupUnsupportedField => '配置中包含不支持的字段';

  @override
  String get settingsBackupInvalidFieldFormat => '配置字段格式不正确';

  @override
  String get settingsBackupUnsupportedFieldType => '配置字段类型不受支持';

  @override
  String get resetAppTitle => '重置应用';

  @override
  String appResetToast(int count) {
    return '应用已重置，已清除 $count 项本地数据';
  }

  @override
  String resetFailed(String error) {
    return '重置失败：$error';
  }

  @override
  String get copyButton => '复制';

  @override
  String get confirmResetAppTitle => '确认重置应用';

  @override
  String get resetAppWarning => '此操作会清除应用本地保存的设置、账号、阅读记录和缓存，且无法撤销。';

  @override
  String resetAppInstruction(String text) {
    return '如需继续，请在下方输入框中输入“$text”。';
  }

  @override
  String get confirmTextLabel => '确认文本';

  @override
  String get confirmResetButton => '确认重置';

  @override
  String get errorLogTitle => '错误日志';

  @override
  String get closeButton => '关闭';

  @override
  String get profileCopyCredentialLabel => '拷贝漫画';

  @override
  String get profileHotCredentialLabel => '热辣漫画';

  @override
  String get accountAddedToast => '账号已添加';

  @override
  String get accountSwitchedToast => '账号已切换';

  @override
  String get addAccountButton => '添加账号';

  @override
  String get switchAccountFailedToast => '切换失败，请重试';

  @override
  String get logoutTitle => '退出登录';

  @override
  String get logoutConfirmContent => '确定要退出登录吗？';

  @override
  String get userInfoRefreshedToast => '用户信息已刷新';

  @override
  String get userInfoRefreshFailedToast => '刷新失败，请重试';

  @override
  String get tokenUnavailableToast => '暂无可复制的令牌';

  @override
  String get tokenCopiedToast => '令牌已复制';

  @override
  String get appearanceTitle => '外观';

  @override
  String get appearanceColorPickerHeading => '点击色盘选择一个自定义主题色';

  @override
  String get appearanceColorPickerSubheading => '拖动取色点，实时预览主题色';

  @override
  String appearanceThemeColorUpdated(String color) {
    return '主题配色已更新为 $color';
  }

  @override
  String get appearanceBottomNavLabelMode => '底部导航栏文字';

  @override
  String get appearanceBottomNavLabelModeSelectedOnly => '选中时显示';

  @override
  String get appearanceBottomNavLabelModeHidden => '不显示文字';

  @override
  String get appearanceBottomNavLabelModeAlways => '始终显示文字';

  @override
  String get appearanceFloatingNavLabelModeHint => '悬浮底栏不支持始终显示文字，已改为选中时显示';

  @override
  String get appearanceNavOrder => '导航栏顺序';

  @override
  String get appearanceNavOrderDragHint => '长按可拖放排序';

  @override
  String get appearanceNavSwipeTitle => '左右滑动切换页面';

  @override
  String get appearanceFloatingNavTitle => '悬浮导航栏';

  @override
  String get appearanceRefreshRateTitle => '屏幕刷新率';

  @override
  String get appearanceThemeMode => '主题模式';

  @override
  String get appearanceLightMode => '浅色';

  @override
  String get appearanceDarkMode => '深色';

  @override
  String get appearanceDarkCoverBrightness => '暗色模式封面亮度';

  @override
  String get appearanceCardShadowSize => '统一阴影大小';

  @override
  String get appearanceTextScale => '全局文字缩放';

  @override
  String get appearanceThemeStyle => '主题风格';

  @override
  String get appearanceDynamicColor => '动态颜色';

  @override
  String get appearanceAmoledDark => 'AMOLED 纯黑模式';

  @override
  String get appearanceReduceMotionTitle => '减少动画';

  @override
  String appearanceRefreshRateRequested(String rate) {
    return '已请求刷新率 $rate';
  }

  @override
  String get appearanceRefreshRateSaved => '刷新率偏好已保存';

  @override
  String get appearanceAutoSystem => '自动（跟随系统）';

  @override
  String appearanceAutoRefreshRate(int rate) {
    return '自动 · ${rate}Hz';
  }

  @override
  String appearanceRefreshRateCurrent(int rate) {
    return '${rate}Hz（当前）';
  }

  @override
  String get appearanceRefreshRateDesc => '实际生效取决于系统和屏幕，部分设备可能需要重启应用后完全生效。';

  @override
  String get appearanceDefaultFontRestored => '已恢复系统默认字体，重启应用后完全生效';

  @override
  String appearanceFontChanged(String font) {
    return '字体已切换为 $font';
  }

  @override
  String appearanceFontLoadFailed(String error) {
    return '加载字体失败：$error';
  }

  @override
  String get appearanceAppFont => '应用字体';

  @override
  String get appearanceDesktopFont => '系统字体';

  @override
  String get appearanceSystemDefault => '系统默认';

  @override
  String get appearanceChooseFont => '选择字体';

  @override
  String get appearanceSearchFont => '搜索字体';

  @override
  String get appearanceFontDeleteTitle => '删除字体';

  @override
  String appearanceFontDeleteContent(String fontId) {
    return '确定要删除字体 $fontId 吗？删除后将恢复为系统默认字体。';
  }

  @override
  String get appearanceFontDownloadFailed => '字体下载失败';

  @override
  String get appearanceFontDownloadTooltip => '下载字体';

  @override
  String get appearanceFontNotDownloaded => '未下载';

  @override
  String appearanceFontDownloadPrompt(String fontName) {
    return '字体 $fontName 尚未下载，是否现在下载并应用？';
  }

  @override
  String get appearanceAddCustomFont => '添加自定义字体';

  @override
  String get appearanceCustomFontNameLabel => '字体名称';

  @override
  String get appearanceCustomFontNameHint => '例如：Source Han Sans';

  @override
  String get appearanceCustomFontUrlLabel => '字体下载链接';

  @override
  String get appearanceCustomFontUrlHint => 'https://example.com/font.ttf';

  @override
  String get appearanceCustomFontInvalid => '请填写有效的字体名称和 HTTP(S) 下载链接';

  @override
  String appearanceCustomFontAdded(String fontName) {
    return '已添加字体 $fontName';
  }

  @override
  String get appearanceImportLocalFont => '从本地导入字体';

  @override
  String get appearanceImportFontInvalid => '无法读取该字体文件，请选择有效的 .ttf / .otf 字体';

  @override
  String appearanceImportFontFailed(String error) {
    return '导入字体失败：$error';
  }

  @override
  String get appearanceCustomFontRemoveTitle => '移除自定义字体';

  @override
  String appearanceCustomFontRemoveContent(String fontName) {
    return '确定要移除自定义字体 $fontName 吗？';
  }

  @override
  String get cacheFontSection => '字体缓存';

  @override
  String get cacheFontDesc => '已下载的字体文件，删除后将恢复为系统默认字体。';

  @override
  String get cacheClearFontTitle => '清除字体缓存';

  @override
  String cacheClearFontContent(int count, String size) {
    return '确定要删除 $count 个字体文件（$size）吗？删除后将恢复为系统默认字体。';
  }

  @override
  String get cacheFontClearedToast => '字体缓存已清除';

  @override
  String cacheFontDataTarget(int count, String size) {
    return '$count 个字体文件（$size）';
  }

  @override
  String get networkTitle => '网络';

  @override
  String get networkSelectionMode => '选择模式';

  @override
  String get networkAutoTestEnabled => '定时测速并切换线路';

  @override
  String get networkAutoTestInterval => '测速间隔';

  @override
  String get networkModeRoute => '线路';

  @override
  String networkRouteLabel(int index) {
    return '线路 $index';
  }

  @override
  String get networkTestingNodes => '正在检测各节点…';

  @override
  String networkSpeedTestFailedDetail(String detail) {
    return '测速失败：$detail';
  }

  @override
  String get networkHighLatencyHint => '当前线路延迟较高';

  @override
  String get networkRateLimitMessage => '请求过于频繁，已被限速，请稍后再试';

  @override
  String networkRequestFailedCode(String code) {
    return '请求失败（code: $code）';
  }

  @override
  String get networkCopyLoginHost => '拷贝登录';

  @override
  String get networkCopyApiHost => '拷贝节点';

  @override
  String get networkSystemProxyNotDetected => '系统代理：未检测到';

  @override
  String get networkManualProxyNotConfigured => '手动代理：未配置';

  @override
  String get networkOtherRouteGroup => '其他';

  @override
  String get networkProxySettings => '代理设置';

  @override
  String get networkRefreshSystemProxy => '重新检测系统代理';

  @override
  String get networkProxySystem => '系统';

  @override
  String get networkProxyManual => '手动';

  @override
  String get networkProxyDirect => '直连';

  @override
  String get networkProxyDirectActive => '直连（不使用代理）';

  @override
  String get networkProxyDirectHint => '已忽略系统代理，所有请求直接连接';

  @override
  String get networkProxyAddress => '代理地址';

  @override
  String get networkProxyAddressHint =>
      '127.0.0.1:7890 或 http://127.0.0.1:7890';

  @override
  String get networkSaveAndEnableManualProxy => '保存并启用手动代理';

  @override
  String get networkAdvancedSettings => '高级设置';

  @override
  String get networkCopyLoginDomain => '拷贝登录域名';

  @override
  String get networkCopyLoginDomainHint => '拷贝账号登录接口使用的域名，登录失败时可切换重试';

  @override
  String get networkCopyLoginDomainCustom => '自定义';

  @override
  String get networkCopyLoginDomainEditTitle => '修改登录域名';

  @override
  String get networkCopyLoginDomainDuplicate => '该域名已在列表中';

  @override
  String get networkCopyApiUrl => 'API URL';

  @override
  String get networkCopyAppVersion => '请求版本号';

  @override
  String get networkCopyVersionCode => 'versionCode';

  @override
  String get networkCopyAutoUpdate => '每天自动更新';

  @override
  String get networkCopyAutoUpdateNever => '尚未更新';

  @override
  String networkCopyAutoUpdateLast(String time) {
    return '上次更新：$time';
  }

  @override
  String get networkFill => '填充';

  @override
  String get networkAverageTesting => '平均：检测中';

  @override
  String get networkAverageTimeout => '平均：超时';

  @override
  String networkAverageLatency(int milliseconds) {
    return '平均：$milliseconds ms';
  }

  @override
  String networkNodeLabel(int index) {
    return '节点 $index';
  }

  @override
  String get networkTesting => '检测中';

  @override
  String get networkTimeout => '超时';

  @override
  String get networkNoSystemProxyDetected => '未检测到系统代理';

  @override
  String networkSystemProxyDetected(String proxy) {
    return '已检测到 $proxy';
  }

  @override
  String get networkCopyAdvancedSaved => '已保存 COPY 高级设置';

  @override
  String get networkCopyAdvancedReset => '已重置 COPY 高级设置';

  @override
  String networkCopyAutoFilled(String apiHost, String version) {
    return '已自动填充 COPY API 地址：$apiHost，版本号：$version';
  }

  @override
  String networkAutoFillFailed(String error) {
    return '自动填充失败：$error';
  }

  @override
  String get networkInvalidProxyAddress => '请输入有效的代理地址，例如 127.0.0.1:7890';

  @override
  String networkProxyEnabled(String proxy) {
    return '已启用 $proxy';
  }

  @override
  String get networkStatusGood => '网络通畅';

  @override
  String networkStatusGoodHint(int ms) {
    return '当前最佳延迟 $ms ms，状态良好';
  }

  @override
  String get networkStatusGoodFallback => '连接正常，状态良好';

  @override
  String get networkStatusWarn => '延迟偏高';

  @override
  String networkStatusWarnHint(int ms) {
    return '当前延迟约 $ms ms';
  }

  @override
  String get networkStatusBad => '连接异常';

  @override
  String get networkStatusBusy => '正在检测';

  @override
  String get networkStatusUnknown => '尚未检测';

  @override
  String get networkStatusUnknownHint => '点击下方按钮测速，了解各节点延迟';

  @override
  String get networkTestLatencyShort => '测速';

  @override
  String get networkModeFixedNodeShort => '节点';

  @override
  String get networkCurrentInUse => '使用中';

  @override
  String get networkNodesSectionTitle => '线路与节点';

  @override
  String get aiConfigEdit => '编辑';

  @override
  String get noticeCenterTitle => '通知中心';

  @override
  String get downloadCenterTitle => '下载中心';

  @override
  String get browseHistoryTitle => '浏览记录';

  @override
  String get bookmarksTitle => '书签';

  @override
  String bookmarksTabClearContent(String type) {
    return '确定清空所有$type书签？';
  }

  @override
  String get novelBookmarksEmptySubtitle => '阅读轻小说时，点击工具栏右上角添加书签';

  @override
  String get bookmarksLoadFailed => '书签加载失败，请重试';

  @override
  String bookmarksUpdateFailedDetail(String detail) {
    return '书签保存失败：$detail';
  }

  @override
  String get bookmarksSearchHint => '搜索书名或章节';

  @override
  String get bookmarksSearchEmpty => '没有找到相关书签，试试其他关键词';

  @override
  String get statsTitle => '阅读统计';

  @override
  String get continueReadingChapterFallback => '未知章节';

  @override
  String get statsEnableButton => '开启';

  @override
  String get statsDisableButton => '统计功能';

  @override
  String get statsRecordComics => '读过的漫画与轻小说数量';

  @override
  String get statsRecordChapters => '读过的章节与小说卷数';

  @override
  String get statsRecordPages => '漫画阅读页数与小说阅读字数';

  @override
  String get statsRecordHeatmap => '每日阅读活跃度热力图';

  @override
  String get statsPrivacyNote => '数据仅保存在本地，不上传服务器，可随时关闭或清除。';

  @override
  String get statsNovelsRead => '小说';

  @override
  String get statsNovelVolumesRead => '卷数';

  @override
  String get statsNovelWordsRead => '字数';

  @override
  String get statsNovelChartStyleBarDesc => '按天展示两周阅读字数';

  @override
  String get statsVisibilityHint => '仅隐藏此类统计，不停止记录';

  @override
  String get statsKeepAtLeastOneType => '至少显示一类统计';

  @override
  String statsClearTypeConfirmTitle(String type) {
    return '清除$type阅读统计？';
  }

  @override
  String statsClearTypeConfirmContent(String type) {
    return '将删除全部$type阅读统计，不影响另一类统计，此操作不可恢复。';
  }

  @override
  String get statsAccuracyHint => '统计数据供参考，并非精确数据';

  @override
  String statsNovelWordsOnDate(int count) {
    return '$count 字';
  }

  @override
  String get statsChaptersRead => '章节';

  @override
  String get statsPagesRead => '页数';

  @override
  String get statsReadingDuration => '阅读时长';

  @override
  String statsTodayDuration(String duration) {
    return '今日 $duration';
  }

  @override
  String get statsRecordDuration => '漫画与轻小说的累计阅读时长';

  @override
  String get statsDurationLessThanMinute => '<1 分钟';

  @override
  String statsDurationMinutes(int minutes) {
    return '$minutes 分钟';
  }

  @override
  String statsDurationHours(int hours) {
    return '$hours 小时';
  }

  @override
  String statsDurationHoursMinutes(int hours, int minutes) {
    return '$hours 小时 $minutes 分';
  }

  @override
  String get statsTopTags => '常看类型';

  @override
  String get statsNoTags => '暂无标签数据';

  @override
  String get statsActivityHeatmap => '阅读活跃度';

  @override
  String get statsHeatmapLess => '少';

  @override
  String get statsHeatmapMore => '多';

  @override
  String get statsHeatmapWeekdayMon => '一';

  @override
  String get statsHeatmapWeekdayWed => '三';

  @override
  String get statsHeatmapWeekdayFri => '五';

  @override
  String statsRecordingSince(String date) {
    return '开始于 $date';
  }

  @override
  String statsPagesOnDate(int count) {
    return '$count 页';
  }

  @override
  String get statsBarChartWeekdayTue => '二';

  @override
  String get statsBarChartWeekdayThu => '四';

  @override
  String get statsBarChartWeekdaySat => '六';

  @override
  String get statsBarChartWeekdaySun => '日';

  @override
  String get statsChartStyle => '图表样式';

  @override
  String get statsChartStyleHeatmap => '热力图';

  @override
  String get statsChartStyleHeatmapDesc => '按周展示近一年阅读活跃度';

  @override
  String get statsChartStyleBar => '条形图';

  @override
  String get statsChartStyleBarDesc => '按天展示两周阅读页数';

  @override
  String get statsShowSections => '显示组件';

  @override
  String get statsDragToReorder => '长按拖动排序';

  @override
  String get statsSectionOverview => '概览';

  @override
  String get statsKeepAtLeastOne => '至少保留一个组件';

  @override
  String get statsClearButton => '清除';

  @override
  String get statsSettings => '阅读统计设置';

  @override
  String get bookmarkAdd => '添加书签';

  @override
  String get bookmarkRemove => '取消书签';

  @override
  String get bookmarkAdded => '已添加书签';

  @override
  String get bookmarkRemoved => '已取消书签';

  @override
  String bookmarkRemoveGroupContent(int count) {
    return '该作品有 $count 条书签，取消书签会一并删除。';
  }

  @override
  String get bookmarkDeleted => '已删除书签';

  @override
  String get bookmarkUndo => '撤销';

  @override
  String bookmarksCount(int count) {
    return '$count 条书签';
  }

  @override
  String get bookmarksEmptyTitle => '还没有书签';

  @override
  String get bookmarksEmptySubtitle => '阅读时点右上角书签即可标记';

  @override
  String get bookmarksClearTitle => '清空书签';

  @override
  String bookmarksGroupDeleted(int count) {
    return '已删除 $count 条书签';
  }

  @override
  String get bookmarksSwipeHint => '向左滑动书签可以删除';

  @override
  String get aboutTitle => '关于';

  @override
  String get aboutBrandTagline => '一个开源免费的漫画阅读软件';

  @override
  String get refreshUserButton => '刷新用户';

  @override
  String get copyTokenButton => '复制令牌';

  @override
  String get appDisclaimerIntro => '请在使用本应用前仔细阅读以下声明：';

  @override
  String get appDisclaimerItem1 =>
      '本应用（以下简称\"本软件\"）系独立开发的非官方第三方客户端，与任何内容平台、出版商或权利人均无隶属、合作或代理关系。';

  @override
  String get appDisclaimerItem2 =>
      '本软件不生产、上传、存储、编辑、修改、推荐或预先审查任何具体内容。所有内容均来源于第三方平台公开接口或可访问资源，其合法性、准确性、完整性及合规性由相应内容提供方独立负责。';

  @override
  String get appDisclaimerItem3 =>
      '本软件所展示的内容可能包含成人向、暴力、恐怖或其他不适宜未成年人浏览的信息。您确认您已年满 18 周岁，且您所在地法律法规允许您访问此类内容。如您不符合前述条件，请立即停止使用并卸载本软件。';

  @override
  String get appDisclaimerItem4 =>
      '您应自行判断所浏览内容是否适合，并确保您的使用行为完全符合您所在地现行有效的法律法规。因您使用本软件而产生的一切法律后果由您自行承担。';

  @override
  String get appDisclaimerItem5 =>
      '如任何第三方内容涉嫌侵犯他人合法权益或违反法律法规，权利人可通过本软件提供的联系方式向开发者发送有效通知，开发者将在合理期限内核实并采取必要措施。';

  @override
  String get appDisclaimerItem6 =>
      '本软件按\"现状\"提供，开发者不对其功能性、可用性、准确性或可靠性作出任何明示或默示的保证。在任何情况下，开发者均不对因使用或无法使用本软件而产生的任何直接、间接、附带、特殊或后果性损害承担责任。';

  @override
  String get profileUsernamePasswordRequired => '请输入用户名和密码';

  @override
  String profileLoginFailedDetail(String detail) {
    return '登录失败：$detail';
  }

  @override
  String get profileLoginIpBlockedHint =>
      '当前出口 IP 触发服务端临时风控（非账号封禁），请更换网络环境或代理节点后重试';

  @override
  String profileLoginIpBlockedServerDetail(String detail) {
    return '服务端返回：$detail';
  }

  @override
  String get profileTokenRequired => '请输入令牌';

  @override
  String get profileTokenLoginEntry => '令牌登录';

  @override
  String get copyAccountChannelWebApi => '网页接口';

  @override
  String get copyAccountChannelWeb => '网页';

  @override
  String get copyAccountChannelApp => 'App接口';

  @override
  String get profileWebLoginPageTitle => '官网登录';

  @override
  String get profileWebLoginHint => '在应用内打开拷贝官网登录页并自动填入账号密码，由网页完成登录后自动回填。';

  @override
  String get profileWebLoginCompleting => '已获取登录信息，正在验证…';

  @override
  String get profileWebLoginFailed => '官网登录失败';

  @override
  String profileCopyAutoLoginRejected(String detail) {
    return '登录被拒绝：$detail';
  }

  @override
  String get profileTokenLabel => '令牌 (Token)';

  @override
  String get profileTokenHint => '粘贴你的登录令牌';

  @override
  String get profileRememberAccountLabel => '记住账号';

  @override
  String get profileLoginButton => '登录';

  @override
  String get profileOpenOfficialRegisterFailed => '无法打开官网注册页';

  @override
  String get loginGoOfficialRegister => '前往官网注册账号';

  @override
  String get aboutMirrorPrefixTitle => '设置镜像源';

  @override
  String get aboutMirrorPrefixLabel => '镜像源地址';

  @override
  String get aboutMirrorPrefixHelper => '留空将恢复默认镜像源';

  @override
  String get aboutInvalidMirrorPrefix => '请输入有效的 http(s) 地址';

  @override
  String get aboutMirrorPrefixSavedToast => '镜像源已保存';

  @override
  String get aboutStableChannelShort => '稳定版';

  @override
  String get aboutBetaChannelConfirmTitle => '是否切换?';

  @override
  String get aboutBetaChannelNote => '预览版更新更快，问题也可能更多';

  @override
  String get aboutBetaChannelArm64Only => '仅限 Android arm64 设备。';

  @override
  String aboutBetaChannelDevice(String os, String arch) {
    return '当前设备：$os $arch。';
  }

  @override
  String get aboutWebsiteLabel => '官网';

  @override
  String get aboutRepositoryLabel => '源代码';

  @override
  String get aboutOpenLinkFailed => '无法打开链接，请稍后重试';

  @override
  String get aboutFeedbackLabel => '反馈';

  @override
  String get aboutCheckUpdateTitle => '检查更新';

  @override
  String get aboutAutoCheckUpdateTitle => '自动检查更新';

  @override
  String get updateCheckNever => '从不检查';

  @override
  String get updateCheckStartup => '启动时检查';

  @override
  String get updateCheckDaily => '每天一次';

  @override
  String get updateCheckWeekly => '每周一次';

  @override
  String get updateCheckMonthly => '每月一次';

  @override
  String get aboutLogTitle => '日志';

  @override
  String get aboutLicenseTitle => '开源许可';

  @override
  String get licenseMitSummary => '本项目采用 MIT 开源许可证';

  @override
  String get licenseThirdPartyTitle => '第三方依赖';

  @override
  String get licenseFontsTitle => '字体';

  @override
  String get licenseThirdPartyEmpty => '未收集到第三方许可';

  @override
  String licenseCount(int count) {
    return '$count 份许可';
  }

  @override
  String get cacheDeleteEntryTitle => '删除缓存项';

  @override
  String cacheDeleteEntryContent(String key) {
    return '确定要删除 $key 吗？此操作不可恢复。';
  }

  @override
  String cacheEntryDeletedToast(String key) {
    return '已删除 $key';
  }

  @override
  String cacheDeleteFailedToast(String error) {
    return '删除失败：$error';
  }

  @override
  String cacheLocalDataTarget(int count) {
    return '$count 项本地数据';
  }

  @override
  String cacheImageDataTarget(int count, String size) {
    return '$count 个图片缓存（$size）';
  }

  @override
  String get cacheDeleteSelectedTitle => '删除选中缓存';

  @override
  String cacheDeleteSelectedContent(String targets) {
    return '确定要删除选中卡片中的 $targets 吗？此操作不可恢复。';
  }

  @override
  String get cacheSelectedDeletedToast => '已删除选中缓存';

  @override
  String get cacheNoImageCacheToClear => '暂无可清理的图片缓存';

  @override
  String get cacheClearImageCacheTitle => '清空图片缓存';

  @override
  String cacheClearImageCacheContent(String label, int fileCount, String size) {
    return '确定要清空 $label 吗？将删除 $fileCount 个文件，释放约 $size。';
  }

  @override
  String get cacheClearButton => '清空';

  @override
  String cacheClearDataSectionContent(String sectionLabel) {
    return '确定要清空 $sectionLabel 中的所有数据吗？';
  }

  @override
  String cacheImageCacheClearedToast(String label) {
    return '已清空 $label';
  }

  @override
  String cacheCleanFailedToast(String error) {
    return '清理失败：$error';
  }

  @override
  String get cacheReaderImageLabel => '漫画阅读器';

  @override
  String get cacheReaderImageDesc => '漫画章节图片缓存。再次打开读过的章节时，图片会优先从这里读取。';

  @override
  String get cacheNovelIllustrationLabel => '小说插图';

  @override
  String get cacheNovelIllustrationDesc => '看过的小说插图缓存 7 天，重开时优先读取。清理不影响已下载的卷。';

  @override
  String get cacheDefaultImageLabel => '封面与头像';

  @override
  String get cacheDefaultImageDesc => '封面、头像等 CachedNetworkImage 默认使用的图片缓存。';

  @override
  String get commentSettingsResetButton => '重置';

  @override
  String get commentSettingsSaveButton => '保存';

  @override
  String get commentSettingsAddButton => '添加';

  @override
  String get commentSettingsTitle => '评论区设置';

  @override
  String get commentSettingsCompactLayout => '紧凑布局';

  @override
  String get commentSettingsListLayout => '列表布局';

  @override
  String get commentSettingsShowAvatar => '显示头像';

  @override
  String get commentSettingsShowUserName => '显示用户名';

  @override
  String get commentSettingsShowCommentTime => '显示评论时间';

  @override
  String get commentSettingsPreloadTitle => '预加载评论';

  @override
  String get commentSettingsPreloadDesc => '进入章节时提前加载评论并显示数量';

  @override
  String get commentSettingsDisplaySection => '评论区布局';

  @override
  String get commentSettingsLoadingSection => '加载';

  @override
  String get commentSettingsFilteringSection => '屏蔽';

  @override
  String commentSettingsInitialCountTitle(int count) {
    return '初始加载$count条评论';
  }

  @override
  String get commentSettingsFontSizeTitle => '评论内容字体大小';

  @override
  String get chapterCommentsDioException => 'Dio 异常';

  @override
  String get chapterCommentsCopyLog => '复制日志';

  @override
  String get chapterCommentsLoginRequiredToPost => '请先登录后再发表评论';

  @override
  String get chapterCommentsLengthRange => '评论字数需在 3-200 之间';

  @override
  String get chapterCommentsPosted => '评论已发布';

  @override
  String get chapterCommentsPostHint => '吐槽一下';

  @override
  String get chapterCommentsLengthHelper => '评论字数 3-200';

  @override
  String get chapterCommentsLogCopied => '日志已复制';

  @override
  String get chapterCommentsPublish => '发布';

  @override
  String get chapterCommentsActionTitle => '评论操作';

  @override
  String get chapterCommentsPlusOneSubtitle => '发送一条相同评论';

  @override
  String get chapterCommentsBlockUser => '屏蔽用户';

  @override
  String chapterCommentsHideUserComments(String userName) {
    return '隐藏 $userName 的评论';
  }

  @override
  String get chapterCommentsCopied => '已复制';

  @override
  String get chapterCommentsUserBlocked => '已屏蔽该用户';

  @override
  String get chapterCommentsBlockUnnamedConfirm => '确定屏蔽该用户吗？屏蔽后将不再显示其评论。';

  @override
  String chapterCommentsBlockNamedConfirm(String name) {
    return '确定屏蔽「$name」吗？屏蔽后将不再显示其评论。\n可在评论区设置 → 黑名单中解除。';
  }

  @override
  String get chapterCommentsNoRemindAgain => '不再提醒';

  @override
  String get chapterCommentsPlusOneLengthInvalid => '评论字数需在 3-200 之间，无法 +1';

  @override
  String get chapterCommentsPlusOneSent => '+1 已发送';

  @override
  String get chapterCommentsPostFailed => '发表评论失败';

  @override
  String get chapterCommentsTitle => '章节评论';

  @override
  String chapterCommentsTotalCount(int count) {
    return '$count 条';
  }

  @override
  String chapterCommentsCountWithBlocked(int shown, int total, int blocked) {
    return '$shown/$total|$blocked';
  }

  @override
  String get chapterCommentsComment => '评论';

  @override
  String get chapterCommentsCatalog => '目录';

  @override
  String get chapterCommentsNext => '下一话';

  @override
  String get chapterCommentsEmptyTitle => '还没有评论';

  @override
  String get chapterCommentsEmptySubtitle => '这个章节暂时没人发言';

  @override
  String get chapterCommentsCollapse => '收起';

  @override
  String get comicCommentTitle => '漫画评论';

  @override
  String get comicCommentSettingsTooltip => '评论设置';

  @override
  String get comicCommentEmptySubtitle => '这部漫画暂时没人发言';

  @override
  String get comicCommentCollapseReplies => '收起回复';

  @override
  String comicCommentExpandReplies(int count) {
    return '展开 $count 条回复';
  }

  @override
  String get comicCommentReplyLoadFailed => '回复加载失败';

  @override
  String get comicCommentEmptyReplies => '暂无可显示的回复';

  @override
  String get comicCommentRetryLoadMoreReplies => '重试加载更多回复';

  @override
  String comicCommentLoadMoreReplies(int loaded, int total) {
    return '加载更多回复 ($loaded/$total)';
  }

  @override
  String get comicCommentCopied => '评论已复制';

  @override
  String comicCommentBlockNamedConfirm(String name) {
    return '确定屏蔽「$name」吗？屏蔽后将不再显示其评论。\n可在黑名单中解除。';
  }

  @override
  String comicCommentReplyTitle(String userName) {
    return '回复 $userName';
  }

  @override
  String comicCommentReplyHint(String userName) {
    return '回复 $userName…';
  }

  @override
  String get comicCommentPostHint => '说点什么…';

  @override
  String get comicCommentReplyPosted => '回复已发布';

  @override
  String get comicCommentExpandFullText => '展开全文';

  @override
  String get readerSettingsTitle => '阅读设置';

  @override
  String get readerScrollMode => '滚动';

  @override
  String get readerPageMode => '翻页';

  @override
  String get readerLeftToRight => '左到右';

  @override
  String get readerRightToLeft => '右到左';

  @override
  String get readerTopToBottom => '上到下';

  @override
  String get readerImageGap => '图片间距';

  @override
  String get readerContinuousReading => '连续阅读';

  @override
  String get readerContinuousReadingDesc => '到末页后直接拼接下一话，上滑到顶拼接上一话，不重新加载';

  @override
  String get readerHorizontalImageScale => '横向图片大小';

  @override
  String get readerAutoScroll => '自动滚动';

  @override
  String get readerAutoScrollDesc => '开启后在导航栏显示自动滚动按钮';

  @override
  String get readerAutoScrollDistance => '滚动幅度';

  @override
  String get readerAutoScrollPause => '停顿时长';

  @override
  String readerSeconds(String seconds) {
    return '$seconds 秒';
  }

  @override
  String get readerAutoResume => '自动恢复';

  @override
  String get readerAutoResumeDesc => '一段时间无动作后自动恢复滚动';

  @override
  String get readerAutoResumeDelay => '恢复延迟';

  @override
  String get readerVolumeKeyPageTurn => '音量键翻页';

  @override
  String get readerVolumeKeyPageTurnDesc => '音量+上一页，音量-下一页';

  @override
  String get readerInstantPageTurn => '无动画翻页';

  @override
  String get readerLongPressZoom => '长按缩放';

  @override
  String get readerLongPressZoomDesc => '长按图片放大，按住移动可查看细节，松手恢复';

  @override
  String get readerLongPressZoomPanSensitivity => '拖动灵敏度';

  @override
  String get readerStatusOverlay => '状态显示';

  @override
  String get readerStatusTime => '时间';

  @override
  String get readerStatusBattery => '电量';

  @override
  String get readerStatusChapter => '章节名';

  @override
  String get readerStatusPage => '页码';

  @override
  String get readerStatusProgress => '进度';

  @override
  String get readerStatusFps => '帧率';

  @override
  String get readerStatusOverlayPosition => '显示位置';

  @override
  String get readerStatusOverlayTopLeft => '左上';

  @override
  String get readerStatusOverlayTopCenter => '顶部中间';

  @override
  String get readerStatusOverlayTopRight => '右上';

  @override
  String get readerStatusOverlayBottomRight => '右下';

  @override
  String get readerStatusOverlayBottomCenter => '底部中间';

  @override
  String get readerStatusOverlayBottomLeft => '左下';

  @override
  String get readerStatusOverlayOpacity => '背景不透明度';

  @override
  String get readerStatusOverlayForeground => '前景色';

  @override
  String get readerStatusOverlayBackground => '背景色';

  @override
  String get readerStatusOverlayFollowTheme => '跟随阅读主题';

  @override
  String get readerStatusOverlayColorPicker => '选择颜色';

  @override
  String get readerDimming => '降低亮度';

  @override
  String get readerImageLoadingSection => '图片加载';

  @override
  String get readerTimeout => '超时时间';

  @override
  String get readerTimeoutDesc => '设置太小可能导致图片加载失败，太大可能导致长时间转圈';

  @override
  String readerRecentLoadStats(int count, String seconds) {
    return '最近10分钟内加载了 $count 张，平均 $seconds s';
  }

  @override
  String get readerRetryCount => '重试次数';

  @override
  String readerTimes(int count) {
    return '$count 次';
  }

  @override
  String get browseHistoryClearTitle => '清空浏览记录';

  @override
  String browseHistoryClearContent(String mode) {
    return '确定要清空所有$mode浏览记录吗？此操作不可撤销。';
  }

  @override
  String browseHistoryCleared(String mode) {
    return '已清空$mode浏览记录';
  }

  @override
  String browseHistoryClearFailed(String error) {
    return '清空失败：$error';
  }

  @override
  String get browseHistoryLoginExpiredContent => '浏览记录需要登录后才能继续查看，是否现在重新登录？';

  @override
  String get browseHistoryLoginToView => '登录后可继续查看浏览记录';

  @override
  String get browseHistoryLoginHintComicOnly => '浏览过的漫画会同步显示在这里';

  @override
  String browseHistoryLoadFailed(String detail) {
    return '浏览记录加载失败：$detail';
  }

  @override
  String browseHistoryEmptyTitle(String mode) {
    return '还没有$mode浏览记录';
  }

  @override
  String browseHistoryEmptySubtitle(String mode) {
    return '去看几部$mode后，这里会显示最近浏览内容';
  }

  @override
  String browseHistoryTotal(int count, String mode) {
    return '共 $count 条$mode浏览记录';
  }

  @override
  String hundredMillionUnit(String value) {
    return '$value亿';
  }

  @override
  String tenThousandUnit(String value) {
    return '$value万';
  }

  @override
  String get browseHistoryLatestLabel => '最新';

  @override
  String cacheSelectedCards(int count) {
    return '已选 $count 个卡片';
  }

  @override
  String get cacheDeleteSelectedCardsTooltip => '删除选中卡片';

  @override
  String get cacheExitMultiSelectTooltip => '退出多选';

  @override
  String get cacheMultiSelectTooltip => '多选卡片';

  @override
  String cacheSummary(int localTotal, String size) {
    return '共 $localTotal 项本地数据 · $size';
  }

  @override
  String get cacheImageCacheSection => '图片缓存';

  @override
  String get cacheNovelTextSection => '轻小说缓存';

  @override
  String get cacheDataCacheSection => '数据缓存';

  @override
  String get cacheDataCacheWarning => '数据缓存包含书架、设置与阅读历史，删除会丢失。';

  @override
  String get cacheNoLocalKeyValueData => '没有可显示的本地键值数据';

  @override
  String cacheEntryCountSize(int count, String size) {
    return '$count 项 · $size';
  }

  @override
  String get cacheHideSensitiveTooltip => '隐藏敏感内容';

  @override
  String get cacheShowSensitiveTooltip => '显示敏感内容';

  @override
  String get cacheEntryDataTitle => '缓存项数据';

  @override
  String get cacheDataCopiedToast => '缓存数据已复制';

  @override
  String cacheFileCountSize(int count, String size) {
    return '$count 个文件 · $size';
  }

  @override
  String get cacheCategoryPersistentCache => '业务缓存';

  @override
  String get cacheCategoryAccount => '账号数据';

  @override
  String get cacheCategoryAppSettings => '应用设置';

  @override
  String get cacheCategoryMangaHistory => '漫画阅读历史';

  @override
  String get cacheCategoryAiSummaryCache => 'AI 总结缓存';

  @override
  String get cacheCategoryOther => '其他数据';

  @override
  String get themeColorBlueGrey => '蓝灰';

  @override
  String get themeColorTeal => '青绿';

  @override
  String get themeColorIndigo => '靛蓝';

  @override
  String get themeColorGreen => '森绿';

  @override
  String get themeColorOrange => '橙金';

  @override
  String get themeColorPink => '粉色';

  @override
  String get themeColorBrightBlue => '亮蓝';

  @override
  String get themeColorViolet => '紫罗兰';

  @override
  String get themeColorOrchid => '兰紫';

  @override
  String get themeColorCyan => '湖青';

  @override
  String get themeColorEmerald => '翡翠';

  @override
  String get themeColorLime => '青柠';

  @override
  String get themeColorAmber => '琥珀';

  @override
  String get themeColorCoral => '珊瑚';

  @override
  String get themeColorCustom => '自定';

  @override
  String get themeVariantTonalSpot => '柔和';

  @override
  String get themeVariantTonalSpotDesc => 'Material 默认风格，低饱和、耐看。';

  @override
  String get themeVariantVibrant => '鲜明';

  @override
  String get themeVariantVibrantDesc => '提高主色饱和度，整体更醒目。';

  @override
  String get themeVariantExpressive => '表现';

  @override
  String get themeVariantExpressiveDesc => '会偏移主色相，风格更有个性。';

  @override
  String get themeVariantFidelity => '准确';

  @override
  String get themeVariantFidelityDesc => '尽量贴近所选主色的原始观感。';

  @override
  String get themeVariantContent => '内容';

  @override
  String get themeVariantContentDesc => '容器颜色更贴近主色，强调层次。';

  @override
  String get themeVariantNeutral => '中性';

  @override
  String get themeVariantNeutralDesc => '接近灰阶，适合更克制的界面。';

  @override
  String get themeVariantMonochrome => '黑白';

  @override
  String get themeVariantMonochromeDesc => '完全灰阶，只保留明暗关系。';

  @override
  String get themeVariantRainbow => '彩虹';

  @override
  String get themeVariantRainbowDesc => '跳脱主色限制，整体更活泼。';

  @override
  String get appLogEmpty => '暂无错误日志';

  @override
  String get appLogDisabledTitle => '日志记录已关闭';

  @override
  String appLogCopyFailed(String error) {
    return '复制失败：$error';
  }

  @override
  String get appLogClearTitle => '清空错误日志';

  @override
  String get appLogClearContent => '确定要删除本地保存的错误日志吗？';

  @override
  String get appLogCleared => '错误日志已清空';

  @override
  String get appLogSettingsTitle => '日志设置';

  @override
  String get appLogRecordLogs => '记录日志';

  @override
  String get appLogLevel => '日志级别';

  @override
  String get appLogLevelDebug => '调试';

  @override
  String get appLogLevelInfo => '信息';

  @override
  String get appLogLevelWarning => '警告';

  @override
  String get appLogLevelError => '错误';

  @override
  String get appLogExportTooltip => '导出日志文件';

  @override
  String get appLogExported => '日志已导出';

  @override
  String appLogExportFailed(String error) {
    return '导出失败：$error';
  }

  @override
  String get appLogClearLogsTooltip => '清空日志';

  @override
  String get appLogCopyThisLogTooltip => '复制此日志';

  @override
  String get appLogContextTitle => '上下文';

  @override
  String get appLogStackTitle => '堆栈';

  @override
  String get relativeTimeJustNow => '刚刚';

  @override
  String relativeTimeMinutesAgo(int minutes) {
    return '$minutes分钟前';
  }

  @override
  String relativeTimeHoursAgo(int hours) {
    return '$hours小时前';
  }

  @override
  String relativeTimeDaysAgo(int days) {
    return '$days天前';
  }

  @override
  String relativeTimeMonthsAgo(int months) {
    return '$months个月前';
  }

  @override
  String relativeTimeYearsAgo(int years) {
    return '$years年前';
  }

  @override
  String get comicDetailCommentsUnavailable => '当前漫画暂时无法查看评论';

  @override
  String get comicDetailAuthorUnavailable => '当前作者暂时无法查看作品';

  @override
  String get comicDetailThemeUnavailable => '当前主题暂时无法查看作品';

  @override
  String get comicDetailSelectUndownloadedChapters => '请选择未下载的章节';

  @override
  String get comicDetailShare => '分享漫画';

  @override
  String comicDetailShareContent(String name, String url) {
    return '《$name》 $url';
  }

  @override
  String sharedLinkDetected(String name) {
    return '检测到分享的漫画《$name》';
  }

  @override
  String get sharedLinkOpen => '打开';

  @override
  String comicDetailAddedToDownloadQueue(int count) {
    return '已加入下载队列：$count 章';
  }

  @override
  String get comicDetailSelectedAlreadyDownloadedOrQueued => '所选章节已下载或已在队列中';

  @override
  String comicDetailDownloadSelectedCount(int count) {
    return '下载$count话';
  }

  @override
  String get downloadSettingsTitle => '设置';

  @override
  String get downloadImageConcurrency => '并发线程数';

  @override
  String get downloadImageConcurrencyDesc => '并发设置过大有 IP 被限流或封禁的风险，后果自负';

  @override
  String get downloadChapterComments => '下载章节评论';

  @override
  String get comicDownloadSection => '漫画下载设置';

  @override
  String get novelDownloadSection => '轻小说下载设置';

  @override
  String get novelDownloadDirectoryOverlap => '轻小说与漫画下载目录不能相同或互相包含';

  @override
  String novelDownloadMigrateConfirmContent(int count) {
    return '将把已下载的 $count 部轻小说移动到新目录，迁移期间请勿退出应用。';
  }

  @override
  String get downloadSaveLocation => '保存位置';

  @override
  String get downloadSaveLocationDefault => '应用内部目录（默认）';

  @override
  String get downloadSaveLocationPickerTitle => '选择下载保存目录';

  @override
  String get downloadSaveLocationPermissionDenied => '未授予存储权限，无法自定义保存目录';

  @override
  String get downloadSaveLocationNotWritable => '所选目录不可写，请更换其他目录';

  @override
  String get downloadSaveLocationReset => '恢复默认目录';

  @override
  String get downloadSaveLocationChanged => '保存目录已更新';

  @override
  String get downloadMigrateConfirmTitle => '迁移已有下载？';

  @override
  String downloadMigrateConfirmContent(int count) {
    return '将把已下载的 $count 部漫画移动到新目录，迁移期间请勿退出应用。';
  }

  @override
  String get downloadMigratingTitle => '正在迁移下载内容';

  @override
  String downloadMigratingProgress(int current, int total) {
    return '$current / $total';
  }

  @override
  String get downloadQueueBusy => '有下载任务进行中，请等待完成后再更改保存目录';

  @override
  String downloadSaveLocationFailed(String reason) {
    return '更改保存目录失败：$reason';
  }

  @override
  String comicDetailSequentialDownloading(int count) {
    return '下载中 $count 章';
  }

  @override
  String comicDetailDownloadProgress(int completed, int total) {
    return '下载 $completed/$total';
  }

  @override
  String get comicDetailQueued => '排队中';

  @override
  String get collectButton => '收藏';

  @override
  String get downloadQueueTab => '队列';

  @override
  String get downloadQueueEmpty => '下载队列为空';

  @override
  String get downloadQueueEmptyComicHint => '去漫画详情页添加下载任务';

  @override
  String get downloadingStatus => '下载中';

  @override
  String get waitingStatus => '等待中';

  @override
  String get pausedStatus => '已暂停';

  @override
  String get novelDownloadCompleted => '已完成';

  @override
  String get novelDownloadPartial => '正文已下载，部分插图缺失';

  @override
  String get novelDownloadFailed => '下载失败';

  @override
  String get novelDownloadUnauthorized => '登录后重试';

  @override
  String get novelDownloadLocked => '内容受限';

  @override
  String get novelDownloadNeedsRepair => '文件待修复';

  @override
  String novelDownloadDeleteConfirm(String volume) {
    return '确定删除「$volume」的轻小说下载吗？本地卷文件也会删除。';
  }

  @override
  String get downloadPauseButton => '暂停下载';

  @override
  String get downloadResumeButton => '继续下载';

  @override
  String get downloadQueuePause => '暂停';

  @override
  String get downloadQueueResume => '继续';

  @override
  String get downloadQueueDeleteTitle => '删除下载任务';

  @override
  String downloadQueueDeleteContent(String chapter, int count) {
    return '确定删除「$chapter」的下载任务吗？已下载的 $count 页文件将一并删除。';
  }

  @override
  String downloadQueueDeleteBatchTitle(int count) {
    return '删除 $count 个下载任务';
  }

  @override
  String get downloadQueueDeleteSelectedConfirm => '所选下载任务及已保存的相关文件都会被删除。';

  @override
  String get downloadQueueDeselectAll => '取消全选';

  @override
  String get downloadQueueDeleteSelected => '删除所选';

  @override
  String downloadProgressCount(String percent, int completed, int total) {
    return '$percent% ($completed/$total)';
  }

  @override
  String get commentSettingsAiSummarySection => 'AI 总结';

  @override
  String downloadChapterPartialFailed(int count) {
    return '缺 $count 页';
  }

  @override
  String downloadProgressPartial(
    String percent,
    int completed,
    int total,
    int failed,
  ) {
    return '$percent% ($completed/$total)，失败 $failed';
  }

  @override
  String downloadBatchFailedCount(int count) {
    return '有 $count 章下载失败（自动重试后仍未成功）';
  }

  @override
  String get downloadBatchRetryAll => '重试失败章节';

  @override
  String downloadBatchRequeued(int count) {
    return '已重新加入下载队列 $count 章';
  }

  @override
  String get commentSettingsBlacklistSection => '黑名单';

  @override
  String get commentSettingsBlacklistDesc => '长按评论可选择「屏蔽用户」，被屏蔽的评论将不再显示。';

  @override
  String get commentSettingsClearBlacklist => '清空黑名单';

  @override
  String get commentSettingsAnonymousUser => '匿名用户';

  @override
  String get commentSettingsRemoveFromBlacklist => '移出黑名单';

  @override
  String get commentSettingsBlockwordsSection => '屏蔽词';

  @override
  String get commentSettingsBlockwordsDesc => '包含屏蔽词的评论将被自动过滤，大小写不敏感。';

  @override
  String get commentSettingsBlockwordsHint => '输入屏蔽词';

  @override
  String get commentSettingsClearBlockwords => '清空屏蔽词';

  @override
  String get commentSettingsBlockGroupSpam => '屏蔽群号广告';

  @override
  String get commentSettingsBlockGroupSpamDesc => '同时包含「群」和 8~12 位数字的评论将被自动过滤';

  @override
  String get readerImageLinksRefreshed => '图片链接已刷新';

  @override
  String refreshFailedWithError(String error) {
    return '刷新失败：$error';
  }

  @override
  String get readerLocalChapterNoRefresh => '本地章节无需刷新';

  @override
  String readerChainChapterFailedDetail(String detail) {
    return '加载相邻章节失败：$detail';
  }

  @override
  String get readerNoPreviousChapter => '当前已无上一话';

  @override
  String get readerPreviousChapter => '上一章';

  @override
  String get readerPauseAutoScroll => '暂停自动滚动';

  @override
  String get readerAutoScrollWillResume => '自动滚动即将恢复';

  @override
  String get readerEnableAutoScroll => '开启自动滚动';

  @override
  String get readerLoadingNextChapter => '正在加载下一话…';

  @override
  String get readerLoadingPrevChapter => '正在加载上一话…';

  @override
  String get readerScrollUpPrevChapter => '上滑加载上一话';

  @override
  String get readerRefresh => '刷新本话';

  @override
  String get readerAlreadyFirstChapter => '梦开始的地方';

  @override
  String get readerContinuePageNextChapter => '继续翻页进入下一话';

  @override
  String get readerAlreadyLastChapter => '当前已无下一话';

  @override
  String get readerContinueScrollOrTapNextChapter => '继续下滑或点击按钮进入下一话';

  @override
  String get readerImagePathCopied => '图片路径已复制';

  @override
  String get readerImageUrlCopied => '图片链接已复制';

  @override
  String get readerLocalImageMissing => '本地图片损坏或缺失';

  @override
  String get readerCopyImagePath => '复制图片路径';

  @override
  String readerImageRetrying(int attempt, int total) {
    return '加载失败，正在重试 $attempt/$total';
  }

  @override
  String get readerReloadImage => '重新加载';

  @override
  String get readerCopyImageUrl => '复制图片链接';

  @override
  String get readerSaveImage => '保存图片';

  @override
  String get readerImageSaved => '图片已保存到相册';

  @override
  String readerSaveImageFailedDetail(String detail) {
    return '图片保存失败：$detail';
  }

  @override
  String get readerSaveImagePermissionDenied => '没有相册写入权限，保存失败';

  @override
  String get updateAlreadyLatest => '当前已是最新版本';

  @override
  String get updateNoPackageForPlatform => '当前平台暂无安装包';

  @override
  String get updateOpenDownloadFailed => '无法打开下载链接';

  @override
  String get updateViewNotes => '更新说明';

  @override
  String get updateNoReleaseNotes => '暂无更新说明';

  @override
  String get updateCurrentVersionNotes => '当前版本';

  @override
  String get updateCiBuildUnstable => 'CI 自动构建版本，不保证稳定性。';

  @override
  String get updateOpenReleasePage => '打开发布页';

  @override
  String updateOtherPackages(int count) {
    return '其他安装包（$count）';
  }

  @override
  String get updateSkipVersion => '跳过此版本';

  @override
  String get updateDisableAutoCheck => '取消自动检查更新';

  @override
  String updateDownloading(int percent) {
    return '下载中 $percent%';
  }

  @override
  String get updateDownloadFailed => '下载失败，请稍后重试';

  @override
  String updateDownloadFailedDetail(String detail) {
    return '下载失败：$detail';
  }

  @override
  String updateDownloadFallback(int count) {
    return '下载源切换中（第 $count 个备用源）';
  }

  @override
  String get updateInstallFailed => '无法启动安装，请改用浏览器下载';

  @override
  String updateInstallFailedDetail(String detail) {
    return '无法启动安装：$detail';
  }

  @override
  String get updateInstallPermissionNeeded => '需要「安装未知应用」权限才能安装更新';

  @override
  String get updateDownloadPreparing => '准备下载…';

  @override
  String get updateInstalling => '正在安装…';

  @override
  String get updateCardChecking => '正在检查更新…';

  @override
  String get updateCardFailed => '检查更新失败，点击重试';

  @override
  String get updateManualDownload => '手动下载';

  @override
  String get updateUseMirror => '使用镜像';

  @override
  String get totalRank => '总榜';

  @override
  String get maleAudience => '男生';

  @override
  String get femaleAudience => '女生';

  @override
  String noticeRefreshFailedDetail(String detail) {
    return '刷新通知失败：$detail';
  }

  @override
  String noticeReadFailedDetail(String detail) {
    return '读取通知失败：$detail';
  }

  @override
  String get noticeAllMarkedRead => '所有通知已标记为已读';

  @override
  String get noticeMarkAllReadTooltip => '全部已读';

  @override
  String get noticeRefreshTooltip => '刷新通知';

  @override
  String get noticeEmptyTitle => '暂无通知';

  @override
  String get noticeExpiredTitle => '过期通知';

  @override
  String get noticePinnedNodeSemantics => '置顶通知节点';

  @override
  String get noticeNodeSemantics => '通知节点';

  @override
  String get noticeOpenLink => '打开链接';

  @override
  String get noticeUnreadSemantics => '未读通知';

  @override
  String get noticeExpiredBadge => '已过期';

  @override
  String get readerImageViewerSettingsTooltip => '查看器设置';

  @override
  String get resetButton => '重置';

  @override
  String get readerRotateLeft => '向左旋转';

  @override
  String get readerRotateRight => '向右旋转';

  @override
  String get readerImageViewerSettingsTitle => '图片查看器设置';

  @override
  String get readerAutoRotateLandscape => '横向图片自动旋转';

  @override
  String get readerAutoRotateLandscapeDesc => '打开宽图时自动旋转 90 度';

  @override
  String get readerRotationDirection => '旋转方向';

  @override
  String get readerRotateLeftShort => '向左';

  @override
  String get readerRotateRightShort => '向右';

  @override
  String get alreadyCollectedLabel => '已收藏';

  @override
  String get downloadActionButton => '下载';

  @override
  String get downloadForegroundTitle => '正在下载漫画';

  @override
  String get downloadForegroundChannel => '漫画下载';

  @override
  String downloadForegroundBody(int active, int pending) {
    return '下载中 $active 章 · 等待 $pending 章';
  }

  @override
  String get downloadForegroundGenericTitle => '正在下载内容';

  @override
  String get downloadForegroundGenericChannel => '内容下载';

  @override
  String downloadForegroundGenericBody(int active, int pending) {
    return '下载中 $active 项 · 等待 $pending 项';
  }

  @override
  String downloadForegroundFiles(int done, int total) {
    return '文件 $done/$total';
  }

  @override
  String downloadForegroundImages(int done, int total) {
    return '图片 $done/$total';
  }

  @override
  String get backupTitle => '备份与同步';

  @override
  String get backupContent => '备份内容';

  @override
  String get backupCategorySettings => '应用设置';

  @override
  String get backupCategoryHistory => '阅读历史';

  @override
  String get backupCategoryAccount => '账号信息';

  @override
  String get backupEncryption => '备份文件加密';

  @override
  String get backupEncryptedFormat => '备份文件已加密';

  @override
  String get backupUnencryptedFormat => '备份文件未加密';

  @override
  String get backupPassword => '备份密码';

  @override
  String get backupPasswordNotSet => '未设置';

  @override
  String get backupPasswordRemembered => '已记住';

  @override
  String get backupPasswordSessionOnly => '已设置';

  @override
  String get backupPasswordExplanation => '请记好密码，旧备份仍需使用原来的密码。';

  @override
  String get backupConfirmPassword => '再次输入密码';

  @override
  String get backupPasswordMismatch => '两次输入的密码不一致';

  @override
  String get backupRememberPassword => '记住密码';

  @override
  String get backupDecryptPassword => '输入此备份的密码';

  @override
  String get backupLocal => '本地文件';

  @override
  String get backupWebDav => 'WebDAV';

  @override
  String get backupSaveLocal => '导出到文件';

  @override
  String get backupImportLocal => '从文件恢复';

  @override
  String get backupPreview => '备份预览';

  @override
  String backupCategorySize(int count, String bytes, String percent) {
    return '$count 项 · $bytes · $percent%';
  }

  @override
  String backupFinalSize(String size) {
    return '文件大小：$size';
  }

  @override
  String get backupSensitiveWarningTitle => '备份文件未加密？';

  @override
  String get backupSensitiveWarning =>
      '这份备份包含账号或 AI 连接信息，拿到文件的人和服务器管理员都能读取其中的账号和密钥。仍要继续吗？';

  @override
  String get backupAcceptRisk => '仍然继续';

  @override
  String get backupRestoreTitle => '选择恢复内容';

  @override
  String get backupRestoreWarning => '将覆盖所选内容，其他数据保持不变。';

  @override
  String backupCategoryCountSize(int count, String bytes) {
    return '$count 项 · $bytes';
  }

  @override
  String backupLegacyWarning(int count) {
    return '已跳过 $count 项不适用的数据。';
  }

  @override
  String get backupRestore => '恢复';

  @override
  String get backupRestored => '恢复完成';

  @override
  String get backupSaved => '备份文件已保存';

  @override
  String get backupUploaded => '备份已上传';

  @override
  String get backupDeleted => '远端备份已删除';

  @override
  String get backupSelectFiles => '多选';

  @override
  String backupSelectedCount(int count) {
    return '已选 $count 份';
  }

  @override
  String backupDeleteSelectedWarning(int count) {
    return '确定删除选中的 $count 份远端备份？删除后无法找回。';
  }

  @override
  String get backupRetentionTitle => '备份数量上限';

  @override
  String get backupRetentionUnlimited => '不限';

  @override
  String backupRetentionCount(int count) {
    return '$count 份';
  }

  @override
  String get backupRetentionHint => '上传成功后，若超过上限，自动删除最旧的远端备份。';

  @override
  String get backupRetentionInvalid => '请输入正整数';

  @override
  String backupRetentionFailed(String reason) {
    return '新备份已上传，旧备份未清理完：$reason';
  }

  @override
  String get backupWebDavConfiguration => '连接设置';

  @override
  String get backupWebDavServer => '服务器地址';

  @override
  String get backupWebDavServerRequired => '请填写服务器地址';

  @override
  String get backupWebDavPresetTitle => '常用服务器';

  @override
  String get backupWebDavPresetJianguoyun => '坚果云';

  @override
  String get backupWebDavDirectory => '备份文件夹（可选）';

  @override
  String get backupWebDavDirectoryHint => '留空则保存到服务器根目录';

  @override
  String get backupWebDavUsername => '用户名';

  @override
  String get backupWebDavUsernameRequired => '请填写用户名';

  @override
  String get backupWebDavPassword => '密码';

  @override
  String get backupWebDavPasswordRequired => '请填写密码';

  @override
  String get backupWebDavNotConfigured => '未设置服务器';

  @override
  String get backupWebDavDisabledHint => '开启后可配置服务器、定时备份与远端备份列表。';

  @override
  String get backupWebDavDisabledHintSaved => '已关闭：不会上传备份，已保存的连接信息仍会保留。';

  @override
  String get backupWebDavCleared => '连接设置已清除';

  @override
  String get backupSchedule => '定时备份';

  @override
  String get backupSchedulePasswordRequired => '请先设置备份密码';

  @override
  String get backupScheduleInterval => '备份间隔';

  @override
  String get backupScheduleMinutes => '分钟';

  @override
  String get backupScheduleHours => '小时';

  @override
  String get backupScheduleDays => '天';

  @override
  String get backupTestConnection => '测试';

  @override
  String get backupTestSucceeded => '连接正常';

  @override
  String get backupUpload => '上传';

  @override
  String get backupNoRemoteFiles => '暂无备份';

  @override
  String get backupRemoteFilesHint => '刷新以查看备份';

  @override
  String get backupDeleteTitle => '删除远端备份？';

  @override
  String backupDeleteWarning(String name) {
    return '确定删除「$name」？删除后无法找回。';
  }

  @override
  String get backupHttpWarningTitle => '继续使用此地址？';

  @override
  String get backupHttpWarning => '此连接无法保护你的账号和密码，仍要继续吗？';

  @override
  String get backupReading => '正在读取…';

  @override
  String get backupCompressing => '正在准备备份…';

  @override
  String get backupEncrypting => '正在加密备份…';

  @override
  String get backupDecoding => '正在读取备份…';

  @override
  String get backupTesting => '正在测试连接…';

  @override
  String get backupListing => '正在读取备份列表…';

  @override
  String get backupUploading => '正在上传…';

  @override
  String get backupDownloading => '正在下载…';

  @override
  String get backupRestoring => '正在恢复，请勿关闭应用…';

  @override
  String get backupDeleting => '正在删除…';

  @override
  String get backupCancelling => '正在取消…';

  @override
  String get backupCancelled => '操作已取消';

  @override
  String get backupTooLarge => '备份文件不得超过 16 MiB，解压内容不得超过 64 MiB。';

  @override
  String get backupPasswordRequired => '请输入备份密码';

  @override
  String get backupAuthenticationFailed => '密码不正确，或文件已损坏。';

  @override
  String get backupInvalidEncryptionParameters => '无法读取这份备份，请检查文件是否完整。';

  @override
  String get backupSelectCategory => '请选择要备份或恢复的内容';

  @override
  String get backupBusy => '已有备份操作正在进行';

  @override
  String get backupWriteFailed => '恢复失败，已还原原有数据。请检查可用空间后重试。';

  @override
  String get backupRecoveryRequired => '数据恢复尚未完成。请解锁设备、检查可用空间后重试。';

  @override
  String get backupRecoveryTitle => '恢复本机数据';

  @override
  String backupOperationFailedDetail(String detail) {
    return '操作失败：$detail';
  }

  @override
  String get backupWebDavInvalidConfig => '请检查服务器地址、用户名和文件夹路径。';

  @override
  String get backupWebDavAuthentication => '登录失败，请检查用户名和密码。';

  @override
  String get backupWebDavForbidden => '没有操作权限，请检查服务器设置。';

  @override
  String get backupWebDavNotFound => '找不到备份，请刷新后重试。';

  @override
  String get backupWebDavMoveUnsupported => '此服务器暂不支持备份上传，请更换服务器。';

  @override
  String get backupWebDavMethodUnsupported => '此地址无法用于备份，请检查服务器设置。';

  @override
  String get backupWebDavRedirectRefused => '连接地址已变更，请填写新的服务器地址。';

  @override
  String get backupWebDavUnsafePath => '无法访问这份备份，请检查文件夹设置。';

  @override
  String get backupWebDavInvalidResponse => '无法读取服务器上的备份，请检查连接设置。';

  @override
  String get backupWebDavConnection => '无法连接服务器，请检查网络和连接设置。';

  @override
  String get backupWebDavTimeout => '连接超时，请重试。';

  @override
  String get backupWebDavConflict => '无法保存到此文件夹，原有备份未被覆盖。';

  @override
  String get backupPreviewContents => '内容占比（压缩前）';

  @override
  String get backupEmptyCategory => '没有内容，恢复后将清空';

  @override
  String get novelBookshelf => '小说书架';

  @override
  String get novelSearchHint => '搜索轻小说';

  @override
  String get novelSearchEmpty => '没有找到相关轻小说，换个关键词试试';

  @override
  String get novelSearchFailed => '搜索失败，请重试';

  @override
  String get continueReadingComic => '继续阅读漫画';

  @override
  String get continueReadingNovel => '继续阅读轻小说';

  @override
  String get novelHistory => '阅读记录';

  @override
  String get novelCopyLoginRequired => '登录拷贝账户后查看书架、收藏';

  @override
  String get novelCopyLogin => '登录拷贝账户';

  @override
  String get novelContinueReading => '继续阅读';

  @override
  String get novelStartReading => '开始阅读';

  @override
  String get novelEmptyBooks => '暂无书籍，试试其他题材';

  @override
  String get novelLoadMoreFailed => '加载失败，点击重试';

  @override
  String get novelLoadFailed => '书籍加载失败';

  @override
  String get novelThemesFailed => '题材加载失败';

  @override
  String get novelNoVolumes => '暂无可阅读的分卷';

  @override
  String get novelVolumesFailed => '目录加载失败';

  @override
  String get novelLocalTitle => '轻小说本地';

  @override
  String get novelNoLocalTitle => '还没有本地轻小说';

  @override
  String get novelNoLocalSubtitle => '去轻小说详情页下载分卷后，这里会显示离线内容';

  @override
  String get novelDeleteLocalTitle => '删除本地轻小说';

  @override
  String novelDeleteLocalContent(int count) {
    return '确定删除选中的 $count 部本地轻小说吗？已下载分卷和封面都会被删除。';
  }

  @override
  String novelLocalVolumesTitle(int count) {
    return '本地分卷 ($count)';
  }

  @override
  String get novelDeleteLocalVolumesTitle => '删除本地分卷';

  @override
  String novelDeleteLocalVolumesContent(int count) {
    return '确定删除选中的 $count 卷吗？对应的正文与插图都会被删除。';
  }

  @override
  String novelDeletedVolumesToast(int count) {
    return '已删除 $count 卷';
  }

  @override
  String get novelManageVolumes => '管理分卷';

  @override
  String get novelVolumeUnit => '卷';

  @override
  String get novelDeleteToastSuffix => ' 部本地轻小说';

  @override
  String get novelNoBrief => '暂无简介';

  @override
  String get novelUncollect => '取消收藏';

  @override
  String novelCollectFailedDetail(String detail) {
    return '收藏操作失败：$detail';
  }

  @override
  String novelDownloadEnqueueFailed(String detail) {
    return '加入下载失败：$detail';
  }

  @override
  String get novelQueryFailed => '阅读与收藏状态加载失败';

  @override
  String get novelEmptyShelf => '书架还是空的，去发现喜欢的小说吧';

  @override
  String get novelEmptyHistory => '开始阅读后，进度会保存在这里';

  @override
  String get novelHistoryFailed => '阅读记录加载失败';

  @override
  String get novelClearHistory => '清空阅读记录';

  @override
  String get novelRemoveHistory => '移除阅读记录';

  @override
  String novelHistoryDeleteFailedDetail(String detail) {
    return '移除失败：$detail';
  }

  @override
  String get novelBookDetails => '查看详情';

  @override
  String get novelNoComments => '暂无评论';

  @override
  String get novelCommentsFailed => '评论加载失败';

  @override
  String get novelCommentsClosed => '本书已关闭评论';

  @override
  String get novelWriteComment => '写下你的评论';

  @override
  String get novelPostComment => '发表评论';

  @override
  String get novelCommentPosted => '评论已发表';

  @override
  String get novelCommentFailed => '发表失败，内容已保留，请重试';

  @override
  String get novelReply => '回复';

  @override
  String get novelReplyTitle => '评论回复';

  @override
  String novelCommentExpandReplies(Object count) {
    return '展开 $count 条回复';
  }

  @override
  String novelCommentLoadMoreReplies(Object loaded, Object total) {
    return '加载更多回复 ($loaded/$total)';
  }

  @override
  String novelCommentReplyTitle(Object userName) {
    return '回复 $userName';
  }

  @override
  String novelCommentReplyHint(Object userName) {
    return '回复 $userName…';
  }

  @override
  String get novelSerializing => '连载中';

  @override
  String get novelReaderTitle => '轻小说阅读器';

  @override
  String get novelReaderBack => '返回';

  @override
  String get novelReaderShowToolbar => '展开工具栏';

  @override
  String get novelReaderCatalog => '总目录';

  @override
  String get novelReaderVolume => '卷册';

  @override
  String novelReaderVolumesRetryDetail(String detail) {
    return '卷册加载失败：$detail（点击重试）';
  }

  @override
  String get novelReaderPrevious => '上一卷';

  @override
  String get novelReaderNext => '下一卷';

  @override
  String get novelReaderRealisticPageTurn => '仿真翻页';

  @override
  String get novelReaderTypography => '排版';

  @override
  String get novelReaderFontSize => '字号';

  @override
  String get novelReaderLineHeight => '行距';

  @override
  String get novelReaderParagraphSpacing => '段距';

  @override
  String get novelReaderContentWidth => '正文宽度';

  @override
  String get novelReaderTheme => '阅读主题';

  @override
  String get novelReaderFontFamily => '正文字体';

  @override
  String get novelReaderFontFollowApp => '跟随应用字体';

  @override
  String novelReaderFontUnavailable(String name) {
    return '$name（不可用）';
  }

  @override
  String get novelReaderThemePaper => '纸张';

  @override
  String get novelReaderThemeDark => '夜间';

  @override
  String get novelReaderThemeWhite => '白底';

  @override
  String get novelReaderThemeGreen => '护眼绿';

  @override
  String get novelReaderThemeGray => '灰';

  @override
  String get novelReaderThemeCustom => '自定义主题';

  @override
  String get novelReaderThemeLightMode => '浅色模式';

  @override
  String get novelReaderThemeDarkMode => '深色模式';

  @override
  String get novelReaderThemeAdd => '新建配色方案';

  @override
  String get novelReaderThemeNameTitle => '方案名称';

  @override
  String novelReaderThemeEditTitle(String name) {
    return '编辑「$name」';
  }

  @override
  String get novelReaderThemeEdit => '编辑方案';

  @override
  String get novelReaderThemeDeleteTitle => '删除配色方案';

  @override
  String novelReaderThemeDeleteContent(String name) {
    return '确定删除「$name」？绑定它的模式会回退到默认方案。';
  }

  @override
  String get novelReaderBackgroundColor => '背景颜色';

  @override
  String get novelReaderTextColor => '文字颜色';

  @override
  String get novelReaderPreviewText => '夜色温柔，街灯次第亮起，故事从这一页开始。';

  @override
  String get novelReaderColorScheme => '配色方案';

  @override
  String get novelReaderDialogueStyle => '对白样式';

  @override
  String get novelReaderDialogueAutomatic => '自动适配';

  @override
  String get novelReaderDialogueFollowBody => '跟随正文';

  @override
  String get novelReaderDialogueCustom => '自选颜色';

  @override
  String get novelReaderDialogueWeight => '字重';

  @override
  String get novelReaderDialogueMedium => '中等';

  @override
  String get novelReaderDialogueBold => '加粗';

  @override
  String get novelReaderDialogueBackground => '对白底色';

  @override
  String get novelReaderDialogueBackgroundStrength => '底色强度';

  @override
  String get novelReaderDialogueLowContrast => '对白与背景对比度较低';

  @override
  String get novelReaderDialoguePreviewText =>
      '夜色温柔，她翻开书页，窗外的风轻轻吹动帘角。\n「故事里还有『未说完的话』，我们继续吧。」\n街灯亮起，远处传来列车经过的声音，像一段熟悉的旋律。\n『等到天亮，我们就一起出发。』\n「如果路上迷失方向，\n就记住窗边这盏灯，我会在这里等你回来。」\n她合上书，笑着望向窗外。她说：「这一句尚未结束……';

  @override
  String get novelReaderKeepScreenOn => '阅读时屏幕常亮';

  @override
  String get novelReaderIgnoreBlankParagraphs => '隐藏空白段落';

  @override
  String get novelReaderIgnoreBlankParagraphsDenseHint => '可以适当增大段距以免文字过于密集';

  @override
  String get novelReaderFocusMode => '专注模式';

  @override
  String get novelReaderFocusKeepStatusVisible => '不遮挡状态组件';

  @override
  String get novelReaderFocusTopBound => '上边界';

  @override
  String get novelReaderFocusBottomBound => '下边界';

  @override
  String get novelReaderFocusOpacity => '遮罩浓度';

  @override
  String get novelReaderIllustration => '插图';

  @override
  String get novelReaderImageFailed => '插图加载失败';

  @override
  String get novelReaderEmptyChapter => '本章节暂无正文';

  @override
  String get novelReaderEmptyVolume => '本卷暂无可阅读的正文';

  @override
  String get novelReaderLoadFailed => '正文加载失败，请重试或打开本地缓存';

  @override
  String get novelReaderLocked => '本卷暂不可访问，请确认拷贝账号的阅读权限';

  @override
  String get novelReaderLoginRequired => '请登录拷贝账号后重试';

  @override
  String get novelReaderCopyLogin => '登录拷贝账号';

  @override
  String get novelReaderOpenCache => '打开本地缓存';

  @override
  String get novelReaderNoCache => '本卷没有可用的本地缓存';

  @override
  String novelReaderUnnamedChapter(int number) {
    return '章节 $number';
  }

  @override
  String get copyAccountIndependentHint => '仅用于拷贝轻小说。登录、切换或退出此账号都不会改变当前主账号。';

  @override
  String get copyAccountStorageFailed => '无法保存拷贝账号，请稍后重试；原账号保持不变。';

  @override
  String get copyAccountLoginSuperseded => '账号状态已改变，本次登录已取消，请重试。';

  @override
  String get accountCenterTitle => '账号中心';

  @override
  String get accountCenterActiveLabel => '使用中的账号';

  @override
  String get accountCenterSavedLabel => '登录过的账号';

  @override
  String get accountCenterComicAccount => '漫画账号';

  @override
  String get accountCenterNovelAccount => '轻小说账号';

  @override
  String get accountCenterNovelCopyOnlyHint => '轻小说仅支持使用拷贝账号';

  @override
  String get accountCenterNotLoggedIn => '未登录';

  @override
  String get accountProfileMissing => '已登录（未获取资料）';

  @override
  String accountCenterRemoveConfirm(String name) {
    return '确定移除「$name」吗？仅删除本机保存的登录状态。';
  }

  @override
  String accountCenterNovelBoundToast(String name) {
    return '轻小说已切换到 $name';
  }

  @override
  String get accountViewTitle => '查看账号';

  @override
  String get accountViewPasswordUnavailable => '未保存密码（该账号未勾选「记住账号」或使用令牌登录）';

  @override
  String get readerPageLayout => '页面布局';

  @override
  String get readerPageLayoutSingle => '单页';

  @override
  String get readerPageLayoutDouble => '双页';

  @override
  String get readerPageLayoutAuto => '自动';

  @override
  String get readerPageLayoutHintSingle => '当前使用单页';

  @override
  String get readerPageLayoutHintDoubleActive => '当前使用双页';

  @override
  String get readerPageLayoutHintDoubleWaiting => '横屏时自动切换为双页';

  @override
  String get readerPageLayoutHintAutoActive => '当前使用双页 · 随屏幕宽度自动切换';

  @override
  String get readerPageLayoutHintAutoWaiting => '大屏横屏时自动显示双页';

  @override
  String get readerFirstPageSingle => '每章首张单页';

  @override
  String get readerFirstPageSingleDesc => '将每章第 1 页（封面/扉页）单独显示，不与第 2 页拼接';

  @override
  String get readerQuickPairingTooltip => '错位拼页纠偏';

  @override
  String get readerQuickPairingAdjusted => '已调整当前拼页配对';

  @override
  String get readerQuickPairingRestored => '已恢复当前默认拼页';

  @override
  String get readerQualitySection => '画质增强';

  @override
  String get readerQualitySummaryOff => '已关闭';

  @override
  String readerQualitySummarySharpness(int percent) {
    return '锐化 $percent%';
  }

  @override
  String readerQualitySummaryRestore(String mode, String level) {
    return '$mode · $level';
  }

  @override
  String get readerQualityLiveAdjustHint => '点击进入实时放大预览与调节';

  @override
  String get readerQualityCompareBefore => '查看原图';

  @override
  String get readerQualityCompareAfter => '查看增强后';

  @override
  String get readerQualityComparingOriginal => '当前显示原图（对比模式）';

  @override
  String get readerRestoreModeOff => '关';

  @override
  String get readerRestoreModeRestore => 'Restore';

  @override
  String get readerRestoreModeSoft => 'RestoreSoft';

  @override
  String get readerRestoreLevelLabel => '模型档位';

  @override
  String get readerRestoreStatusOriginal => '原图';

  @override
  String get readerRestoreStatusWaiting => '等待原图加载';

  @override
  String get readerRestoreStatusProcessing => '修复中，先显示原图';

  @override
  String get readerRestoreStatusTooLarge => '图片分辨率超出处理上限，显示原图';

  @override
  String get readerRestoreStatusUnavailable => '当前设备不支持 Vulkan 修复，显示原图';

  @override
  String get readerRestoreStatusFailed => '修复失败，显示原图';

  @override
  String get readerSharpenTitle => '边缘锐化';

  @override
  String get readerSharpenStrength => '锐化强度';

  @override
  String get readerSharpenReset => '恢复默认';

  @override
  String get readerSharpenPausedByRestore => '画质修复开启时自动暂停锐化';

  @override
  String get readerSharpenUnavailable => '当前渲染环境不支持锐化，显示原图';

  @override
  String get readerSharpenTooLarge => '图片尺寸超出锐化上限，显示原图';

  @override
  String get readerOpenImageViewer => '图片查看器';

  @override
  String get readerDoubleTapImageViewer => '双击打开图片查看器';

  @override
  String get readerDoubleTapImageViewerDesc => '关闭后可避免翻页或预览画质时误触，仍可从顶部工具栏打开';

  @override
  String get readerPickSpreadPageForViewer => '选择要查看的页面';

  @override
  String readerSpreadLeftPage(int page) {
    return '左页 · 第 $page 页';
  }

  @override
  String readerSpreadRightPage(int page) {
    return '右页 · 第 $page 页';
  }

  @override
  String get readerChapterEndCompleted => '本话已读完';

  @override
  String get readerContinuePageBackToCatalog => '继续翻页返回目录';

  @override
  String get readerAiSrTitle => 'AI 精修 2×（ncnn）';

  @override
  String get readerAiSrManageModels => '模型管理';

  @override
  String get readerAiSrNoModelSelected => '未选择模型';

  @override
  String get readerAiSrSelectOrDownloadHint => '请先点击「模型管理」下载或导入 ncnn 超分模型';

  @override
  String get readerAiSrPausedHint => '已由 AI 精修 2× 接管，当前层已暂停';

  @override
  String get readerAiSrStatusProcessing => 'AI 精修处理中…';

  @override
  String get readerAiSrStatusUnavailable => '当前设备不支持 AI 精修，显示原图';

  @override
  String get readerAiSrStatusFailed => 'AI 精修失败，显示原图';

  @override
  String get readerOfflineEnhanceTitle => '离线快速增强（Vulkan）';

  @override
  String get readerOfflineScale1x => '1× 修复';

  @override
  String get readerOfflineScale2x => '2× 超分';

  @override
  String get readerFastUpscaleModelLabel => '2× 模型';

  @override
  String get readerFastUpscaleArtcnnDn => 'ArtCNN 降噪';

  @override
  String get readerFastUpscaleArtcnn => 'ArtCNN 原味';

  @override
  String get readerFastUpscaleAnime4kM => 'Anime4K M';

  @override
  String get readerFastUpscaleAnime4kL => 'Anime4K L';

  @override
  String get readerRestoreStatusSkippedHighRes =>
      '当前图已高清（短边 ≥ 1200px），已跳过 2× 超分';

  @override
  String get readerSrOnlyLowResTitle => '仅对低清图启用 2×';

  @override
  String get readerSrOnlyLowResDesc => '短边小于 1200px 时才执行 2× 超分，高清原图自动跳过省电';

  @override
  String get readerSrPrefetchNextTitle => '后台预热下一页';

  @override
  String get readerSrPrefetchNextDesc => '当前页增强完成后自动预计算下一页，翻页更顺滑';

  @override
  String get readerSrModelsSheetTitle => 'AI 超分模型管理';

  @override
  String get readerSrModelsSheetDesc => '按需下载并校验 SHA-256，自动遵循更新镜像源设置';

  @override
  String get readerSrModelUse => '启用';

  @override
  String get readerSrModelInUse => '已启用';

  @override
  String readerSrModelDeleteConfirm(String name) {
    return '确定删除已下载的模型「$name」吗？';
  }

  @override
  String readerSrModelDownloadedToast(String name) {
    return '已下载并启用 $name';
  }

  @override
  String readerSrModelDownloadFailedToast(String error) {
    return '模型下载失败：$error';
  }

  @override
  String get readerSrModelImportCustom => '导入本地 ncnn 模型（.param + .bin）';

  @override
  String get readerSrModelImportPickParam => '请选择 ncnn .param 文件';

  @override
  String get readerSrModelImportPickBin => '请选择对应的 .bin 权重文件';

  @override
  String readerSrModelImportedToast(String name) {
    return '已导入并启用自定义模型 $name';
  }

  @override
  String readerSrModelImportFailedToast(String error) {
    return '导入模型失败：$error';
  }

  @override
  String get readerViewerEnhancedBadge => '增强';

  @override
  String get readerViewerSavedEnhancedToast => '已保存增强后的高清图片到相册';

  @override
  String get cacheSrModelSection => 'AI 超分模型';

  @override
  String get cacheSrModelLabel => '已下载的 AI 超分模型';

  @override
  String get cacheSrModelDesc => '本地保存的 ncnn 超分辨率模型文件，删除后可随时重新下载';

  @override
  String cacheSrModelDataTarget(int count, String size) {
    return '$count 个 AI 模型 ($size)';
  }

  @override
  String get cacheClearSrModelTitle => '删除 AI 超分模型';

  @override
  String cacheClearSrModelContent(int count, String size) {
    return '确定删除全部 $count 个本地 AI 超分模型（共 $size）吗？删除后将自动关闭 AI 精修。';
  }

  @override
  String get cacheSrModelClearedToast => '已删除全部 AI 超分模型';

  @override
  String get readerSettingsComicTab => '漫画阅读';

  @override
  String get readerSettingsNovelTab => '轻小说阅读';

  @override
  String get readerSettingsLivePreviewHint =>
      '部分依赖实时画面的参数（遮罩亮度拖动、画质原图实时对比）进入阅读器后可实时预览';

  @override
  String get cacheOverviewTitle => '存储占用概览';

  @override
  String get cacheRegenerableLabel => '安全可再生缓存';

  @override
  String get cacheModelsAndFontsLabel => '模型与字体';

  @override
  String get cacheOfflineDownloadsLabel => '离线下载（只读）';

  @override
  String get cacheOpenDownloadCenter => '前往下载中心';

  @override
  String get cacheLocalPrefsAndHistoryLabel => '偏好与历史数据';

  @override
  String get cacheSafeCleanButton => '一键清理可再生缓存';

  @override
  String get cacheSafeCleanConfirmTitle => '清理安全可再生缓存';

  @override
  String cacheSafeCleanDoneToast(String size) {
    return '已清理安全可再生缓存（释放 $size）';
  }

  @override
  String get cacheSafeCleanNothingToast => '当前没有可清理的可再生缓存';

  @override
  String get cacheSrDiskSection => '持久化超分缓存';

  @override
  String get cacheSrDiskLimitLabel => '缓存容量上限';

  @override
  String get cacheSrDiskEmpty => '暂无持久化超分缓存';

  @override
  String get cacheSrDiskClearAll => '清空超分缓存';

  @override
  String get cacheSrDiskClearedToast => '已清理持久化超分缓存';

  @override
  String get cacheOtherTempSection => '其他临时与诊断缓存';

  @override
  String get cacheLegacySrLabel => '旧版超分临时残留';

  @override
  String get cacheNcnnShaderLabel => 'ncnn Vulkan 着色器缓存';

  @override
  String get cacheAppLogsLabel => '本地诊断日志';

  @override
  String get cacheUpdateApkLabel => '更新安装包临时文件';

  @override
  String get cacheKvSearchHint => '搜索键名或值…';

  @override
  String get cacheKvSortByName => '按名称';

  @override
  String get cacheKvSortBySize => '按体积';

  @override
  String cacheSingleFontDeletedToast(String name) {
    return '已删除字体「$name」';
  }

  @override
  String cacheSingleSrModelDeletedToast(String name) {
    return '已删除 AI 模型「$name」';
  }

  @override
  String get markAllUpdatesSeen => '全部已看';

  @override
  String get offlineTransferTitle => '离线资源包导入/导出';

  @override
  String get offlineTransferProfileSubtitle => '跨设备互传离线原图与超分成果 (.kirapack)';

  @override
  String get readerChapterEndActionTitle => '章末接续方式';

  @override
  String get readerChapterEndActionInlineComments => '接上评论区';

  @override
  String get readerChapterEndActionNextChapter => '直接下一话';

  @override
  String get readerChapterEndActionEndPage => '章末过渡页';

  @override
  String get readerChapterEndActionDescInlineComments =>
      '看完本章后在末尾直接展开本章评论区，看完可继续翻/滑进入下一话';

  @override
  String get readerChapterEndActionDescNextChapter =>
      '跳过章末页与评论区，看完最后一页直接无缝进入下一话';

  @override
  String get readerChapterEndActionDescEndPage => '在每话末尾显示目录、评论与下一话操作过渡页';

  @override
  String get readerInlineCommentsTitle => '本章评论';

  @override
  String get readerInlineCommentsScrollNext => '继续下滑进入下一话';

  @override
  String get readerInlineCommentsWrite => '写评论';

  @override
  String get readerInlineCommentsOpenFull => '完整评论';

  @override
  String readerInlineCommentsExpandMore(int shown, int total) {
    return '加载更多评论（已显示 $shown/$total）';
  }

  @override
  String get bookshelfSearchHint => '搜索书架（书名 / 作者 / 简繁）…';

  @override
  String get bookshelfFilterDownloaded => '已下载';

  @override
  String bookshelfCheckingUpdatesProgress(int loaded, int total) {
    return '正在检查更多收藏（$loaded/$total）…';
  }

  @override
  String get bookshelfSearchEmpty => '没有匹配的收藏漫画';

  @override
  String get bookshelfFilterEmpty => '当前筛选下暂无漫画';

  @override
  String get bookshelfUnreadLabel => '未读';

  @override
  String bookshelfReadProgress(String chapter) {
    return '看到 $chapter';
  }

  @override
  String bookshelfLatestChapter(String chapter) {
    return '最新 $chapter';
  }

  @override
  String bookshelfDownloadedChaptersTag(int count) {
    return '离线 $count 话';
  }

  @override
  String get bookshelfViewGrid3 => '标准网格（3列）';

  @override
  String get bookshelfViewGrid4 => '紧凑网格（4列）';

  @override
  String get bookshelfViewList => '详细列表';

  @override
  String get bookshelfSwitchViewTooltip => '切换视图';

  @override
  String get bookshelfPinUpdatesTitle => '有更新优先置顶';

  @override
  String get bookshelfPinUpdatesDesc => '在全部书架中也把有更新的作品排在最前';

  @override
  String get bookshelfMoreActionsTooltip => '更多操作';

  @override
  String get bookshelfResyncAll => '重新同步全部书架';

  @override
  String get bookshelfMarkAllSeenTitle => '确认全部已看';

  @override
  String bookshelfMarkAllSeenConfirm(int count) {
    return '将把当前 $count 部有更新的漫画全部消除红标，确定继续吗？';
  }

  @override
  String bookshelfMarkAllSeenConfirmSyncing(int loaded, int total, int count) {
    return '书架仍在同步（$loaded/$total），当前将消除已发现的 $count 部漫画更新红标，确定继续吗？';
  }

  @override
  String get readerComicDetail => '漫画详情';

  @override
  String get readerContentsEmpty => '暂无章节';

  @override
  String get readerContentsDefaultGroup => '默认';

  @override
  String readerContentsChapterCount(int count) {
    return '共 $count 话';
  }

  @override
  String get readerContentsOfflineHint => '当前离线，仅显示已下载章节';

  @override
  String get favoriteImagesTitle => '图片收藏';

  @override
  String favoriteImagesSubtitleCount(int count, String size) {
    return '$count 张 · $size';
  }

  @override
  String get favoriteImagesEmptyTitle => '还没有收藏的图片';

  @override
  String get favoriteImagesEmptySubtitle =>
      '看漫画或轻小说插图时，点击顶栏或大图查看器中的爱心即可永久保存到这里';

  @override
  String get favoriteImagesSearchHint => '搜索作品、章节或备注';

  @override
  String get favoriteImagesSearchEmpty => '没有找到匹配的图片';

  @override
  String get favoriteImagesFilterByWork => '按作品';

  @override
  String get favoriteImagesViewMasonry => '切换为瀑布流';

  @override
  String get favoriteImagesViewGrid => '切换为网格';

  @override
  String get favoriteImagesSortNewest => '最新收藏优先';

  @override
  String get favoriteImagesSortOldest => '最早收藏优先';

  @override
  String get favoriteImagesSortWork => '按作品名称';

  @override
  String get favoriteImagesMultiSelect => '批量管理';

  @override
  String favoriteImagesSelectedCount(int count) {
    return '已选 $count 张';
  }

  @override
  String get favoriteImagesNewAlbum => '新建画册';

  @override
  String get favoriteImagesRenameAlbum => '重命名画册';

  @override
  String get favoriteImagesDeleteAlbum => '删除画册';

  @override
  String get favoriteImagesAlbumNameHint => '输入画册名称（如神分镜、壁纸）';

  @override
  String get favoriteImagesAlbumNameEmpty => '画册名称不能为空';

  @override
  String get favoriteImagesAlbumDuplicate => '已存在同名画册';

  @override
  String favoriteImagesAlbumCreated(String name) {
    return '已创建画册「$name」';
  }

  @override
  String get favoriteImagesAlbumRenamed => '画册已重命名';

  @override
  String get favoriteImagesAlbumDeleted => '画册已删除';

  @override
  String favoriteImagesDeleteAlbumConfirm(String name) {
    return '确定删除画册「$name」吗？只会解除画册分类，不会删除里面的图片。';
  }

  @override
  String get favoriteImagesManageAlbums => '加入画册';

  @override
  String get favoriteImagesAlbumsUpdated => '已更新所属画册';

  @override
  String favoriteImagesAlbumsAddedCount(int count) {
    return '已将 $count 张图片加入所选画册';
  }

  @override
  String get favoriteImagesNoAlbumsHint => '还没有自定义画册，点击下方新建一个吧';

  @override
  String get favoriteImagesAlbumEmpty => '这个画册还没有图片';

  @override
  String favoriteImagesWorkCount(int count) {
    return '$count 张';
  }

  @override
  String get favoriteImagesBackToAllWorks => '全部作品';

  @override
  String get favoriteImagesEditNote => '编辑备注';

  @override
  String get favoriteImagesNoteHint => '写下你喜欢这张画面的理由或灵感…';

  @override
  String get favoriteImagesNoteSaved => '备注已保存';

  @override
  String get favoriteImagesNoteCleared => '备注已清空';

  @override
  String get favoriteImagesJumpToReader => '跳回原话';

  @override
  String get favoriteImagesJumpToNovel => '跳回原卷';

  @override
  String get favoriteImagesExportGallery => '导出相册';

  @override
  String favoriteImagesExportBatchDone(int success) {
    return '已导出 $success 张到相册';
  }

  @override
  String favoriteImagesExportBatchPartial(int success, int failed) {
    return '已导出 $success 张，失败 $failed 张';
  }

  @override
  String get favoriteImagesShare => '分享';

  @override
  String get favoriteImagesInfoTitle => '图片详情';

  @override
  String get favoriteImagesInfoWork => '来源作品';

  @override
  String get favoriteImagesInfoChapter => '章节 / 分卷';

  @override
  String get favoriteImagesInfoResolution => '分辨率';

  @override
  String get favoriteImagesInfoFileSize => '文件大小';

  @override
  String get favoriteImagesInfoQuality => '画质版本';

  @override
  String favoriteImagesInfoQualityEnhanced(String label) {
    return '超分高清（$label）';
  }

  @override
  String get favoriteImagesInfoQualityEnhancedPlain => '超分高清';

  @override
  String get favoriteImagesInfoAlbums => '所属画册';

  @override
  String get favoriteImagesInfoNoAlbums => '未归类';

  @override
  String get favoriteImagesSpreadBadge => '跨页';

  @override
  String favoriteImagesSpreadPageLabel(int start, int end) {
    return '第 $start–$end 页 · 跨页拼图';
  }

  @override
  String favoriteImagesPageLabel(int page) {
    return '第 $page 页';
  }

  @override
  String favoriteImagesIllustrationLabel(int page) {
    return '插图 $page';
  }

  @override
  String get favoriteImagesDeleteTitle => '删除收藏图片';

  @override
  String get favoriteImagesDeleteSingleConfirm =>
      '确定删除这张收藏图片吗？仅移除软件内收藏，不会影响已下载漫画或系统相册。';

  @override
  String favoriteImagesDeleteBatchConfirm(int count) {
    return '确定删除选中的 $count 张收藏图片吗？仅移除软件内收藏，不会影响已下载漫画或系统相册。';
  }

  @override
  String favoriteImagesDeletedToast(int count) {
    return '已删除 $count 张收藏图片';
  }

  @override
  String get favoriteImagesFileMissing => '图片文件已丢失';

  @override
  String get readerFavoriteImageAdd => '收藏当前页图片';

  @override
  String get readerFavoriteImageRemove => '取消收藏当前页图片';

  @override
  String get readerFavoriteImageAdded => '已加入图片收藏';

  @override
  String get readerFavoriteImageAddedEnhanced => '已加入图片收藏（超分高清）';

  @override
  String get readerFavoriteImageAddedSpread => '已拼接跨页宽图并加入收藏';

  @override
  String get readerFavoriteImageAddedSpreadEnhanced => '已拼接超分跨页宽图并加入收藏';

  @override
  String get readerFavoriteImageRemoved => '已取消图片收藏';

  @override
  String readerFavoriteImageFailed(String reason) {
    return '收藏图片失败：$reason';
  }

  @override
  String get readerFavoritePickSpreadTitle => '选择要收藏的画面';

  @override
  String get readerFavoriteSpreadStitch => '拼接成单张跨页宽图并收藏';

  @override
  String get readerFavoriteSpreadStitchSubtitle => '按当前阅读顺序无缝合成整幅宽图（优先超分画质）';

  @override
  String get readerFavoriteSpreadStitchedAlready => '已收藏跨页拼图 · 点击取消收藏';

  @override
  String get readerFavoriteSpreadPageCollected => '已收藏 · 点击取消收藏';

  @override
  String readerFavoriteSpreadLeftPage(int page) {
    return '仅收藏左页（第 $page 页）';
  }

  @override
  String readerFavoriteSpreadRightPage(int page) {
    return '仅收藏右页（第 $page 页）';
  }

  @override
  String get favoriteImagesImportBookmarksTitle => '从漫画书签导入';

  @override
  String get favoriteImagesImportBookmarksTooltip => '将漫画书签导入图片收藏';

  @override
  String favoriteImagesImportBookmarksAction(int count) {
    return '从漫画书签导入（$count 个）';
  }

  @override
  String favoriteImagesImportBookmarksSummary(int total, int pending) {
    return '共发现 $total 个漫画书签，其中 $pending 个尚未收藏（已收藏的将自动跳过）。';
  }

  @override
  String favoriteImagesImportBookmarksAllDone(int total) {
    return '全部 $total 个漫画书签都已在图片收藏中，无需重复导入。';
  }

  @override
  String get favoriteImagesImportBookmarksEmpty => '当前没有可导入的漫画书签';

  @override
  String get favoriteImagesImportRunSrTitle => '为未超分的书签自动超分';

  @override
  String favoriteImagesImportRunSrSubtitle(String profile) {
    return '已命中超分缓存的书签默认直接导入高清版；开启后将对其余页面使用当前超分设置（$profile）现算，耗时会相应增加';
  }

  @override
  String get favoriteImagesImportSrCachedHint => '提示：已存在超分缓存的书签将自动优先导入高清版本。';

  @override
  String get favoriteImagesImportRemoveOriginalsTitle => '导入成功后移除原书签';

  @override
  String get favoriteImagesImportRemoveOriginalsSubtitle =>
      '开启后，每张图片成功落盘收藏时会自动删除对应的旧漫画书签';

  @override
  String get favoriteImagesImportTargetAlbumLabel => '导入后归入画册（可选）';

  @override
  String get favoriteImagesImportNoAlbum => '不指定画册';

  @override
  String favoriteImagesImportStart(int count) {
    return '开始导入（$count）';
  }

  @override
  String get favoriteImagesImportCancel => '停止导入';

  @override
  String favoriteImagesImportProgress(int current, int total) {
    return '正在导入 $current / $total';
  }

  @override
  String favoriteImagesImportResultDone(
    int imported,
    int enhanced,
    int failed,
  ) {
    return '导入完成：成功 $imported 张（超分高清 $enhanced 张），失败 $failed 张';
  }

  @override
  String favoriteImagesImportResultCancelled(
    int imported,
    int enhanced,
    int failed,
  ) {
    return '已停止导入：已成功导入 $imported 张（超分高清 $enhanced 张），失败 $failed 张；剩余书签可随时继续导入';
  }

  @override
  String get favoriteImagesImportOpenGallery => '去图片收藏查看';

  @override
  String get comicFilterTitle => '漫画屏蔽';

  @override
  String get comicFilterGeneralSubtitleEmpty => '按题材标签或关键词隐藏不想看到的漫画';

  @override
  String comicFilterGeneralSubtitleActive(int count) {
    return '已启用 · $count 条规则';
  }

  @override
  String comicFilterGeneralSubtitlePaused(int count) {
    return '已暂停 · $count 条规则';
  }

  @override
  String get comicFilterEnabledTitle => '启用漫画内容屏蔽';

  @override
  String get comicFilterEnabledSubtitle => '在发现、搜索、首页与榜单生效，不影响个人书架与阅读记录';

  @override
  String comicFilterActiveRulesTitle(int count) {
    return '已添加的屏蔽规则（$count）';
  }

  @override
  String get comicFilterClearConfirmTitle => '清空屏蔽规则';

  @override
  String comicFilterClearConfirmContent(int count) {
    return '确定清除全部 $count 条标签与关键词屏蔽规则吗？';
  }

  @override
  String get comicFilterClearedToast => '已清空屏蔽规则';

  @override
  String get comicFilterThemesSection => '屏蔽题材标签';

  @override
  String get comicFilterThemesSearchHint => '搜索题材标签（支持简繁 / 拼音，如 bl、耽美）…';

  @override
  String get comicFilterThemesHint => '点选即可屏蔽对应题材；也可在发现页或漫画详情页长按标签快捷屏蔽';

  @override
  String get comicFilterThemesEmptySearch => '没有匹配的题材标签';

  @override
  String get comicFilterThemesLoadFailed => '题材标签加载失败';

  @override
  String get comicFilterKeywordsSection => '屏蔽关键词（补充）';

  @override
  String get comicFilterKeywordsHint =>
      '匹配漫画标题与题材标签（繁简统一，英文词按单词边界匹配防误伤），可补齐首页/搜索未返回标签的漏网项';

  @override
  String get comicFilterKeywordInputHint => '输入关键词（如 BL、耽美、ABO）';

  @override
  String get comicFilterKeywordDuplicate => '该关键词已在屏蔽列表中';

  @override
  String comicFilterKeywordChipPrefix(String word) {
    return '词：$word';
  }

  @override
  String get comicFilterManageAction => '管理';

  @override
  String get comicFilterPauseAction => '临时关闭';

  @override
  String get comicFilterAllHiddenTitle => '当前内容均已被屏蔽规则隐藏';

  @override
  String get comicFilterLoadMoreAction => '继续加载更多';

  @override
  String get comicFilterBlockedTagsGroup => '已屏蔽题材（长按取消）';

  @override
  String comicFilterToggleTagBlockTitle(String name) {
    return '屏蔽题材「$name」？';
  }

  @override
  String comicFilterToggleTagUnblockTitle(String name) {
    return '取消屏蔽题材「$name」？';
  }

  @override
  String get comicFilterToggleTagBlockContent =>
      '找漫画时将自动隐藏带有该标签的作品，不影响书架和阅读历史。';

  @override
  String get comicFilterToggleTagUnblockContent => '取消后，带有该标签的漫画将重新显示在列表页。';

  @override
  String comicFilterTagBlockedToast(String name) {
    return '已屏蔽题材「$name」';
  }

  @override
  String comicFilterTagUnblockedToast(String name) {
    return '已取消屏蔽题材「$name」';
  }

  @override
  String comicFilterDetailMatchedNotice(String reasons) {
    return '命中屏蔽规则：$reasons（仅提示，不影响查看）';
  }

  @override
  String comicFilterViewingBlockedThemeNotice(String name) {
    return '当前正在浏览已屏蔽的题材「$name」，已对本页临时放行';
  }

  @override
  String get comicFilterUnblockTagAction => '取消屏蔽';

  @override
  String comicFilterIndexSyncing(int count) {
    return '正在后台同步屏蔽索引（已收录 $count 部）…';
  }

  @override
  String comicFilterIndexReady(int count) {
    return '屏蔽索引已就绪（已覆盖 $count 部漫画）';
  }

  @override
  String comicFilterIndexPartial(int count) {
    return '屏蔽索引部分同步（已收录 $count 部）';
  }

  @override
  String get comicFilterIndexRefreshTooltip => '重新同步屏蔽索引';

  @override
  String get readerModePresetsTitle => '常用阅读模式';

  @override
  String get readerPresetVerticalScroll => '连续从上到下';

  @override
  String get readerPresetSingleLtr => '单页从左到右';

  @override
  String get readerPresetSingleRtl => '单页从右到左';

  @override
  String get readerPresetDoubleLtr => '双页从左到右';

  @override
  String get readerPresetDoubleRtl => '双页从右到左';

  @override
  String get readerPageLayoutForceDouble => '始终双页';

  @override
  String get readerPageLayoutHintForceDouble => '横竖屏均固定双页并排展示（宽图自动独占整页）';

  @override
  String get readerVerticalWidthRatio => '条漫显示宽度';

  @override
  String get readerVerticalWidthRatioDesc => '缩小竖向条漫的横向占比，平板或大屏下阅读更省视线';

  @override
  String get readerAutoScrollMode => '滚动方式';

  @override
  String get readerAutoScrollModeStepped => '间歇翻屏';

  @override
  String get readerAutoScrollModeSmooth => '匀速平滑';

  @override
  String get readerAutoScrollSpeed => '平滑滚动速度';

  @override
  String get readerPreloadCount => '预加载图片张数';

  @override
  String get readerPreloadCountDesc => '按当前阅读方向提前解码后续页面；网络较慢时可适当调大';

  @override
  String readerPreloadCountValue(int count) {
    return '$count 张';
  }

  @override
  String get homeSourcePica => '哔咔';

  @override
  String get switchToPicaSource => '切换到哔咔源';

  @override
  String get picaAccountTitle => '哔咔账号与线路';

  @override
  String get picaAccountSubtitleLoggedOut => '未登录 · 点击登录并配置线路与画质';

  @override
  String get picaLoginTitle => '登录哔咔账号';

  @override
  String get picaLoginPromptTitle => '请先登录哔咔账号';

  @override
  String get picaLoginPromptDesc =>
      '哔咔接口需要账号令牌才能浏览分类、排行榜、搜索与云端收藏。凭据仅保存在本机安全存储中。';

  @override
  String get picaLoginAction => '前往登录 / 配置线路';

  @override
  String get picaEmailLabel => '账号 / 邮箱';

  @override
  String get picaPasswordLabel => '密码';

  @override
  String get picaLoginButton => '登录哔咔';

  @override
  String get picaLoginSuccess => '哔咔登录成功';

  @override
  String get picaLogoutButton => '退出哔咔账号';

  @override
  String get picaLogoutConfirm => '确定退出当前哔咔账号吗？本机保存的会话与凭据将被清除。';

  @override
  String get picaPunchIn => '打卡';

  @override
  String get picaPunchedToday => '今日已打卡';

  @override
  String get picaPunchInSuccess => '打卡成功';

  @override
  String get picaAutoPunchInTitle => '每日自动打卡';

  @override
  String get picaAutoPunchInDesc => '进入哔咔页面时静默完成当日打卡';

  @override
  String get picaRouteSectionTitle => '哔咔 API 线路';

  @override
  String get picaRouteGo2778 => 'CDN 中转线路（go2778）';

  @override
  String get picaRouteGo2778Desc => '内置接口与图片中转，直连通常更稳定';

  @override
  String get picaRouteOfficial => '官方直连线路（picacomic）';

  @override
  String get picaRouteOfficialDesc => '直连官方服务器，适合已开启系统或手动代理的环境';

  @override
  String get picaRouteCustom => '自定义反代地址';

  @override
  String get picaRouteCustomHint => '例如 https://your-pica-proxy.example.com/';

  @override
  String get picaRouteProbeAction => '线路测速';

  @override
  String get picaRouteProbeFailed => '超时';

  @override
  String get picaQualitySectionTitle => '哔咔图片画质';

  @override
  String get picaQualityOriginal => '原画';

  @override
  String get picaQualityHigh => '高';

  @override
  String get picaQualityMedium => '中';

  @override
  String get picaQualityLow => '低';

  @override
  String get picaQualitySrTip => '网络较慢时可选「中」或「高」画质，配合本地 Vulkan AI 超分获得清晰流畅体验';

  @override
  String get picaSafetySectionTitle => '入口与安全';

  @override
  String get picaHideEntryTitle => '隐藏哔咔入口';

  @override
  String get picaHideEntryDesc => '隐藏首页、发现、搜索、书架与详情页中的哔咔入口，可随时在账号中心或网络设置恢复';

  @override
  String get picaSortNewest => '新到旧';

  @override
  String get picaSortOldest => '旧到新';

  @override
  String get picaSortMostLiked => '最多喜欢';

  @override
  String get picaSortMostViewed => '最多指名';

  @override
  String get picaLeaderboardTitle => '哔咔排行榜';

  @override
  String get picaLeaderboardH24 => '24 小时';

  @override
  String get picaLeaderboardD7 => '7 天';

  @override
  String get picaLeaderboardD30 => '30 天';

  @override
  String get picaRandomTitle => '随机本子';

  @override
  String get picaRandomRefresh => '换一批';

  @override
  String get picaCategorySquareTitle => '分类广场';

  @override
  String get picaSearchHint => '在哔咔搜索标题、作者或标签';

  @override
  String get picaSearchFilterTitle => '搜索排序与分类限定';

  @override
  String get picaSearchFilterCategories => '限定分类（自动隐藏已屏蔽分区）';

  @override
  String get picaSearchFilterClear => '清空筛选';

  @override
  String get picaSearchFilterApply => '应用筛选';

  @override
  String get picaCrossSearchAction => '去哔咔搜同名';

  @override
  String picaSearchUseRawTitle(String title) {
    return '改用原标题搜：$title';
  }

  @override
  String picaSearchUseCleanTitle(String title) {
    return '改用清洗标题搜：$title';
  }

  @override
  String picaDetailChineseTeam(String team) {
    return '汉化组：$team';
  }

  @override
  String picaDetailPagesCount(int count) {
    return '$count 页';
  }

  @override
  String get picaDetailLikeButton => '点赞';

  @override
  String get picaDetailLikedButton => '已赞';

  @override
  String get picaDetailRecommendations => '相关推荐';

  @override
  String get picaCommentsTitle => '哔咔评论';

  @override
  String get picaCommentsInputHint => '发表评论…';

  @override
  String picaCommentsReplyHint(String name) {
    return '回复 $name…';
  }

  @override
  String get picaCommentsSubTitle => '回复详情';

  @override
  String get picaCommentsTopBadge => '置顶';

  @override
  String get picaCommentsEmpty => '还没有评论，来抢沙发吧';

  @override
  String get picaCommentsPostSuccess => '评论已发表';

  @override
  String get picaBookshelfTab => '哔咔收藏';

  @override
  String get picaBookshelfDefaultTab => '表站书架';

  @override
  String get picaFilterBlockedCategoriesTitle => '哔咔分区黑名单';

  @override
  String get picaFilterBlockedCategoriesDesc =>
      '选中的分区将在哔咔首页、榜单、搜索、分类广场和高级搜索筛选项中全部过滤';

  @override
  String get picaFilterHiddenCategoriesTitle => '哔咔广场隐藏分类';

  @override
  String get picaFilterHiddenCategoriesDesc => '仅隐藏分类广场上的分区卡片，不影响搜索与榜单中的作品';

  @override
  String get picaFilterBlockedTagsTitle => '哔咔屏蔽标签';

  @override
  String get picaFilterBlockedTagsHint => '输入标签（也可在哔咔详情页长按任意标签快速屏蔽）';

  @override
  String get bookshelfSwitchShelfTooltip => '切换收藏夹';

  @override
  String get picaSectionLoadFailed => '板块加载失败';

  @override
  String get readerCustomSpreadTitle => '自定义双页拼图';

  @override
  String get readerCustomSpreadTooltip => '自定义双页拼图与配对';

  @override
  String get readerCustomSpreadReset => '恢复默认';

  @override
  String get readerCustomSpreadResetDone => '已恢复本章默认拼页';

  @override
  String get readerCustomSpreadShiftPrev => '前移一页';

  @override
  String get readerCustomSpreadShiftNext => '后移一页';

  @override
  String get readerCustomSpreadSwap => '左右互换';

  @override
  String get readerCustomSpreadLeftLabel => '左图';

  @override
  String get readerCustomSpreadRightLabel => '右图';

  @override
  String readerCustomSpreadLeftBadge(int page) {
    return '左 · 第 $page 页';
  }

  @override
  String readerCustomSpreadRightBadge(int page) {
    return '右 · 第 $page 页';
  }

  @override
  String readerCustomSpreadPageIndicator(int page, int total) {
    return '第 $page/$total 页';
  }

  @override
  String readerCustomSpreadPickPageTitle(String side) {
    return '选择$side页码';
  }

  @override
  String get readerCustomSpreadApplyReading => '应用到双页阅读';

  @override
  String readerCustomSpreadAppliedReading(int first, int second) {
    return '已将第 $first、$second 页设为双页配对';
  }

  @override
  String get readerCustomSpreadViewStitched => '大图查看 / 保存';

  @override
  String get readerCustomSpreadFavoriteStitched => '拼图并收藏';

  @override
  String get readerCustomSpreadNonAdjacentHint => '非相邻页不支持翻页配对，可直接大图查看或拼图收藏';

  @override
  String get readerCustomSpreadSamePageHint => '请选择两张不同的页面进行拼图';

  @override
  String get readerFavoriteSpreadCustom => '自定义选页拼图…';

  @override
  String get readerFavoriteSpreadCustomSubtitle => '自由选择任意两页并排预览、互换左右并拼图';

  @override
  String get undoButton => '撤销';

  @override
  String get readerFavoriteManageTitle => '管理已收藏画面';

  @override
  String get readerFavoriteSpreadOrderUpdated => '已按新顺序更新跨页拼图';

  @override
  String comicDetailFavoriteImagesEntry(int count) {
    return '已收藏本作 $count 张图片';
  }

  @override
  String get favoriteImagesUpgradedToHd => '已原地升级为超分高清版';

  @override
  String get favoriteImagesUpgradeSrTooltip => '升级为超分高清';

  @override
  String get favoriteImagesUpgradeSrUnavailable =>
      '请先在阅读设置中开启并配置离线画质增强或 AI 超分模型';

  @override
  String get favoriteImagesUpgradeSrFailedGeneric => '超分推理未生成结果';

  @override
  String favoriteImagesUpgradeSrFailed(String reason) {
    return '超分升级失败：$reason';
  }

  @override
  String get favoriteImagesOpenWorkDetail => '打开作品详情';

  @override
  String get favoriteImagesWorkAddToAlbum => '将本作全部图片加入画册';

  @override
  String get favoriteImagesWorkExportAll => '导出本作全部图片到相册';

  @override
  String get favoriteImagesWorkDeleteAll => '清空本作收藏图片';

  @override
  String favoriteImagesWorkDeleteConfirm(String work, int count) {
    return '确定删除《$work》的全部 $count 张收藏图片吗？仅移除软件内收藏，不会影响已下载漫画或系统相册。';
  }

  @override
  String get favoriteImagesWorkGridLarge => '大封面视图';

  @override
  String get favoriteImagesWorkGridCompact => '紧凑封面视图';

  @override
  String get favoriteImagesWorkSortRecent => '按最近收藏';

  @override
  String get favoriteImagesWorkSortMost => '按收藏张数';

  @override
  String get favoriteImagesSortChapterPage => '按章节 / 页码';

  @override
  String get favoriteImagesFilterHd => '超分 HD';

  @override
  String get favoriteImagesFilterNoted => '有备注';

  @override
  String get favoriteImagesRemoveFromAlbum => '移出画册';

  @override
  String favoriteImagesRemovedFromAlbumToast(int count) {
    return '已将 $count 张图片移出当前画册';
  }

  @override
  String get favoriteImagesExportArchiveTitle => '导出迁移包 (ZIP)';

  @override
  String get favoriteImagesImportArchiveTitle => '从迁移包恢复 (ZIP)';

  @override
  String favoriteImagesArchiveProgress(int current, int total) {
    return '正在处理 $current / $total';
  }

  @override
  String favoriteImagesExportArchiveDone(int count, String size) {
    return '已打包 $count 张收藏图片（$size）';
  }

  @override
  String favoriteImagesImportArchiveDone(
    int imported,
    int upgraded,
    int skipped,
  ) {
    return '恢复完成：新增 $imported 张，升级超分 $upgraded 张，跳过重复 $skipped 张';
  }

  @override
  String favoriteImagesArchiveFailed(String reason) {
    return '迁移包处理失败：$reason';
  }

  @override
  String get favoriteImagesAuditTitle => '存储体检与清理';

  @override
  String get favoriteImagesAuditHealthy => '体检完成：所有图片文件与清单均完好，无孤儿文件';

  @override
  String favoriteImagesAuditCleanedOrphans(int count, String size) {
    return '已清理 $count 个孤儿文件，释放 $size';
  }

  @override
  String favoriteImagesAuditReportWithBroken(
    int orphans,
    String size,
    int broken,
  ) {
    return '已清理 $orphans 个孤儿文件（释放 $size），同时检测到 $broken 条文件已丢失的失效记录，是否一并清理？';
  }

  @override
  String get favoriteImagesAuditRemoveBroken => '清理失效记录';

  @override
  String favoriteImagesAuditBrokenRemoved(int count) {
    return '已清理 $count 条失效记录';
  }

  @override
  String get statsIncognitoTitle => '本次阅读不计入统计';

  @override
  String get statsIncognitoSubtitle => '仅本次会话生效，退出阅读页后自动恢复';

  @override
  String statsProfileSubtitleTodayStreak(String duration, int days) {
    return '今日 $duration · 连续 $days 天';
  }

  @override
  String statsProfileSubtitleStreak(int days) {
    return '已连续阅读 $days 天';
  }

  @override
  String get statsDomainAll => '全部';

  @override
  String get statsRangeDays7 => '近 7 天';

  @override
  String get statsRangeDays30 => '近 30 天';

  @override
  String get statsRangeYear => '今年';

  @override
  String get statsRangeAll => '全部';

  @override
  String get statsShareTooltip => '生成阅读报告';

  @override
  String get statsSafeModeTooltip => '安全展示模式';

  @override
  String get statsSafeModeOnToast => '已开启安全展示模式，隐藏哔咔与敏感内容';

  @override
  String get statsSafeModeOffToast => '已关闭安全展示模式';

  @override
  String get statsSafeModeBanner => '安全展示模式已开启，敏感来源已隐藏';

  @override
  String statsDeltaUp(int percent) {
    return '较上期 +$percent%';
  }

  @override
  String statsDeltaDown(int percent) {
    return '较上期 -$percent%';
  }

  @override
  String get statsDeltaFlat => '较上期持平';

  @override
  String statsStreakLabel(int days) {
    return '连续 $days 天';
  }

  @override
  String statsLongestStreak(int days) {
    return '最长 $days 天';
  }

  @override
  String statsShieldBadge(int count) {
    return '休刊护盾 ×$count';
  }

  @override
  String get statsShieldInfoTitle => '富坚休刊护盾';

  @override
  String statsShieldInfoBody(int available, int used) {
    return '每连续阅读 7 天自动积攒 1 张休刊护盾（最多保留 2 张）。偶发漏读 1 天时会自动消耗护盾，保住你的连读纪录。当前剩余 $available 张，本次连读已触发 $used 次。';
  }

  @override
  String get statsGoalDailyLabel => '今日目标';

  @override
  String get statsGoalWeeklyLabel => '本周目标';

  @override
  String statsGoalDaysProgress(int done, int target) {
    return '$done/$target 天';
  }

  @override
  String statsGoalMinutesTarget(int minutes) {
    return '/ $minutes分';
  }

  @override
  String statsEquivalentManga(String volumes) {
    return '≈ $volumes 卷单行本';
  }

  @override
  String statsEquivalentNovel(String books) {
    return '≈ $books 本轻小说';
  }

  @override
  String statsReadingSpeedPages(int speed) {
    return '$speed 页/时';
  }

  @override
  String statsReadingSpeedWords(int speed) {
    return '$speed 字/分';
  }

  @override
  String statsActiveDays(int days) {
    return '活跃 $days 天';
  }

  @override
  String get statsLegacyMixedPicaHint =>
      '升级前历史总时长与热力图未区分来源，已隐藏全部哔咔作品与标签；新记录已完全分桶隔离。';

  @override
  String get statsPurePicaHiddenTitle => '敏感来源数据已隐藏';

  @override
  String get statsPurePicaHiddenSubtitle => '当前开启了隐藏哔咔或安全展示模式，相关记录不会在此显示。';

  @override
  String get statsChartModeTrend => '趋势图';

  @override
  String get statsChartModeHeatmap => '热力日历';

  @override
  String get statsMetricDuration => '时长';

  @override
  String get statsMetricPages => '页数';

  @override
  String get statsMetricWords => '字数';

  @override
  String get statsHeatmapWeeks13 => '近 3 月';

  @override
  String get statsHeatmapWeeks26 => '近半年';

  @override
  String get statsHeatmapWeeks53 => '近一年';

  @override
  String get statsTrendScrubHint => '按住或滑动图表查看每日详情';

  @override
  String get statsTrendEmpty => '该时段暂无阅读记录';

  @override
  String statsDayBillTitle(String date) {
    return '$date 阅读账单';
  }

  @override
  String get statsDayBillEmpty => '这一天没有留下阅读记录';

  @override
  String get statsDayBillLegacyHint => '该历史日期暂无单部作品明细，仅展示当日总计';

  @override
  String get statsDayBillOtherBucket => '其他零散阅读';

  @override
  String get statsTapHeatmapHint => '点击任意日期格查看当日阅读账单';

  @override
  String get statsTopWorksTitle => '常读作品';

  @override
  String statsTopWorksViewAll(int count) {
    return '全部 ($count)';
  }

  @override
  String get statsTopWorksPeriodApprox => '当前周期跨度超过近 180 天明细窗口，排行按累计数据统计';

  @override
  String get statsTopWorksEmpty => '暂无作品排行数据';

  @override
  String get statsSourceDistribution => '来源分布';

  @override
  String get statsSourceOnlineComic => '在线漫画';

  @override
  String get statsSourcePica => '哔咔';

  @override
  String get statsSourceLocalComic => '本地漫画';

  @override
  String get statsSourceOnlineNovel => '在线轻小说';

  @override
  String get statsSourceLocalNovel => '本地轻小说';

  @override
  String get statsTopAuthorsTitle => '最爱作者';

  @override
  String statsAuthorWorksCount(int count) {
    return '$count 部作品';
  }

  @override
  String statsWorkSummaryComic(int chapters, int pages) {
    return '$chapters 话 · $pages 页';
  }

  @override
  String statsWorkSummaryNovel(int chapters, String words) {
    return '$chapters 章 · $words 字';
  }

  @override
  String get statsTagSortDuration => '按时长';

  @override
  String get statsTagSortCount => '按章节';

  @override
  String get statsTagViewList => '列表';

  @override
  String get statsTagViewRadar => '雷达';

  @override
  String get statsTagRadarMinHint => '累计满 3 个不同题材后解锁偏好雷达图';

  @override
  String statsTagMetaWithDuration(int works, int chapters, String duration) {
    return '$works 部 · $chapters 话 · $duration';
  }

  @override
  String statsTagMetaNoDuration(int works, int chapters) {
    return '$works 部 · $chapters 话';
  }

  @override
  String statsTagSheetTitle(String tag) {
    return '题材：$tag';
  }

  @override
  String get statsTagSearchAction => '去搜索页探索';

  @override
  String get statsRhythmTitle => '阅读节律与画像';

  @override
  String get statsRhythmAllTimeBadge => '累计习惯';

  @override
  String get statsClockIdleHint => '点击或沿钟盘滑动查看各时段分布';

  @override
  String get statsClockEmpty => '开始阅读后将绘制你的 24 小时作息钟';

  @override
  String get statsWeekdayTitle => '周内活跃节律';

  @override
  String get statsDigestionTitle => '本地囤货与清坑';

  @override
  String get statsDigestionOfflineBadge => '100% 离线';

  @override
  String statsDigestionUnread(int count) {
    return '待读 $count';
  }

  @override
  String statsDigestionReading(int count) {
    return '在读 $count';
  }

  @override
  String statsDigestionCompleted(int count) {
    return '已读完 $count';
  }

  @override
  String get statsDigestionEmpty => '暂无离线下载囤货，下载后的漫画与轻小说会在此统计消化进度';

  @override
  String statsAbandonedTitle(int count) {
    return '弃坑预警（超过 30 天未翻开 · $count 部）';
  }

  @override
  String statsInactiveDays(int days) {
    return '$days 天未看';
  }

  @override
  String get statsRandomPickButton => '随机翻牌一本吃灰作品';

  @override
  String get statsRandomPickAnother => '换一本';

  @override
  String get statsRandomPickOpen => '立即查看';

  @override
  String get statsRandomPickEmpty => '太棒了，当前没有积灰待清的作品！';

  @override
  String get statsMilestonesTitle => '阅读里程碑';

  @override
  String statsMilestonesUnlockedCount(int unlocked, int total) {
    return '已解锁 $unlocked/$total';
  }

  @override
  String statsMilestoneHeroWork(String name) {
    return '功臣作品：$name';
  }

  @override
  String get statsMilestoneUnlockedTag => '已达成';

  @override
  String get statsPreviewBadge => '示例效果';

  @override
  String get statsOnboardingHeadline => '记录每一次沉浸二次元的瞬间';

  @override
  String get statsOnboardingPoint1 => '漫画与轻小说时长、页数、字数一体化统计与趋势曲线';

  @override
  String get statsOnboardingPoint2 => '热力图下钻当日账单、24h 作息画像与本地清坑仪';

  @override
  String get statsOnboardingPoint3 => '支持隐私脱敏报告分享与里程碑，纯本地零上传';

  @override
  String get statsEmptyHeadline => '开始记录你的第一页故事';

  @override
  String get statsEmptySubtitle => '打开任意漫画或轻小说，阅读时长、趋势图与口味画像就会在这里生长。';

  @override
  String get statsEmptyGoHome => '去首页逛逛';

  @override
  String get statsEmptyResume => '继续上次阅读';

  @override
  String get statsGoalSectionTitle => '阅读目标';

  @override
  String get statsGoalEnableTitle => '开启目标进度环';

  @override
  String get statsGoalModeDaily => '每日时长';

  @override
  String get statsGoalModeWeekly => '每周天数';

  @override
  String statsGoalMinutesValue(int minutes) {
    return '每日目标：$minutes 分钟';
  }

  @override
  String statsGoalDaysValue(int days) {
    return '每周目标：$days 天';
  }

  @override
  String get statsPrivacySectionTitle => '哔咔隐私脱敏口径';

  @override
  String get statsPrivacyFullTitle => '彻底隐身（推荐）';

  @override
  String get statsPrivacyFullDesc => '隐藏哔咔或安全模式下，同时隐藏哔咔时长、热力图与作品';

  @override
  String get statsPrivacyDurationOnlyTitle => '仅计入总时长';

  @override
  String get statsPrivacyDurationOnlyDesc => '保留在总时长与趋势中，但隐藏哔咔作品名、封面与标签';

  @override
  String get statsClearPicaButton => '仅清除哔咔统计';

  @override
  String get statsClearPicaConfirmTitle => '清除哔咔阅读统计？';

  @override
  String get statsClearPicaConfirmContent =>
      '将删除全部哔咔作品、分桶时长与日活记录，不影响表站漫画与轻小说统计，此操作不可恢复。';

  @override
  String get statsClearAllButton => '清除全部阅读统计';

  @override
  String get statsClearAllConfirmTitle => '清除全部阅读统计？';

  @override
  String get statsClearAllConfirmContent => '将删除漫画、轻小说与哔咔的全部本地统计数据，此操作不可恢复。';

  @override
  String get statsClearedToast => '已清除统计数据';

  @override
  String get statsShareTitle => '生成阅读报告卡片';

  @override
  String get statsShareThemeSection => '海报风格';

  @override
  String get statsShareThemeMonet => '主题莫奈';

  @override
  String get statsShareThemeMidnight => '暗夜鎏金';

  @override
  String get statsShareThemePaper => '杂志暖白';

  @override
  String get statsShareBgSection => '氛围背景';

  @override
  String get statsShareBgGradient => '纯色渐变';

  @override
  String get statsShareBgTopCover => 'Top 1 封面';

  @override
  String get statsShareBgFavorite => '收藏名场面';

  @override
  String get statsSharePrivacySection => '导出前隐私脱敏确认';

  @override
  String get statsShareExcludePica => '排除哔咔作品与敏感标签';

  @override
  String get statsShareHideWorks => '隐藏全部作品名与封面（仅晒数字）';

  @override
  String get statsSharePickWorksHint => '勾选需要临时剔除的作品';

  @override
  String get statsShareQuoteRefresh => '换一句';

  @override
  String get statsShareQuoteFallback => '愿你在每一格分镜与每一行文字里，遇见心动的远方。';

  @override
  String get statsShareSaveImage => '保存长图';

  @override
  String get statsShareSystemShare => '分享图片';

  @override
  String get statsShareCopyPrompt => '复制脱敏阅读档案 Prompt';

  @override
  String get statsSharePromptCopied => '已复制脱敏阅读档案 Prompt，可粘贴至任意 AI 生成年鉴与推书';

  @override
  String get statsShareSavedToast => '阅读报告已保存';

  @override
  String get statsSharePermissionDenied => '未授予相册写入权限，无法保存图片';

  @override
  String statsShareExportFailed(String error) {
    return '生成图片失败：$error';
  }

  @override
  String get statsSharePosterWatermark => 'Kira · 本地阅读报告';
}

/// The translations for Chinese, using the Han script (`zh_Hant`).
class AppLocalizationsZhHant extends AppLocalizationsZh {
  AppLocalizationsZhHant() : super('zh_Hant');

  @override
  String get historyModeOnline => '線上';

  @override
  String get historyModeLocal => '本機';

  @override
  String get localReadingHistoryTitle => '本機閱讀記錄';

  @override
  String get localHistorySearchHint => '搜尋作品名';

  @override
  String get localHistorySearchEmpty => '沒有符合的作品';

  @override
  String localHistoryTotal(int count) {
    return '共 $count 條閱讀記錄';
  }

  @override
  String localHistoryPageProgress(int page, int total) {
    return '第 $page / $total 頁';
  }

  @override
  String localHistoryRemoveConfirm(String name) {
    return '確定移除《$name》的本機閱讀進度和已讀標記嗎？不會刪除下載內容、書籤或線上記錄。';
  }

  @override
  String localHistoryClearConfirm(String type) {
    return '確定清空本機所有$type閱讀進度和已讀標記嗎？不會刪除下載內容、書籤或線上記錄。';
  }

  @override
  String get browseHistorySeenLabel => '看到';

  @override
  String browseHistoryUpdatedAt(String time) {
    return '更新於 $time';
  }

  @override
  String get comicTabLabel => '漫畫';

  @override
  String get novelTitle => '輕小說';

  @override
  String get novelDownloadUnavailable => '該卷未下載或本機檔案已損壞，請前往下載中心重新下載。';

  @override
  String get cacheCategoryNovelHistory => '輕小說閱讀記錄';

  @override
  String get cacheNovelTextLabel => '輕小說正文快取';

  @override
  String get cacheNovelTextDesc => '已閱讀卷冊的本機正文，清除後重新線上閱讀需要重新請求；已下載到本機的分卷不受影響。';

  @override
  String get cacheNovelTextClearConfirm =>
      '清除已快取的輕小說正文？閱讀進度會保留，但離線時將無法繼續閱讀這些卷冊。';

  @override
  String get cacheNovelTextCleared => '已清除輕小說正文快取';

  @override
  String get searchTabLabel => '搜尋';

  @override
  String get discoverTabLabel => '發現';

  @override
  String get searchFilterAll => '全部';

  @override
  String get searchEmptyResults => '沒有找到相關漫畫，試試其他關鍵詞';

  @override
  String get discoverEmptyResults => '暫無符合條件的漫畫，試試其他篩選條件';

  @override
  String get discoverRequestFailed => '漫畫載入失敗，請重試';

  @override
  String get discoverFiltersFailed => '篩選項載入失敗，請重試';

  @override
  String get bookshelfTabLabel => '書架';

  @override
  String get profileTabLabel => '我的';

  @override
  String get disclaimerTitle => '免責聲明';

  @override
  String get disclaimerAgreeNote =>
      '繼續使用本應用，即表示您已閱讀、理解並同意上述說明；如您不同意，請立即停止使用並退出本應用。';

  @override
  String get disclaimerConfirmAgeAndTerms => '我已年滿 18 歲，並已仔細閱讀、充分理解且同意上述全部條款';

  @override
  String get disagreeAndExit => '不同意並退出';

  @override
  String get confirmButton => '確認';

  @override
  String get cancelButton => '取消';

  @override
  String get deleteButton => '刪除';

  @override
  String get loadingFailed => '載入失敗';

  @override
  String get retryButton => '重試';

  @override
  String get startupFailedTitle => '啟動失敗';

  @override
  String get startupFailedBody =>
      '應用程式初始化沒有完成，通常是安裝包與裝置環境不匹配。可先重試；若仍失敗，請解除安裝後重新安裝，或把下面的錯誤資訊回饋給開發者。';

  @override
  String get startupFailedDetails => '錯誤資訊';

  @override
  String get noContent => '暫無內容';

  @override
  String get copyHomeEmptyResponse => '暫無可顯示內容';

  @override
  String get hotRecommend => '熱門推薦';

  @override
  String get comicRanking => '漫畫排行';

  @override
  String get rankingAuthorWorks => '作者作品';

  @override
  String get rankingThemeWorks => '主題作品';

  @override
  String get rankingNoAuthorWorks => '暫無作者作品';

  @override
  String get rankingNoThemeWorks => '暫無主題作品';

  @override
  String get rankingNoComics => '暫無漫畫';

  @override
  String get moreButton => '更多';

  @override
  String get dayRank => '日榜';

  @override
  String get weekRank => '週榜';

  @override
  String get monthRank => '月榜';

  @override
  String get copyRecommend => '推薦';

  @override
  String get copyRanking => '排行榜';

  @override
  String get copyHotUpdate => '熱門更新';

  @override
  String get copyNewArrival => '全新上架';

  @override
  String get copyFinished => '已完結';

  @override
  String get copyTopics => '專題';

  @override
  String get copyTopicComics => '專題漫畫';

  @override
  String get switchToHotHome => '切換到 HOT 首頁';

  @override
  String get switchToCopyHome => '切換到 COPY 首頁';

  @override
  String get homeSourceHot => '熱辣';

  @override
  String get homeSourceCopy => '拷貝';

  @override
  String get switchToHotSource => '切換到熱辣源';

  @override
  String get switchToCopySource => '切換到拷貝源';

  @override
  String get localComicsTitle => '本地漫畫';

  @override
  String get noLocalComicsTitle => '還沒有本地漫畫';

  @override
  String get noLocalComicsSubtitle => '去漫畫詳情頁下載章節後，這裡會顯示離線內容';

  @override
  String get deleteLocalComicsTitle => '刪除本地漫畫';

  @override
  String deleteLocalComicsContent(int count) {
    return '確定刪除選中的 $count 部本地漫畫嗎？已下載章節和封面都會被刪除。';
  }

  @override
  String selectedCount(int count, String unit) {
    return '已選 $count $unit';
  }

  @override
  String selectedItems(int count) {
    return '已選 $count 部';
  }

  @override
  String downloadedCountUnit(int count, String unit) {
    return '已下載 $count $unit';
  }

  @override
  String localChaptersTitle(int count) {
    return '本地章節 ($count)';
  }

  @override
  String get deleteLocalChaptersTitle => '刪除本地章節';

  @override
  String deleteChaptersConfirm(int count) {
    return '確定刪除選中的 $count 個章節嗎？';
  }

  @override
  String deletedChaptersCount(int count) {
    return '已刪除 $count 個章節';
  }

  @override
  String get viewOnlineDetail => '檢視線上詳情';

  @override
  String get manageChapters => '管理章節';

  @override
  String get selectAll => '全選';

  @override
  String get sortReverse => '逆序（新→舊）';

  @override
  String get sortNormal => '正序（舊→新）';

  @override
  String get openDownloadFolder => '開啟下載位置';

  @override
  String get batchManage => '批量管理';

  @override
  String get hasUpdate => '有更新';

  @override
  String refreshedAt(String time) {
    return '重新整理於 $time';
  }

  @override
  String get sortByUpdate => '按更新';

  @override
  String get sortByFavorite => '按收藏';

  @override
  String get sortByRead => '按閱讀';

  @override
  String get sortMethod => '排序方式';

  @override
  String get sortByUpdateTime => '作品更新時間';

  @override
  String sortByUpdateTimeDesc(String type) {
    return '按$type最新章節的更新時間排序';
  }

  @override
  String get sortByFavoriteTime => '收藏時間';

  @override
  String get sortByFavoriteTimeDesc => '按加入書架的時間排序';

  @override
  String get sortByBrowseTime => '瀏覽時間';

  @override
  String get sortByBrowseTimeDesc => '按最近瀏覽的時間排序';

  @override
  String get bookshelfEmpty => '書架空空如也';

  @override
  String goFindSomething(String type) {
    return '去找點好看的$type吧';
  }

  @override
  String get refreshButton => '重新整理';

  @override
  String get noComicUpdates => '沒有漫畫更新';

  @override
  String get noNovelUpdates => '沒有輕小說更新';

  @override
  String get backToTop => '回到頂部';

  @override
  String get refreshSuccess => '重新整理成功';

  @override
  String get refreshFailed => '重新整理失敗';

  @override
  String refreshFailedDetail(String detail) {
    return '重新整理失敗：$detail';
  }

  @override
  String get loginExpiredTitle => '登入已過期';

  @override
  String get loginExpiredBookshelfContent => '書架需要登入後才能繼續使用，是否現在重新登入？';

  @override
  String get laterButton => '稍後再說';

  @override
  String get goLoginButton => '去登入';

  @override
  String get loginToViewBookshelf => '登入後可繼續檢視書架';

  @override
  String searchHint(String mode) {
    return '搜尋$mode…';
  }

  @override
  String get searchClearTooltip => '清空搜尋內容';

  @override
  String get hotSearchTitle => '熱門搜尋';

  @override
  String get allTagsTitle => '全部標籤';

  @override
  String get tagsExpandAll => '展開';

  @override
  String get tagsCollapseAll => '收起';

  @override
  String get popularOrder => '熱度';

  @override
  String get updateOrder => '更新';

  @override
  String get loadMore => '載入更多';

  @override
  String get loadMoreFailed => '載入更多失敗，請重試';

  @override
  String loadMoreProgress(int loaded, int total) {
    return '載入更多（$loaded/$total）';
  }

  @override
  String searchResultSummary(String query, int total, String mode) {
    return '搜尋 \"$query\" 找到 $total 個$mode結果';
  }

  @override
  String openFolderFailed(String error) {
    return '開啟資料夾失敗：$error';
  }

  @override
  String get deleteToastPrefix => '已刪除 ';

  @override
  String get deleteToastSuffixComic => ' 部本地漫畫';

  @override
  String get chapterUnit => '章';

  @override
  String get generalTitle => '通用';

  @override
  String get remoteNoticeTitle => '通知';

  @override
  String get remoteNoticeDesc => '開啟後啟動時自動檢查通知，6小時內不重複檢查；進入通知中心始終獲取最新通知';

  @override
  String get noticeSettingsTooltip => '通知設定';

  @override
  String get bannerVisibleTitle => '顯示 Banner';

  @override
  String get autoCheckClipboardSharedLinksTitle => '自動識別剪貼簿分享連結';

  @override
  String get backExitConfirmTitle => '返回兩次退出應用';

  @override
  String get backAgainToExitToast => '再次返回退出應用';

  @override
  String get languageTitle => '語言';

  @override
  String get languageSystem => '跟隨系統';

  @override
  String get languageSimplified => '簡體中文';

  @override
  String get languageTraditional => '繁體中文';

  @override
  String get cacheManagementTitle => '快取管理';

  @override
  String get settingsBackupEmptyFile => '檔案裡沒有可匯入的設定';

  @override
  String get settingsBackupInvalidJson => '設定格式不是有效的 JSON';

  @override
  String get settingsBackupInvalidFormat => '設定格式不正確';

  @override
  String get settingsBackupWrongApp => '這不是 Kira 的設定備份';

  @override
  String get settingsBackupUnsupportedVersion => '備份版本不受支援';

  @override
  String get settingsBackupMissingContent => '設定內容缺失或格式不正確';

  @override
  String get settingsBackupUnsupportedField => '設定中包含不支援的欄位';

  @override
  String get settingsBackupInvalidFieldFormat => '設定欄位格式不正確';

  @override
  String get settingsBackupUnsupportedFieldType => '設定欄位類型不受支援';

  @override
  String get resetAppTitle => '重設應用';

  @override
  String appResetToast(int count) {
    return '應用已重設，已清除 $count 項本地資料';
  }

  @override
  String resetFailed(String error) {
    return '重設失敗：$error';
  }

  @override
  String get copyButton => '複製';

  @override
  String get confirmResetAppTitle => '確認重設應用';

  @override
  String get resetAppWarning => '此操作會清除應用本地儲存的設定、帳號、閱讀記錄和快取，且無法復原。';

  @override
  String resetAppInstruction(String text) {
    return '如需繼續，請在下方輸入框中輸入「$text」。';
  }

  @override
  String get confirmTextLabel => '確認文字';

  @override
  String get confirmResetButton => '確認重設';

  @override
  String get errorLogTitle => '錯誤日誌';

  @override
  String get closeButton => '關閉';

  @override
  String get profileCopyCredentialLabel => '拷貝漫畫';

  @override
  String get profileHotCredentialLabel => '熱辣漫畫';

  @override
  String get accountAddedToast => '帳號已新增';

  @override
  String get accountSwitchedToast => '帳號已切換';

  @override
  String get addAccountButton => '新增帳號';

  @override
  String get switchAccountFailedToast => '切換失敗，請重試';

  @override
  String get logoutTitle => '登出';

  @override
  String get logoutConfirmContent => '確定要登出嗎？';

  @override
  String get userInfoRefreshedToast => '使用者資訊已重新整理';

  @override
  String get userInfoRefreshFailedToast => '重新整理失敗，請重試';

  @override
  String get tokenUnavailableToast => '暫無可複製的權杖';

  @override
  String get tokenCopiedToast => '權杖已複製';

  @override
  String get appearanceTitle => '外觀';

  @override
  String get appearanceColorPickerHeading => '點擊色盤選擇一個自訂主題色';

  @override
  String get appearanceColorPickerSubheading => '拖動取色點，即時預覽主題色';

  @override
  String appearanceThemeColorUpdated(String color) {
    return '主題配色已更新為 $color';
  }

  @override
  String get appearanceBottomNavLabelMode => '底部導覽列文字';

  @override
  String get appearanceBottomNavLabelModeSelectedOnly => '選中時顯示';

  @override
  String get appearanceBottomNavLabelModeHidden => '不顯示文字';

  @override
  String get appearanceBottomNavLabelModeAlways => '始終顯示文字';

  @override
  String get appearanceFloatingNavLabelModeHint => '懸浮底欄不支援始終顯示文字，已改為選中時顯示';

  @override
  String get appearanceNavOrder => '導覽列順序';

  @override
  String get appearanceNavOrderDragHint => '長按可拖放排序';

  @override
  String get appearanceNavSwipeTitle => '左右滑動切換頁面';

  @override
  String get appearanceFloatingNavTitle => '懸浮導覽列';

  @override
  String get appearanceRefreshRateTitle => '螢幕重新整理率';

  @override
  String get appearanceThemeMode => '主題模式';

  @override
  String get appearanceLightMode => '淺色';

  @override
  String get appearanceDarkMode => '深色';

  @override
  String get appearanceDarkCoverBrightness => '暗色模式封面亮度';

  @override
  String get appearanceCardShadowSize => '統一陰影大小';

  @override
  String get appearanceTextScale => '全域文字縮放';

  @override
  String get appearanceThemeStyle => '主題風格';

  @override
  String get appearanceDynamicColor => '動態顏色';

  @override
  String get appearanceAmoledDark => 'AMOLED 純黑模式';

  @override
  String get appearanceReduceMotionTitle => '減少動畫';

  @override
  String appearanceRefreshRateRequested(String rate) {
    return '已請求重新整理率 $rate';
  }

  @override
  String get appearanceRefreshRateSaved => '重新整理率偏好已儲存';

  @override
  String get appearanceAutoSystem => '自動（跟隨系統）';

  @override
  String appearanceAutoRefreshRate(int rate) {
    return '自動 · ${rate}Hz';
  }

  @override
  String appearanceRefreshRateCurrent(int rate) {
    return '${rate}Hz（目前）';
  }

  @override
  String get appearanceRefreshRateDesc => '實際生效取決於系統和螢幕，部分裝置可能需要重啟應用後完全生效。';

  @override
  String get appearanceDefaultFontRestored => '已恢復系統預設字型，重啟應用後完全生效';

  @override
  String appearanceFontChanged(String font) {
    return '字型已切換為 $font';
  }

  @override
  String appearanceFontLoadFailed(String error) {
    return '載入字型失敗：$error';
  }

  @override
  String get appearanceAppFont => '應用字型';

  @override
  String get appearanceDesktopFont => '系統字型';

  @override
  String get appearanceSystemDefault => '系統預設';

  @override
  String get appearanceChooseFont => '選擇字型';

  @override
  String get appearanceSearchFont => '搜尋字型';

  @override
  String get appearanceFontDeleteTitle => '刪除字型';

  @override
  String appearanceFontDeleteContent(String fontId) {
    return '確定要刪除字型 $fontId 嗎？刪除後將恢復為系統預設字型。';
  }

  @override
  String get appearanceFontDownloadFailed => '字型下載失敗';

  @override
  String get appearanceFontDownloadTooltip => '下載字型';

  @override
  String get appearanceFontNotDownloaded => '未下載';

  @override
  String appearanceFontDownloadPrompt(String fontName) {
    return '字型 $fontName 尚未下載，是否現在下載並套用？';
  }

  @override
  String get appearanceAddCustomFont => '新增自訂字型';

  @override
  String get appearanceCustomFontNameLabel => '字型名稱';

  @override
  String get appearanceCustomFontNameHint => '例如：Source Han Sans';

  @override
  String get appearanceCustomFontUrlLabel => '字型下載連結';

  @override
  String get appearanceCustomFontUrlHint => 'https://example.com/font.ttf';

  @override
  String get appearanceCustomFontInvalid => '請填寫有效的字型名稱與 HTTP(S) 下載連結';

  @override
  String appearanceCustomFontAdded(String fontName) {
    return '已新增字型 $fontName';
  }

  @override
  String get appearanceImportLocalFont => '從本機匯入字型';

  @override
  String get appearanceImportFontInvalid => '無法讀取該字型檔案，請選擇有效的 .ttf / .otf 字型';

  @override
  String appearanceImportFontFailed(String error) {
    return '匯入字型失敗：$error';
  }

  @override
  String get appearanceCustomFontRemoveTitle => '移除自訂字型';

  @override
  String appearanceCustomFontRemoveContent(String fontName) {
    return '確定要移除自訂字型 $fontName 嗎？';
  }

  @override
  String get cacheFontSection => '字型快取';

  @override
  String get cacheFontDesc => '已下載的字型的字型檔案，刪除後將恢復為系統預設字型。';

  @override
  String get cacheClearFontTitle => '清除字型快取';

  @override
  String cacheClearFontContent(int count, String size) {
    return '確定要刪除 $count 個字型檔案（$size）嗎？刪除後將恢復為系統預設字型。';
  }

  @override
  String get cacheFontClearedToast => '字型快取已清除';

  @override
  String cacheFontDataTarget(int count, String size) {
    return '$count 個字型檔案（$size）';
  }

  @override
  String get networkTitle => '網路';

  @override
  String get networkSelectionMode => '選擇模式';

  @override
  String get networkAutoTestEnabled => '定時測速並切換線路';

  @override
  String get networkAutoTestInterval => '測速間隔';

  @override
  String get networkModeRoute => '線路';

  @override
  String networkRouteLabel(int index) {
    return '線路 $index';
  }

  @override
  String get networkTestingNodes => '正在檢測各節點…';

  @override
  String networkSpeedTestFailedDetail(String detail) {
    return '測速失敗：$detail';
  }

  @override
  String get networkHighLatencyHint => '目前線路延遲較高';

  @override
  String get networkRateLimitMessage => '請求過於頻繁，已被限速，請稍後再試';

  @override
  String networkRequestFailedCode(String code) {
    return '請求失敗（code: $code）';
  }

  @override
  String get networkCopyLoginHost => '拷貝登入';

  @override
  String get networkCopyApiHost => '拷貝節點';

  @override
  String get networkSystemProxyNotDetected => '系統代理：未檢測到';

  @override
  String get networkManualProxyNotConfigured => '手動代理：未設定';

  @override
  String get networkOtherRouteGroup => '其他';

  @override
  String get networkProxySettings => '代理設定';

  @override
  String get networkRefreshSystemProxy => '重新檢測系統代理';

  @override
  String get networkProxySystem => '系統';

  @override
  String get networkProxyManual => '手動';

  @override
  String get networkProxyDirect => '直連';

  @override
  String get networkProxyDirectActive => '直連（不使用代理）';

  @override
  String get networkProxyDirectHint => '已忽略系統代理，所有請求直接連線';

  @override
  String get networkProxyAddress => '代理地址';

  @override
  String get networkProxyAddressHint =>
      '127.0.0.1:7890 或 http://127.0.0.1:7890';

  @override
  String get networkSaveAndEnableManualProxy => '儲存並啟用手動代理';

  @override
  String get networkAdvancedSettings => '進階設定';

  @override
  String get networkCopyLoginDomain => '拷貝登入域名';

  @override
  String get networkCopyLoginDomainHint => '拷貝帳號登入介面使用的域名，登入失敗時可切換重試';

  @override
  String get networkCopyLoginDomainCustom => '自訂';

  @override
  String get networkCopyLoginDomainEditTitle => '修改登入域名';

  @override
  String get networkCopyLoginDomainDuplicate => '該域名已在列表中';

  @override
  String get networkCopyApiUrl => 'API URL';

  @override
  String get networkCopyAppVersion => '請求版本號';

  @override
  String get networkCopyVersionCode => 'versionCode';

  @override
  String get networkCopyAutoUpdate => '每天自動更新';

  @override
  String get networkCopyAutoUpdateNever => '尚未更新';

  @override
  String networkCopyAutoUpdateLast(String time) {
    return '上次更新：$time';
  }

  @override
  String get networkFill => '填入';

  @override
  String get networkAverageTesting => '平均：檢測中';

  @override
  String get networkAverageTimeout => '平均：逾時';

  @override
  String networkAverageLatency(int milliseconds) {
    return '平均：$milliseconds ms';
  }

  @override
  String networkNodeLabel(int index) {
    return '節點 $index';
  }

  @override
  String get networkTesting => '檢測中';

  @override
  String get networkTimeout => '逾時';

  @override
  String get networkNoSystemProxyDetected => '未檢測到系統代理';

  @override
  String networkSystemProxyDetected(String proxy) {
    return '已檢測到 $proxy';
  }

  @override
  String get networkCopyAdvancedSaved => '已儲存 COPY 進階設定';

  @override
  String get networkCopyAdvancedReset => '已重設 COPY 進階設定';

  @override
  String networkCopyAutoFilled(String apiHost, String version) {
    return '已自動填入 COPY API 地址：$apiHost，版本號：$version';
  }

  @override
  String networkAutoFillFailed(String error) {
    return '自動填入失敗：$error';
  }

  @override
  String get networkInvalidProxyAddress => '請輸入有效的代理地址，例如 127.0.0.1:7890';

  @override
  String networkProxyEnabled(String proxy) {
    return '已啟用 $proxy';
  }

  @override
  String get networkStatusGood => '網路通暢';

  @override
  String networkStatusGoodHint(int ms) {
    return '目前延遲 $ms ms，狀態良好';
  }

  @override
  String get networkStatusGoodFallback => '節點網路狀態良好';

  @override
  String get networkStatusWarn => '延遲偏高';

  @override
  String networkStatusWarnHint(int ms) {
    return '目前延遲約 $ms ms';
  }

  @override
  String get networkStatusBad => '網路異常';

  @override
  String get networkStatusBusy => '正在檢測';

  @override
  String get networkStatusUnknown => '尚未檢測';

  @override
  String get networkStatusUnknownHint => '點擊線路按鈕測速，了解各節點延遲';

  @override
  String get networkTestLatencyShort => '測速';

  @override
  String get networkModeFixedNodeShort => '節點';

  @override
  String get networkCurrentInUse => '使用中';

  @override
  String get networkNodesSectionTitle => '線路與節點';

  @override
  String get aiConfigEdit => '編輯';

  @override
  String get noticeCenterTitle => '通知中心';

  @override
  String get downloadCenterTitle => '下載中心';

  @override
  String get browseHistoryTitle => '瀏覽記錄';

  @override
  String get bookmarksTitle => '書籤';

  @override
  String bookmarksTabClearContent(String type) {
    return '確定清空所有$type書籤？';
  }

  @override
  String get novelBookmarksEmptySubtitle => '閱讀輕小說時，點擊工具列右上角新增書籤';

  @override
  String get bookmarksLoadFailed => '書籤載入失敗，請重試';

  @override
  String bookmarksUpdateFailedDetail(String detail) {
    return '書籤儲存失敗：$detail';
  }

  @override
  String get bookmarksSearchHint => '搜尋書名或章節';

  @override
  String get bookmarksSearchEmpty => '沒有找到相關書籤，試試其他關鍵詞';

  @override
  String get statsTitle => '閱讀統計';

  @override
  String get continueReadingChapterFallback => '未知章節';

  @override
  String get statsEnableButton => '開啟';

  @override
  String get statsDisableButton => '統計功能';

  @override
  String get statsRecordComics => '讀過的漫畫與輕小說數量';

  @override
  String get statsRecordChapters => '讀過的章節與小說卷數';

  @override
  String get statsRecordPages => '漫畫閱讀頁數與小說閱讀字數';

  @override
  String get statsRecordHeatmap => '每日閱讀活躍度熱力圖';

  @override
  String get statsPrivacyNote => '資料僅儲存在本地，不上傳伺服器，可隨時關閉或清除。';

  @override
  String get statsNovelsRead => '小說';

  @override
  String get statsNovelVolumesRead => '卷數';

  @override
  String get statsNovelWordsRead => '字數';

  @override
  String get statsNovelChartStyleBarDesc => '按天展示兩週閱讀字數';

  @override
  String get statsVisibilityHint => '僅隱藏此類統計，不停止記錄';

  @override
  String get statsKeepAtLeastOneType => '至少顯示一類統計';

  @override
  String statsClearTypeConfirmTitle(String type) {
    return '清除$type閱讀統計？';
  }

  @override
  String statsClearTypeConfirmContent(String type) {
    return '將刪除全部$type閱讀統計，不影響另一類統計，此操作不可復原。';
  }

  @override
  String get statsAccuracyHint => '統計數據供參考，並非精確數據';

  @override
  String statsNovelWordsOnDate(int count) {
    return '$count 字';
  }

  @override
  String get statsChaptersRead => '章節';

  @override
  String get statsPagesRead => '頁數';

  @override
  String get statsReadingDuration => '閱讀時長';

  @override
  String statsTodayDuration(String duration) {
    return '今日 $duration';
  }

  @override
  String get statsRecordDuration => '漫畫與輕小說的累計閱讀時長';

  @override
  String get statsDurationLessThanMinute => '<1 分鐘';

  @override
  String statsDurationMinutes(int minutes) {
    return '$minutes 分鐘';
  }

  @override
  String statsDurationHours(int hours) {
    return '$hours 小時';
  }

  @override
  String statsDurationHoursMinutes(int hours, int minutes) {
    return '$hours 小時 $minutes 分';
  }

  @override
  String get statsTopTags => '常看類型';

  @override
  String get statsNoTags => '暫無標籤資料';

  @override
  String get statsActivityHeatmap => '閱讀活躍度';

  @override
  String get statsHeatmapLess => '少';

  @override
  String get statsHeatmapMore => '多';

  @override
  String get statsHeatmapWeekdayMon => '一';

  @override
  String get statsHeatmapWeekdayWed => '三';

  @override
  String get statsHeatmapWeekdayFri => '五';

  @override
  String statsRecordingSince(String date) {
    return '開始於 $date';
  }

  @override
  String statsPagesOnDate(int count) {
    return '$count 頁';
  }

  @override
  String get statsBarChartWeekdayTue => '二';

  @override
  String get statsBarChartWeekdayThu => '四';

  @override
  String get statsBarChartWeekdaySat => '六';

  @override
  String get statsBarChartWeekdaySun => '日';

  @override
  String get statsChartStyle => '圖表樣式';

  @override
  String get statsChartStyleHeatmap => '熱力圖';

  @override
  String get statsChartStyleHeatmapDesc => '按週展示近一年閱讀活躍度';

  @override
  String get statsChartStyleBar => '條形圖';

  @override
  String get statsChartStyleBarDesc => '按天展示兩週閱讀頁數';

  @override
  String get statsShowSections => '顯示元件';

  @override
  String get statsDragToReorder => '長按拖動排序';

  @override
  String get statsSectionOverview => '概覽';

  @override
  String get statsKeepAtLeastOne => '至少保留一個元件';

  @override
  String get statsClearButton => '清除';

  @override
  String get statsSettings => '閱讀統計設置';

  @override
  String get bookmarkAdd => '新增書籤';

  @override
  String get bookmarkRemove => '取消書籤';

  @override
  String get bookmarkAdded => '已新增書籤';

  @override
  String get bookmarkRemoved => '已取消書籤';

  @override
  String bookmarkRemoveGroupContent(int count) {
    return '該作品有 $count 條書籤，取消書籤會一併刪除。';
  }

  @override
  String get bookmarkDeleted => '已刪除書籤';

  @override
  String get bookmarkUndo => '復原';

  @override
  String bookmarksCount(int count) {
    return '$count 條書籤';
  }

  @override
  String get bookmarksEmptyTitle => '還沒有書籤';

  @override
  String get bookmarksEmptySubtitle => '閱讀時點右上角書籤即可標記';

  @override
  String get bookmarksClearTitle => '清空書籤';

  @override
  String bookmarksGroupDeleted(int count) {
    return '已刪除 $count 條書籤';
  }

  @override
  String get bookmarksSwipeHint => '向左滑動書籤可以刪除';

  @override
  String get aboutTitle => '關於';

  @override
  String get aboutBrandTagline => '一個開源免費的漫畫閱讀軟體';

  @override
  String get refreshUserButton => '重新整理使用者';

  @override
  String get copyTokenButton => '複製權杖';

  @override
  String get appDisclaimerIntro => '請在使用本應用前仔細閱讀以下聲明：';

  @override
  String get appDisclaimerItem1 =>
      '本應用（以下簡稱\"本軟體\"）係獨立開發的非官方第三方用戶端，與任何內容平台、出版商或權利人均無隸屬、合作或代理關係。';

  @override
  String get appDisclaimerItem2 =>
      '本軟體不生產、上傳、儲存、編輯、修改、推薦或預先審查任何具體內容。所有內容均來源於第三方平台公開介面或可存取資源，其合法性、準確性、完整性及合規性由相應內容提供方獨立負責。';

  @override
  String get appDisclaimerItem3 =>
      '本軟體所展示的內容可能包含成人向、暴力、恐怖或其他不適宜未成年人瀏覽的資訊。您確認您已年滿 18 歲，且您所在地法律法規允許您存取此類內容。如您不符合前述條件，請立即停止使用並解除安裝本軟體。';

  @override
  String get appDisclaimerItem4 =>
      '您應自行判斷所瀏覽內容是否適合，並確保您的使用行為完全符合您所在地現行有效的法律法規。因您使用本軟體而產生的一切法律後果由您自行承擔。';

  @override
  String get appDisclaimerItem5 =>
      '如任何第三方內容涉嫌侵犯他人合法權益或違反法律法規，權利人可透過本軟體提供的聯絡方式向開發者傳送有效通知，開發者將在合理期限內核實並採取必要措施。';

  @override
  String get appDisclaimerItem6 =>
      '本軟體按\"現狀\"提供，開發者不對其功能性、可用性、準確性或可靠性作出任何明示或默示的保證。在任何情況下，開發者均不對因使用或無法使用本軟體而產生的任何直接、間接、附帶、特殊或後果性損害承擔責任。';

  @override
  String get profileUsernamePasswordRequired => '請輸入使用者名稱和密碼';

  @override
  String profileLoginFailedDetail(String detail) {
    return '登入失敗：$detail';
  }

  @override
  String get profileLoginIpBlockedHint =>
      '目前出口 IP 觸發伺服器臨時風控（非帳號封鎖），請更換網路環境或代理節點後重試';

  @override
  String profileLoginIpBlockedServerDetail(String detail) {
    return '伺服器回傳：$detail';
  }

  @override
  String get profileTokenRequired => '請輸入權杖';

  @override
  String get profileTokenLoginEntry => '權杖登入';

  @override
  String get copyAccountChannelWebApi => '網頁介面';

  @override
  String get copyAccountChannelWeb => '網頁';

  @override
  String get copyAccountChannelApp => 'App介面';

  @override
  String get profileWebLoginPageTitle => '官網登入';

  @override
  String get profileWebLoginHint => '在應用內開啟拷貝官網登入頁並自動填入帳號密碼，由網頁完成登入後自動回填。';

  @override
  String get profileWebLoginCompleting => '已獲取登入資訊，正在驗證…';

  @override
  String get profileWebLoginFailed => '官網登入失敗';

  @override
  String profileCopyAutoLoginRejected(String detail) {
    return '登入被拒絕：$detail';
  }

  @override
  String get profileTokenLabel => '權杖 (Token)';

  @override
  String get profileTokenHint => '貼上你的登入權杖';

  @override
  String get profileRememberAccountLabel => '記住帳號';

  @override
  String get profileLoginButton => '登入';

  @override
  String get profileOpenOfficialRegisterFailed => '無法開啟官網註冊頁';

  @override
  String get loginGoOfficialRegister => '前往官網註冊帳號';

  @override
  String get aboutMirrorPrefixTitle => '設定鏡像源';

  @override
  String get aboutMirrorPrefixLabel => '鏡像源地址';

  @override
  String get aboutMirrorPrefixHelper => '留空將恢復預設鏡像源';

  @override
  String get aboutInvalidMirrorPrefix => '請輸入有效的 http(s) 地址';

  @override
  String get aboutMirrorPrefixSavedToast => '鏡像源已儲存';

  @override
  String get aboutStableChannelShort => '穩定版';

  @override
  String get aboutBetaChannelConfirmTitle => '是否切換?';

  @override
  String get aboutBetaChannelNote => '預覽版更新更快，問題也可能更多';

  @override
  String get aboutBetaChannelArm64Only => '僅限 Android arm64 裝置。';

  @override
  String aboutBetaChannelDevice(String os, String arch) {
    return '目前裝置：$os $arch。';
  }

  @override
  String get aboutWebsiteLabel => '官網';

  @override
  String get aboutRepositoryLabel => '原始碼';

  @override
  String get aboutOpenLinkFailed => '無法開啟連結，請稍後重試';

  @override
  String get aboutFeedbackLabel => '回饋';

  @override
  String get aboutCheckUpdateTitle => '檢查更新';

  @override
  String get aboutAutoCheckUpdateTitle => '自動檢查更新';

  @override
  String get updateCheckNever => '從不檢查';

  @override
  String get updateCheckStartup => '啟動時檢查';

  @override
  String get updateCheckDaily => '每天一次';

  @override
  String get updateCheckWeekly => '每週一次';

  @override
  String get updateCheckMonthly => '每月一次';

  @override
  String get aboutLogTitle => '日誌';

  @override
  String get aboutLicenseTitle => '開源授權';

  @override
  String get licenseMitSummary => '本專案採用 MIT 開源授權條款';

  @override
  String get licenseThirdPartyTitle => '第三方依賴';

  @override
  String get licenseFontsTitle => '字型';

  @override
  String get licenseThirdPartyEmpty => '未收集到第三方授權';

  @override
  String licenseCount(int count) {
    return '$count 份授權';
  }

  @override
  String get cacheDeleteEntryTitle => '刪除快取項';

  @override
  String cacheDeleteEntryContent(String key) {
    return '確定要刪除 $key 嗎？此操作無法復原。';
  }

  @override
  String cacheEntryDeletedToast(String key) {
    return '已刪除 $key';
  }

  @override
  String cacheDeleteFailedToast(String error) {
    return '刪除失敗：$error';
  }

  @override
  String cacheLocalDataTarget(int count) {
    return '$count 項本地資料';
  }

  @override
  String cacheImageDataTarget(int count, String size) {
    return '$count 個圖片快取（$size）';
  }

  @override
  String get cacheDeleteSelectedTitle => '刪除選中快取';

  @override
  String cacheDeleteSelectedContent(String targets) {
    return '確定要刪除選中卡片中的 $targets 嗎？此操作無法復原。';
  }

  @override
  String get cacheSelectedDeletedToast => '已刪除選中快取';

  @override
  String get cacheNoImageCacheToClear => '暫無可清理的圖片快取';

  @override
  String get cacheClearImageCacheTitle => '清空圖片快取';

  @override
  String cacheClearImageCacheContent(String label, int fileCount, String size) {
    return '確定要清空 $label 嗎？將刪除 $fileCount 個檔案，釋放約 $size。';
  }

  @override
  String get cacheClearButton => '清空';

  @override
  String cacheClearDataSectionContent(String sectionLabel) {
    return '確定要清空 $sectionLabel 中的所有資料嗎？';
  }

  @override
  String cacheImageCacheClearedToast(String label) {
    return '已清空 $label';
  }

  @override
  String cacheCleanFailedToast(String error) {
    return '清理失敗：$error';
  }

  @override
  String get cacheReaderImageLabel => '漫畫閱讀器';

  @override
  String get cacheReaderImageDesc => '漫畫章節圖片快取。再次開啟讀過的章節時，圖片會優先從這裡讀取。';

  @override
  String get cacheNovelIllustrationLabel => '小說插圖';

  @override
  String get cacheNovelIllustrationDesc => '看過的小說插圖快取 7 天，重開時優先讀取。清理不影響已下載的卷。';

  @override
  String get cacheDefaultImageLabel => '封面與頭像';

  @override
  String get cacheDefaultImageDesc => '封面、頭像等 CachedNetworkImage 預設使用的圖片快取。';

  @override
  String get commentSettingsResetButton => '重設';

  @override
  String get commentSettingsSaveButton => '儲存';

  @override
  String get commentSettingsAddButton => '新增';

  @override
  String get commentSettingsTitle => '評論區設定';

  @override
  String get commentSettingsCompactLayout => '緊湊版面';

  @override
  String get commentSettingsListLayout => '列表版面';

  @override
  String get commentSettingsShowAvatar => '顯示頭像';

  @override
  String get commentSettingsShowUserName => '顯示使用者名稱';

  @override
  String get commentSettingsShowCommentTime => '顯示評論時間';

  @override
  String get commentSettingsPreloadTitle => '預載評論';

  @override
  String get commentSettingsPreloadDesc => '進入章節時提前載入評論並顯示數量';

  @override
  String get commentSettingsDisplaySection => '評論區版面';

  @override
  String get commentSettingsLoadingSection => '載入';

  @override
  String get commentSettingsFilteringSection => '封鎖';

  @override
  String commentSettingsInitialCountTitle(int count) {
    return '初始載入$count則評論';
  }

  @override
  String get commentSettingsFontSizeTitle => '評論內容字型大小';

  @override
  String get chapterCommentsDioException => 'Dio 異常';

  @override
  String get chapterCommentsCopyLog => '複製日誌';

  @override
  String get chapterCommentsLoginRequiredToPost => '請先登入後再發表評論';

  @override
  String get chapterCommentsLengthRange => '評論字數需在 3-200 之間';

  @override
  String get chapterCommentsPosted => '評論已發布';

  @override
  String get chapterCommentsPostHint => '吐槽一下';

  @override
  String get chapterCommentsLengthHelper => '評論字數 3-200';

  @override
  String get chapterCommentsLogCopied => '日誌已複製';

  @override
  String get chapterCommentsPublish => '發布';

  @override
  String get chapterCommentsActionTitle => '評論操作';

  @override
  String get chapterCommentsPlusOneSubtitle => '傳送一條相同評論';

  @override
  String get chapterCommentsBlockUser => '封鎖使用者';

  @override
  String chapterCommentsHideUserComments(String userName) {
    return '隱藏 $userName 的評論';
  }

  @override
  String get chapterCommentsCopied => '已複製';

  @override
  String get chapterCommentsUserBlocked => '已封鎖該使用者';

  @override
  String get chapterCommentsBlockUnnamedConfirm => '確定封鎖該使用者嗎？封鎖後將不再顯示其評論。';

  @override
  String chapterCommentsBlockNamedConfirm(String name) {
    return '確定封鎖「$name」嗎？封鎖後將不再顯示其評論。\n可在評論區設定 → 黑名單中解除。';
  }

  @override
  String get chapterCommentsNoRemindAgain => '不再提醒';

  @override
  String get chapterCommentsPlusOneLengthInvalid => '評論字數需在 3-200 之間，無法 +1';

  @override
  String get chapterCommentsPlusOneSent => '+1 已傳送';

  @override
  String get chapterCommentsPostFailed => '發表評論失敗';

  @override
  String get chapterCommentsTitle => '章節評論';

  @override
  String chapterCommentsTotalCount(int count) {
    return '$count 條';
  }

  @override
  String chapterCommentsCountWithBlocked(int shown, int total, int blocked) {
    return '$shown/$total|$blocked';
  }

  @override
  String get chapterCommentsComment => '評論';

  @override
  String get chapterCommentsCatalog => '目錄';

  @override
  String get chapterCommentsNext => '下一話';

  @override
  String get chapterCommentsEmptyTitle => '還沒有評論';

  @override
  String get chapterCommentsEmptySubtitle => '這個章節暫時沒人發言';

  @override
  String get chapterCommentsCollapse => '收起';

  @override
  String get comicCommentTitle => '漫畫評論';

  @override
  String get comicCommentSettingsTooltip => '評論設定';

  @override
  String get comicCommentEmptySubtitle => '這部漫畫暫時沒人發言';

  @override
  String get comicCommentCollapseReplies => '收起回覆';

  @override
  String comicCommentExpandReplies(int count) {
    return '展開 $count 條回覆';
  }

  @override
  String get comicCommentReplyLoadFailed => '回覆載入失敗';

  @override
  String get comicCommentEmptyReplies => '暫無可顯示的回覆';

  @override
  String get comicCommentRetryLoadMoreReplies => '重試載入更多回覆';

  @override
  String comicCommentLoadMoreReplies(int loaded, int total) {
    return '載入更多回覆 ($loaded/$total)';
  }

  @override
  String get comicCommentCopied => '評論已複製';

  @override
  String comicCommentBlockNamedConfirm(String name) {
    return '確定封鎖「$name」嗎？封鎖後將不再顯示其評論。\n可在黑名單中解除。';
  }

  @override
  String comicCommentReplyTitle(String userName) {
    return '回覆 $userName';
  }

  @override
  String comicCommentReplyHint(String userName) {
    return '回覆 $userName…';
  }

  @override
  String get comicCommentPostHint => '說點什麼…';

  @override
  String get comicCommentReplyPosted => '回覆已發布';

  @override
  String get comicCommentExpandFullText => '展開全文';

  @override
  String get readerSettingsTitle => '閱讀設定';

  @override
  String get readerScrollMode => '捲動';

  @override
  String get readerPageMode => '翻頁';

  @override
  String get readerLeftToRight => '左到右';

  @override
  String get readerRightToLeft => '右到左';

  @override
  String get readerTopToBottom => '上到下';

  @override
  String get readerImageGap => '圖片間距';

  @override
  String get readerContinuousReading => '連續閱讀';

  @override
  String get readerContinuousReadingDesc => '到末頁後直接拼接下一話，上滑到頂拼接上一話，不重新載入';

  @override
  String get readerHorizontalImageScale => '橫向圖片大小';

  @override
  String get readerAutoScroll => '自動捲動';

  @override
  String get readerAutoScrollDesc => '開啟後在導覽列顯示自動捲動按鈕';

  @override
  String get readerAutoScrollDistance => '捲動幅度';

  @override
  String get readerAutoScrollPause => '停頓時長';

  @override
  String readerSeconds(String seconds) {
    return '$seconds 秒';
  }

  @override
  String get readerAutoResume => '自動恢復';

  @override
  String get readerAutoResumeDesc => '一段時間無動作後自動恢復捲動';

  @override
  String get readerAutoResumeDelay => '恢復延遲';

  @override
  String get readerVolumeKeyPageTurn => '音量鍵翻頁';

  @override
  String get readerVolumeKeyPageTurnDesc => '音量+上一頁，音量-下一頁';

  @override
  String get readerInstantPageTurn => '無動畫翻頁';

  @override
  String get readerLongPressZoom => '長按縮放';

  @override
  String get readerLongPressZoomDesc => '長按圖片放大，按住移動可查看細節，放開後恢復';

  @override
  String get readerLongPressZoomPanSensitivity => '拖動靈敏度';

  @override
  String get readerStatusOverlay => '狀態顯示';

  @override
  String get readerStatusTime => '時間';

  @override
  String get readerStatusBattery => '電量';

  @override
  String get readerStatusChapter => '章節名';

  @override
  String get readerStatusPage => '頁碼';

  @override
  String get readerStatusProgress => '進度';

  @override
  String get readerStatusFps => '幀率';

  @override
  String get readerStatusOverlayPosition => '顯示位置';

  @override
  String get readerStatusOverlayTopLeft => '左上';

  @override
  String get readerStatusOverlayTopCenter => '頂部中間';

  @override
  String get readerStatusOverlayTopRight => '右上';

  @override
  String get readerStatusOverlayBottomRight => '右下';

  @override
  String get readerStatusOverlayBottomCenter => '底部中間';

  @override
  String get readerStatusOverlayBottomLeft => '左下';

  @override
  String get readerStatusOverlayOpacity => '背景不透明度';

  @override
  String get readerStatusOverlayForeground => '前景色';

  @override
  String get readerStatusOverlayBackground => '背景色';

  @override
  String get readerStatusOverlayFollowTheme => '跟隨閱讀主題';

  @override
  String get readerStatusOverlayColorPicker => '選擇顏色';

  @override
  String get readerDimming => '降低亮度';

  @override
  String get readerImageLoadingSection => '圖片載入';

  @override
  String get readerTimeout => '逾時時間';

  @override
  String get readerTimeoutDesc => '設定太小可能導致圖片載入失敗，太大可能導致長時間轉圈';

  @override
  String readerRecentLoadStats(int count, String seconds) {
    return '最近10分鐘內載入了 $count 張，平均 $seconds s';
  }

  @override
  String get readerRetryCount => '重試次數';

  @override
  String readerTimes(int count) {
    return '$count 次';
  }

  @override
  String get browseHistoryClearTitle => '清空瀏覽紀錄';

  @override
  String browseHistoryClearContent(String mode) {
    return '確定要清空所有$mode瀏覽紀錄嗎？此操作不可復原。';
  }

  @override
  String browseHistoryCleared(String mode) {
    return '已清空$mode瀏覽紀錄';
  }

  @override
  String browseHistoryClearFailed(String error) {
    return '清空失敗：$error';
  }

  @override
  String get browseHistoryLoginExpiredContent => '瀏覽紀錄需要登入後才能繼續查看，是否現在重新登入？';

  @override
  String get browseHistoryLoginToView => '登入後可繼續查看瀏覽紀錄';

  @override
  String get browseHistoryLoginHintComicOnly => '瀏覽過的漫畫會同步顯示在這裡';

  @override
  String browseHistoryLoadFailed(String detail) {
    return '瀏覽紀錄載入失敗：$detail';
  }

  @override
  String browseHistoryEmptyTitle(String mode) {
    return '還沒有$mode瀏覽紀錄';
  }

  @override
  String browseHistoryEmptySubtitle(String mode) {
    return '去看幾部$mode後，這裡會顯示最近瀏覽內容';
  }

  @override
  String browseHistoryTotal(int count, String mode) {
    return '共 $count 條$mode瀏覽紀錄';
  }

  @override
  String hundredMillionUnit(String value) {
    return '$value億';
  }

  @override
  String tenThousandUnit(String value) {
    return '$value萬';
  }

  @override
  String get browseHistoryLatestLabel => '最新';

  @override
  String cacheSelectedCards(int count) {
    return '已選 $count 個卡片';
  }

  @override
  String get cacheDeleteSelectedCardsTooltip => '刪除選中卡片';

  @override
  String get cacheExitMultiSelectTooltip => '退出多選';

  @override
  String get cacheMultiSelectTooltip => '多選卡片';

  @override
  String cacheSummary(int localTotal, String size) {
    return '共 $localTotal 項本地資料 · $size';
  }

  @override
  String get cacheImageCacheSection => '圖片快取';

  @override
  String get cacheNovelTextSection => '輕小說快取';

  @override
  String get cacheDataCacheSection => '資料快取';

  @override
  String get cacheDataCacheWarning => '資料快取包含書架、設定與閱讀歷史，刪除會遺失。';

  @override
  String get cacheNoLocalKeyValueData => '沒有可顯示的本地鍵值資料';

  @override
  String cacheEntryCountSize(int count, String size) {
    return '$count 項 · $size';
  }

  @override
  String get cacheHideSensitiveTooltip => '隱藏敏感內容';

  @override
  String get cacheShowSensitiveTooltip => '顯示敏感內容';

  @override
  String get cacheEntryDataTitle => '快取項資料';

  @override
  String get cacheDataCopiedToast => '快取資料已複製';

  @override
  String cacheFileCountSize(int count, String size) {
    return '$count 個檔案 · $size';
  }

  @override
  String get cacheCategoryPersistentCache => '業務快取';

  @override
  String get cacheCategoryAccount => '帳號資料';

  @override
  String get cacheCategoryAppSettings => '應用設定';

  @override
  String get cacheCategoryMangaHistory => '漫畫閱讀歷史';

  @override
  String get cacheCategoryAiSummaryCache => 'AI 總結快取';

  @override
  String get cacheCategoryOther => '其他資料';

  @override
  String get themeColorBlueGrey => '藍灰';

  @override
  String get themeColorTeal => '青綠';

  @override
  String get themeColorIndigo => '靛藍';

  @override
  String get themeColorGreen => '森綠';

  @override
  String get themeColorOrange => '橙金';

  @override
  String get themeColorPink => '粉色';

  @override
  String get themeColorBrightBlue => '亮藍';

  @override
  String get themeColorViolet => '紫羅蘭';

  @override
  String get themeColorOrchid => '蘭紫';

  @override
  String get themeColorCyan => '湖青';

  @override
  String get themeColorEmerald => '翡翠';

  @override
  String get themeColorLime => '青檸';

  @override
  String get themeColorAmber => '琥珀';

  @override
  String get themeColorCoral => '珊瑚';

  @override
  String get themeColorCustom => '自定';

  @override
  String get themeVariantTonalSpot => '柔和';

  @override
  String get themeVariantTonalSpotDesc => 'Material 預設風格，低飽和、耐看。';

  @override
  String get themeVariantVibrant => '鮮明';

  @override
  String get themeVariantVibrantDesc => '提高主色飽和度，整體更醒目。';

  @override
  String get themeVariantExpressive => '表現';

  @override
  String get themeVariantExpressiveDesc => '會偏移主色相，風格更有個性。';

  @override
  String get themeVariantFidelity => '準確';

  @override
  String get themeVariantFidelityDesc => '盡量貼近所選主色的原始觀感。';

  @override
  String get themeVariantContent => '內容';

  @override
  String get themeVariantContentDesc => '容器顏色更貼近主色，強調層次。';

  @override
  String get themeVariantNeutral => '中性';

  @override
  String get themeVariantNeutralDesc => '接近灰階，適合更克制的介面。';

  @override
  String get themeVariantMonochrome => '黑白';

  @override
  String get themeVariantMonochromeDesc => '完全灰階，只保留明暗關係。';

  @override
  String get themeVariantRainbow => '彩虹';

  @override
  String get themeVariantRainbowDesc => '跳脫主色限制，整體更活潑。';

  @override
  String get appLogEmpty => '暫無錯誤日誌';

  @override
  String get appLogDisabledTitle => '日誌記錄已關閉';

  @override
  String appLogCopyFailed(String error) {
    return '複製失敗：$error';
  }

  @override
  String get appLogClearTitle => '清空錯誤日誌';

  @override
  String get appLogClearContent => '確定要刪除本地保存的錯誤日誌嗎？';

  @override
  String get appLogCleared => '錯誤日誌已清空';

  @override
  String get appLogSettingsTitle => '日誌設定';

  @override
  String get appLogRecordLogs => '記錄日誌';

  @override
  String get appLogLevel => '日誌級別';

  @override
  String get appLogLevelDebug => '調試';

  @override
  String get appLogLevelInfo => '資訊';

  @override
  String get appLogLevelWarning => '警告';

  @override
  String get appLogLevelError => '錯誤';

  @override
  String get appLogExportTooltip => '匯出日誌檔案';

  @override
  String get appLogExported => '日誌已匯出';

  @override
  String appLogExportFailed(String error) {
    return '匯出失敗：$error';
  }

  @override
  String get appLogClearLogsTooltip => '清空日誌';

  @override
  String get appLogCopyThisLogTooltip => '複製此日誌';

  @override
  String get appLogContextTitle => '上下文';

  @override
  String get appLogStackTitle => '堆疊';

  @override
  String get relativeTimeJustNow => '剛剛';

  @override
  String relativeTimeMinutesAgo(int minutes) {
    return '$minutes分鐘前';
  }

  @override
  String relativeTimeHoursAgo(int hours) {
    return '$hours小時前';
  }

  @override
  String relativeTimeDaysAgo(int days) {
    return '$days天前';
  }

  @override
  String relativeTimeMonthsAgo(int months) {
    return '$months個月前';
  }

  @override
  String relativeTimeYearsAgo(int years) {
    return '$years年前';
  }

  @override
  String get comicDetailCommentsUnavailable => '目前漫畫暫時無法查看評論';

  @override
  String get comicDetailAuthorUnavailable => '目前作者暫時無法查看作品';

  @override
  String get comicDetailThemeUnavailable => '目前主題暫時無法查看作品';

  @override
  String get comicDetailSelectUndownloadedChapters => '請選擇未下載的章節';

  @override
  String get comicDetailShare => '分享漫畫';

  @override
  String comicDetailShareContent(String name, String url) {
    return '《$name》 $url';
  }

  @override
  String sharedLinkDetected(String name) {
    return '檢測到分享的漫畫《$name》';
  }

  @override
  String get sharedLinkOpen => '打開';

  @override
  String comicDetailAddedToDownloadQueue(int count) {
    return '已加入下載佇列：$count 章';
  }

  @override
  String get comicDetailSelectedAlreadyDownloadedOrQueued => '所選章節已下載或已在佇列中';

  @override
  String comicDetailDownloadSelectedCount(int count) {
    return '下載$count話';
  }

  @override
  String get downloadSettingsTitle => '設定';

  @override
  String get downloadImageConcurrency => '並行執行緒數';

  @override
  String get downloadImageConcurrencyDesc => '並行設定過大有 IP 被限流或封禁的風險，後果自負';

  @override
  String get downloadChapterComments => '下載章節評論';

  @override
  String get comicDownloadSection => '漫畫下載設定';

  @override
  String get novelDownloadSection => '輕小說下載設定';

  @override
  String get novelDownloadDirectoryOverlap => '輕小說與漫畫下載目錄不能相同或互相包含';

  @override
  String novelDownloadMigrateConfirmContent(int count) {
    return '將把已下載的 $count 部輕小說移動到新目錄，遷移期間請勿退出應用。';
  }

  @override
  String get downloadSaveLocation => '儲存位置';

  @override
  String get downloadSaveLocationDefault => '應用內部目錄（預設）';

  @override
  String get downloadSaveLocationPickerTitle => '選擇下載儲存目錄';

  @override
  String get downloadSaveLocationPermissionDenied => '未授予儲存權限，無法自訂儲存目錄';

  @override
  String get downloadSaveLocationNotWritable => '所選目錄不可寫入，請更換其他目錄';

  @override
  String get downloadSaveLocationReset => '恢復預設目錄';

  @override
  String get downloadSaveLocationChanged => '儲存目錄已更新';

  @override
  String get downloadMigrateConfirmTitle => '遷移已有下載？';

  @override
  String downloadMigrateConfirmContent(int count) {
    return '將把已下載的 $count 部漫畫移動到新目錄，遷移期間請勿退出應用。';
  }

  @override
  String get downloadMigratingTitle => '正在遷移下載內容';

  @override
  String downloadMigratingProgress(int current, int total) {
    return '$current / $total';
  }

  @override
  String get downloadQueueBusy => '有下載任務進行中，請等待完成後再更改儲存目錄';

  @override
  String downloadSaveLocationFailed(String reason) {
    return '更改儲存目錄失敗：$reason';
  }

  @override
  String comicDetailSequentialDownloading(int count) {
    return '下載中 $count 章';
  }

  @override
  String comicDetailDownloadProgress(int completed, int total) {
    return '下載 $completed/$total';
  }

  @override
  String get comicDetailQueued => '排隊中';

  @override
  String get collectButton => '收藏';

  @override
  String get downloadQueueTab => '佇列';

  @override
  String get downloadQueueEmpty => '下載佇列為空';

  @override
  String get downloadQueueEmptyComicHint => '去漫畫詳情頁新增下載任務';

  @override
  String get downloadingStatus => '下載中';

  @override
  String get waitingStatus => '等待中';

  @override
  String get pausedStatus => '已暫停';

  @override
  String get novelDownloadCompleted => '已完成';

  @override
  String get novelDownloadPartial => '正文已下載，部分插圖缺失';

  @override
  String get novelDownloadFailed => '下載失敗';

  @override
  String get novelDownloadUnauthorized => '登入後重試';

  @override
  String get novelDownloadLocked => '內容受限';

  @override
  String get novelDownloadNeedsRepair => '檔案待修復';

  @override
  String novelDownloadDeleteConfirm(String volume) {
    return '確定刪除「$volume」的輕小說下載嗎？本機卷檔案也會刪除。';
  }

  @override
  String get downloadPauseButton => '暫停下載';

  @override
  String get downloadResumeButton => '繼續下載';

  @override
  String get downloadQueuePause => '暫停';

  @override
  String get downloadQueueResume => '繼續';

  @override
  String get downloadQueueDeleteTitle => '刪除下載任務';

  @override
  String downloadQueueDeleteContent(String chapter, int count) {
    return '確定刪除「$chapter」的下載任務嗎？已下載的 $count 頁檔案將一併刪除。';
  }

  @override
  String downloadQueueDeleteBatchTitle(int count) {
    return '刪除 $count 個下載任務';
  }

  @override
  String get downloadQueueDeleteSelectedConfirm => '所選下載任務及已儲存的相關檔案都會被刪除。';

  @override
  String get downloadQueueDeselectAll => '取消全選';

  @override
  String get downloadQueueDeleteSelected => '刪除所選';

  @override
  String downloadProgressCount(String percent, int completed, int total) {
    return '$percent% ($completed/$total)';
  }

  @override
  String get commentSettingsAiSummarySection => 'AI 總結';

  @override
  String downloadChapterPartialFailed(int count) {
    return '缺 $count 頁';
  }

  @override
  String downloadProgressPartial(
    String percent,
    int completed,
    int total,
    int failed,
  ) {
    return '$percent% ($completed/$total)，失敗 $failed';
  }

  @override
  String downloadBatchFailedCount(int count) {
    return '有 $count 章下載失敗（自動重試後仍未成功）';
  }

  @override
  String get downloadBatchRetryAll => '重試失敗章節';

  @override
  String downloadBatchRequeued(int count) {
    return '已重新加入下載佇列 $count 章';
  }

  @override
  String get commentSettingsBlacklistSection => '黑名單';

  @override
  String get commentSettingsBlacklistDesc => '長按評論可選擇「屏蔽用戶」，被屏蔽的評論將不再顯示。';

  @override
  String get commentSettingsClearBlacklist => '清空黑名單';

  @override
  String get commentSettingsAnonymousUser => '匿名用戶';

  @override
  String get commentSettingsRemoveFromBlacklist => '移出黑名單';

  @override
  String get commentSettingsBlockwordsSection => '屏蔽詞';

  @override
  String get commentSettingsBlockwordsDesc => '包含屏蔽詞的評論將被自動過濾，大小寫不敏感。';

  @override
  String get commentSettingsBlockwordsHint => '輸入屏蔽詞';

  @override
  String get commentSettingsClearBlockwords => '清空屏蔽詞';

  @override
  String get commentSettingsBlockGroupSpam => '屏蔽群號廣告';

  @override
  String get commentSettingsBlockGroupSpamDesc => '同時包含「群」和 8~12 位數字的評論將被自動過濾';

  @override
  String get readerImageLinksRefreshed => '圖片連結已重新整理';

  @override
  String refreshFailedWithError(String error) {
    return '重新整理失敗：$error';
  }

  @override
  String get readerLocalChapterNoRefresh => '本地章節無需重新整理';

  @override
  String readerChainChapterFailedDetail(String detail) {
    return '載入相鄰章節失敗：$detail';
  }

  @override
  String get readerNoPreviousChapter => '目前已無上一話';

  @override
  String get readerPreviousChapter => '上一章';

  @override
  String get readerPauseAutoScroll => '暫停自動滾動';

  @override
  String get readerAutoScrollWillResume => '自動滾動即將恢復';

  @override
  String get readerEnableAutoScroll => '開啟自動滾動';

  @override
  String get readerLoadingNextChapter => '正在載入下一話…';

  @override
  String get readerLoadingPrevChapter => '正在載入上一話…';

  @override
  String get readerScrollUpPrevChapter => '上滑載入上一話';

  @override
  String get readerRefresh => '重新整理本話';

  @override
  String get readerAlreadyFirstChapter => '夢開始的地方';

  @override
  String get readerContinuePageNextChapter => '繼續翻頁進入下一話';

  @override
  String get readerAlreadyLastChapter => '當前已無下一話';

  @override
  String get readerContinueScrollOrTapNextChapter => '繼續下滑或點擊按鈕進入下一話';

  @override
  String get readerImagePathCopied => '圖片路徑已複製';

  @override
  String get readerImageUrlCopied => '圖片連結已複製';

  @override
  String get readerLocalImageMissing => '本地圖片損壞或缺失';

  @override
  String get readerCopyImagePath => '複製圖片路徑';

  @override
  String readerImageRetrying(int attempt, int total) {
    return '載入失敗，正在重試 $attempt/$total';
  }

  @override
  String get readerReloadImage => '重新載入';

  @override
  String get readerCopyImageUrl => '複製圖片連結';

  @override
  String get readerSaveImage => '儲存圖片';

  @override
  String get readerImageSaved => '圖片已儲存到相簿';

  @override
  String readerSaveImageFailedDetail(String detail) {
    return '圖片儲存失敗：$detail';
  }

  @override
  String get readerSaveImagePermissionDenied => '沒有相簿寫入權限，儲存失敗';

  @override
  String get updateAlreadyLatest => '目前已是最新版本';

  @override
  String get updateNoPackageForPlatform => '目前平台暫無安裝包';

  @override
  String get updateOpenDownloadFailed => '無法開啟下載連結';

  @override
  String get updateViewNotes => '更新說明';

  @override
  String get updateNoReleaseNotes => '暫無更新說明';

  @override
  String get updateCurrentVersionNotes => '目前版本';

  @override
  String get updateCiBuildUnstable => 'CI 自動構建版本，不保證穩定性。';

  @override
  String get updateOpenReleasePage => '開啟發布頁';

  @override
  String updateOtherPackages(int count) {
    return '其他安裝包（$count）';
  }

  @override
  String get updateSkipVersion => '跳過此版本';

  @override
  String get updateDisableAutoCheck => '取消自動檢查更新';

  @override
  String updateDownloading(int percent) {
    return '下載中 $percent%';
  }

  @override
  String get updateDownloadFailed => '下載失敗，請稍後重試';

  @override
  String updateDownloadFailedDetail(String detail) {
    return '下載失敗：$detail';
  }

  @override
  String updateDownloadFallback(int count) {
    return '下載源切換中（第 $count 個備用源）';
  }

  @override
  String get updateInstallFailed => '無法啟動安裝，請改用瀏覽器下載';

  @override
  String updateInstallFailedDetail(String detail) {
    return '無法啟動安裝：$detail';
  }

  @override
  String get updateInstallPermissionNeeded => '需要「安裝未知應用」權限才能安裝更新';

  @override
  String get updateDownloadPreparing => '準備下載…';

  @override
  String get updateInstalling => '正在安裝…';

  @override
  String get updateCardChecking => '正在檢查更新…';

  @override
  String get updateCardFailed => '檢查更新失敗，點擊重試';

  @override
  String get updateManualDownload => '手動下載';

  @override
  String get updateUseMirror => '使用鏡像';

  @override
  String get totalRank => '總榜';

  @override
  String get maleAudience => '男生';

  @override
  String get femaleAudience => '女生';

  @override
  String noticeRefreshFailedDetail(String detail) {
    return '重新整理通知失敗：$detail';
  }

  @override
  String noticeReadFailedDetail(String detail) {
    return '讀取通知失敗：$detail';
  }

  @override
  String get noticeAllMarkedRead => '所有通知已標記為已讀';

  @override
  String get noticeMarkAllReadTooltip => '全部已讀';

  @override
  String get noticeRefreshTooltip => '重新整理通知';

  @override
  String get noticeEmptyTitle => '暫無通知';

  @override
  String get noticeExpiredTitle => '過期通知';

  @override
  String get noticePinnedNodeSemantics => '置頂通知節點';

  @override
  String get noticeNodeSemantics => '通知節點';

  @override
  String get noticeOpenLink => '開啟連結';

  @override
  String get noticeUnreadSemantics => '未讀通知';

  @override
  String get noticeExpiredBadge => '已過期';

  @override
  String get readerImageViewerSettingsTooltip => '檢視器設定';

  @override
  String get resetButton => '重置';

  @override
  String get readerRotateLeft => '向左旋轉';

  @override
  String get readerRotateRight => '向右旋轉';

  @override
  String get readerImageViewerSettingsTitle => '圖片檢視器設定';

  @override
  String get readerAutoRotateLandscape => '橫向圖片自動旋轉';

  @override
  String get readerAutoRotateLandscapeDesc => '打開寬圖時自動旋轉 90 度';

  @override
  String get readerRotationDirection => '旋轉方向';

  @override
  String get readerRotateLeftShort => '向左';

  @override
  String get readerRotateRightShort => '向右';

  @override
  String get alreadyCollectedLabel => '已收藏';

  @override
  String get downloadActionButton => '下載';

  @override
  String get downloadForegroundTitle => '正在下載漫畫';

  @override
  String get downloadForegroundChannel => '漫畫下載';

  @override
  String downloadForegroundBody(int active, int pending) {
    return '下載中 $active 章 · 等待 $pending 章';
  }

  @override
  String get downloadForegroundGenericTitle => '正在下載內容';

  @override
  String get downloadForegroundGenericChannel => '內容下載';

  @override
  String downloadForegroundGenericBody(int active, int pending) {
    return '下載中 $active 項 · 等待 $pending 項';
  }

  @override
  String downloadForegroundFiles(int done, int total) {
    return '檔案 $done/$total';
  }

  @override
  String downloadForegroundImages(int done, int total) {
    return '圖片 $done/$total';
  }

  @override
  String get backupTitle => '備份與同步';

  @override
  String get backupContent => '備份內容';

  @override
  String get backupCategorySettings => '應用程式設定';

  @override
  String get backupCategoryHistory => '閱讀歷史';

  @override
  String get backupCategoryAccount => '帳號資訊';

  @override
  String get backupEncryption => '備份檔案加密';

  @override
  String get backupEncryptedFormat => '備份檔案已加密';

  @override
  String get backupUnencryptedFormat => '備份檔案未加密';

  @override
  String get backupPassword => '備份密碼';

  @override
  String get backupPasswordNotSet => '未設定';

  @override
  String get backupPasswordRemembered => '已記住';

  @override
  String get backupPasswordSessionOnly => '已設定';

  @override
  String get backupPasswordExplanation => '請記好密碼，舊備份仍需使用原來的密碼。';

  @override
  String get backupConfirmPassword => '再次輸入密碼';

  @override
  String get backupPasswordMismatch => '兩次輸入的密碼不一致';

  @override
  String get backupRememberPassword => '記住密碼';

  @override
  String get backupDecryptPassword => '輸入此備份的密碼';

  @override
  String get backupLocal => '本機檔案';

  @override
  String get backupWebDav => 'WebDAV';

  @override
  String get backupSaveLocal => '匯出至檔案';

  @override
  String get backupImportLocal => '從檔案還原';

  @override
  String get backupPreview => '備份預覽';

  @override
  String backupCategorySize(int count, String bytes, String percent) {
    return '$count 項 · $bytes · $percent%';
  }

  @override
  String backupFinalSize(String size) {
    return '檔案大小：$size';
  }

  @override
  String get backupSensitiveWarningTitle => '備份檔案未加密？';

  @override
  String get backupSensitiveWarning =>
      '這份備份包含帳號或 AI 連線資訊，拿到檔案的人和伺服器管理員都能讀取其中的帳號和金鑰。仍要繼續嗎？';

  @override
  String get backupAcceptRisk => '仍然繼續';

  @override
  String get backupRestoreTitle => '選擇還原內容';

  @override
  String get backupRestoreWarning => '將覆蓋所選內容，其他資料保持不變。';

  @override
  String backupCategoryCountSize(int count, String bytes) {
    return '$count 項 · $bytes';
  }

  @override
  String backupLegacyWarning(int count) {
    return '已略過 $count 項不適用的資料。';
  }

  @override
  String get backupRestore => '還原';

  @override
  String get backupRestored => '還原完成';

  @override
  String get backupSaved => '備份檔案已儲存';

  @override
  String get backupUploaded => '備份已上傳';

  @override
  String get backupDeleted => '遠端備份已刪除';

  @override
  String get backupSelectFiles => '多選';

  @override
  String backupSelectedCount(int count) {
    return '已選 $count 份';
  }

  @override
  String backupDeleteSelectedWarning(int count) {
    return '確定刪除選取的 $count 份遠端備份？刪除後無法復原。';
  }

  @override
  String get backupRetentionTitle => '備份數量上限';

  @override
  String get backupRetentionUnlimited => '不限';

  @override
  String backupRetentionCount(int count) {
    return '$count 份';
  }

  @override
  String get backupRetentionHint => '上傳成功後，若超過上限，自動刪除最舊的遠端備份。';

  @override
  String get backupRetentionInvalid => '請輸入正整數';

  @override
  String backupRetentionFailed(String reason) {
    return '新備份已上傳，舊備份未清理完：$reason';
  }

  @override
  String get backupWebDavConfiguration => '連線設定';

  @override
  String get backupWebDavServer => '伺服器位址';

  @override
  String get backupWebDavServerRequired => '請填寫伺服器位址';

  @override
  String get backupWebDavPresetTitle => '常用伺服器';

  @override
  String get backupWebDavPresetJianguoyun => '堅果雲';

  @override
  String get backupWebDavDirectory => '備份資料夾（選填）';

  @override
  String get backupWebDavDirectoryHint => '留空則儲存到伺服器根目錄';

  @override
  String get backupWebDavUsername => '使用者名稱';

  @override
  String get backupWebDavUsernameRequired => '請填寫使用者名稱';

  @override
  String get backupWebDavPassword => '密碼';

  @override
  String get backupWebDavPasswordRequired => '請填寫密碼';

  @override
  String get backupWebDavNotConfigured => '未設定伺服器';

  @override
  String get backupWebDavDisabledHint => '開啟後可設定伺服器、定時備份與遠端備份清單。';

  @override
  String get backupWebDavDisabledHintSaved => '已關閉：不會上傳備份，已儲存的連線資訊仍會保留。';

  @override
  String get backupWebDavCleared => '連線設定已清除';

  @override
  String get backupSchedule => '定時備份';

  @override
  String get backupSchedulePasswordRequired => '請先設定備份密碼';

  @override
  String get backupScheduleInterval => '備份間隔';

  @override
  String get backupScheduleMinutes => '分鐘';

  @override
  String get backupScheduleHours => '小時';

  @override
  String get backupScheduleDays => '天';

  @override
  String get backupTestConnection => '測試';

  @override
  String get backupTestSucceeded => '連線正常';

  @override
  String get backupUpload => '上傳';

  @override
  String get backupNoRemoteFiles => '暫無備份';

  @override
  String get backupRemoteFilesHint => '重新整理以查看備份';

  @override
  String get backupDeleteTitle => '刪除遠端備份？';

  @override
  String backupDeleteWarning(String name) {
    return '確定刪除「$name」？刪除後無法找回。';
  }

  @override
  String get backupHttpWarningTitle => '繼續使用此位址？';

  @override
  String get backupHttpWarning => '此連線無法保護你的帳號和密碼，仍要繼續嗎？';

  @override
  String get backupReading => '正在讀取…';

  @override
  String get backupCompressing => '正在準備備份…';

  @override
  String get backupEncrypting => '正在加密備份…';

  @override
  String get backupDecoding => '正在讀取備份…';

  @override
  String get backupTesting => '正在測試連線…';

  @override
  String get backupListing => '正在讀取備份清單…';

  @override
  String get backupUploading => '正在上傳…';

  @override
  String get backupDownloading => '正在下載…';

  @override
  String get backupRestoring => '正在還原，請勿關閉應用程式…';

  @override
  String get backupDeleting => '正在刪除…';

  @override
  String get backupCancelling => '正在取消…';

  @override
  String get backupCancelled => '操作已取消';

  @override
  String get backupTooLarge => '備份檔案不得超過 16 MiB，解壓內容不得超過 64 MiB。';

  @override
  String get backupPasswordRequired => '請輸入備份密碼';

  @override
  String get backupAuthenticationFailed => '密碼不正確，或檔案已損壞。';

  @override
  String get backupInvalidEncryptionParameters => '無法讀取這份備份，請檢查檔案是否完整。';

  @override
  String get backupSelectCategory => '請選擇要備份或還原的內容';

  @override
  String get backupBusy => '已有備份操作正在進行';

  @override
  String get backupWriteFailed => '還原失敗，已回復原有資料。請檢查可用空間後重試。';

  @override
  String get backupRecoveryRequired => '資料還原尚未完成。請解鎖裝置、檢查可用空間後重試。';

  @override
  String get backupRecoveryTitle => '回復本機資料';

  @override
  String backupOperationFailedDetail(String detail) {
    return '操作失敗：$detail';
  }

  @override
  String get backupWebDavInvalidConfig => '請檢查伺服器位址、使用者名稱和資料夾路徑。';

  @override
  String get backupWebDavAuthentication => '登入失敗，請檢查使用者名稱和密碼。';

  @override
  String get backupWebDavForbidden => '沒有操作權限，請檢查伺服器設定。';

  @override
  String get backupWebDavNotFound => '找不到備份，請重新整理後重試。';

  @override
  String get backupWebDavMoveUnsupported => '此伺服器暫不支援備份上傳，請更換伺服器。';

  @override
  String get backupWebDavMethodUnsupported => '此位址無法用於備份，請檢查伺服器設定。';

  @override
  String get backupWebDavRedirectRefused => '連線位址已變更，請填寫新的伺服器位址。';

  @override
  String get backupWebDavUnsafePath => '無法存取這份備份，請檢查資料夾設定。';

  @override
  String get backupWebDavInvalidResponse => '無法讀取伺服器上的備份，請檢查連線設定。';

  @override
  String get backupWebDavConnection => '無法連線伺服器，請檢查網路和連線設定。';

  @override
  String get backupWebDavTimeout => '連線逾時，請重試。';

  @override
  String get backupWebDavConflict => '無法儲存至此資料夾，原有備份未被覆蓋。';

  @override
  String get backupPreviewContents => '內容占比（壓縮前）';

  @override
  String get backupEmptyCategory => '沒有內容，還原後將清空';

  @override
  String get novelBookshelf => '小說書架';

  @override
  String get novelSearchHint => '搜尋輕小說';

  @override
  String get novelSearchEmpty => '沒有找到相關輕小說，換個關鍵字試試';

  @override
  String get novelSearchFailed => '搜尋失敗，請重試';

  @override
  String get continueReadingComic => '繼續閱讀漫畫';

  @override
  String get continueReadingNovel => '繼續閱讀輕小說';

  @override
  String get novelHistory => '閱讀記錄';

  @override
  String get novelCopyLoginRequired => '登入拷貝帳戶後查看書架、收藏';

  @override
  String get novelCopyLogin => '登入拷貝帳戶';

  @override
  String get novelContinueReading => '繼續閱讀';

  @override
  String get novelStartReading => '開始閱讀';

  @override
  String get novelEmptyBooks => '暫無書籍，試試其他題材';

  @override
  String get novelLoadMoreFailed => '載入失敗，點擊重試';

  @override
  String get novelLoadFailed => '書籍載入失敗';

  @override
  String get novelThemesFailed => '題材載入失敗';

  @override
  String get novelNoVolumes => '暫無可閱讀的分卷';

  @override
  String get novelVolumesFailed => '目錄載入失敗';

  @override
  String get novelLocalTitle => '輕小說本機';

  @override
  String get novelNoLocalTitle => '還沒有本機輕小說';

  @override
  String get novelNoLocalSubtitle => '去輕小說詳情頁下載分卷後，這裡會顯示離線內容';

  @override
  String get novelDeleteLocalTitle => '刪除本機輕小說';

  @override
  String novelDeleteLocalContent(int count) {
    return '確定刪除選中的 $count 部本機輕小說嗎？已下載分卷和封面都會被刪除。';
  }

  @override
  String novelLocalVolumesTitle(int count) {
    return '本機分卷 ($count)';
  }

  @override
  String get novelDeleteLocalVolumesTitle => '刪除本機分卷';

  @override
  String novelDeleteLocalVolumesContent(int count) {
    return '確定刪除選中的 $count 卷嗎？對應的正文與插圖都會被刪除。';
  }

  @override
  String novelDeletedVolumesToast(int count) {
    return '已刪除 $count 卷';
  }

  @override
  String get novelManageVolumes => '管理分卷';

  @override
  String get novelVolumeUnit => '卷';

  @override
  String get novelDeleteToastSuffix => ' 部本機輕小說';

  @override
  String get novelNoBrief => '暫無簡介';

  @override
  String get novelUncollect => '取消收藏';

  @override
  String novelCollectFailedDetail(String detail) {
    return '收藏操作失敗：$detail';
  }

  @override
  String novelDownloadEnqueueFailed(String detail) {
    return '加入下載失敗：$detail';
  }

  @override
  String get novelQueryFailed => '閱讀與收藏狀態載入失敗';

  @override
  String get novelEmptyShelf => '書架還是空的，去發現喜歡的小說吧';

  @override
  String get novelEmptyHistory => '開始閱讀後，進度會儲存在這裡';

  @override
  String get novelHistoryFailed => '閱讀記錄載入失敗';

  @override
  String get novelClearHistory => '清空閱讀記錄';

  @override
  String get novelRemoveHistory => '移除閱讀記錄';

  @override
  String novelHistoryDeleteFailedDetail(String detail) {
    return '移除失敗：$detail';
  }

  @override
  String get novelBookDetails => '查看詳情';

  @override
  String get novelNoComments => '暫無評論';

  @override
  String get novelCommentsFailed => '評論載入失敗';

  @override
  String get novelCommentsClosed => '本書已關閉評論';

  @override
  String get novelWriteComment => '寫下你的評論';

  @override
  String get novelPostComment => '發表評論';

  @override
  String get novelCommentPosted => '評論已發表';

  @override
  String get novelCommentFailed => '發表失敗，內容已保留，請重試';

  @override
  String get novelReply => '回覆';

  @override
  String get novelReplyTitle => '評論回覆';

  @override
  String novelCommentExpandReplies(Object count) {
    return '展開 $count 條回覆';
  }

  @override
  String novelCommentLoadMoreReplies(Object loaded, Object total) {
    return '載入更多回覆 ($loaded/$total)';
  }

  @override
  String novelCommentReplyTitle(Object userName) {
    return '回覆 $userName';
  }

  @override
  String novelCommentReplyHint(Object userName) {
    return '回覆 $userName…';
  }

  @override
  String get novelSerializing => '連載中';

  @override
  String get novelReaderTitle => '輕小說閱讀器';

  @override
  String get novelReaderBack => '返回';

  @override
  String get novelReaderShowToolbar => '展開工具列';

  @override
  String get novelReaderCatalog => '總目錄';

  @override
  String get novelReaderVolume => '卷冊';

  @override
  String novelReaderVolumesRetryDetail(String detail) {
    return '卷冊載入失敗：$detail（點擊重試）';
  }

  @override
  String get novelReaderPrevious => '上一卷';

  @override
  String get novelReaderNext => '下一卷';

  @override
  String get novelReaderRealisticPageTurn => '仿真翻頁';

  @override
  String get novelReaderTypography => '排版';

  @override
  String get novelReaderFontSize => '字級';

  @override
  String get novelReaderLineHeight => '行距';

  @override
  String get novelReaderParagraphSpacing => '段距';

  @override
  String get novelReaderContentWidth => '正文寬度';

  @override
  String get novelReaderTheme => '閱讀主題';

  @override
  String get novelReaderFontFamily => '正文字型';

  @override
  String get novelReaderFontFollowApp => '跟隨應用程式字型';

  @override
  String novelReaderFontUnavailable(String name) {
    return '$name（不可用）';
  }

  @override
  String get novelReaderThemePaper => '紙張';

  @override
  String get novelReaderThemeDark => '夜間';

  @override
  String get novelReaderThemeWhite => '白底';

  @override
  String get novelReaderThemeGreen => '護眼綠';

  @override
  String get novelReaderThemeGray => '灰';

  @override
  String get novelReaderThemeCustom => '自訂主題';

  @override
  String get novelReaderThemeLightMode => '淺色模式';

  @override
  String get novelReaderThemeDarkMode => '深色模式';

  @override
  String get novelReaderThemeAdd => '新增配色方案';

  @override
  String get novelReaderThemeNameTitle => '方案名稱';

  @override
  String novelReaderThemeEditTitle(String name) {
    return '編輯「$name」';
  }

  @override
  String get novelReaderThemeEdit => '編輯方案';

  @override
  String get novelReaderThemeDeleteTitle => '刪除配色方案';

  @override
  String novelReaderThemeDeleteContent(String name) {
    return '確定刪除「$name」？綁定它的模式會回退到預設方案。';
  }

  @override
  String get novelReaderBackgroundColor => '背景顏色';

  @override
  String get novelReaderTextColor => '文字顏色';

  @override
  String get novelReaderPreviewText => '夜色溫柔，街燈次第亮起，故事從這一頁開始。';

  @override
  String get novelReaderColorScheme => '配色方案';

  @override
  String get novelReaderDialogueStyle => '對白樣式';

  @override
  String get novelReaderDialogueAutomatic => '自動適配';

  @override
  String get novelReaderDialogueFollowBody => '跟隨正文';

  @override
  String get novelReaderDialogueCustom => '自選顏色';

  @override
  String get novelReaderDialogueWeight => '字重';

  @override
  String get novelReaderDialogueMedium => '中等';

  @override
  String get novelReaderDialogueBold => '加粗';

  @override
  String get novelReaderDialogueBackground => '對白底色';

  @override
  String get novelReaderDialogueBackgroundStrength => '底色強度';

  @override
  String get novelReaderDialogueLowContrast => '對白與背景對比度較低';

  @override
  String get novelReaderDialoguePreviewText =>
      '夜色溫柔，她翻開書頁，窗外的風輕輕吹動簾角。\n「故事裡還有『未說完的話』，我們繼續吧。」\n街燈亮起，遠處傳來列車經過的聲音，像一段熟悉的旋律。\n『等到天亮，我們就一起出發。』\n「如果路上迷失方向，\n就記住窗邊這盞燈，我會在這裡等你回來。」\n她合上書，笑著望向窗外。她說：「這一句尚未結束……';

  @override
  String get novelReaderKeepScreenOn => '閱讀時螢幕常亮';

  @override
  String get novelReaderIgnoreBlankParagraphs => '隱藏空白段落';

  @override
  String get novelReaderIgnoreBlankParagraphsDenseHint => '可以適當增大段距以免文字過於密集';

  @override
  String get novelReaderFocusMode => '專注模式';

  @override
  String get novelReaderFocusKeepStatusVisible => '不遮擋狀態元件';

  @override
  String get novelReaderFocusTopBound => '上邊界';

  @override
  String get novelReaderFocusBottomBound => '下邊界';

  @override
  String get novelReaderFocusOpacity => '遮罩濃度';

  @override
  String get novelReaderIllustration => '插圖';

  @override
  String get novelReaderImageFailed => '插圖載入失敗';

  @override
  String get novelReaderEmptyChapter => '本章節暫無正文';

  @override
  String get novelReaderEmptyVolume => '本卷暫無可閱讀的正文';

  @override
  String get novelReaderLoadFailed => '正文載入失敗，請重試或開啟本機快取';

  @override
  String get novelReaderLocked => '本卷暫不可存取，請確認拷貝帳號的閱讀權限';

  @override
  String get novelReaderLoginRequired => '請登入拷貝帳號後重試';

  @override
  String get novelReaderCopyLogin => '登入拷貝帳號';

  @override
  String get novelReaderOpenCache => '開啟本機快取';

  @override
  String get novelReaderNoCache => '本卷沒有可用的本機快取';

  @override
  String novelReaderUnnamedChapter(int number) {
    return '章節 $number';
  }

  @override
  String get copyAccountIndependentHint => '僅用於拷貝輕小說。登入、切換或登出此帳號都不會改變目前主帳號。';

  @override
  String get copyAccountStorageFailed => '無法儲存拷貝帳號，請稍後重試；原帳號保持不變。';

  @override
  String get copyAccountLoginSuperseded => '帳號狀態已改變，本次登入已取消，請重試。';

  @override
  String get accountCenterTitle => '帳號中心';

  @override
  String get accountCenterActiveLabel => '使用中的帳號';

  @override
  String get accountCenterSavedLabel => '登入過的帳號';

  @override
  String get accountCenterComicAccount => '漫畫帳號';

  @override
  String get accountCenterNovelAccount => '輕小說帳號';

  @override
  String get accountCenterNovelCopyOnlyHint => '輕小說僅支援使用拷貝帳號';

  @override
  String get accountCenterNotLoggedIn => '未登入';

  @override
  String get accountProfileMissing => '已登入（未取得資料）';

  @override
  String accountCenterRemoveConfirm(String name) {
    return '確定移除「$name」嗎？僅刪除本機儲存的登入狀態。';
  }

  @override
  String accountCenterNovelBoundToast(String name) {
    return '輕小說已切換到 $name';
  }

  @override
  String get accountViewTitle => '檢視帳號';

  @override
  String get accountViewPasswordUnavailable => '未儲存密碼（該帳號未勾選「記住帳號」或使用權杖登入）';

  @override
  String get readerPageLayout => '頁面佈局';

  @override
  String get readerPageLayoutSingle => '單頁';

  @override
  String get readerPageLayoutDouble => '雙頁';

  @override
  String get readerPageLayoutAuto => '自動';

  @override
  String get readerPageLayoutHintSingle => '目前使用單頁';

  @override
  String get readerPageLayoutHintDoubleActive => '目前使用雙頁';

  @override
  String get readerPageLayoutHintDoubleWaiting => '橫螢幕時自動切換為雙頁';

  @override
  String get readerPageLayoutHintAutoActive => '目前使用雙頁 · 隨螢幕寬度自動切換';

  @override
  String get readerPageLayoutHintAutoWaiting => '大螢幕橫向時自動顯示雙頁';

  @override
  String get readerFirstPageSingle => '每章首張單頁';

  @override
  String get readerFirstPageSingleDesc => '將每章第 1 頁（封面／扉頁）單獨顯示，不與第 2 頁拼接';

  @override
  String get readerQuickPairingTooltip => '錯位拼頁糾偏';

  @override
  String get readerQuickPairingAdjusted => '已調整目前拼頁配對';

  @override
  String get readerQuickPairingRestored => '已恢復目前預設拼頁';

  @override
  String get readerQualitySection => '畫質增強';

  @override
  String get readerQualitySummaryOff => '已關閉';

  @override
  String readerQualitySummarySharpness(int percent) {
    return '銳化 $percent%';
  }

  @override
  String readerQualitySummaryRestore(String mode, String level) {
    return '$mode · $level';
  }

  @override
  String get readerQualityLiveAdjustHint => '點擊進入即時放大預覽與調節';

  @override
  String get readerQualityCompareBefore => '檢視原圖';

  @override
  String get readerQualityCompareAfter => '檢視增強後';

  @override
  String get readerQualityComparingOriginal => '目前顯示原圖（對比模式）';

  @override
  String get readerRestoreModeOff => '關';

  @override
  String get readerRestoreModeRestore => 'Restore';

  @override
  String get readerRestoreModeSoft => 'RestoreSoft';

  @override
  String get readerRestoreLevelLabel => '模型檔位';

  @override
  String get readerRestoreStatusOriginal => '原圖';

  @override
  String get readerRestoreStatusWaiting => '等待原圖載入';

  @override
  String get readerRestoreStatusProcessing => '修復中，先顯示原圖';

  @override
  String get readerRestoreStatusTooLarge => '圖片解析度超出處理上限，顯示原圖';

  @override
  String get readerRestoreStatusUnavailable => '目前裝置不支援 Vulkan 修復，顯示原圖';

  @override
  String get readerRestoreStatusFailed => '修復失敗，顯示原圖';

  @override
  String get readerSharpenTitle => '邊緣銳化';

  @override
  String get readerSharpenStrength => '銳化強度';

  @override
  String get readerSharpenReset => '恢復預設';

  @override
  String get readerSharpenPausedByRestore => '畫質修復開啟時自動暫停銳化';

  @override
  String get readerSharpenUnavailable => '目前算繪環境不支援銳化，顯示原圖';

  @override
  String get readerSharpenTooLarge => '圖片尺寸超出銳化上限，顯示原圖';

  @override
  String get readerOpenImageViewer => '圖片檢視器';

  @override
  String get readerDoubleTapImageViewer => '雙擊開啟圖片檢視器';

  @override
  String get readerDoubleTapImageViewerDesc => '關閉後可避免翻頁或預覽畫質時誤觸，仍可從頂部工具列開啟';

  @override
  String get readerPickSpreadPageForViewer => '選擇要檢視的頁面';

  @override
  String readerSpreadLeftPage(int page) {
    return '左頁 · 第 $page 頁';
  }

  @override
  String readerSpreadRightPage(int page) {
    return '右頁 · 第 $page 頁';
  }

  @override
  String get readerChapterEndCompleted => '本話已讀完';

  @override
  String get readerContinuePageBackToCatalog => '繼續翻頁返回目錄';

  @override
  String get readerAiSrTitle => 'AI 精修 2×（ncnn）';

  @override
  String get readerAiSrManageModels => '模型管理';

  @override
  String get readerAiSrNoModelSelected => '未選擇模型';

  @override
  String get readerAiSrSelectOrDownloadHint => '請先點擊「模型管理」下載或匯入 ncnn 超分模型';

  @override
  String get readerAiSrPausedHint => '已由 AI 精修 2× 接管，目前層已暫停';

  @override
  String get readerAiSrStatusProcessing => 'AI 精修處理中…';

  @override
  String get readerAiSrStatusUnavailable => '目前裝置不支援 AI 精修，顯示原圖';

  @override
  String get readerAiSrStatusFailed => 'AI 精修失敗，顯示原圖';

  @override
  String get readerOfflineEnhanceTitle => '離線快速增強（Vulkan）';

  @override
  String get readerOfflineScale1x => '1× 修復';

  @override
  String get readerOfflineScale2x => '2× 超分';

  @override
  String get readerFastUpscaleModelLabel => '2× 模型';

  @override
  String get readerFastUpscaleArtcnnDn => 'ArtCNN 降噪';

  @override
  String get readerFastUpscaleArtcnn => 'ArtCNN 原味';

  @override
  String get readerFastUpscaleAnime4kM => 'Anime4K M';

  @override
  String get readerFastUpscaleAnime4kL => 'Anime4K L';

  @override
  String get readerRestoreStatusSkippedHighRes =>
      '目前圖已高清（短邊 ≥ 1200px），已略過 2× 超分';

  @override
  String get readerSrOnlyLowResTitle => '僅對低清圖啟用 2×';

  @override
  String get readerSrOnlyLowResDesc => '短邊小於 1200px 時才執行 2× 超分，高清原圖自動略過省電';

  @override
  String get readerSrPrefetchNextTitle => '背景預熱下一頁';

  @override
  String get readerSrPrefetchNextDesc => '目前頁增強完成後自動預先計算下一頁，翻頁更順暢';

  @override
  String get readerSrModelsSheetTitle => 'AI 超分模型管理';

  @override
  String get readerSrModelsSheetDesc => '按需下載並校驗 SHA-256，自動遵循更新鏡像源設定';

  @override
  String get readerSrModelUse => '啟用';

  @override
  String get readerSrModelInUse => '已啟用';

  @override
  String readerSrModelDeleteConfirm(String name) {
    return '確定刪除已下載的模型「$name」嗎？';
  }

  @override
  String readerSrModelDownloadedToast(String name) {
    return '已下載並啟用 $name';
  }

  @override
  String readerSrModelDownloadFailedToast(String error) {
    return '模型下載失敗：$error';
  }

  @override
  String get readerSrModelImportCustom => '匯入本機 ncnn 模型（.param + .bin）';

  @override
  String get readerSrModelImportPickParam => '請選擇 ncnn .param 檔案';

  @override
  String get readerSrModelImportPickBin => '請選擇對應的 .bin 權重檔案';

  @override
  String readerSrModelImportedToast(String name) {
    return '已匯入並啟用自訂模型 $name';
  }

  @override
  String readerSrModelImportFailedToast(String error) {
    return '匯入模型失敗：$error';
  }

  @override
  String get readerViewerEnhancedBadge => '增強';

  @override
  String get readerViewerSavedEnhancedToast => '已儲存增強後的高清圖片到相簿';

  @override
  String get cacheSrModelSection => 'AI 超分模型';

  @override
  String get cacheSrModelLabel => '已下載的 AI 超分模型';

  @override
  String get cacheSrModelDesc => '本機儲存的 ncnn 超解析度模型檔案，刪除後可隨時重新下載';

  @override
  String cacheSrModelDataTarget(int count, String size) {
    return '$count 個 AI 模型 ($size)';
  }

  @override
  String get cacheClearSrModelTitle => '刪除 AI 超分模型';

  @override
  String cacheClearSrModelContent(int count, String size) {
    return '確定刪除全部 $count 個本機 AI 超分模型（共 $size）嗎？刪除後將自動關閉 AI 精修。';
  }

  @override
  String get cacheSrModelClearedToast => '已刪除全部 AI 超分模型';

  @override
  String get readerSettingsComicTab => '漫畫閱讀';

  @override
  String get readerSettingsNovelTab => '輕小說閱讀';

  @override
  String get readerSettingsLivePreviewHint =>
      '部分依賴即時畫面的參數（遮罩亮度拖動、畫質原圖即時對比）進入閱讀器後可即時預覽';

  @override
  String get cacheOverviewTitle => '儲存佔用概覽';

  @override
  String get cacheRegenerableLabel => '安全可再生快取';

  @override
  String get cacheModelsAndFontsLabel => '模型與字型';

  @override
  String get cacheOfflineDownloadsLabel => '離線下載（唯讀）';

  @override
  String get cacheOpenDownloadCenter => '前往下載中心';

  @override
  String get cacheLocalPrefsAndHistoryLabel => '偏好與歷史資料';

  @override
  String get cacheSafeCleanButton => '一鍵清理可再生快取';

  @override
  String get cacheSafeCleanConfirmTitle => '清理安全可再生快取';

  @override
  String cacheSafeCleanDoneToast(String size) {
    return '已清理安全可再生快取（釋放 $size）';
  }

  @override
  String get cacheSafeCleanNothingToast => '目前沒有可清理的可再生快取';

  @override
  String get cacheSrDiskSection => '持久化超分快取';

  @override
  String get cacheSrDiskLimitLabel => '快取容量上限';

  @override
  String get cacheSrDiskEmpty => '暫無持久化超分快取';

  @override
  String get cacheSrDiskClearAll => '清空超分快取';

  @override
  String get cacheSrDiskClearedToast => '已清理持久化超分快取';

  @override
  String get cacheOtherTempSection => '其他暫存與診斷快取';

  @override
  String get cacheLegacySrLabel => '舊版超分暫存殘留';

  @override
  String get cacheNcnnShaderLabel => 'ncnn Vulkan 著色器快取';

  @override
  String get cacheAppLogsLabel => '本機診斷日誌';

  @override
  String get cacheUpdateApkLabel => '更新安裝包暫存檔案';

  @override
  String get cacheKvSearchHint => '搜尋鍵名或值…';

  @override
  String get cacheKvSortByName => '按名稱';

  @override
  String get cacheKvSortBySize => '按體積';

  @override
  String cacheSingleFontDeletedToast(String name) {
    return '已刪除字型「$name」';
  }

  @override
  String cacheSingleSrModelDeletedToast(String name) {
    return '已刪除 AI 模型「$name」';
  }

  @override
  String get markAllUpdatesSeen => '全部已看';

  @override
  String get offlineTransferTitle => '離線資源包匯入/匯出';

  @override
  String get offlineTransferProfileSubtitle => '跨裝置互傳離線原圖與超分成果 (.kirapack)';

  @override
  String get readerChapterEndActionTitle => '章末接續方式';

  @override
  String get readerChapterEndActionInlineComments => '接上評論區';

  @override
  String get readerChapterEndActionNextChapter => '直接下一話';

  @override
  String get readerChapterEndActionEndPage => '章末過渡頁';

  @override
  String get readerChapterEndActionDescInlineComments =>
      '看完本章後在末尾直接展開本章評論區，看完可繼續翻/滑進入下一話';

  @override
  String get readerChapterEndActionDescNextChapter =>
      '跳過章末頁與評論區，看完最後一頁直接無縫進入下一話';

  @override
  String get readerChapterEndActionDescEndPage => '在每話末尾顯示目錄、評論與下一話操作過渡頁';

  @override
  String get readerInlineCommentsTitle => '本章評論';

  @override
  String get readerInlineCommentsScrollNext => '繼續下滑進入下一話';

  @override
  String get readerInlineCommentsWrite => '寫評論';

  @override
  String get readerInlineCommentsOpenFull => '完整評論';

  @override
  String readerInlineCommentsExpandMore(int shown, int total) {
    return '載入更多評論（已顯示 $shown/$total）';
  }

  @override
  String get bookshelfSearchHint => '搜尋書架（書名 / 作者 / 簡繁）…';

  @override
  String get bookshelfFilterDownloaded => '已下載';

  @override
  String bookshelfCheckingUpdatesProgress(int loaded, int total) {
    return '正在檢查更多收藏（$loaded/$total）…';
  }

  @override
  String get bookshelfSearchEmpty => '沒有符合條件的收藏漫畫';

  @override
  String get bookshelfFilterEmpty => '目前篩選下暫無漫畫';

  @override
  String get bookshelfUnreadLabel => '未讀';

  @override
  String bookshelfReadProgress(String chapter) {
    return '看到 $chapter';
  }

  @override
  String bookshelfLatestChapter(String chapter) {
    return '最新 $chapter';
  }

  @override
  String bookshelfDownloadedChaptersTag(int count) {
    return '離線 $count 話';
  }

  @override
  String get bookshelfViewGrid3 => '標準網格（3欄）';

  @override
  String get bookshelfViewGrid4 => '緊湊網格（4欄）';

  @override
  String get bookshelfViewList => '詳細列表';

  @override
  String get bookshelfSwitchViewTooltip => '切換檢視';

  @override
  String get bookshelfPinUpdatesTitle => '有更新優先置頂';

  @override
  String get bookshelfPinUpdatesDesc => '在全部書架中也把有更新的作品排在最前';

  @override
  String get bookshelfMoreActionsTooltip => '更多操作';

  @override
  String get bookshelfResyncAll => '重新同步全部書架';

  @override
  String get bookshelfMarkAllSeenTitle => '確認全部已看';

  @override
  String bookshelfMarkAllSeenConfirm(int count) {
    return '將把目前 $count 部有更新的漫畫全部消除紅標，確定繼續嗎？';
  }

  @override
  String bookshelfMarkAllSeenConfirmSyncing(int loaded, int total, int count) {
    return '書架仍在同步（$loaded/$total），目前將消除已發現的 $count 部漫畫更新紅標，確定繼續嗎？';
  }

  @override
  String get readerComicDetail => '漫畫詳情';

  @override
  String get readerContentsEmpty => '暫無章節';

  @override
  String get readerContentsDefaultGroup => '預設';

  @override
  String readerContentsChapterCount(int count) {
    return '共 $count 話';
  }

  @override
  String get readerContentsOfflineHint => '目前離線，僅顯示已下載章節';

  @override
  String get favoriteImagesTitle => '圖片收藏';

  @override
  String favoriteImagesSubtitleCount(int count, String size) {
    return '$count 張 · $size';
  }

  @override
  String get favoriteImagesEmptyTitle => '還沒有收藏的圖片';

  @override
  String get favoriteImagesEmptySubtitle =>
      '看漫畫或輕小說插圖時，點擊頂欄或大圖檢視器中的愛心即可永久儲存到這裡';

  @override
  String get favoriteImagesSearchHint => '搜尋作品、章節或備註';

  @override
  String get favoriteImagesSearchEmpty => '沒有找到符合的圖片';

  @override
  String get favoriteImagesFilterByWork => '按作品';

  @override
  String get favoriteImagesViewMasonry => '切換為瀑布流';

  @override
  String get favoriteImagesViewGrid => '切換為網格';

  @override
  String get favoriteImagesSortNewest => '最新收藏優先';

  @override
  String get favoriteImagesSortOldest => '最早收藏優先';

  @override
  String get favoriteImagesSortWork => '按作品名稱';

  @override
  String get favoriteImagesMultiSelect => '批次管理';

  @override
  String favoriteImagesSelectedCount(int count) {
    return '已選 $count 張';
  }

  @override
  String get favoriteImagesNewAlbum => '新增畫冊';

  @override
  String get favoriteImagesRenameAlbum => '重新命名畫冊';

  @override
  String get favoriteImagesDeleteAlbum => '刪除畫冊';

  @override
  String get favoriteImagesAlbumNameHint => '輸入畫冊名稱（如神分鏡、桌布）';

  @override
  String get favoriteImagesAlbumNameEmpty => '畫冊名稱不能為空';

  @override
  String get favoriteImagesAlbumDuplicate => '已存在同名畫冊';

  @override
  String favoriteImagesAlbumCreated(String name) {
    return '已建立畫冊「$name」';
  }

  @override
  String get favoriteImagesAlbumRenamed => '畫冊已重新命名';

  @override
  String get favoriteImagesAlbumDeleted => '畫冊已刪除';

  @override
  String favoriteImagesDeleteAlbumConfirm(String name) {
    return '確定刪除畫冊「$name」嗎？只會解除畫冊分類，不會刪除裡面的圖片。';
  }

  @override
  String get favoriteImagesManageAlbums => '加入畫冊';

  @override
  String get favoriteImagesAlbumsUpdated => '已更新所屬畫冊';

  @override
  String favoriteImagesAlbumsAddedCount(int count) {
    return '已將 $count 張圖片加入所選畫冊';
  }

  @override
  String get favoriteImagesNoAlbumsHint => '還沒有自訂畫冊，點擊下方新增一個吧';

  @override
  String get favoriteImagesAlbumEmpty => '這個畫冊還沒有圖片';

  @override
  String favoriteImagesWorkCount(int count) {
    return '$count 張';
  }

  @override
  String get favoriteImagesBackToAllWorks => '全部作品';

  @override
  String get favoriteImagesEditNote => '編輯備註';

  @override
  String get favoriteImagesNoteHint => '寫下你喜歡這張畫面的理由或靈感…';

  @override
  String get favoriteImagesNoteSaved => '備註已儲存';

  @override
  String get favoriteImagesNoteCleared => '備註已清空';

  @override
  String get favoriteImagesJumpToReader => '跳回原話';

  @override
  String get favoriteImagesJumpToNovel => '跳回原卷';

  @override
  String get favoriteImagesExportGallery => '匯出相簿';

  @override
  String favoriteImagesExportBatchDone(int success) {
    return '已匯出 $success 張到相簿';
  }

  @override
  String favoriteImagesExportBatchPartial(int success, int failed) {
    return '已匯出 $success 張，失敗 $failed 張';
  }

  @override
  String get favoriteImagesShare => '分享';

  @override
  String get favoriteImagesInfoTitle => '圖片詳情';

  @override
  String get favoriteImagesInfoWork => '來源作品';

  @override
  String get favoriteImagesInfoChapter => '章節 / 分卷';

  @override
  String get favoriteImagesInfoResolution => '解析度';

  @override
  String get favoriteImagesInfoFileSize => '檔案大小';

  @override
  String get favoriteImagesInfoQuality => '畫質版本';

  @override
  String favoriteImagesInfoQualityEnhanced(String label) {
    return '超分高畫質（$label）';
  }

  @override
  String get favoriteImagesInfoQualityEnhancedPlain => '超分高畫質';

  @override
  String get favoriteImagesInfoAlbums => '所屬畫冊';

  @override
  String get favoriteImagesInfoNoAlbums => '未歸類';

  @override
  String get favoriteImagesSpreadBadge => '跨頁';

  @override
  String favoriteImagesSpreadPageLabel(int start, int end) {
    return '第 $start–$end 頁 · 跨頁拼圖';
  }

  @override
  String favoriteImagesPageLabel(int page) {
    return '第 $page 頁';
  }

  @override
  String favoriteImagesIllustrationLabel(int page) {
    return '插圖 $page';
  }

  @override
  String get favoriteImagesDeleteTitle => '刪除收藏圖片';

  @override
  String get favoriteImagesDeleteSingleConfirm =>
      '確定刪除這張收藏圖片嗎？僅移除軟體內收藏，不會影響已下載漫畫或系統相簿。';

  @override
  String favoriteImagesDeleteBatchConfirm(int count) {
    return '確定刪除選中的 $count 張收藏圖片嗎？僅移除軟體內收藏，不會影響已下載漫畫或系統相簿。';
  }

  @override
  String favoriteImagesDeletedToast(int count) {
    return '已刪除 $count 張收藏圖片';
  }

  @override
  String get favoriteImagesFileMissing => '圖片檔案已遺失';

  @override
  String get readerFavoriteImageAdd => '收藏目前頁圖片';

  @override
  String get readerFavoriteImageRemove => '取消收藏目前頁圖片';

  @override
  String get readerFavoriteImageAdded => '已加入圖片收藏';

  @override
  String get readerFavoriteImageAddedEnhanced => '已加入圖片收藏（超分高畫質）';

  @override
  String get readerFavoriteImageAddedSpread => '已拼接跨頁寬圖並加入收藏';

  @override
  String get readerFavoriteImageAddedSpreadEnhanced => '已拼接超分跨頁寬圖並加入收藏';

  @override
  String get readerFavoriteImageRemoved => '已取消圖片收藏';

  @override
  String readerFavoriteImageFailed(String reason) {
    return '收藏圖片失敗：$reason';
  }

  @override
  String get readerFavoritePickSpreadTitle => '選擇要收藏的畫面';

  @override
  String get readerFavoriteSpreadStitch => '拼接成單張跨頁寬圖並收藏';

  @override
  String get readerFavoriteSpreadStitchSubtitle => '按目前閱讀順序無縫合成整幅寬圖（優先超分畫質）';

  @override
  String get readerFavoriteSpreadStitchedAlready => '已收藏跨頁拼圖 · 點擊取消收藏';

  @override
  String get readerFavoriteSpreadPageCollected => '已收藏 · 點擊取消收藏';

  @override
  String readerFavoriteSpreadLeftPage(int page) {
    return '僅收藏左頁（第 $page 頁）';
  }

  @override
  String readerFavoriteSpreadRightPage(int page) {
    return '僅收藏右頁（第 $page 頁）';
  }

  @override
  String get favoriteImagesImportBookmarksTitle => '從漫畫書籤匯入';

  @override
  String get favoriteImagesImportBookmarksTooltip => '將漫畫書籤匯入圖片收藏';

  @override
  String favoriteImagesImportBookmarksAction(int count) {
    return '從漫畫書籤匯入（$count 個）';
  }

  @override
  String favoriteImagesImportBookmarksSummary(int total, int pending) {
    return '共發現 $total 個漫畫書籤，其中 $pending 個尚未收藏（已收藏的將自動跳過）。';
  }

  @override
  String favoriteImagesImportBookmarksAllDone(int total) {
    return '全部 $total 個漫畫書籤都已在圖片收藏中，無需重複匯入。';
  }

  @override
  String get favoriteImagesImportBookmarksEmpty => '目前沒有可匯入的漫畫書籤';

  @override
  String get favoriteImagesImportRunSrTitle => '為未超分的書籤自動超分';

  @override
  String favoriteImagesImportRunSrSubtitle(String profile) {
    return '已命中超分快取的書籤預設直接匯入高畫質版；開啟後將對其餘頁面使用目前超分設定（$profile）現算，耗時會相應增加';
  }

  @override
  String get favoriteImagesImportSrCachedHint => '提示：已存在超分快取的書籤將自動優先匯入高畫質版本。';

  @override
  String get favoriteImagesImportRemoveOriginalsTitle => '匯入成功後移除原書籤';

  @override
  String get favoriteImagesImportRemoveOriginalsSubtitle =>
      '開啟後，每張圖片成功儲存收藏時會自動刪除對應的舊漫畫書籤';

  @override
  String get favoriteImagesImportTargetAlbumLabel => '匯入後歸入畫冊（可選）';

  @override
  String get favoriteImagesImportNoAlbum => '不指定畫冊';

  @override
  String favoriteImagesImportStart(int count) {
    return '開始匯入（$count）';
  }

  @override
  String get favoriteImagesImportCancel => '停止匯入';

  @override
  String favoriteImagesImportProgress(int current, int total) {
    return '正在匯入 $current / $total';
  }

  @override
  String favoriteImagesImportResultDone(
    int imported,
    int enhanced,
    int failed,
  ) {
    return '匯入完成：成功 $imported 張（超分高畫質 $enhanced 張），失敗 $failed 張';
  }

  @override
  String favoriteImagesImportResultCancelled(
    int imported,
    int enhanced,
    int failed,
  ) {
    return '已停止匯入：已成功匯入 $imported 張（超分高畫質 $enhanced 張），失敗 $failed 張；剩餘書籤可隨時繼續匯入';
  }

  @override
  String get favoriteImagesImportOpenGallery => '前往圖片收藏檢視';

  @override
  String get comicFilterTitle => '漫畫屏蔽';

  @override
  String get comicFilterGeneralSubtitleEmpty => '按題材標籤或關鍵字隱藏不想看到的漫畫';

  @override
  String comicFilterGeneralSubtitleActive(int count) {
    return '已啟用 · $count 條規則';
  }

  @override
  String comicFilterGeneralSubtitlePaused(int count) {
    return '已暫停 · $count 條規則';
  }

  @override
  String get comicFilterEnabledTitle => '啟用漫畫內容屏蔽';

  @override
  String get comicFilterEnabledSubtitle => '在發現、搜尋、首頁與榜單生效，不影響個人書架與閱讀記錄';

  @override
  String comicFilterActiveRulesTitle(int count) {
    return '已新增的屏蔽規則（$count）';
  }

  @override
  String get comicFilterClearConfirmTitle => '清空屏蔽規則';

  @override
  String comicFilterClearConfirmContent(int count) {
    return '確定清除全部 $count 條標籤與關鍵字屏蔽規則嗎？';
  }

  @override
  String get comicFilterClearedToast => '已清空屏蔽規則';

  @override
  String get comicFilterThemesSection => '屏蔽題材標籤';

  @override
  String get comicFilterThemesSearchHint => '搜尋題材標籤（支援簡繁 / 拼音，如 bl、耽美）…';

  @override
  String get comicFilterThemesHint => '點選即可屏蔽對應題材；也可在發現頁或漫畫詳情頁長按標籤快捷屏蔽';

  @override
  String get comicFilterThemesEmptySearch => '沒有符合的題材標籤';

  @override
  String get comicFilterThemesLoadFailed => '題材標籤載入失敗';

  @override
  String get comicFilterKeywordsSection => '屏蔽關鍵字（補充）';

  @override
  String get comicFilterKeywordsHint =>
      '比對漫畫標題與題材標籤（繁簡統一，英文詞按單詞邊界比對防誤傷），可補齊首頁/搜尋未回傳標籤的漏網項';

  @override
  String get comicFilterKeywordInputHint => '輸入關鍵字（如 BL、耽美、ABO）';

  @override
  String get comicFilterKeywordDuplicate => '該關鍵字已在屏蔽列表中';

  @override
  String comicFilterKeywordChipPrefix(String word) {
    return '詞：$word';
  }

  @override
  String get comicFilterManageAction => '管理';

  @override
  String get comicFilterPauseAction => '暫時關閉';

  @override
  String get comicFilterAllHiddenTitle => '目前內容均已被屏蔽規則隱藏';

  @override
  String get comicFilterLoadMoreAction => '繼續載入更多';

  @override
  String get comicFilterBlockedTagsGroup => '已屏蔽題材（長按取消）';

  @override
  String comicFilterToggleTagBlockTitle(String name) {
    return '屏蔽題材「$name」？';
  }

  @override
  String comicFilterToggleTagUnblockTitle(String name) {
    return '取消屏蔽題材「$name」？';
  }

  @override
  String get comicFilterToggleTagBlockContent =>
      '找漫畫時將自動隱藏帶有該標籤的作品，不影響書架和閱讀歷史。';

  @override
  String get comicFilterToggleTagUnblockContent => '取消後，帶有該標籤的漫畫將重新顯示在列表頁。';

  @override
  String comicFilterTagBlockedToast(String name) {
    return '已屏蔽題材「$name」';
  }

  @override
  String comicFilterTagUnblockedToast(String name) {
    return '已取消屏蔽題材「$name」';
  }

  @override
  String comicFilterDetailMatchedNotice(String reasons) {
    return '命中屏蔽規則：$reasons（僅提示，不影響檢視）';
  }

  @override
  String comicFilterViewingBlockedThemeNotice(String name) {
    return '目前正在瀏覽已屏蔽的題材「$name」，已對本頁暫時放行';
  }

  @override
  String get comicFilterUnblockTagAction => '取消屏蔽';

  @override
  String comicFilterIndexSyncing(int count) {
    return '正在背景同步屏蔽索引（已收錄 $count 部）…';
  }

  @override
  String comicFilterIndexReady(int count) {
    return '屏蔽索引已就緒（已覆蓋 $count 部漫畫）';
  }

  @override
  String comicFilterIndexPartial(int count) {
    return '屏蔽索引部分同步（已收錄 $count 部）';
  }

  @override
  String get comicFilterIndexRefreshTooltip => '重新同步屏蔽索引';

  @override
  String get readerModePresetsTitle => '常用閱讀模式';

  @override
  String get readerPresetVerticalScroll => '連續從上到下';

  @override
  String get readerPresetSingleLtr => '單頁從左到右';

  @override
  String get readerPresetSingleRtl => '單頁從右到左';

  @override
  String get readerPresetDoubleLtr => '雙頁從左到右';

  @override
  String get readerPresetDoubleRtl => '雙頁從右到左';

  @override
  String get readerPageLayoutForceDouble => '始終雙頁';

  @override
  String get readerPageLayoutHintForceDouble => '橫豎螢幕均固定雙頁並排顯示（寬圖自動獨佔整頁）';

  @override
  String get readerVerticalWidthRatio => '條漫顯示寬度';

  @override
  String get readerVerticalWidthRatioDesc => '縮小豎向條漫的橫向佔比，平板或大螢幕閱讀更輕鬆';

  @override
  String get readerAutoScrollMode => '捲動方式';

  @override
  String get readerAutoScrollModeStepped => '間歇翻頁';

  @override
  String get readerAutoScrollModeSmooth => '勻速平滑';

  @override
  String get readerAutoScrollSpeed => '平滑捲動速度';

  @override
  String get readerPreloadCount => '預載圖片張數';

  @override
  String get readerPreloadCountDesc => '依目前閱讀方向提前解碼後續頁面；網路較慢時可適當調大';

  @override
  String readerPreloadCountValue(int count) {
    return '$count 張';
  }

  @override
  String get homeSourcePica => '嗶咔';

  @override
  String get switchToPicaSource => '切換到嗶咔源';

  @override
  String get picaAccountTitle => '嗶咔帳號與線路';

  @override
  String get picaAccountSubtitleLoggedOut => '未登入 · 點擊登入並設定線路與畫質';

  @override
  String get picaLoginTitle => '登入嗶咔帳號';

  @override
  String get picaLoginPromptTitle => '請先登入嗶咔帳號';

  @override
  String get picaLoginPromptDesc =>
      '嗶咔介面需要帳號權杖才能瀏覽分類、排行榜、搜尋與雲端收藏。憑證僅保存在本機安全儲存中。';

  @override
  String get picaLoginAction => '前往登入 / 設定線路';

  @override
  String get picaEmailLabel => '帳號 / 信箱';

  @override
  String get picaPasswordLabel => '密碼';

  @override
  String get picaLoginButton => '登入嗶咔';

  @override
  String get picaLoginSuccess => '嗶咔登入成功';

  @override
  String get picaLogoutButton => '登出嗶咔帳號';

  @override
  String get picaLogoutConfirm => '確定登出目前嗶咔帳號嗎？本機保存的工作階段與憑證將被清除。';

  @override
  String get picaPunchIn => '打卡';

  @override
  String get picaPunchedToday => '今日已打卡';

  @override
  String get picaPunchInSuccess => '打卡成功';

  @override
  String get picaAutoPunchInTitle => '每日自動打卡';

  @override
  String get picaAutoPunchInDesc => '進入嗶咔頁面時靜默完成當日打卡';

  @override
  String get picaRouteSectionTitle => '嗶咔 API 線路';

  @override
  String get picaRouteGo2778 => 'CDN 中轉線路（go2778）';

  @override
  String get picaRouteGo2778Desc => '內建介面與圖片中轉，直連通常更穩定';

  @override
  String get picaRouteOfficial => '官方直連線路（picacomic）';

  @override
  String get picaRouteOfficialDesc => '直連官方伺服器，適合已開啟系統或手動代理的環境';

  @override
  String get picaRouteCustom => '自訂反代位址';

  @override
  String get picaRouteCustomHint => '例如 https://your-pica-proxy.example.com/';

  @override
  String get picaRouteProbeAction => '線路測速';

  @override
  String get picaRouteProbeFailed => '逾時';

  @override
  String get picaQualitySectionTitle => '嗶咔圖片畫質';

  @override
  String get picaQualityOriginal => '原畫';

  @override
  String get picaQualityHigh => '高';

  @override
  String get picaQualityMedium => '中';

  @override
  String get picaQualityLow => '低';

  @override
  String get picaQualitySrTip => '網路較慢時可選「中」或「高」畫質，搭配本機 Vulkan AI 超分獲得清晰流暢體驗';

  @override
  String get picaSafetySectionTitle => '入口與安全';

  @override
  String get picaHideEntryTitle => '隱藏嗶咔入口';

  @override
  String get picaHideEntryDesc => '隱藏首頁、發現、搜尋、書架與詳情頁中的嗶咔入口，可隨時在帳號中心或網路設定恢復';

  @override
  String get picaSortNewest => '新到舊';

  @override
  String get picaSortOldest => '舊到新';

  @override
  String get picaSortMostLiked => '最多喜歡';

  @override
  String get picaSortMostViewed => '最多指名';

  @override
  String get picaLeaderboardTitle => '嗶咔排行榜';

  @override
  String get picaLeaderboardH24 => '24 小時';

  @override
  String get picaLeaderboardD7 => '7 天';

  @override
  String get picaLeaderboardD30 => '30 天';

  @override
  String get picaRandomTitle => '隨機本子';

  @override
  String get picaRandomRefresh => '換一批';

  @override
  String get picaCategorySquareTitle => '分類廣場';

  @override
  String get picaSearchHint => '在嗶咔搜尋標題、作者或標籤';

  @override
  String get picaSearchFilterTitle => '搜尋排序與分類限定';

  @override
  String get picaSearchFilterCategories => '限定分類（自動隱藏已屏蔽分區）';

  @override
  String get picaSearchFilterClear => '清空篩選';

  @override
  String get picaSearchFilterApply => '套用篩選';

  @override
  String get picaCrossSearchAction => '去嗶咔搜同名';

  @override
  String picaSearchUseRawTitle(String title) {
    return '改用原標題搜：$title';
  }

  @override
  String picaSearchUseCleanTitle(String title) {
    return '改用清洗標題搜：$title';
  }

  @override
  String picaDetailChineseTeam(String team) {
    return '漢化組：$team';
  }

  @override
  String picaDetailPagesCount(int count) {
    return '$count 頁';
  }

  @override
  String get picaDetailLikeButton => '按讚';

  @override
  String get picaDetailLikedButton => '已讚';

  @override
  String get picaDetailRecommendations => '相關推薦';

  @override
  String get picaCommentsTitle => '嗶咔評論';

  @override
  String get picaCommentsInputHint => '發表評論…';

  @override
  String picaCommentsReplyHint(String name) {
    return '回覆 $name…';
  }

  @override
  String get picaCommentsSubTitle => '回覆詳情';

  @override
  String get picaCommentsTopBadge => '置頂';

  @override
  String get picaCommentsEmpty => '還沒有評論，來搶沙發吧';

  @override
  String get picaCommentsPostSuccess => '評論已發表';

  @override
  String get picaBookshelfTab => '嗶咔收藏';

  @override
  String get picaBookshelfDefaultTab => '表站書架';

  @override
  String get picaFilterBlockedCategoriesTitle => '嗶咔分區黑名單';

  @override
  String get picaFilterBlockedCategoriesDesc =>
      '選中的分區將在嗶咔首頁、榜單、搜尋、分類廣場和進階搜尋篩選項中全部過濾';

  @override
  String get picaFilterHiddenCategoriesTitle => '嗶咔廣場隱藏分類';

  @override
  String get picaFilterHiddenCategoriesDesc => '僅隱藏分類廣場上的分區卡片，不影響搜尋與榜單中的作品';

  @override
  String get picaFilterBlockedTagsTitle => '嗶咔屏蔽標籤';

  @override
  String get picaFilterBlockedTagsHint => '輸入標籤（也可在嗶咔詳情頁長按任意標籤快速屏蔽）';

  @override
  String get bookshelfSwitchShelfTooltip => '切換收藏夾';

  @override
  String get picaSectionLoadFailed => '板塊載入失敗';

  @override
  String get readerCustomSpreadTitle => '自訂雙頁拼圖';

  @override
  String get readerCustomSpreadTooltip => '自訂雙頁拼圖與配對';

  @override
  String get readerCustomSpreadReset => '恢復預設';

  @override
  String get readerCustomSpreadResetDone => '已恢復本章預設拼頁';

  @override
  String get readerCustomSpreadShiftPrev => '前移一頁';

  @override
  String get readerCustomSpreadShiftNext => '後移一頁';

  @override
  String get readerCustomSpreadSwap => '左右互換';

  @override
  String get readerCustomSpreadLeftLabel => '左圖';

  @override
  String get readerCustomSpreadRightLabel => '右圖';

  @override
  String readerCustomSpreadLeftBadge(int page) {
    return '左 · 第 $page 頁';
  }

  @override
  String readerCustomSpreadRightBadge(int page) {
    return '右 · 第 $page 頁';
  }

  @override
  String readerCustomSpreadPageIndicator(int page, int total) {
    return '第 $page/$total 頁';
  }

  @override
  String readerCustomSpreadPickPageTitle(String side) {
    return '選擇$side頁碼';
  }

  @override
  String get readerCustomSpreadApplyReading => '套用到雙頁閱讀';

  @override
  String readerCustomSpreadAppliedReading(int first, int second) {
    return '已將第 $first、$second 頁設為雙頁配對';
  }

  @override
  String get readerCustomSpreadViewStitched => '大圖檢視 / 儲存';

  @override
  String get readerCustomSpreadFavoriteStitched => '拼圖並收藏';

  @override
  String get readerCustomSpreadNonAdjacentHint => '非相鄰頁不支援翻頁配對，可直接大圖檢視或拼圖收藏';

  @override
  String get readerCustomSpreadSamePageHint => '請選擇兩張不同的頁面進行拼圖';

  @override
  String get readerFavoriteSpreadCustom => '自訂選頁拼圖…';

  @override
  String get readerFavoriteSpreadCustomSubtitle => '自由選擇任意兩頁並排預覽、互換左右並拼圖';

  @override
  String get undoButton => '復原';

  @override
  String get readerFavoriteManageTitle => '管理已收藏畫面';

  @override
  String get readerFavoriteSpreadOrderUpdated => '已按新順序更新跨頁拼圖';

  @override
  String comicDetailFavoriteImagesEntry(int count) {
    return '已收藏本作 $count 張圖片';
  }

  @override
  String get favoriteImagesUpgradedToHd => '已原地升級為超分高畫質版';

  @override
  String get favoriteImagesUpgradeSrTooltip => '升級為超分高畫質';

  @override
  String get favoriteImagesUpgradeSrUnavailable =>
      '請先在閱讀設定中開啟並設定離線畫質增強或 AI 超分模型';

  @override
  String get favoriteImagesUpgradeSrFailedGeneric => '超分推論未產生結果';

  @override
  String favoriteImagesUpgradeSrFailed(String reason) {
    return '超分升級失敗：$reason';
  }

  @override
  String get favoriteImagesOpenWorkDetail => '開啟作品詳情';

  @override
  String get favoriteImagesWorkAddToAlbum => '將本作全部圖片加入畫冊';

  @override
  String get favoriteImagesWorkExportAll => '匯出本作全部圖片至相簿';

  @override
  String get favoriteImagesWorkDeleteAll => '清空本作收藏圖片';

  @override
  String favoriteImagesWorkDeleteConfirm(String work, int count) {
    return '確定刪除《$work》的全部 $count 張收藏圖片嗎？僅移除軟體內收藏，不會影響已下載漫畫或系統相簿。';
  }

  @override
  String get favoriteImagesWorkGridLarge => '大封面檢視';

  @override
  String get favoriteImagesWorkGridCompact => '緊湊封面檢視';

  @override
  String get favoriteImagesWorkSortRecent => '按最近收藏';

  @override
  String get favoriteImagesWorkSortMost => '按收藏張數';

  @override
  String get favoriteImagesSortChapterPage => '按章節 / 頁碼';

  @override
  String get favoriteImagesFilterHd => '超分 HD';

  @override
  String get favoriteImagesFilterNoted => '有備註';

  @override
  String get favoriteImagesRemoveFromAlbum => '移出畫冊';

  @override
  String favoriteImagesRemovedFromAlbumToast(int count) {
    return '已將 $count 張圖片移出目前畫冊';
  }

  @override
  String get favoriteImagesExportArchiveTitle => '匯出遷移包 (ZIP)';

  @override
  String get favoriteImagesImportArchiveTitle => '從遷移包還原 (ZIP)';

  @override
  String favoriteImagesArchiveProgress(int current, int total) {
    return '正在處理 $current / $total';
  }

  @override
  String favoriteImagesExportArchiveDone(int count, String size) {
    return '已打包 $count 張收藏圖片（$size）';
  }

  @override
  String favoriteImagesImportArchiveDone(
    int imported,
    int upgraded,
    int skipped,
  ) {
    return '還原完成：新增 $imported 張，升級超分 $upgraded 張，略過重複 $skipped 張';
  }

  @override
  String favoriteImagesArchiveFailed(String reason) {
    return '遷移包處理失敗：$reason';
  }

  @override
  String get favoriteImagesAuditTitle => '儲存體檢與清理';

  @override
  String get favoriteImagesAuditHealthy => '體檢完成：所有圖片檔案與清單均完好，無孤兒檔案';

  @override
  String favoriteImagesAuditCleanedOrphans(int count, String size) {
    return '已清理 $count 個孤兒檔案，釋放 $size';
  }

  @override
  String favoriteImagesAuditReportWithBroken(
    int orphans,
    String size,
    int broken,
  ) {
    return '已清理 $orphans 個孤兒檔案（釋放 $size），同時偵測到 $broken 筆檔案已遺失的失效紀錄，是否一併清理？';
  }

  @override
  String get favoriteImagesAuditRemoveBroken => '清理失效紀錄';

  @override
  String favoriteImagesAuditBrokenRemoved(int count) {
    return '已清理 $count 筆失效紀錄';
  }

  @override
  String get statsIncognitoTitle => '本次閱讀不計入統計';

  @override
  String get statsIncognitoSubtitle => '僅本次工作階段生效，離開閱讀頁後自動恢復';

  @override
  String statsProfileSubtitleTodayStreak(String duration, int days) {
    return '今日 $duration · 連續 $days 天';
  }

  @override
  String statsProfileSubtitleStreak(int days) {
    return '已連續閱讀 $days 天';
  }

  @override
  String get statsDomainAll => '全部';

  @override
  String get statsRangeDays7 => '近 7 天';

  @override
  String get statsRangeDays30 => '近 30 天';

  @override
  String get statsRangeYear => '今年';

  @override
  String get statsRangeAll => '全部';

  @override
  String get statsShareTooltip => '產生閱讀報告';

  @override
  String get statsSafeModeTooltip => '安全展示模式';

  @override
  String get statsSafeModeOnToast => '已開啟安全展示模式，隱藏嗶咔與敏感內容';

  @override
  String get statsSafeModeOffToast => '已關閉安全展示模式';

  @override
  String get statsSafeModeBanner => '安全展示模式已開啟，敏感來源已隱藏';

  @override
  String statsDeltaUp(int percent) {
    return '較上期 +$percent%';
  }

  @override
  String statsDeltaDown(int percent) {
    return '較上期 -$percent%';
  }

  @override
  String get statsDeltaFlat => '較上期持平';

  @override
  String statsStreakLabel(int days) {
    return '連續 $days 天';
  }

  @override
  String statsLongestStreak(int days) {
    return '最長 $days 天';
  }

  @override
  String statsShieldBadge(int count) {
    return '休刊護盾 ×$count';
  }

  @override
  String get statsShieldInfoTitle => '富堅休刊護盾';

  @override
  String statsShieldInfoBody(int available, int used) {
    return '每連續閱讀 7 天自動累積 1 張休刊護盾（最多保留 2 張）。偶發漏讀 1 天時會自動消耗護盾，保住你的連讀紀錄。目前剩餘 $available 張，本次連讀已觸發 $used 次。';
  }

  @override
  String get statsGoalDailyLabel => '今日目標';

  @override
  String get statsGoalWeeklyLabel => '本週目標';

  @override
  String statsGoalDaysProgress(int done, int target) {
    return '$done/$target 天';
  }

  @override
  String statsGoalMinutesTarget(int minutes) {
    return '/ $minutes分';
  }

  @override
  String statsEquivalentManga(String volumes) {
    return '≈ $volumes 卷單行本';
  }

  @override
  String statsEquivalentNovel(String books) {
    return '≈ $books 本輕小說';
  }

  @override
  String statsReadingSpeedPages(int speed) {
    return '$speed 頁/時';
  }

  @override
  String statsReadingSpeedWords(int speed) {
    return '$speed 字/分';
  }

  @override
  String statsActiveDays(int days) {
    return '活躍 $days 天';
  }

  @override
  String get statsLegacyMixedPicaHint =>
      '升級前歷史總時長與熱力圖未區分來源，已隱藏全部嗶咔作品與標籤；新紀錄已完全分桶隔離。';

  @override
  String get statsPurePicaHiddenTitle => '敏感來源資料已隱藏';

  @override
  String get statsPurePicaHiddenSubtitle => '目前已開啟隱藏嗶咔或安全展示模式，相關紀錄不會在此顯示。';

  @override
  String get statsChartModeTrend => '趨勢圖';

  @override
  String get statsChartModeHeatmap => '熱力日曆';

  @override
  String get statsMetricDuration => '時長';

  @override
  String get statsMetricPages => '頁數';

  @override
  String get statsMetricWords => '字數';

  @override
  String get statsHeatmapWeeks13 => '近 3 月';

  @override
  String get statsHeatmapWeeks26 => '近半年';

  @override
  String get statsHeatmapWeeks53 => '近一年';

  @override
  String get statsTrendScrubHint => '按住或滑動圖表檢視每日詳情';

  @override
  String get statsTrendEmpty => '此時段暫無閱讀紀錄';

  @override
  String statsDayBillTitle(String date) {
    return '$date 閱讀帳單';
  }

  @override
  String get statsDayBillEmpty => '這一天沒有留下閱讀紀錄';

  @override
  String get statsDayBillLegacyHint => '該歷史日期暫無單部作品明細，僅顯示當日總計';

  @override
  String get statsDayBillOtherBucket => '其他零散閱讀';

  @override
  String get statsTapHeatmapHint => '點擊任意日期格檢視當日閱讀帳單';

  @override
  String get statsTopWorksTitle => '常讀作品';

  @override
  String statsTopWorksViewAll(int count) {
    return '全部 ($count)';
  }

  @override
  String get statsTopWorksPeriodApprox => '目前週期跨度超過近 180 天明細視窗，排行按累計資料統計';

  @override
  String get statsTopWorksEmpty => '暫無作品排行資料';

  @override
  String get statsSourceDistribution => '來源分布';

  @override
  String get statsSourceOnlineComic => '線上漫畫';

  @override
  String get statsSourcePica => '嗶咔';

  @override
  String get statsSourceLocalComic => '本機漫畫';

  @override
  String get statsSourceOnlineNovel => '線上輕小說';

  @override
  String get statsSourceLocalNovel => '本機輕小說';

  @override
  String get statsTopAuthorsTitle => '最愛作者';

  @override
  String statsAuthorWorksCount(int count) {
    return '$count 部作品';
  }

  @override
  String statsWorkSummaryComic(int chapters, int pages) {
    return '$chapters 話 · $pages 頁';
  }

  @override
  String statsWorkSummaryNovel(int chapters, String words) {
    return '$chapters 章 · $words 字';
  }

  @override
  String get statsTagSortDuration => '按時長';

  @override
  String get statsTagSortCount => '按章節';

  @override
  String get statsTagViewList => '列表';

  @override
  String get statsTagViewRadar => '雷達';

  @override
  String get statsTagRadarMinHint => '累計滿 3 個不同題材後解鎖偏好雷達圖';

  @override
  String statsTagMetaWithDuration(int works, int chapters, String duration) {
    return '$works 部 · $chapters 話 · $duration';
  }

  @override
  String statsTagMetaNoDuration(int works, int chapters) {
    return '$works 部 · $chapters 話';
  }

  @override
  String statsTagSheetTitle(String tag) {
    return '題材：$tag';
  }

  @override
  String get statsTagSearchAction => '前往搜尋頁探索';

  @override
  String get statsRhythmTitle => '閱讀節律與畫像';

  @override
  String get statsRhythmAllTimeBadge => '累計習慣';

  @override
  String get statsClockIdleHint => '點擊或沿鐘盤滑動檢視各時段分布';

  @override
  String get statsClockEmpty => '開始閱讀後將繪製你的 24 小時作息鐘';

  @override
  String get statsWeekdayTitle => '週內活躍節律';

  @override
  String get statsDigestionTitle => '本機囤貨與清坑';

  @override
  String get statsDigestionOfflineBadge => '100% 離線';

  @override
  String statsDigestionUnread(int count) {
    return '待讀 $count';
  }

  @override
  String statsDigestionReading(int count) {
    return '在讀 $count';
  }

  @override
  String statsDigestionCompleted(int count) {
    return '已讀完 $count';
  }

  @override
  String get statsDigestionEmpty => '暫無離線下載囤貨，下載後的漫畫與輕小說會在此統計消化進度';

  @override
  String statsAbandonedTitle(int count) {
    return '棄坑預警（超過 30 天未翻開 · $count 部）';
  }

  @override
  String statsInactiveDays(int days) {
    return '$days 天未看';
  }

  @override
  String get statsRandomPickButton => '隨機翻牌一本吃灰作品';

  @override
  String get statsRandomPickAnother => '換一本';

  @override
  String get statsRandomPickOpen => '立即檢視';

  @override
  String get statsRandomPickEmpty => '太棒了，目前沒有積灰待清的作品！';

  @override
  String get statsMilestonesTitle => '閱讀里程碑';

  @override
  String statsMilestonesUnlockedCount(int unlocked, int total) {
    return '已解鎖 $unlocked/$total';
  }

  @override
  String statsMilestoneHeroWork(String name) {
    return '功臣作品：$name';
  }

  @override
  String get statsMilestoneUnlockedTag => '已達成';

  @override
  String get statsPreviewBadge => '範例效果';

  @override
  String get statsOnboardingHeadline => '記錄每一次沉浸二次元的瞬間';

  @override
  String get statsOnboardingPoint1 => '漫畫與輕小說時長、頁數、字數一體化統計與趨勢曲線';

  @override
  String get statsOnboardingPoint2 => '熱力圖下鑽當日帳單、24h 作息畫像與本機清坑儀';

  @override
  String get statsOnboardingPoint3 => '支援隱私脫敏報告分享與里程碑，純本機零上傳';

  @override
  String get statsEmptyHeadline => '開始記錄你的第一頁故事';

  @override
  String get statsEmptySubtitle => '開啟任意漫畫或輕小說，閱讀時長、趨勢圖與口味畫像就會在這裡生長。';

  @override
  String get statsEmptyGoHome => '去首頁逛逛';

  @override
  String get statsEmptyResume => '繼續上次閱讀';

  @override
  String get statsGoalSectionTitle => '閱讀目標';

  @override
  String get statsGoalEnableTitle => '開啟目標進度環';

  @override
  String get statsGoalModeDaily => '每日時長';

  @override
  String get statsGoalModeWeekly => '每週天數';

  @override
  String statsGoalMinutesValue(int minutes) {
    return '每日目標：$minutes 分鐘';
  }

  @override
  String statsGoalDaysValue(int days) {
    return '每週目標：$days 天';
  }

  @override
  String get statsPrivacySectionTitle => '嗶咔隱私脫敏口徑';

  @override
  String get statsPrivacyFullTitle => '徹底隱身（推薦）';

  @override
  String get statsPrivacyFullDesc => '隱藏嗶咔或安全模式下，同時隱藏嗶咔時長、熱力圖與作品';

  @override
  String get statsPrivacyDurationOnlyTitle => '僅計入總時長';

  @override
  String get statsPrivacyDurationOnlyDesc => '保留在總時長與趨勢中，但隱藏嗶咔作品名、封面與標籤';

  @override
  String get statsClearPicaButton => '僅清除嗶咔統計';

  @override
  String get statsClearPicaConfirmTitle => '清除嗶咔閱讀統計？';

  @override
  String get statsClearPicaConfirmContent =>
      '將刪除全部嗶咔作品、分桶時長與日活紀錄，不影響表站漫畫與輕小說統計，此操作不可復原。';

  @override
  String get statsClearAllButton => '清除全部閱讀統計';

  @override
  String get statsClearAllConfirmTitle => '清除全部閱讀統計？';

  @override
  String get statsClearAllConfirmContent => '將刪除漫畫、輕小說與嗶咔的全部本機統計資料，此操作不可復原。';

  @override
  String get statsClearedToast => '已清除統計資料';

  @override
  String get statsShareTitle => '產生閱讀報告卡片';

  @override
  String get statsShareThemeSection => '海報風格';

  @override
  String get statsShareThemeMonet => '主題莫內';

  @override
  String get statsShareThemeMidnight => '暗夜鎏金';

  @override
  String get statsShareThemePaper => '雜誌暖白';

  @override
  String get statsShareBgSection => '氛圍背景';

  @override
  String get statsShareBgGradient => '純色漸層';

  @override
  String get statsShareBgTopCover => 'Top 1 封面';

  @override
  String get statsShareBgFavorite => '收藏名場面';

  @override
  String get statsSharePrivacySection => '匯出前隱私脫敏確認';

  @override
  String get statsShareExcludePica => '排除嗶咔作品與敏感標籤';

  @override
  String get statsShareHideWorks => '隱藏全部作品名與封面（僅曬數字）';

  @override
  String get statsSharePickWorksHint => '勾選需要臨時剔除的作品';

  @override
  String get statsShareQuoteRefresh => '換一句';

  @override
  String get statsShareQuoteFallback => '願你在每一格分鏡與每一行文字裡，遇見心動的遠方。';

  @override
  String get statsShareSaveImage => '儲存長圖';

  @override
  String get statsShareSystemShare => '分享圖片';

  @override
  String get statsShareCopyPrompt => '複製脫敏閱讀檔案 Prompt';

  @override
  String get statsSharePromptCopied => '已複製脫敏閱讀檔案 Prompt，可貼上至任意 AI 產生年鑑與推書';

  @override
  String get statsShareSavedToast => '閱讀報告已儲存';

  @override
  String get statsSharePermissionDenied => '未授予相簿寫入權限，無法儲存圖片';

  @override
  String statsShareExportFailed(String error) {
    return '產生圖片失敗：$error';
  }

  @override
  String get statsSharePosterWatermark => 'Kira · 本機閱讀報告';
}
