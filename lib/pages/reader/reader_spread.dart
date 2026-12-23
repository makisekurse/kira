import 'package:flutter/painting.dart';

import '../../models/chapter.dart';
import '../../models/reader_settings.dart';

/// 翻页模式中的原始页面条目（在连续阅读链中的平坦视图）。
class ReaderSpreadPageEntry {
  final int globalIndex;
  final int chapterIndex;
  final int localIndex;
  final String chapterUuid;
  final String source;

  const ReaderSpreadPageEntry({
    required this.globalIndex,
    required this.chapterIndex,
    required this.localIndex,
    required this.chapterUuid,
    required this.source,
  });

  String get key => '$chapterUuid:$localIndex';
}

/// 章节内用户自定义的强制双页配对（0-based 相邻章内页索引）。
///
/// 在双页阅读流中优先级高于横图自动单页拆分与首张单页设置；
/// [reversed] 为 true 时对本组显式互换视觉左右顺序（覆盖默认 LTR/RTL）。
class ReaderCustomSpreadPair {
  final int firstLocalIndex;
  final int secondLocalIndex;
  final bool reversed;

  const ReaderCustomSpreadPair({
    required this.firstLocalIndex,
    required this.secondLocalIndex,
    this.reversed = false,
  }) : assert(firstLocalIndex >= 0 && secondLocalIndex == firstLocalIndex + 1);

  bool containsLocalIndex(int localIndex) =>
      localIndex == firstLocalIndex || localIndex == secondLocalIndex;

  @override
  bool operator ==(Object other) =>
      other is ReaderCustomSpreadPair &&
      other.firstLocalIndex == firstLocalIndex &&
      other.secondLocalIndex == secondLocalIndex &&
      other.reversed == reversed;

  @override
  int get hashCode => Object.hash(firstLocalIndex, secondLocalIndex, reversed);
}

/// 翻页模式的一个展示页组：单页（1 张）或双页拼页（2 张）。
///
/// 永远只持久化原始页码，绝不把页组下标写入阅读历史或书签。
class ReaderSpread {
  final List<int> globalIndices;
  final bool reversed;
  final bool isCustomPaired;

  const ReaderSpread(
    this.globalIndices, {
    this.reversed = false,
    this.isCustomPaired = false,
  });

  bool get isPaired => globalIndices.length == 2;
  int get firstGlobalIndex => globalIndices.first;
  int get lastGlobalIndex => globalIndices.last;

  /// 按阅读方向与单组自定义左右互换，返回视觉从左到右排列的全局页索引列表。
  List<int> visualGlobalIndices({required bool rtl}) {
    if (globalIndices.length != 2) return globalIndices;
    final swap = rtl != reversed;
    return swap ? [globalIndices[1], globalIndices[0]] : globalIndices;
  }

  /// 当切换布局或拼页时，尽可能锚定到原先正在看的原始页索引。
  int anchorGlobalIndex(int preferredGlobalIndex) =>
      globalIndices.contains(preferredGlobalIndex)
      ? preferredGlobalIndex
      : globalIndices.first;

  String stableKey(List<ReaderSpreadPageEntry> entries) {
    final base = globalIndices.map((i) => entries[i].key).join('|');
    return reversed ? '$base:rev' : base;
  }
}

/// 判定当前视口与布局设置下是否启用双页拼页。
///
/// - 仅在翻页模式下生效；
/// - `single`：始终单页；
/// - `doublePage`：任意横屏（宽 > 高，含手机横屏）即启用双页；
/// - `auto`：大屏/平板横屏（宽 >= 840dp 且宽 > 高）自动启用双页。
bool shouldUseSpreadLayout({
  required ReaderPageLayout layout,
  required bool isPageMode,
  required Size viewportSize,
}) {
  if (!isPageMode) return false;
  if (viewportSize.width <= 0 || viewportSize.height <= 0) return false;
  final isLandscape = viewportSize.width > viewportSize.height;
  return switch (layout) {
    ReaderPageLayout.single => false,
    ReaderPageLayout.doublePage => isLandscape,
    ReaderPageLayout.forceDouble => true,
    ReaderPageLayout.auto => isLandscape && viewportSize.width >= 840.0,
  };
}

