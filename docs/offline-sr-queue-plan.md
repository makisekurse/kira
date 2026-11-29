# 离线多话超分队列与包体瘦身交接规划

> 本文档记录 `v1.9.1`（`1.9.1+669`，提交 `f24dc87`）之后下一阶段的开发目标、既有代码地图、已定位问题与避坑要点，便于新会话直接承接。

## 一、当前基线与约束

- **仓库与分支**：`makisekurse/kira`（`main`），最新正式版 `v1.9.1`（`1.9.1+669`，commit `f24dc87`），`CI` 预发布已同步。
- **平台范围**：专注 **Android 端**（`arm64-v8a` / `armeabi-v7a` / `x86_64`），不主动投入 iOS / 桌面端原生适配，仅保持 Dart 侧跨平台编译与优雅降级。
- **工具链基线**：Flutter `3.44.2`（见 `.flutter-version`），Android 默认 `ndkVersion = 28.2.13676358`（NDK r28c）。
- **发版规范**：见 `.claude/skills/release/SKILL.md`（已精简为单次确认或明确目标后一站式发版；注意 `makisekurse/kira` 推送 tag 后若未自动触发 `release.yml`，通过 `gh workflow run release.yml --ref main -f tag_name=<tag>` 触发）。

## 二、既有相关模块代码地图

| 模块 | 关键文件与符号 | 当前职责 |
| --- | --- | --- |
| L2 离线 Vulkan（1×/2×） | `android/app/src/main/cpp/kira_restore_engine.cpp`、`kira_restore_api.cpp`、`lib/pages/reader/reader_restore_engine.dart`（`ReaderRestoreController`、`VulkanRestoreBackend`） | KAKV v1/v2 分块计算，内置 10 个 1× Anime4K 与 4 个 2× ArtCNN/Anime4K 模型 |
| L3 AI ncnn 2× | `android/app/src/main/cpp/kira_ncnn_sr.cpp`、`kira_ncnn_sr.map`、`scripts/fetch_ncnn_sdk.py`、`lib/pages/reader/reader_ncnn_sr_engine.dart`（`ReaderSuperResController`、`NcnnSuperResBackend`） | 锁定 `Tencent/ncnn 20250916`，Vulkan FP16 + CPU 兜底，4 款按需模型 + 自定义 `.param/.bin` 导入 |
| AI 模型管理 | `lib/pages/reader/reader_sr_models.dart`、`lib/pages/reader/reader_sr_model_manager.dart`、`lib/pages/reader/reader_sr_model_sheet.dart` | 模型清单、SHA-256 校验下载、导入删除与缓存管理接入 |
| 现有磁盘缓存与预热（待升级） | `lib/pages/reader/reader_sr_disk_cache.dart`（`ReaderSrDiskCache`）、`lib/pages/reader/reader_image_pipeline.dart`（`_scheduleNextPageEnhancementPrefetch`、`_toggleChapterWarmup`） | 仅挂在 `ReaderPage` 生命周期内，输出 PNG 存 `<tmp>/kira_sr_disk_cache/`（256 MiB LRU） |
| 既有离线下载与前台保活 | `lib/utils/download_manager.dart`（`DownloadManager`）、`pubspec.yaml` 已集成 `flutter_foreground_task` | 多话离线下载队列、本地章节目录持久化与 Android 前台通知栏保活 |
| 阅读器缩放交互 | `lib/widgets/pinch_zoomable.dart`（`PinchZoomable`、`PinchZoomController`）、`lib/pages/reader/reader_long_press_zoom.dart`（`ReaderLongPressZoomSurface`）、`lib/pages/reader_page.dart`（`_handleReaderDoubleTapZoom`）、`lib/pages/reader/reader_page_mode.dart`（`_buildSpreadLeafRow`）、`lib/pages/reader/reader_image_pipeline.dart`（`_buildReaderImageGesture`） | 长按单指放大默认 `zoomScale = 1.75` 且带动画；双击缩放目前硬编码 `2.5×` 且无过渡动画 |
| 「我的」页面与缓存管理 | `lib/pages/profile_page.dart`、`lib/pages/profile/profile_cards.dart`（`_buildGeneralSettingsCard`、`_buildDataSettingsCard`）、`lib/pages/general_page.dart`、`lib/pages/cache_management_page.dart`、`lib/pages/cache_management/`（`section_load.dart`、`section_cards.dart`、`section_cleanup.dart`） | 当前缓存管理仅挂在 `通用设置` 下、且「我的」页面无阅读设置入口；缓存页尚未接入超分磁盘缓存且细粒度管理能力有限 |
| 漫画/轻小说阅读设置 | `lib/models/reader_settings.dart`（`ReaderSettings`）、`lib/pages/reader/reader_settings_panel.dart`（`_ReaderSettingsPanel`）、`lib/pages/reader/reader_quality_panel.dart`、`lib/models/novel_reader_settings.dart`、`lib/models/novel_reader_status_settings.dart`、`lib/pages/novel_reader/novel_reader_settings_sheet.dart`（`NovelReaderSettingsSheet`） | 当前全部阅读设置仅作为阅读器内底部弹层存在，必须先打开具体漫画或轻小说才能修改 |

