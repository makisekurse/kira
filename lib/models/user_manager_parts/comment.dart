part of '../user_manager.dart';

// 屏蔽判定（isCommentUserBlocked / isCommentBlockedByWord / isCommentGroupSpam）
// 与屏蔽用户写入（blockCommentUser / setCommentBlockNoRemind）已上移到
// UserManager 类体，便于测试假体覆写；此处保留其余屏蔽词/黑名单管理入口。

extension UserManagerCommentPart on UserManager {
  Future<void> unblockCommentUser(String rawKey) async {
    _commentBlockedUsers = _commentBlockedUsers
        .where((e) => e != rawKey)
        .toList(growable: true);
    _notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      UserManager._keyCommentBlockedUsers,
      _commentBlockedUsers,
    );
  }

  Future<void> clearCommentBlockedUsers() async {
    _commentBlockedUsers = const [];
    _notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(UserManager._keyCommentBlockedUsers);
  }

  Future<void> setCommentBlockwords(List<String> list) async {
    _commentBlockwords = List.from(list);
    _notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      UserManager._keyCommentBlockwords,
      _commentBlockwords,
    );
  }

  Future<void> addCommentBlockword(String word) async {
    final trimmed = word.trim();
    if (trimmed.isEmpty || _commentBlockwords.contains(trimmed)) return;
    _commentBlockwords = [..._commentBlockwords, trimmed];
    _notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      UserManager._keyCommentBlockwords,
      _commentBlockwords,
    );
  }

  Future<void> removeCommentBlockword(String word) async {
    _commentBlockwords = _commentBlockwords
        .where((e) => e != word)
        .toList(growable: true);
    _notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      UserManager._keyCommentBlockwords,
      _commentBlockwords,
    );
  }

  Future<void> clearCommentBlockwords() async {
    _commentBlockwords = const [];
    _notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(UserManager._keyCommentBlockwords);
  }

  Future<void> setCommentBlockGroupSpam(bool value) async {
    _commentBlockGroupSpam = value;
    _notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(UserManager._keyCommentBlockGroupSpam, value);
  }
}
