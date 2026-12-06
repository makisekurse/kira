import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../utils/time_format.dart';

/// 独立刷新「刷新于 X 分钟前」标签的轻量叶子组件。
///
/// 将 30 秒定时器隔离到单行文本内，并在 [TickerMode] 关闭（切走 tab 或退到后台）
/// 时暂停定时器，避免整页书架每 30 秒整树重建。
class RelativeCacheTimeText extends StatefulWidget {
  final DateTime cacheTime;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;

  const RelativeCacheTimeText({
    super.key,
    required this.cacheTime,
    this.style,
    this.maxLines,
    this.overflow,
  });

  @override
  State<RelativeCacheTimeText> createState() => _RelativeCacheTimeTextState();
}

class _RelativeCacheTimeTextState extends State<RelativeCacheTimeText> {
  Timer? _timer;
  bool _tickerEnabled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = TickerMode.valuesOf(context).enabled;
    if (enabled == _tickerEnabled) return;
    _tickerEnabled = enabled;
    _syncTimer();
  }

  void _syncTimer() {
    _timer?.cancel();
    _timer = null;
    if (!_tickerEnabled || !mounted) return;
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Text(
      l10n.refreshedAt(TimeFormat.relative(widget.cacheTime, l10n)),
      style: widget.style,
      maxLines: widget.maxLines,
      overflow: widget.overflow,
    );
  }
}