/// 判定图片是否为横图/原生跨页图（自然宽度严格大于自然高度）。
bool isWideMangaImage(Size? naturalSize) {
  if (naturalSize == null) return false;
  if (!naturalSize.width.isFinite || !naturalSize.height.isFinite) return false;
  return naturalSize.height > 0 && naturalSize.width > naturalSize.height;
}

/// 双页展示时两张竖图分别贴合中缝书脊；单页居中。
Alignment readerSpreadImageAlignment({
  required int leafCount,
  required int visualIndex,
}) {
  if (leafCount != 2) return Alignment.center;
  return visualIndex == 0 ? Alignment.centerRight : Alignment.centerLeft;
}

/// 将连续阅读链展平为原始页面列表。
List<ReaderSpreadPageEntry> flattenChainPages(List<ChapterDetail> chain) {
  final result = <ReaderSpreadPageEntry>[];
  var globalIndex = 0;
  for (var ci = 0; ci < chain.length; ci++) {
    final chapter = chain[ci];
    for (var li = 0; li < chapter.contents.length; li++) {
      result.add(
        ReaderSpreadPageEntry(
          globalIndex: globalIndex++,
          chapterIndex: ci,
          localIndex: li,
          chapterUuid: chapter.uuid,
          source: chapter.contents[li],
        ),
      );
    }
  }
  return result;
}

/// 按双页规则、自定义强制配对、横图识别、首张单页开关与章节配页断点，生成展示页组列表。
///
/// - 自定义配对 `customPairs[chapterUuid]` 优先级最高：被指定的相邻两页必然并排配对，
///   其前一页不会抢占该配对的起始页，后续页沿新边界继续配对；
/// - 断点 `restarts[chapterUuid]` 中的页码 `p`（0-based 章内页索引）：
///   - 若 `p > 0`：强制在 `p` 之前断开，使 `p` 成为新一组配对的起点；
///   - 若 `p == 0`：当 `firstPageSingle == true` 时，覆盖首张单页规则，允许第 0 页与第 1 页配对。
List<ReaderSpread> buildReaderSpreads({
  required List<ReaderSpreadPageEntry> pages,
  required bool spreadEnabled,
  required Map<String, Size> naturalSizes,
  Map<String, List<int>> pairingRestarts = const {},
  Map<String, List<ReaderCustomSpreadPair>> customPairs = const {},
  bool firstPageSingle = true,
}) {
  final spreads = <ReaderSpread>[];
  var index = 0;
  while (index < pages.length) {
    final current = pages[index];
    final next = index + 1 < pages.length ? pages[index + 1] : null;
    final breaks = pairingRestarts[current.chapterUuid] ?? const <int>[];
    final chapterCustomPairs =
        customPairs[current.chapterUuid] ?? const <ReaderCustomSpreadPair>[];

    ReaderCustomSpreadPair? matchedCustom;
    var nextStartsCustom = false;
    if (spreadEnabled && chapterCustomPairs.isNotEmpty) {
      for (final pair in chapterCustomPairs) {
        if (pair.firstLocalIndex == current.localIndex) {
          matchedCustom = pair;
        }
        if (next != null &&
            next.chapterUuid == current.chapterUuid &&
            pair.firstLocalIndex == next.localIndex) {
          nextStartsCustom = true;
        }
      }
    }

    if (spreadEnabled &&
        matchedCustom != null &&
        next != null &&
        current.chapterUuid == next.chapterUuid &&
        next.localIndex == matchedCustom.secondLocalIndex) {
      spreads.add(
        ReaderSpread(
          [index, index + 1],
          reversed: matchedCustom.reversed,
          isCustomPaired: true,
        ),
      );
      index += 2;
      continue;
    }

    final canPair =
        spreadEnabled &&
        next != null &&
        !nextStartsCustom &&
        current.chapterUuid == next.chapterUuid &&
        next.localIndex == current.localIndex + 1 &&
        (!firstPageSingle || current.localIndex != 0 || breaks.contains(0)) &&
        !breaks.contains(next.localIndex) &&
        !isWideMangaImage(naturalSizes[current.source]) &&
        !isWideMangaImage(naturalSizes[next.source]);

    if (canPair) {
      spreads.add(ReaderSpread([index, index + 1]));
      index += 2;
    } else {
      spreads.add(ReaderSpread([index]));
      index += 1;
    }
  }
  return spreads;
}

