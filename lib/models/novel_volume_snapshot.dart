import '../api/novel/novel_text.dart';
import '../utils/json_helpers.dart';
import 'novel.dart';

/// The original decoded TXT and its exact directory revision. Never reconstruct
/// this text from reader paragraphs: empty lines are part of the server indices.
class NovelVolumeSnapshot {
  static const int _maxCachedContents = 4;
  static final List<
    ({NovelVolumeSnapshot snapshot, NovelVolumeContent content})
  >
  _contentCache = [];

  final NovelVolumeDetail detail;
  final String text;

  const NovelVolumeSnapshot({required this.detail, required this.text});

  NovelVolumeContent get content {
    for (var i = 0; i < _contentCache.length; i++) {
      final entry = _contentCache[i];
      if (identical(entry.snapshot, this)) {
        return entry.content;
      }
    }
    final parsed = NovelText.parse(detail, text);
    _rememberContent(parsed);
    return parsed;
  }

  /// 对大体积轻小说在后台 Isolate 解析并写入记忆缓存，避免首次读 `.content` 阻塞 UI。
  Future<NovelVolumeContent> parseContentAsync() async {
    for (var i = 0; i < _contentCache.length; i++) {
      final entry = _contentCache[i];
      if (identical(entry.snapshot, this)) {
        return entry.content;
      }
    }
    final parsed = await NovelText.parseAsync(detail, text);
    _rememberContent(parsed);
    return parsed;
  }

  void _rememberContent(NovelVolumeContent parsed) {
    _contentCache.removeWhere((e) => identical(e.snapshot, this));
    _contentCache.add((snapshot: this, content: parsed));
    if (_contentCache.length > _maxCachedContents) {
      _contentCache.removeAt(0);
    }
  }

  Set<String> get imageUrls => {
    for (final entry in detail.volume.contents)
      if (entry.isImage && entry.content?.isNotEmpty == true) entry.content!,
  };

  void validate({String? pathWord, String? volumeId}) {
    if (detail.isLocked ||
        !detail.hasText ||
        detail.book.pathWord.isEmpty ||
        detail.volume.id.isEmpty ||
        (pathWord != null && detail.book.pathWord != pathWord) ||
        (volumeId != null && detail.volume.id != volumeId)) {
      throw const FormatException('小说卷快照身份或正文无效');
    }
    NovelText.validateLineBounds(detail, text);
  }

  Map<String, dynamic> toJson() => {'detail': detail.toJson(), 'text': text};

  factory NovelVolumeSnapshot.fromJson(
    Map<String, dynamic> json, {
    bool validate = true,
  }) {
    final detail = jsonMap(json, 'detail');
    final text = json['text'];
    if (detail == null || text is! String) {
      throw const FormatException('小说卷快照格式无效');
    }
    final result = NovelVolumeSnapshot(
      detail: NovelVolumeDetail.fromJson(detail),
      text: text,
    );
    if (validate) result.validate();
    return result;
  }
}
