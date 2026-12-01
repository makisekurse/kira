# 离线超分、后台保活、跨设备迁移与缓存架构交接文档

> 本文档记录截至 `v1.11.0`（`1.11.0+671`，已发布正式版）之后的**在途修复进度**、已定位根因、代码地图与新会话接手清单，便于新对话直接继续验证、收尾并发布 `v1.11.1`（`1.11.1+672`）。

## 一、当前基线与最新进度

- **仓库与分支**：`makisekurse/kira`（`main`）。
- **最新已发布正式版**：`v1.11.0`（`1.11.0+671`，commit `017208f`，GitHub Release 与 `CI` 预发布均已同步）。
- **待发布版本**：`v1.11.1`（`1.11.1+672`，尚未改 `pubspec.yaml`、尚未打 tag 与发包）。
- **当前代码进度**：针对用户在 `v1.11.0` 实机反馈的 **5 个问题**，**代码修复已全部落盘并推送到 `main`**，但**尚未跑完单元测试、未做真机/专项二次复查，也尚未走 `v1.11.1` 发版流程**。新会话接手后请优先审查与补测这 5 项修复，再发布 `v1.11.1`。另有用户最新实机反馈的 **3 个新问题尚未改代码**（自定义导出目录报 `PathAccessException`、导出入口隐蔽、一键清理误删从平板导入的超分资源包且不可选择），详见「二之二」。
- **平台与工具链约束**：
  - 专注 **Android 端**（主发 `arm64-v8a`），CI 锁定 Flutter `3.44.2`（`.flutter-version`）、Android NDK `28.2.13676358`、`ncnn` SDK `20250916`；
  - 严禁修改 `pubspec.lock`（本地统一 `--no-pub`，提交前跑 `git diff --exit-code -- pubspec.lock`）；
  - 浅克隆环境严禁用 `git rev-list --count HEAD` 生成 `versionCode`，下一发版版本号必须是 **`1.11.1+672`**；
  - `makisekurse/kira` 推送 tag 后若 `release.yml` 未自动触发，立即执行 `gh workflow run release.yml --ref main -f tag_name=v1.11.1`。

## 二、待收尾的 5 项实机反馈与当前修复状态

