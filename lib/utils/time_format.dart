import '../l10n/app_localizations.dart';

/// Relative time formatting helpers.
class TimeFormat {
  TimeFormat._();

  /// Parses a date string (normalizing a space separator to `T`), returning
  /// `null` on empty or malformed input.
  static DateTime? tryParse(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    return DateTime.tryParse(trimmed.replaceFirst(' ', 'T'));
  }

  /// Parses a date string and returns relative time; returns input on failure.
  static String relativeOf(String dateStr, AppLocalizations l10n) {
    if (dateStr.isEmpty) return dateStr;
    final parsed = tryParse(dateStr);
    if (parsed == null) return dateStr;
    return relative(parsed, l10n);
  }

  /// Converts [time] to relative time; future time is treated as just now.
  static String relative(DateTime time, AppLocalizations l10n) {
    final local = time.isUtc ? time.toLocal() : time;
    final diff = DateTime.now().difference(local);
    if (diff.isNegative || diff.inSeconds < 60) return l10n.relativeTimeJustNow;
    if (diff.inMinutes < 60) {
      return l10n.relativeTimeMinutesAgo(diff.inMinutes);
    }
    if (diff.inHours < 24) return l10n.relativeTimeHoursAgo(diff.inHours);
    if (diff.inDays < 30) return l10n.relativeTimeDaysAgo(diff.inDays);
    if (diff.inDays < 365) {
      return l10n.relativeTimeMonthsAgo((diff.inDays / 30).floor());
    }
    return l10n.relativeTimeYearsAgo((diff.inDays / 365).floor());
  }
}
