import 'package:fangxinyong/data/search_history_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('SearchHistoryStore 支持去重置顶、上限截断、单条删除与全部清空', () async {
    expect(await SearchHistoryStore.load(), isEmpty);

    await SearchHistoryStore.add('特仑苏');
    await SearchHistoryStore.add('东方树叶');
    await SearchHistoryStore.add('特仑苏'); // 重复搜索应置顶且不重复
    expect(await SearchHistoryStore.load(), ['特仑苏', '东方树叶']);

    // 单点删除
    final afterRemove = await SearchHistoryStore.remove('特仑苏');
    expect(afterRemove, ['东方树叶']);
    expect(await SearchHistoryStore.load(), ['东方树叶']);

    // 上限截断（最多 15 条）
    for (var i = 1; i <= 20; i++) {
      await SearchHistoryStore.add('食品$i');
    }
    final capped = await SearchHistoryStore.load();
    expect(capped.length, SearchHistoryStore.maxItems);
    expect(capped.first, '食品20');

    // 全部清空
    final afterClear = await SearchHistoryStore.clear();
    expect(afterClear, isEmpty);
    expect(await SearchHistoryStore.load(), isEmpty);
  });
}