/// 写入或覆盖指定章节内的自定义双页配对：自动清理与目标两页重叠的旧自定义配对并按页码排序。
List<ReaderCustomSpreadPair> upsertChapterCustomSpreadPair(
  List<ReaderCustomSpreadPair> existing,
  ReaderCustomSpreadPair pair,
) {
  final filtered = existing
      .where(
        (item) =>
            !item.containsLocalIndex(pair.firstLocalIndex) &&
            !item.containsLocalIndex(pair.secondLocalIndex),
      )
      .toList();
  filtered.add(pair);
  filtered.sort((a, b) => a.firstLocalIndex.compareTo(b.firstLocalIndex));
  return filtered;
}

/// 查找包含指定全局原始页索引的页组下标（页组按全局页索引严格递增，O(log S) 二分查找）。
int spreadIndexForGlobalPage(List<ReaderSpread> spreads, int globalIndex) {
  if (spreads.isEmpty) return 0;
  var low = 0;
  var high = spreads.length - 1;
  while (low <= high) {
    final mid = (low + high) >>> 1;
    final spread = spreads[mid];
    if (globalIndex < spread.firstGlobalIndex) {
      high = mid - 1;
    } else if (globalIndex > spread.lastGlobalIndex) {
      low = mid + 1;
    } else {
      return mid;
    }
  }
  return globalIndex <= 0 ? 0 : spreads.length - 1;
}

/// 计算当前展示页组的「一键快速拼页纠偏」目标页码（0-based 章内页索引）。
///
/// 点击一次插入该断点（将错开的跨页重新对齐），再次点击移除该断点（还原），
/// 行为完全按原图阅读顺序计算，不受 LTR/RTL 视觉反转影响。
/// 返回 `null` 表示当前页组无法调整（例如横图单页或章末孤页）。
int? readerQuickPairingTarget({
  required List<ReaderSpreadPageEntry> pages,
  required ReaderSpread? spread,
  required Map<String, List<int>> pairingRestarts,
  required Map<String, Size> naturalSizes,
}) {
  if (spread == null || spread.globalIndices.isEmpty) return null;
  final firstIdx = spread.globalIndices.first;
  if (firstIdx < 0 || firstIdx >= pages.length) return null;
  final first = pages[firstIdx];
  if (isWideMangaImage(naturalSizes[first.source])) return null;

  final boundaries = pairingRestarts[first.chapterUuid] ?? const <int>[];
  if (boundaries.contains(first.localIndex)) {
    return first.localIndex;
  }

  final nextIdx = firstIdx + 1;
  if (nextIdx >= pages.length) return null;
  final next = pages[nextIdx];
  if (next.chapterUuid != first.chapterUuid ||
      next.localIndex != first.localIndex + 1 ||
      isWideMangaImage(naturalSizes[next.source])) {
    return null;
  }

  if (spread.isPaired) return next.localIndex;
  if (boundaries.contains(next.localIndex)) return next.localIndex;
  if (first.localIndex == 0) return 0;
  return null;
}

/// 切换指定章节的配页断点，返回 (更新后的断点列表, 是否为新增调整)。
({List<int> updated, bool added}) toggleChapterPairingRestart(
  List<int> existing,
  int targetLocalIndex,
) {
  if (existing.contains(targetLocalIndex)) {
    return (
      updated: existing.where((e) => e != targetLocalIndex).toList(),
      added: false,
    );
  }
  final next = [...existing, targetLocalIndex]..sort();
  return (updated: next, added: true);
}

