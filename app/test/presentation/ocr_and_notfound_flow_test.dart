import 'dart:io';

import 'package:fangxinyong/data/knowledge_repository.dart';
import 'package:fangxinyong/presentation/input/input_page.dart';
import 'package:fangxinyong/presentation/notfound/notfound_page.dart';
import 'package:fangxinyong/presentation/ocr/ocr_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('查得品名无配料时 NotFoundPage 显示一键建档文案并保留品牌透传', (tester) async {
    SharedPreferences.setMockInitialValues({'setting_network_lookup': true});
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: NotFoundPage(
            barcode: '6907992500001',
            prefill: InputPrefill(
              barcode: '6907992500001',
              productName: '伊利纯牛奶 250mL',
              brand: '伊利',
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('伊利纯牛奶 250mL'), findsOneWidget);
    expect(find.text('品牌：伊利'), findsOneWidget);
    expect(find.text('已定位品名，拍包装背面一键建档'), findsOneWidget);
  });

  testWidgets('OcrPage 默认进入框选裁剪模式并预填商品名与条码，菜单可切换拍完即识', (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: OcrPage(
            barcode: '6907992502588',
            productName: '伊利优酸乳 蓝莓味',
            brand: '伊利',
            returnToCaller: true,
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('已关联条形码：6907992502588'), findsOneWidget);
    expect(find.text('伊利优酸乳 蓝莓味'), findsOneWidget);
    // 默认关闭“拍完即识”，拍照后先进入框选/旋转裁剪页，可在右上角菜单按需开启
    await tester.tap(find.byIcon(Icons.tune_outlined));
    await tester.pumpAndSettle();
    final menuItem = tester.widget<CheckedPopupMenuItem<String>>(
      find.byType(CheckedPopupMenuItem<String>).first,
    );
    expect(menuItem.checked, isFalse);
  });

  test('随包离线库可直接查到真实核验商品 6907992502588', () async {
    expect(File('assets/knowledge/foodguard.db').existsSync(), isTrue);
    final repo = KnowledgeRepository();
    try {
      final hit = await repo.findProductByBarcode('6907992502588');
      expect(hit, isNotNull);
      expect(hit!.nameZh, contains('优酸乳'));
      expect(hit.brand, '伊利');
      expect(hit.ingredientsText, contains('牛奶蛋白粉'));
      expect(hit.nutrition?.extraNutrients, isEmpty);
      expect(hit.nutrition?.sugarG, 5.3);
    } finally {
      repo.close();
    }
  });
}