| # | 用户反馈问题 | 根因定位 | 当前进度（已改代码） | 新会话待办 |
| --- | --- | --- | --- | --- |
| 1 | **缓存管理 → 超分磁盘缓存点开具体页出现大段白屏滑不到底** | `_SrDiskCacheSectionCard` 在单个启用 `Clip.hardEdge` + `elevation` 的 `Card` 内放了无界三层嵌套 `ExpansionTile`，百话漫画撑出上万物理像素击穿 Android Impeller 纹理/裁切上限 | **已修复代码 + 已写回归测试**：重构 `lib/pages/cache_management/section_overview_and_sr.dart` 与 `lib/pages/cache_management_page.dart` 为显式展开态 + 扁平树行 + 有界 `ConstrainedBox` + 虚拟化 `ListView.builder`（含独立 `ScrollController` 与 `Scrollbar`）；在 `test/pages/cache_management_page_test.dart` 补了 80 话大列表回归测试 | 跑 `flutter test --no-pub test/pages/cache_management_page_test.dart` 验证通过 |
| 2 | **开着超分进漫画章节仍然闪退** | 定位到 5 处高危叠加根因：① `kira_ncnn_sr.cpp` 边缘 tile 仅 2 像素对齐，Real-CUGAN 两级 UNet 下采样需 **4 像素对齐**（非 4 倍数图如 `750×1062` 触发跳连形状不匹配崩溃）且 `use_sync_gap_` 跨 extractor 注入在部分移动 GPU 易毁分配器；② `kira_ncnn_sr.cpp` 的 `blob_vkallocator_`/`staging_vkallocator_` 从未在每页结束后 `.clear()` 导致统一显存跨页累积 OOM；③ `kira_restore_engine.cpp` 的 `ensureSlotPool()` 中途失败未调用 `destroySlotPool()`，导致 `pool_dim_` 残留而 `inter_images_*` 缺失越界 `SIGSEGV`；④ `ReaderEnhancedImage` 漏掉 `ResizeImage` 纹理封顶直接解 48 MB 4K/6K 原尺寸图，叠加 `_maxConcurrentEncodes=2` 双 48 MB Bitmap 与 384/512 大 tile 撑爆峰值内存；⑤ 进章转场期间 `warmUpForProfile` 与 Flutter Impeller 抢占 Vulkan 驱动锁 | **已修复全部 5 处代码**：`kira_ncnn_sr.cpp` 改 4 像素对齐 + RAII 每页清理暂存分配器 + 关闭不稳定的跨 pass `gap` 注入 + 收紧安全 tile 上限；`kira_restore_engine.cpp` & `kira_restore_api.cpp` 修复池分配失败清理、空指针校验并封顶 2× tile 至 `384`；`reader_settings.dart` 收紧默认 tile（ncnn `192/256/384`、restore `256/320/384`）；`reader_image_enhancer.dart` 补齐 `ResizeImage` 封顶；`sr_queue_manager.dart` 降 `_maxConcurrentEncodes` 为 `1`；`reader_chapter_data.dart` 移除转场期抢跑 `warmUpForProfile` | **重点复核**：① 跑相关单测与 C++ 交叉编译（或由 CI 编译验证无告警）；② 建议引导用户打开「画质面板 → 运行诊断」核对上次原生崩溃留痕（`sr_last_breadcrumb.json`）确认实际崩在 L2 还是 L3 还是编解码/Impeller，如还有其他原生堆栈继续深挖 |
| 3 | **开着超分进漫画每次都会闪一下再出超分图**（用户补充细节：**不是一进来直接闪**，而是**先正常显示原图，然后闪一下，再切成超分图**，即闪烁发生在「原图 → 超分图」的切换瞬间） | ① `_loadChapter()` 未等待 `_refreshActiveAiSrModel()` 就结束 `_loading`，首帧漏认 AI 模型先挂原图再切超分；② `_onSrStateChanged()` 每算完一页都对整个 `ReaderPage` 调 `setState()`，导致 `_buildImage()` 拆掉正在展示的 `CachedNetworkImage`/`ReaderEnhancedImage` 换成全新的 `Image(key: reader-sr-direct-...)`，新图解码前 `frame==null` 闪出暗底占位；③ `ReaderEnhancedImage` 切换时重建 `AnimatedSwitcher` 且未预解码 | **已修复代码**：`reader_chapter_data.dart` 在首帧前并发 `await _refreshActiveAiSrModel()`；`reader_page.dart` 的 `_onSrStateChanged()` 仅在画质面板/工具栏打开时重刷整页，并增加 `_mountedOriginalPageKeys`；`reader_image_pipeline.dart` 对已走原图挂载的页不再拆换成直出组件；`reader_image_enhancer.dart` 升级为先 `precacheImage` 预解码再由同一 `Image(gaplessPlayback: true)` 单帧原地切换 | 跑 `test/pages/reader/` 下相关阅读器测试（如有），确认无回归且需注意单测中 `precacheImage` 与 fake async 兼容 |
| 4 | **章节不要乱标星，只有下载且超分完成的章节才标星** | `comic_detail_build.dart` 与 `local_comics_page.dart` 仅按 `(_srCachedCounts[uuid] ?? 0) > 0` 判断，普通在线看图缓存了 1 页或未超分完也标星 | **已修复代码**：`sr_disk_cache.dart` & `sr_disk_cache_inventory.dart` 新增 `SrChapterCacheInfo`（`maxPages` + `batchCompleted`）、`scanComicChapterCacheInfo()` 与 `markChapterBatchCompleted()`；`sr_queue_batch.dart` 在 P2 整话无失败完成时写入 `batchCompleted: true`；`comic_detail_page.dart`/`comic_detail_build.dart` 仅在 `isDownloaded && srInfo.isCompleteFor(chapter.size)` 时标星；`local_comics_page.dart` 仅在 `!chapter.isPartial && srInfo.isCompleteFor(chapter.totalPages)` 时标星 | 补 1 个单测验证：未下载在线缓存不标星、已下载部分超分不标星、已下载整话完成/批量完成才标星 |
| 5 | **`.kirapack` 资源包导出后无处删除、一直占空间** | 默认导出在 `<tmp>/kira_exports/`，导出页只展示路径和分享按钮，既无原地删除入口也未接入缓存管理 | **已修复代码**：`offline_pack_service.dart` 新增 `OfflinePackExportFile`、`listExportedPacks()`、`deleteExportedPack()`、`clearExportedPacks()`；`export_tab.dart` 在导出完成卡片新增「用完删除此包」按钮，并在导出页顶部展示「已导出的暂存资源包」列表（单删/分享/全部清理）；`cache_models.dart`/`section_load.dart`/`section_cleanup_extra.dart` 将 `kira_exports` 纳入「缓存管理 → 其他临时缓存」与「一键清理可再生缓存」 | 补单测验证 `listExportedPacks`/`deleteExportedPack`/`clearExportedPacks` 及缓存管理一键清理会同步删除 `kira_exports`；检查 `profile_page.dart` 缓存体积汇总是否也顺手把 `kira_exports` 算进去 |

