import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/app_spacing.dart';

/// 通用二次确认弹窗（取消 `TextButton` + 确认 `FilledButton`）。
///
/// 返回 `true` 表示用户点击确认，点击取消或关闭弹窗均返回 `false`。
Future<bool> showConfirmDialog(
  BuildContext context, {
  required String title,
  String? content,
  Widget? contentWidget,
  String? cancelLabel,
  required String confirmLabel,
  bool destructive = false,
  bool tonal = false,
  bool barrierDismissible = true,
  IconData? icon,
}) async {
  final l10n = AppLocalizations.of(context);
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: barrierDismissible,
    builder: (ctx) {
      final cs = Theme.of(ctx).colorScheme;
      final confirmStyle = destructive
          ? FilledButton.styleFrom(
              backgroundColor: cs.error,
              foregroundColor: cs.onError,
            )
          : null;
      return AlertDialog(
        icon: icon == null ? null : Icon(icon),
        title: Text(title),
        content: contentWidget ?? (content == null ? null : Text(content)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(cancelLabel ?? l10n?.cancelButton ?? '取消'),
          ),
          if (tonal)
            FilledButton.tonal(
              style: confirmStyle,
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(confirmLabel),
            )
          else
            FilledButton(
              style: confirmStyle,
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(confirmLabel),
            ),
        ],
      );
    },
  );
  return result == true;
}

/// 带底部勾选框的二次确认弹窗（如「不再提醒」屏蔽用户确认）。
Future<({bool confirmed, bool checked})> showConfirmWithCheckboxDialog(
  BuildContext context, {
  required String title,
  required String content,
  required String checkboxLabel,
  required String confirmLabel,
  String? cancelLabel,
  Key? checkboxKey,
  bool useListTile = false,
}) async {
  final l10n = AppLocalizations.of(context);
  var checked = false;
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: useListTile
              ? CrossAxisAlignment.stretch
              : CrossAxisAlignment.start,
          children: [
            Text(content),
            const SizedBox(height: AppSpacing.sm),
            if (useListTile)
              CheckboxListTile(
                key: checkboxKey,
                value: checked,
                onChanged: (v) => setLocal(() => checked = v == true),
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(checkboxLabel),
              )
            else
              GestureDetector(
                onTap: () => setLocal(() => checked = !checked),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 18,
                      height: 18,
                      child: Checkbox(
                        key: checkboxKey,
                        value: checked,
                        onChanged: (v) => setLocal(() => checked = v ?? false),
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Text(
                      checkboxLabel,
                      style: Theme.of(ctx).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(cancelLabel ?? l10n?.cancelButton ?? '取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    ),
  );
  return (confirmed: result == true, checked: checked);
}
