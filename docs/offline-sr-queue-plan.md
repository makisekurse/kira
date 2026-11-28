# 离线多话超分队列与包体瘦身交接规划

> 本文档记录 `v1.9.1`（`1.9.1+669`，提交 `f24dc87`）之后下一阶段的开发目标、既有代码地图、已定位问题与避坑要点，便于新会话直接承接。

## 一、当前基线与约束

- **仓库与分支**：`makisekurse/kira`（`main`），最新正式版 `v1.9.1`（`1.9.1+669`，commit `f24dc87`），`CI` 预发布已同步。
- **平台范围**：专注 **Android 端**（`arm64-v8a` / `armeabi-v7a` / `x86_64`），不主动投入 iOS / 桌面端原生适配，仅保持 Dart 侧跨平台编译与优雅降级。
- **工具链基线**：Flutter `3.44.2`（见 `.flutter-version`），Android 默认 `ndkVersion = 28.2.13676358`（NDK r28c）。
- **发版规范**：见 `.claude/skills/release/SKILL.md`（已精简为单次确认或明确目标后一站式发版；注意 `makisekurse/kira` 推送 tag 后若未自动触发 `release.yml`，通过 `gh workflow run release.yml --ref main -f tag_name=<tag>` 触发）。

## 二、既有超分与下载代码地图

| 模块 | 关键文件与符号 | 当前职责 |
| --- | --- | --- |
| L2 离线 Vulkan（1×/2×） | `android/app/src/main/cpp/kira_restore_engine.cpp`、`kira_restore_api.cpp`、`lib/pages/reader/reader_restore_engine.dart`（`ReaderRestoreController`、`VulkanRestoreBackend`） | KAKV v1/v2 分块计算，内置 10 个 1× Anime4K 与 4 个 2× ArtCNN/Anime4K 模型 |
| L3 AI ncnn 2× | `android/app/src/main/cpp/kira_ncnn_sr.cpp`、`kira_ncnn_sr.map`、`scripts/fetch_ncnn_sdk.py`、`lib/pages/reader/reader_ncnn_sr_engine.dart`（`ReaderSuperResController`、`NcnnSuperResBackend`） | 锁定 `Tencent/ncnn 20250916`，Vulkan FP16 + CPU 兜底，4 款按需模型 + 自定义 `.param/.bin` 导入 |
| AI 模型管理 | `lib/pages/reader/reader_sr_models.dart`、`lib/pages/reader/reader_sr_model_manager.dart`、`lib/pages/reader/reader_sr_model_sheet.dart` | 模型清单、SHA-256 校验下载、导入删除与缓存管理接入 |
| 现有磁盘缓存与预热（待升级） | `lib/pages/reader/reader_sr_disk_cache.dart`（`ReaderSrDiskCache`）、`lib/pages/reader/reader_image_pipeline.dart`（`_scheduleNextPageEnhancementPrefetch`、`_toggleChapterWarmup`） | 仅挂在 `ReaderPage` 生命周期内，输出 PNG 存 `<tmp>/kira_sr_disk_cache/`（256 MiB LRU） |
| 既有离线下载与前台保活 | `lib/utils/download_manager.dart`（`DownloadManager`）、`pubspec.yaml` 已集成 `flutter_foreground_task` | 多话离线下载队列、本地章节目录持久化与 Android 前台通知栏保活 |

## 三、核心目标 1：全局后台多话离线超分队列

### 现状痛点
1. 现有「预热本话」入口藏在 `阅读页 → 设置 → 画质增强 → 面板底部`，操作路径过深。
2. 生命周期绑定在 `ReaderPage`，退回目录、切后台或锁屏即中断，且仅支持单话。
3. 使用重型 AI 模型（如 `Real-CUGAN Pro`）时，实时推理速度（1–3 秒/页）天然追不上阅读翻页速度，必须依赖离线批量提前计算。
4. 当前临时缓存存放在 `<tmp>` 且采用未压缩/无损 PNG（2–5 MB/页），既占空间又易被系统回收，且不带章节离线元数据，无法保证断网独立阅读。

### 目标架构设计

#### 1. 全局后台任务队列（脱离 `ReaderPage`）
- 新建全局单例队列服务（如 `lib/utils/sr_queue_manager.dart`，参考 `DownloadManager` 模式），统一托管跨章节、跨漫画的离线超分任务，支持 `queued / running / paused / completed / failed`。
- **Android 前台保活**：复用 `flutter_foreground_task`，队列运行时在通知栏展示实时进度（如 `正在超分《漫画名》第 3/10 话 · 12/24 页`）与暂停/停止动作，锁屏或切其他 App 不断算。
- **断点续算**：逐页原子落盘并持久化已完成页索引；中断、暂停或进程重启后从下一未完成页继续，不重复计算。
- **阅读优先与护机策略**：
  - 检测到 `ReaderPage` 正在前台主动推理时自动暂停/让出后台 GPU 队列，避免争抢显存与掉帧；
  - 提供可选护机开关：「仅充电时运行后台超分」「电量低于 20% 自动暂停」。

#### 2. 多入口交互
- **漫画详情页章节多选**：
  - 支持多选章节后一键「**下载并超分**」（按章串联：下载完成即入超分队列）；
  - 对已下载章节支持多选「**批量离线超分**」（可选本次使用的模型：L2 离线 2× 或已下载的 L3 AI 2× 模型）。
