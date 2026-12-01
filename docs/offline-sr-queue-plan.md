# 离线超分、后台保活、跨设备迁移与缓存架构交接文档

> 本文档记录截至 `v1.11.1`（`1.11.1+672`）的修复进度、根因定位、代码地图与实机跟踪项。

## 一、当前基线与最新进度

- **仓库与分支**：`makisekurse/kira`（`main`）。
- **本次发布正式版**：`v1.11.1`（`1.11.1+672`，在 `v1.11.0` / `1.11.0+671` 基础上完成全部 8 项实机反馈修复与回归验证）。
- **平台与工具链约束**：
  - 专注 **Android 端**（主发 `arm64-v8a`），CI 锁定 Flutter `3.44.2`（`.flutter-version`）、Android NDK `28.2.13676358`、`ncnn` SDK `20250916`；
  - 严禁修改 `pubspec.lock`（本地统一 `--no-pub`，提交前跑 `git diff --exit-code -- pubspec.lock`）；
  - 浅克隆环境严禁用 `git rev-list --count HEAD` 生成 `versionCode`，必须基于既有 `+NNN` 严格递增。

## 二、`v1.11.1` 已完成闭环的 8 项实机反馈

| # | 用户反馈问题 | 根因定位 | 修复落地与验证状态 |
| --- | --- | --- | --- |
| 1 | **缓存管理 → 超分磁盘缓存点开具体页出现大段白屏滑不到底** | `_SrDiskCacheSectionCard` 在单个 `Card` 内放无界三层嵌套 `ExpansionTile`，百话漫画撑破 Impeller 纹理上限 | **已完成 + 测试通过**：重构为显式展开态 + 扁平树行 + 有界 `ConstrainedBox` + 虚拟化 `ListView.builder`（独立 `ScrollController`），80 话虚拟化滚动回归测试通过 |
| 2 | **开着超分进漫画章节仍然闪退** | Real-CUGAN 两级 UNet 需 4 像素对齐 + 暂存显存未清 + L2 `ensureSlotPool()` 分配失败半残池 + 超分图漏 `ResizeImage` 封顶 + 双并发编码与转场期抢跑热身 | **已完成 + 测试通过**：`kira_ncnn_sr.cpp`、`kira_restore_engine.cpp`、`kira_restore_api.cpp`、`reader_settings.dart`、`reader_image_enhancer.dart`、`sr_queue_manager.dart`、`reader_chapter_data.dart` 全部加固；如实机仍有偶发闪退请引导打开「画质面板 → 运行诊断」核对 `sr_last_breadcrumb.json` |
| 3 | **开着超分进漫画先出原图、闪一下再切超分图** | `_loadChapter()` 未等待 AI 模型解析、`_onSrStateChanged()` 触发整页重绘拆建组件、切换未预解码 | **已完成 + 测试通过**：首帧前并发 `await _refreshActiveAiSrModel()`、`_mountedOriginalPageKeys` 避免拆换、升级 `ReaderEnhancedImage` 为 `precacheImage` 预解码 + 单 `Image(gaplessPlayback: true)` 单帧原地切换 |
| 4 | **章节不要乱标星，只有下载且超分完成的章节才标星** | 详情页与本地漫画页仅按缓存页数 `> 0` 标星；且本地漫画页原误引用 `chapter.totalPages` | **已完成 + 测试通过**：`SrChapterCacheInfo` + `markChapterBatchCompleted()`，修正 `local_comics_page.dart` 使用 `chapter.pageCount`，仅在完整下载且整话超分完成时标星，已补单测 |
| 5 | **`.kirapack` 资源包导出后无处删除、一直占空间** | 默认导出在 `<tmp>/kira_exports/`，此前无原地删除入口 | **已完成 + 测试通过**：`export_tab.dart` 新增导出完成卡「用完删除此包」与「已导出的暂存资源包」列表（单删/全部清理/分享/保存到手机目录）；`profile_page.dart` 缓存体积汇总已纳入 `kira_exports`；已补 `listExportedPacks`/`deleteExportedPack`/`clearExportedPacks` 单测 |
| 6 | **资源包自定义导出目录报 `PathAccessException`** | `_pickOutputDirectory()` 此前直接调 `FilePicker.getDirectoryPath()` 未申请 `MANAGE_EXTERNAL_STORAGE` 也未做可写探测，Android 10+ 公共/媒体目录直写被拒 | **已完成 + 测试通过**：改用 `pickDownloadDirectory()` 走权限申请与可写探测，新增「恢复默认」按钮与导出前二次可写检查（不可写可一键回退默认目录）；并在 `MainActivity.kt` + `SafFileExporter` 新增免权限 Android SAF 流式「保存到手机目录」（256 KB 分块支持数 GB 包），同时对非 ASCII/超长文件名做安全截断与 FUSE 跨卷重命名兜底 |
| 7 | **导出资源包入口太隐蔽** | 此前仅下载中心右上角一个无文字小图标 | **已完成 + 测试通过**：在「我的」页新增「离线资源包导入/导出」入口项、下载中心顶栏改为显性「导入/导出」文字按钮、本地漫画详情页与缓存管理页（超分卡片 & 离线下载卡片）均新增直达入口 |
| 8 | **一键清理误删跨设备导入的超分成果且无法分项选择** | 导入的超分数据此前无来源保护标记，且一键清理与「清空超分缓存」直接 `clearAll()` 删空整个 `sr_cache/` 并误删 `kira_exports` | **已完成 + 测试通过**：`OfflinePackService.importPack()` 调用 `SrDiskCache.markChapterImported()` 写入 `imported: true`（免疫 LRU 淘汰与默认清理）；`SrDiskCache` 新增 `clearRegenerable()` / `clearProtected()`；缓存管理一键清理升级为分项勾选弹窗（逐项展示体积与后果，默认保护导入/已下载超分成果与 `.kirapack` 导出包）；超分卡片「清空」亦默认保留受保护章节并在列表标出「已导入·受保护 / 已下载」；已补完整单测与 Widget 回归测试 |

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

## 六、`v1.11.1` 发布后实机复测要点

1. 验证「我的 → 离线资源包导入/导出」、下载中心顶栏「导入/导出」、本地漫画详情页与缓存管理页各入口均直达且流程通畅。
2. 验证 `.kirapack` 导出：默认暂存目录导出后使用「保存到手机目录（Android SAF 流式写入）」写入 `Download/` 或 `Movies/`；选择自定义目录时正常引导授权并探测可写性。
3. 验证跨设备导入 `.kirapack` 后，在「缓存管理 → 持久化超分缓存」能看到「已导入·受保护」标记；点「一键清理可再生缓存」弹出分项勾选框，导入/已下载超分成果与 `.kirapack` 导出包默认未勾选，直接点清空后毫发无损。
4. 若开启超分进章在特定机型上仍有偶发闪退，打开「阅读器画质面板 → 运行诊断」复制「上次原生中断留痕」，即可精准定位剩余唯一堆栈。