## 二之二、用户实机新反馈的未处理问题（仅记录，尚未改代码）

> 以下 3 项为用户最新实机使用中暴露的问题，**本次只登记、未动任何代码**。新会话接手时需与上表 5 项一并处理，其中第 ③ 项会让用户跨设备迁移来的成果直接丢失，优先级最高，必须先修。

| # | 用户反馈问题（如实记录） | 已知线索 / 初步怀疑（待验证） | 新会话待办 |
| --- | --- | --- | --- |
| ① | **资源包导出位置一旦自定义成别的目录就报错**：导出时提示 `PathAccessException: Cannot create file, path = '/storage/emulated/0/Movies/廟不可言_20261.…'`（用户截图中路径被截断，原样记录），默认导出位置则正常 | `export_tab.dart` 的 `_pickOutputDirectory()` 用 `FilePicker.getDirectoryPath()` 拿到公共目录路径后，`offline_pack_service.dart` 直接用 `dart:io` 的 `File(outputPath)` + `$outputPath.tmp` 临时文件写入。Android 10+ 分区存储下，应用对 `/storage/emulated/0/Movies/` 等公共目录无直接文件写权限（Manifest 虽声明了 `MANAGE_EXTERNAL_STORAGE`，但运行时未必授予），且 `Movies/` 等媒体目录只允许写对应媒体类型，`.kirapack`/`.tmp` 非媒体文件会被拒绝 | 取真实异常的完整 `OSError`（errno）确认根因；方案可选：改走 SAF（`saveFile`/文档树 URI 流式写入）、或先导出到应用私有目录再复制/分享到用户选的位置、或运行时检查并引导授予“所有文件访问权限”；同时检查非 ASCII 文件名与截断后的文件名生成逻辑 |
| ② | **导出资源包入口太隐蔽**：要先进「下载中心」，再点右上角一个很小的图标才能进入导入/导出页，用户差点找不到 | 入口仅为 `download_center_page.dart` AppBar 右上角的 `IconButton(Icons.swap_horiz_rounded)`（tooltip「离线与超分资源包导入/导出」），无文字标签、无其他入口 | 增加显性入口（如下载中心内带文字的按钮/卡片、「我的」页或缓存管理页入口、漫画详情/本地漫画多选菜单直达导出），至少把图标改为带文字的按钮 |
| ③ | **「一键清理可再生缓存」把用户从平板导入的超分资源包内容一起删了**（注意：被删的是**跨设备导入**进来的超分数据，不是本机导出的 `.kirapack` 文件），而且这个一键清理**根本不能选择删什么**，用户无从得知也无法避免误删 | 已核对代码：`offline_pack_service.dart` 导入 `.kirapack` 时把超分图**直接合并写入 `<app_support>/sr_cache/`**，导入完就和本机在线看图产生的超分缓存混在一起，没有任何「导入来源」标记。而 `section_cleanup_extra.dart` 的 `_safeCleanRegenerableCaches()` 把整个超分磁盘缓存当作「可再生」，直接调 `SrDiskCache.instance.clearAll()`（`sr_disk_cache_inventory.dart`，整个 `sr_cache` 目录 `delete(recursive: true)`）。v1.11.0 做的「已下载/导入章节防 LRU 淘汰保护」只在自动容量回收（`protectedChapterKeys`）里生效，**对手动 `clearAll` 不起作用**。导入的超分数据是在另一台设备上花大量 GPU 时间算出来的，对本机来说**不可再生**，却被当缓存一并清掉；一键清理也没有分项勾选和明细确认。另外上表第 5 项把本机导出目录 `kira_exports` 也划进了一键清理，同样有误删用户成果文件的风险 | ① 导入的超分数据要打上来源/保护标记（例如在 `_meta.json` 记 `imported: true`，或者单独放一个目录），一键清理和「清空超分缓存」默认**跳过**导入数据和已下载章节的超分数据，只清在线浏览时自动生成、能重算的部分；② 一键清理改成弹窗分项勾选，每项显示体积，导入和导出这类用户成果默认不勾选，删之前明确说明后果；③ 顺带把 `kira_exports` 移出一键清理，并反转上表第 5 项中「一键清理会同步删除 `kira_exports`」的单测预期 |

