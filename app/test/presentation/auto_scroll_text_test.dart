import 'package:fangxinyong/presentation/widgets/auto_scroll_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('未超过可用宽度时静态完整显示且不创建滚动视图', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 300,
            child: AutoScrollText(
              '雀巢咖啡',
              style: TextStyle(fontSize: 16),
            ),
          ),
        ),
      ),
    );

    expect(find.text('雀巢咖啡'), findsOneWidget);
    expect(find.byType(SingleChildScrollView), findsNothing);

    await tester.pump(const Duration(seconds: 3));
    expect(find.byType(SingleChildScrollView), findsNothing);
  });

  testWidgets('三处不同可用宽度各自独立判定是否滚动，超出后去掉省略号并平滑循环滚动', (tester) async {
    // 14 个字符在 16px 字号（测试默认 Ahem 等宽 16px）下约占 224px：
    // - 100px 窄容器（如结果页左上角 AppBar 标题） -> 超出，应滚动
    // - 190px 中容器（如结果页商品信息卡片标题） -> 超出，应滚动
    // - 280px 宽容器（如主页扫描列表标题）       -> 未超出，保持静态
    const text14 = 'ABCDEFGHIJKLMN';

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                key: ValueKey('narrow_appbar'),
                width: 100,
                child: AutoScrollText(
                  text14,
                  style: TextStyle(fontSize: 16),
                  pauseDuration: Duration(milliseconds: 200),
                ),
              ),
              SizedBox(
                key: ValueKey('medium_header'),
                width: 190,
                child: AutoScrollText(
                  text14,
                  style: TextStyle(fontSize: 16),
                  pauseDuration: Duration(milliseconds: 200),
                ),
              ),
              SizedBox(
                key: ValueKey('wide_home'),
                width: 280,
                child: AutoScrollText(
                  text14,
                  style: TextStyle(fontSize: 16),
                  pauseDuration: Duration(milliseconds: 200),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('narrow_appbar')),
        matching: find.byType(SingleChildScrollView),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('medium_header')),
        matching: find.byType(SingleChildScrollView),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('wide_home')),
        matching: find.byType(SingleChildScrollView),
      ),
      findsNothing,
    );

    // 确认未使用省略号截断
    final texts = tester.widgetList<Text>(find.text(text14));
    for (final t in texts) {
      expect(t.overflow, isNot(TextOverflow.ellipsis));
    }

    // 停顿期后开始滚动，检查偏移量向前移动
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump(const Duration(milliseconds: 600));

    final narrowScroll = tester.widget<SingleChildScrollView>(
      find.descendant(
        of: find.byKey(const ValueKey('narrow_appbar')),
        matching: find.byType(SingleChildScrollView),
      ),
    );
    expect(narrowScroll.controller!.offset, greaterThan(0));
  });

  testWidgets('在结果页同类窄 AppBar（含 4 个右侧图标）中能正常测量真实剩余宽度并无报错退出', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(
            titleSpacing: 0,
            title: const AutoScrollText('伊利 优酸乳 蓝莓味 含乳饮料 250ml 营养装'),
            actions: [
              IconButton(
                constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                padding: EdgeInsets.zero,
                onPressed: () {},
                icon: const Icon(Icons.edit),
              ),
              IconButton(
                constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                padding: EdgeInsets.zero,
                onPressed: () {},
                icon: const Icon(Icons.compare_arrows),
              ),
              IconButton(
                constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                padding: EdgeInsets.zero,
                onPressed: () {},
                icon: const Icon(Icons.share),
              ),
              IconButton(
                constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                padding: EdgeInsets.zero,
                onPressed: () {},
                icon: const Icon(Icons.note),
              ),
            ],
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