## 三、核心目标 1：无感超分缓存架构与全局多话超分队列

### 现状痛点（含实机复现必修项）
1. **实机现象：画质增强难以在后台运行，且选了“预热/提前缓存”翻到已预热页仍要等很久才变清晰**（已从代码定位 4 处叠加根因，**下一阶段必须优先彻底修复**）：
   - **① 预热进度“假完成”（静默吞掉取消/失败）**：`reader_image_pipeline.dart` 的 `_toggleChapterWarmup` 循环中无论 `prefetchImage` 实际是写入磁盘成功、因翻页触发 `bumpGeneration()` 被取消（`ReaderRestoreCancelledException` 被静默吞掉）、还是 `_resolvePageImageInfo` 超时返回 `null`，末尾都无条件执行 `done++`，导致 UI 提示「本话预热完成」但实际很多页根本未落盘，翻过去只能现场重算。
   - **② 缓存键尺寸极易失配 + `forceDiskWarmup` 不进内存**：现行 `ReaderSuperResController._cacheKey` / `ReaderRestoreController` 拼接了 `chapter.uuid:pageIndex:URL或路径 | ResizeImage 降采样后宽高 | modelId`；预热路径（`_imageProviderForPage`）与在线渲染路径（`CachedNetworkImage`）或横竖屏/线路切换稍有差异即哈希 miss 触发重算；且 `forceDiskWarmup: true` 写完盘后直接 `dispose()` 不预热内存，翻到时必定重新读盘。
   - **③ 就算命中磁盘也依然很慢、必闪屏**：`ReaderEnhancedImage` 的 `peekCached()` 只查内存不查磁盘，命中磁盘的页仍要等原图解码 → 强等 `restoreDebounce = 150ms` → 调 `upscaleImage()` → 在主 Isolate 读取 3–8 MB 无损 PNG 并解码上传 4K 纹理（中低端机仅读盘解 PNG 就要数百毫秒），同时 `ReaderSrDiskCache.writeImage` 经 `ui.Image.toByteData(png)` 做 GPU readback 与主线程 PNG 编码，进一步拖垮翻页帧率。
   - **④ 缺乏 Android 前台保活 + 翻页/滚动互杀在途任务**：引擎与预热协程挂在 `ReaderPage` 生命周期内，无 `flutter_foreground_task` 前台服务，切后台/锁屏很快被系统冻结或释放 Vulkan 上下文；前台 `upscaleImage()` 每次无条件调 `bumpGeneration()`，直接杀掉后台已算到 80% 的下一页，条漫滚动模式下同屏多页也会互相打断。
2. **双份纹理驻留与入口过深**：Flutter `ImageCache` 留原图的同时超分控制器又持有多张 RGBA8 `ui.Image`（最高 128 MiB），内存压力大；旧「预热本话」深藏画质面板底部，无法跨话管理。

### 目标架构设计（以「舒适流畅阅读」为核心）

