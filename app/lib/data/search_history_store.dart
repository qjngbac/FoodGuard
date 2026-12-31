import 'package:shared_preferences/shared_preferences.dart';

/// 本地常见食品参考配方搜索历史（持久化至 SharedPreferences，支持单条删除与全部清空）
class SearchHistoryStore {
  static const String _prefKey = 'recipe_search_history_v1';
  static const int maxItems = 15;

  static Future<List<String>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_prefKey) ?? const <String>[];
    return List<String>.from(list);
  }

  static Future<List<String>> add(String query) async {
    final q = query.trim();
    if (q.isEmpty) return load();
    final prefs = await SharedPreferences.getInstance();
    final list = List<String>.from(prefs.getStringList(_prefKey) ?? const <String>[]);
    list.removeWhere((e) => e.toLowerCase() == q.toLowerCase());
    list.insert(0, q);
    if (list.length > maxItems) {
      list.removeRange(maxItems, list.length);
    }
    await prefs.setStringList(_prefKey, list);
    return list;
  }

  static Future<List<String>> remove(String query) async {
    final prefs = await SharedPreferences.getInstance();
    final list = List<String>.from(prefs.getStringList(_prefKey) ?? const <String>[]);
    list.removeWhere((e) => e == query);
    await prefs.setStringList(_prefKey, list);
    return list;
  }

  static Future<List<String>> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefKey);
    return const <String>[];
  }
}