## 三、已完成里程碑（`v1.10.0` → `v1.11.0` 已发版）

- **结构化持久化超分缓存与全局调度（`v1.10.0`）**：`<app_support>/sr_cache/` 持久化缓存、`SrQueueManager` 三档优先级（`P0/P1/P2`）与在途复用、单架构 APK 瘦身（`55.5 MB → ~39 MB`）、双击 `1.75×` 平滑缩放动画、「我的」页集成阅读设置与缓存管理。
- **三级流水线提速、真后台保活、连续删与双设备迁移（`v1.11.0`）**：
  - 「预解码(N+1) ‖ GPU 推理(N) ‖ 异步编码(N-1)」三级流水线、硬件加速 `JPEG q=92`（透明回退 `WebP`）、`VkPipelineCache`；
  - `flutter_foreground_task` 前台服务 + `WakeLock`/`WiFiLock` 后台保活闭环、下载中心保活诊断条、通知栏暂停按钮与队列常亮开关；
  - 双设备 `.kirapack` 流式零重压导出/导入、导入前超分上限预警与一键扩容、跨档位 `0 ms` 直出复用与已下载/导入章节防 LRU 淘汰保护；
  - 缓存管理超分原地静默刷新、本次会话免确认连续删与批量删除章节。

## 四、核心模块代码地图

| 模块 | 关键文件与符号 | 职责 |
| --- | --- | --- |
| L2 离线 Vulkan（1×/2×） | `android/app/src/main/cpp/kira_restore_engine.cpp`、`kira_restore_api.cpp`、`vk_loader.h`、`lib/pages/reader/reader_restore_engine.dart` | KAKV v1/v2 分块计算、`VkPipelineCache`、安全池重建与 2× tile 上限封顶 |
| L3 AI ncnn 2× | `android/app/src/main/cpp/kira_ncnn_sr.cpp`、`kira_ncnn_sr.map`、`scripts/fetch_ncnn_sdk.py`、`lib/pages/reader/reader_ncnn_sr_engine.dart` | 锁定 `Tencent/ncnn 20250916`，4 像素对齐 UNet tile、RAII 每页清显存池与安全 tile 预算 |
| 原生离屏编解码 | `android/app/src/main/kotlin/io/github/caolib/kira/SrImageCodecChannel.kt`、`lib/utils/sr_image_codec.dart` | 独立解码/编码线程池、分带流式读 raw（无 48 MB mmap 峰值）、智能 JPEG/WebP 落盘 |
| 持久化超分缓存与清点 | `lib/utils/sr_disk_cache.dart`（`SrDiskCache`、`peekBestCachedPageSync`、`scanComicChapterCacheInfo`、`markChapterBatchCompleted`）、`lib/utils/sr_disk_cache_inventory.dart`（`SrChapterCacheInfo`） | `<app_support>/sr_cache/` 读写、跨模型直出、防淘汰 LRU、完成态追踪与树状清点 |
| 全局超分队列与三级流水线 | `lib/utils/sr_queue_manager.dart`（`SrQueueManager`）、`lib/utils/sr_queue_batch.dart`、`lib/utils/sr_diagnostics.dart` | 单通道调度、`P0/P1/P2` 抢占礼让、单并发异步编码（`_maxConcurrentEncodes=1`）、崩溃留痕与三阶段耗时统计 |
| 阅读器零闪渲染与画质设置 | `lib/pages/reader_page.dart`、`lib/pages/reader/reader_chapter_data.dart`、`reader_image_pipeline.dart`、`reader_image_enhancer.dart`（`ReaderEnhancedImage`）、`lib/models/reader_settings.dart` | 首帧前解析 AI 模型、预解码 + 单 `Image(gaplessPlayback: true)` 零闪升级、超分纹理尺寸封顶 |
| 章节完成星标 | `lib/pages/comic_detail_page.dart`、`lib/pages/comic_detail/comic_detail_build.dart`、`lib/pages/local_comics_page.dart` | 仅对「已完整下载且整话超分完成」的章节展示星标 |
| 双设备 `.kirapack` 迁移与清理 | `lib/utils/offline_transfer/offline_pack_service.dart`（`OfflinePackService`、`OfflinePackExportFile`）、`lib/pages/offline_transfer/export_tab.dart`、`import_tab.dart` | 流式打包导入、已导出暂存包列表、单删/分享/一键清空 |
| 缓存管理页 | `lib/pages/cache_management_page.dart`、`lib/pages/cache_management/section_overview_and_sr.dart`（`_SrDiskCacheSectionCard`）、`cache_models.dart`、`section_load.dart`、`section_cleanup_extra.dart` | 有界虚拟化超分列表、连续/批量删、`kira_exports` 临时包统计与一键安全清理 |