#### 1. 统一结构化 WebP 持久化缓存（原图永只读，放弃覆盖原图）
- **逻辑页路径彻底解耦**：存入应用持久化目录 `<app_support>/sr_cache/<comicPathWord>/<chapterUuid>/<profileId>/<pageIndex>.webp`（`profileId` 如 `ncnn_realcugan_pro_2x` / `vk_artcnn_dn_2x`），逻辑键 `(comicPathWord, chapterUuid, pageIndex, profileId)` 完全脱离屏幕分辨率、横竖屏、图床域名及在线/离线来源，在线与离线共享同一份缓存。
- **不覆盖 `DownloadManager` 离线原图**：离线原图保持只读不可变，随时支持「长按对比原图」与切换模型重算，不破坏离线校验与目录迁移；改用 WebP 后单页仅约 **300–700 KB**（一话 20 页约 8–14 MB），空间可控且解码速度比大体积 PNG 快数倍，无需冒破坏原图的风险。
- **输入输出全链路脱离 UI 线程**：
  - 引擎直接读取磁盘原图文件字节（已下载章节读本地文件，在线章节读 `readerImageCache` 落盘文件，缺失时由调度器先拉取原图到 `readerImageCache`），在 Worker/原生侧解码并做安全输入像素上限控制，绕开前台 `ResizeImage` 降采样和 `ui.Image.toByteData()`；
  - 推理得到 `dstRgba` 后在后台经 Android 原生 `Bitmap.compress(WEBP_LOSSY, q=90–92)`（或 JPEG q=92）原子落盘（临时文件写入后 rename），零新增 Dart 依赖、彻底消除 GPU readback 与主线程编码卡顿。
- **容量治理与旧缓存迁移**：支持用户配置持久化超分缓存上限（默认 **`512 MB`**，可选 `256 MB / 1 GB / 2 GB / 不限`），按章节粒度 LRU 自动淘汰并优先保留最近在追章节；直接映射进 `CacheManagementPage` 按「漫画 → 章节 → 模型」树状查看与逐项清理，并兼容回收旧版 `<tmp>/kira_sr_disk_cache/` 临时目录。

#### 2. 命中即首帧直出（零闪烁 + 省一半内存）
- 进入章节时一次性扫描该章当前 `profileId` 目录，建立毫秒级内存索引 `Set<int>`（已超分页集合），后台算完新页落盘后实时增量更新该索引。
- **已命中超分缓存**：直接把 `FileImage(srCacheFile)` 作为首帧 `ImageProvider` 交给阅读器渲染，并沿用 `precacheImage` 预解码前后 1–2 页——翻页瞬间即高清成品（0ms 防抖、彻底消灭「先糊后清」闪烁与 PNG 读盘卡顿），且内存仅驻留这一份纹理，不再同时持有原图 + 超分图双份 RGBA；用户触发「长按对比原图」时再临时切回原图 Provider。
- **未命中超分缓存**：先正常显示原图并投递到全局调度器，后台算完落盘后以约 `120 ms` 柔和淡入（crossfade）切换至高清图，避免生硬跳变。
- **真实可观测诊断（禁止“假预热完成”）**：
  - 预热/离线超分任务进度**必须按真实落盘结果计数**（明确区分「实际新算落盘 / 已命中跳过 / 高清原图跳过 / 失败或取消」），绝不允许把取消或失败的页计入已完成；
  - 画质状态栏或调试日志明确区分显示**「缓存直出（0ms / 磁盘 WebP 命中）」vs「现场推理（耗时 XXX ms）」**，真机一眼即可定位究竟是未命中缓存重算、还是磁盘加载慢。