- **下载管理页**：新增「超分队列」视图或章节徽标，可查看排队进度、已超分标记、暂停/恢复/取消/清空。
- **阅读器轻量联动**：支持配置「进入阅读时后台顺延超分后续 N 话」（自定义 `关闭 / 1 / 3 / 5 / 10 话`），直接派发到全局队列，离开阅读页仍继续运行；精简掉画质面板里笨重的旧单话临时预热逻辑。

#### 3. 持久化存储与编码优化（真正断网秒看）
- **编码格式升级**：放弃大体积 PNG，改用高质量有损压缩（优先 **WebP q=90–92** 或 **JPEG q=92**），单页体积缩小 5–8 倍（每话 20 页约 10–15 MB），画质肉眼近似无损且翻页解码更快。
  - 若需要编码器依赖，优先验证 Android 原生 `Bitmap.compress(WEBP_LOSSY / JPEG)` 经 MethodChannel 或 FFI/C++ 实现（零新增 Dart 第三方依赖，保持 `pubspec.lock` 稳定）。
- **两种存储模式供用户自选**：
  1. **替换离线原图（推荐，最省空间）**：超分完成后原子替换 `DownloadManager` 对应本地章节图并记录已超分元数据（模型 ID + 倍率），断网打开直接以原生速度加载高清图，不占双份空间，且阅读页自动跳过二次重复超分。
  2. **独立持久化超分缓存（保留原图）**：存入应用持久化目录（而非 `<tmp>`），支持用户自定义容量上限（`500 MB / 1 GB / 2 GB / 不限`）与独立清理入口，接入 `CacheManagementPage`。

## 四、核心目标 2：Android APK 包体瘦身（55.5 MB → ~38 MB）与 CI 清理

### 已验证根因
- `v1.9.1` 引入 `kira_ncnn_sr.map` + `--exclude-libs,ALL` 后，单架构 `libkira_ncnn_sr.so` 已从 `8.76 MiB` 缩至 `7.5 MiB`，但 `kira-v1.9.1-669-arm64-v8a.apk` 仍为 `55.48 MiB`。
- 实查 Flutter `3.44.2` 源码 `FlutterPlugin.kt`（`configureAbiWithoutSplits`）确认：其内部在配置阶段执行 `extension.defaultConfig.ndk { abiFilters.clear(); abiFilters.addAll(PLATFORM_ABI_LIST) }`，直接覆盖了 `android/app/build.gradle.kts` 中写入的 `defaultConfig.ndk.abiFilters`，导致每个单架构 APK 仍同时打包了 `arm64-v8a` / `armeabi-v7a` / `x86_64` 三套 `libkira_ncnn_sr.so` 与 `libkira_restore.so`（白白浪费约 `16.5 MiB`）。

### 明确修复方案
1. 在 `android/app/build.gradle.kts` 中读取 `project.findProperty("target-platform")`（映射 `android-arm → armeabi-v7a`、`android-arm64 → arm64-v8a`、`android-x64 → x86_64`）：
   - 在 `defaultConfig.externalNativeBuild.cmake` 中设置 `abiFilters(...)`，让 CMake **仅编译目标架构**（同时把 CI 打包编译耗时缩短一半以上）；
   - 在 `android.packaging.jniLibs.excludes` 中排除非目标架构的 `**/lib/<other_abi>/*.so`，彻底绕过 Flutter 插件对 `ndk.abiFilters` 的覆写，使 `arm64-v8a` APK 降至约 **38–39 MiB**。
2. 顺手将 `.github/workflows/` 下各 Android workflow 中的 `actions/cache@v4` 升级为 `actions/cache@v5`，消除 GitHub Actions 的 Node.js 20 弃用提示。

## 五、关键踩坑备忘

1. **`ncnn` SDK 版本锁定 `20250916`**：该版本由 `android-ndk-r28c` 构建，与 Flutter `3.44.2` 默认 NDK `28.2.13676358` ABI 精确匹配；`20260113+` 改用 NDK r29/r30（Clang 20/21 `libc++`），静态链接会报 `undefined symbol: std::__ndk1::__hash_memory`。升级 Flutter NDK 之前不要随意上调 `scripts/fetch_ncnn_sdk.py` 中的 `NCNN_VERSION`。
2. **原生崩溃红线**：
   - `kira_ncnn_sr.cpp` 中 `ncnn::create_gpu_instance()` 必须进程级单次初始化，不可反复 `destroy_gpu_instance()` 再重建（Android Vulkan / glslang 二次初始化会段错误）；
   - 严禁在后台原生 FFI/OpenMP/Vulkan 可能仍在执行时对 Worker Isolate 调用 `Isolate.kill(priority: Isolate.immediate)`；
   - `ui.Image` 传给异步 `toByteData()` 前必须 `.clone()` 并配对 `dispose()`；替换或释放渲染中的 `ui.Image` 必须延后到 `addPostFrameCallback` 帧尾，防止 Impeller 绘制已释放纹理。
3. **备份与版本号注意事项**：
   - 新增可备份 `ReaderSettings` 偏好时，务必在 `lib/backup/backup_category.dart` 对应类型集合（`_boolKeys` / `_intKeys` / `_doubleKeys` / `_stringKeys`）中准确登记，并跑 `test/backup/reader_layout_quality_backup_test.dart` 验证；
   - 浅克隆环境切勿用 `git rev-list --count HEAD` 生成 `versionCode`，必须基于 `pubspec.yaml` 既有 `+NNN` 严格单调递增（下一版本应 `>= +670`）；
   - 保持 `pubspec.lock` 不变，验证 `git diff --exit-code -- pubspec.lock`。