## 五、关键踩坑备忘

1. **`ncnn` SDK 锁定 `20250916`**：匹配 NDK r28c（`28.2.13676358`），升级 NDK 前不要改动 `scripts/fetch_ncnn_sdk.py`。
2. **原生 Vulkan / ncnn 红线**：
   - `ncnn::create_gpu_instance()` 仅进程级单次初始化，绝不反复销毁重建；严禁 `dlclose(libvulkan.so)`；
   - Real-CUGAN 等两级 UNet 模型 tile 必须 **4 像素对齐**，每页结束必须清理 `blob_vkallocator_`/`staging_vkallocator_`；
   - `kira_restore_engine.cpp` 中 `ensureSlotPool()` 任意分配失败都必须调用 `destroySlotPool()` 归零状态，严禁留下半残池。
3. **Flutter 列表与 `Card` 红线**：
   - 严禁在单个 `Card(clipBehavior: Clip.hardEdge)` 内放无界多层 `ExpansionTile`，长列表必须使用 `ConstrainedBox(maxHeight: ...)` + `ListView.builder`；
   - 位于 `ExpansionTile(PageStorageKey)` 内的 `ListView.builder` 必须有独立 `PageStorageKey` 或独立 `ScrollController`，避免 `bool` 强转 `double?` 崩溃。
4. **本地测试环境提醒**：
   - 本地 VM Flutter 版本（`3.50.0`）高于 CI（`3.44.2`），`flutter analyze --no-pub` 过滤掉 `material.dart` / `GlobalMaterialLocalizations` 弃用 info 即可；测试与分析命令务必带 `--no-pub` 并保持 `pubspec.lock` 零改动。

## 六、新会话接手后执行步骤（快速出 `v1.11.1`）

1. 先检查 `git status` 与最近提交，确认 5 项修复改动完整；顺手检查 `lib/pages/local_comics_page.dart` 的 `hasCompletedSr` 传参（`_buildSelectedGroupChapterSliver` 处确认已改用 `_srChapterCacheInfo`）以及 `lib/pages/profile_page.dart` 缓存体积统计是否纳入 `kira_exports`。
2. 跑 `dart format`（仅改动文件）、`flutter analyze --no-pub`，并执行相关测试集：
   - `test/pages/cache_management_page_test.dart`
   - `test/utils/sr_disk_cache_test.dart`
   - `test/utils/sr_queue_manager_test.dart`
   - `test/utils/offline_transfer/offline_pack_service_test.dart`
   - `test/pages/reader/` 下超分相关单测
   - 补齐「章节星标规则」与「`.kirapack` 暂存包列出/删除」单测。
3. 核验 `git diff --exit-code -- pubspec.lock`，修改 `pubspec.yaml` 为 `1.11.1+672`，覆写 `docs/CHANGELOG.md`，提交并打 tag `v1.11.1`，执行 `git push --atomic origin main v1.11.1` 后手动触发 `gh workflow run release.yml --ref main -f tag_name=v1.11.1` 并 `gh run watch` 直到 Release `v1.11.1` 与 `CI` 同步完成。
4. 实机验证后若仍有偶发闪退，请让用户打开「阅读器画质面板 → 运行诊断」截图/复制「上次原生中断留痕」，即可精准定位剩余唯一堆栈。