#### 3. 全局单例「三档优先级 + 在途复用」单通道调度器
- 新建全局单例服务（如 `lib/utils/sr_queue_manager.dart`，参考 `DownloadManager` 模式），统一托管 L2/L3 推理引擎与在线/离线任务，彻底脱离 `ReaderPage` 生命周期，单通道串行推理解除 GPU 并发争抢与 OOM 风险。
- **三档优先级**：
  - **P0（最高优）**：当前视口中心未命中的正在观看页；
  - **P1（自动无缝预热）**：当前页后继 `+1 / +2 / +3` 页（接近章尾时自动跨章预热下一话前几页），利用人类每页 4–8 秒阅读间隙滚雪球算完后继页；
  - **P2（主动后台批量队列）**：用户手动触发的多话离线/顺延超分任务，支持 `queued / running / paused / completed / failed`、逐页断点续算与 `flutter_foreground_task` Android 前台通知栏保活（展示 `正在超分《漫画名》第 3/10 话 · 12/24 页` 及暂停/停止按钮，并验证锁屏/切后台时 Android 不冻结推理进程）。
- **核心防打断与礼让规则**：
  - **在途去重复用（In-flight Dedup）**：翻到第 N+1 页时若后台已在计算该页，前台直接 `await` 复用在途任务结果，**严禁再一刀切调用 `bumpGeneration()` 杀掉重算**；仅当用户快速连翻跳离当前在算页并停稳约 `200 ms` 后，才取消远离视口的旧 P0/P1 任务切向新停靠页；
  - **条漫滚动单序推进**：滚动模式按「当前视口中心页 → 向下顺延」有序入队，杜绝同屏多页互相打断；
  - **前台绝对优先 + P2 护机**：任意 P0/P1 任务进入时 P2 自动挂起让出 GPU，待前台与近邻预热完成后自动恢复；护机开关（「仅充电时运行后台超分」「电量低于 20% 自动暂停」）仅约束 P2，不影响正常前台阅读。

#### 4. 交互减法与按需多入口
- **日常在线/离线追更（默认零操作）**：用户只需在「阅读设置」或画质面板选好模型（保留默认开启的 `srOnlyLowRes` 智能跳过高清原图），日常看漫由 `P0 + P1` 全自动滚雪球预热落盘；移除画质面板里笨重的旧单话临时预热逻辑。
- **重度离线 / 断网场景（按需走 P2）**：
  - **漫画详情页章节多选**：支持一键「**下载并超分**」（按章串联：下载完成即入 P2 超分队列）与对已下载章节「**批量离线超分**」（可选本次模型：L2 离线 2× 或已下载的 L3 AI 2× 模型）；
  - **下载管理页**：新增「超分队列」视图与章节超分徽标，支持查看排队进度、暂停/恢复/取消/清空；
  - **阅读器轻量联动**：支持可选配置「进入阅读时后台顺延超分后续 N 话」（`关闭 / 1 / 3 / 5 / 10 话`），直接投递到 P2 队列，退出阅读页后继续在后台完成。

## 四、核心目标 2：Android APK 包体瘦身（55.5 MB → ~38 MB）与 CI 清理

### 已验证根因
- `v1.9.1` 引入 `kira_ncnn_sr.map` + `--exclude-libs,ALL` 后，单架构 `libkira_ncnn_sr.so` 已从 `8.76 MiB` 缩至 `7.5 MiB`，但 `kira-v1.9.1-669-arm64-v8a.apk` 仍为 `55.48 MiB`。
- 实查 Flutter `3.44.2` 源码 `FlutterPlugin.kt`（`configureAbiWithoutSplits`）确认：其内部在配置阶段执行 `extension.defaultConfig.ndk { abiFilters.clear(); abiFilters.addAll(PLATFORM_ABI_LIST) }`，直接覆盖了 `android/app/build.gradle.kts` 中写入的 `defaultConfig.ndk.abiFilters`，导致每个单架构 APK 仍同时打包了 `arm64-v8a` / `armeabi-v7a` / `x86_64` 三套 `libkira_ncnn_sr.so` 与 `libkira_restore.so`（白白浪费约 `16.5 MiB`）。