/// 翻页模式的展示条目：正常漫画页组、独立章末过渡页或末话隐形退出页。
sealed class ReaderPageItem {
  const ReaderPageItem();
}

/// 正常单页或双页拼页条目（100% 全屏居中渲染，不被底部操作栏挤压）。
class ReaderSpreadPageItem extends ReaderPageItem {
  final int spreadIndex;
  final ReaderSpread spread;

  const ReaderSpreadPageItem({required this.spreadIndex, required this.spread});
}

/// 每话末尾独立章末过渡页（居中展示章节完成信息与目录/评论/下一话操作）。
class ReaderChapterEndPageItem extends ReaderPageItem {
  final int chapterIndex;
  final String chapterUuid;

  const ReaderChapterEndPageItem({
    required this.chapterIndex,
    required this.chapterUuid,
  });
}

/// 末话无下一话时的隐形退出页：紧跟在末话章末过渡页之后，翻入即返回目录。
class ReaderCatalogExitPageItem extends ReaderPageItem {
  const ReaderCatalogExitPageItem();
}

/// 基于连续阅读链与已分组页组构建翻页模式条目序列。
///
/// 当 [includeChapterEndPages] 为 true 时，在每话最后一组图片后插入一个独立
/// [ReaderChapterEndPageItem]；为 false（直接进入下一话模式）时仅在无下一话的
/// 末话后保留结束页，其余话翻完末图直接无缝进入下一话第一页。
/// 若链尾章节无下一话，在序列末尾再追加一个 [ReaderCatalogExitPageItem]。
List<ReaderPageItem> buildReaderPageItems({
  required List<ChapterDetail> chain,
  required List<ReaderSpread> spreads,
  required List<ReaderSpreadPageEntry> pages,
  bool includeChapterEndPages = true,
}) {
  if (chain.isEmpty || spreads.isEmpty || pages.isEmpty) {
    return const [];
  }
  final items = <ReaderPageItem>[];
  for (var i = 0; i < spreads.length; i++) {
    final spread = spreads[i];
    items.add(ReaderSpreadPageItem(spreadIndex: i, spread: spread));
    final lastEntry = pages[spread.lastGlobalIndex];
    final chapter = chain[lastEntry.chapterIndex];
    final isChapterLast = lastEntry.localIndex == chapter.contents.length - 1;
    if (isChapterLast && (includeChapterEndPages || chapter.next == null)) {
      items.add(
        ReaderChapterEndPageItem(
          chapterIndex: lastEntry.chapterIndex,
          chapterUuid: chapter.uuid,
        ),
      );
    }
  }
  if (chain.last.next == null) {
    items.add(const ReaderCatalogExitPageItem());
  }
  return items;
}

/// 查找包含指定全局原始页索引的 [ReaderSpreadPageItem] 在翻页条目中的下标。
int pageItemIndexForGlobalPage(List<ReaderPageItem> items, int globalIndex) {
  if (items.isEmpty) return 0;
  var lastSpreadItem = 0;
  for (var i = 0; i < items.length; i++) {
    final item = items[i];
    if (item is ReaderSpreadPageItem) {
      lastSpreadItem = i;
      if (item.spread.globalIndices.contains(globalIndex)) {
        return i;
      }
    }
  }
  return globalIndex <= 0 ? 0 : lastSpreadItem;
}

/// 查找指定章节的独立章末过渡页在翻页条目中的下标；未找到返回 -1。
int pageItemIndexForChapterEnd(List<ReaderPageItem> items, String chapterUuid) {
  for (var i = 0; i < items.length; i++) {
    final item = items[i];
    if (item is ReaderChapterEndPageItem && item.chapterUuid == chapterUuid) {
      return i;
    }
  }
  return -1;
}
