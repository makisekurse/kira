import 'package:flutter/material.dart';

import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import 'shimmer_skeleton.dart';

/// 漫画卡片骨架占位（封面 + 标题 + 副信息条），接入共享 [ShimmerShell] 呼吸脉冲并遵循减少动画设置。
/// 用于网格列表的初始加载与加载更多状态。
class ComicCardSkeleton extends StatelessWidget {
  const ComicCardSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return const ShimmerShell(child: _ComicCardSkeletonBody());
  }
}

class _ComicCardSkeletonBody extends StatelessWidget {
  const _ComicCardSkeletonBody();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final alpha = 0.15 + 0.15 * ShimmerShell.pulseOf(context);
    final color = cs.onSurfaceVariant.withValues(alpha: alpha);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: color,
              borderRadius: AppRadius.mdR,
            ),
            child: const SizedBox.expand(),
          ),
        ),
        const SizedBox(height: 6),
        DecoratedBox(
          decoration: BoxDecoration(color: color, borderRadius: AppRadius.xsR),
          child: const SizedBox(width: double.infinity, height: 12),
        ),
        const SizedBox(height: AppSpacing.xs),
        DecoratedBox(
          decoration: BoxDecoration(color: color, borderRadius: AppRadius.xsR),
          child: const SizedBox(width: 60, height: 10),
        ),
      ],
    );
  }
}