### 明确修复方案
1. 在 `android/app/build.gradle.kts` 中读取 `project.findProperty("target-platform")`（映射 `android-arm → armeabi-v7a`、`android-arm64 → arm64-v8a`、`android-x64 → x86_64`）：
   - 在 `defaultConfig.externalNativeBuild.cmake` 中设置 `abiFilters(...)`，让 CMake **仅编译目标架构**（同时把 CI 打包编译耗时缩短一半以上）；
   - 在 `android.packaging.jniLibs.excludes` 中排除非目标架构的 `**/lib/<other_abi>/*.so`，彻底绕过 Flutter 插件对 `ndk.abiFilters` 的覆写，使 `arm64-v8a` APK 降至约 **38–39 MiB**。
2. 顺手将 `.github/workflows/` 下各 Android workflow 中的 `actions/cache@v4` 升级为 `actions/cache@v5`，消除 GitHub Actions 的 Node.js 20 弃用提示。

## 五、核心目标 3：阅读器双击缩放对齐长按倍率并增加平滑动画过渡

### 现状痛点
1. **倍率不统一**：长按单指放大（`ReaderLongPressZoomSurface`）默认缩放倍率为 **`1.75×`**，而阅读器双击放大（`_handleReaderDoubleTapZoom`）硬编码为 `2.5×`，同一阅读场景下两套快捷缩放观感割裂。
2. **缺少过渡动画**：`PinchZoomController.zoomTo()` 与 `PinchZoomController.reset()` 直接修改 `_scale`/`_offset` 并刷新，双击放大与双击复位均为瞬时硬切，不如长按缩放（`_animateScaleTo`）顺滑自然。

### 目标设计
1. **统一倍率来源**：
   - 将阅读器快捷放大默认倍率抽为共享常量（如 `kReaderQuickZoomScale = 1.75`），`ReaderLongPressZoomSurface.zoomScale` 与 `_handleReaderDoubleTapZoom` 共用，后续若开放倍率设置也保持单一来源；
   - 画质预览面板自动放大（`_openQualityPanel` 中的 `3.0×` / `2.5×`）专用于检查网点细线，保持独立高倍率，不与日常阅读双击混同。
2. **补齐平滑动画过渡**：
   - 在 `PinchZoomController`（`lib/widgets/pinch_zoomable.dart`）中新增带动画接口（如 `animateZoomTo(double targetScale, {Offset? focal, Duration duration, Curve curve})` 与 `animateReset({Duration duration, Curve curve})`），基于 `Ticker` 对 `_scale` 与 `_offset` 同步插值并每帧执行 `_clampOffset()`；
   - 保留无动画 `reset()` 供翻页切换、组件失活（`PinchZoomable.active` 置 `false`）及模式切换时瞬间复位使用；
   - 翻页单页、翻页双页（`_buildSpreadLeafRow`）与滚动模式（`_buildReaderImageGesture`）的双击放大和双击复位统一走动画入口；
   - 动画时长遵循 `adaptiveDuration`（系统开启减弱动画时自动退化为直跳），且在动画进行中遇捏合手势、单指平移、惯性滑行或再次双击时须立即打断旧动画并无缝衔接。
3. **焦点坐标校正**：
   - `_ReaderImageGesture`（`lib/pages/reader/reader_widgets.dart`）当前传出的是 `details.globalPosition`，而 `PinchZoomController.zoomTo` 按 `PinchZoomable` 局部视口尺寸计算焦点；顺手将双击坐标转换为对应 `PinchZoomable` 局部坐标，避免非全屏或宽屏偏移下放大中心漂移。

## 六、核心目标 4：「我的」页面整合阅读设置与缓存管理（含详细缓存管理）

### 现状痛点
1. **高频入口缺失或过深**：
   - 全部漫画/轻小说阅读偏好（翻页模式、双页布局、画质/超分模型、长按/双击缩放、状态栏显示、图片加载超时、小说排版主题等）目前只能先打开某部作品进入阅读器底部弹层修改，无法在「我的」页面统一预配；
   - 「缓存管理」仅藏在 `我的 → 通用设置 → 缓存管理`（`lib/pages/general_page.dart`），高频清理缓存或排查超分占用时不够直观。
2. **缓存管理覆盖不全、粒度偏粗**：
   - `<tmp>/kira_sr_disk_cache/`（`ReaderSrDiskCache`）、`<tmp>/kira_ncnn_cache/`（Vulkan pipeline 缓存）、`AppLogger` 日志文件及更新包临时残留尚未纳入 `CacheManagementPage` 统计与清理；
   - 图片缓存（`readerImageCache` / `novelIllustrationCache` / `DefaultCacheManager`）与轻小说正文缓存（`novel_text_cache_v1`）目前仅支持整类一键清空；已下载字体（`_FontCacheSectionCard`）与已下载 AI 超分模型（`_SrModelCacheSectionCard`）虽列出明细但仅提供整组删除，缺少逐项删除；
   - 顶部汇总区只有单行计数，缺少分类占比与「只清安全可再生缓存（不碰设置/历史/账号/离线下载）」的一键安全清理能力。

### 目标设计
1. **「我的」页面整合「阅读设置」入口与独立设置页**：
   - 在 `lib/pages/profile/profile_cards.dart` 的 `_buildGeneralSettingsCard` 中新增「阅读设置」入口（与「通用 / 外观 / 网络」并列），注册统一路由 `AppRoutes.readerSettings`（`lib/routing/app_router.dart`）指向新建的 `ReaderSettingsPage`（`lib/pages/reader_settings_page.dart`）；
   - `ReaderSettingsPage` 按分组或双 Tab 承接「**漫画阅读**」（阅读模式/方向/双页布局、画质增强与 AI 超分模型管理入口、长按/双击缩放、自动滚动、音量键/常亮/状态栏、图片加载与重试）与「**轻小说阅读**」（随 `UserManager.showNovel` 控制显隐：排版字号行距、对白样式、字体主题、独立状态栏）；
   - 尽量抽离可复用子组件与阅读器内弹层（`_ReaderSettingsPanel`、`NovelReaderSettingsSheet`）共享底层读写（统一走 `UserManager().reader`、`NovelReaderSettings`、`NovelReaderStatusSettings`），避免出现两套不同步的表单；其中依赖实时画面的参数（如遮罩亮度实时拖动、画质原图实时对比）在全局设置页采用常规配置项或标注「进入阅读器可实时预览」。
2. **「我的」页面新增「缓存管理」直达入口**：
   - 在 `lib/pages/profile/profile_cards.dart` 的 `_buildDataSettingsCard` 中新增「缓存管理」条目（与「下载中心 / 浏览历史 / 书签」并列），点击直达 `AppRoutes.cacheManagement`；
   - 副标题或尾部可异步展示当前总缓存占用体积，并在从缓存管理页返回后自动刷新体积；`general_page.dart` 中的原入口可视需要保留作兼容快捷入口或统一收口。
3. **缓存管理页（`lib/pages/cache_management_page.dart` 及 `lib/pages/cache_management/`）详细管理升级**：
   - **补全全部缓存域**：纳入持久化结构化超分缓存（`<app_support>/sr_cache/<comicPathWord>/<chapterUuid>/<profileId>/`，支持容量上限设置与按「漫画 → 章节 → 模型」明细清理）、旧版临时超分残留（`<tmp>/kira_sr_disk_cache/`）、ncnn Vulkan shader 缓存（`<tmp>/kira_ncnn_cache/`）、本地日志文件与更新包临时文件；
   - **细粒度逐项管理**：
     - 字体与 AI 超分模型卡片支持**单条删除**（删除当前启用字体/模型时同步回退偏好状态）；
     - 图片缓存、轻小说正文缓存及持久化超分缓存支持**展开查看明细**（按作品/章节/模型/文件大小排序）与逐项/多选清理；
     - 本地键值数据区支持**关键词搜索过滤**与**按体积排序**，便于快速定位异常大条目；
   - **可视化总览与安全清理分层**：
     - 顶部汇总升级为分类占用概览，明确区分「安全可再生缓存（图片/超分/临时文件）」「模型与字体」「离线下载（仅展示体积并提供跳转下载中心，防误删）」「本地偏好与历史」；
     - 提供「**一键清理可再生缓存**」快捷按钮，仅清理可安全重建的缓存，绝不触碰用户偏好、阅读历史、书签、凭据与离线下载；
   - 同步补齐 `lib/l10n/app_zh.arb` / `lib/l10n/app_zh_Hant.arb` 简繁文案并执行 `flutter gen-l10n`。

## 七、关键踩坑备忘

1. **`ncnn` SDK 版本锁定 `20250916`**：该版本由 `android-ndk-r28c` 构建，与 Flutter `3.44.2` 默认 NDK `28.2.13676358` ABI 精确匹配；`20260113+` 改用 NDK r29/r30（Clang 20/21 `libc++`），静态链接会报 `undefined symbol: std::__ndk1::__hash_memory`。升级 Flutter NDK 之前不要随意上调 `scripts/fetch_ncnn_sdk.py` 中的 `NCNN_VERSION`。
2. **原生崩溃红线（含实机偶发闪退必修排查）**：
   - **实机复现：翻一页漫画后在超分加载过程中仍存在小概率闪退**，下一阶段须结合真机 `adb logcat` / 崩溃栈重点排查并根治：
     - `ReaderSuperResController._putCache` / `clearCache` 与 `ReaderRestoreController` 淘汰缓存时同步 `dispose()` `ui.Image`，以及翻页打断（`bumpGeneration()`）期间 `toByteData()` / `decodeImageFromPixels()` / `RawImage` 帧绘制之间的竞态（改用「Worker 磁盘读原图 → 原生编码 WebP → 命中走 `FileImage`」架构后应彻底消灭 UI 线程 `ui.Image` 拷贝/手动 LRU 生命周期抖动）；
     - 同步复查 `kira_ncnn_sr.cpp` 与 `kira_restore_engine.cpp` 在翻页触发 `generation` 取消时的 Vulkan fence/command buffer 同步释放，确保取消退出前 GPU 提交已完全等待结束，杜绝驱动层段错误。
   - `kira_ncnn_sr.cpp` 中 `ncnn::create_gpu_instance()` 必须进程级单次初始化，不可反复 `destroy_gpu_instance()` 再重建（Android Vulkan / glslang 二次初始化会段错误）；
   - 严禁在后台原生 FFI/OpenMP/Vulkan 可能仍在执行时对 Worker Isolate 调用 `Isolate.kill(priority: Isolate.immediate)`；
   - 任何仍经由 UI 线程操作的 `ui.Image` 在传给异步 `toByteData()` 前必须 `.clone()` 并配对 `dispose()`；替换或释放渲染中的 `ui.Image` 必须延后到 `addPostFrameCallback` 帧尾，防止 Impeller 绘制已释放纹理。
3. **备份与版本号注意事项**：
   - 新增可备份 `ReaderSettings` 偏好时，务必在 `lib/backup/backup_category.dart` 对应类型集合（`_boolKeys` / `_intKeys` / `_doubleKeys` / `_stringKeys`）中准确登记，并跑 `test/backup/reader_layout_quality_backup_test.dart` 验证；
   - 浅克隆环境切勿用 `git rev-list --count HEAD` 生成 `versionCode`，必须基于 `pubspec.yaml` 既有 `+NNN` 严格单调递增（下一版本应 `>= +670`）；
   - 保持 `pubspec.lock` 不变，验证 `git diff --exit-code -- pubspec.lock`。
4. **缩放动画与缓存清理边界**：
   - `PinchZoomController` 新增动画 `Ticker` 必须在 `dispose()`、`reset()`、`stopFling()` 及新缩放手势开始时及时停止释放，防止 `Ticker` 泄漏或与手势平移打架；
   - 缓存管理改动前必读 `docs/persistence-and-cache.md`：绝不误删 `SecureCredentialStore` 保护凭据键与永久离线下载目录（`comic_downloads` / `novel_downloads`）；任何偏好删除后必须调用 `reloadRuntimeSettings()` 刷新内存单例；清理图片或 `sr_cache` 超分缓存时须同步清理内存图片缓存、失效对应章节的已超分页内存索引并与全局超分调度器串行化，防止在途任务写回脏文件或引用已删 WebP。
