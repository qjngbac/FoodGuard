import 'package:fangxinyong/data/ocr/ocr_layout_parser.dart';
import 'package:fangxinyong/domain/entity/nutrition_facts.dart';
import 'package:fangxinyong/presentation/widgets/nutrition_editor_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('NutritionEditorSection 默认隐藏未出现的多余成分，识别或手动添加后动态展示',
      (tester) async {
    final ctrl = NutritionFormController();
    addTearDown(ctrl.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: NutritionEditorSection(controller: ctrl),
          ),
        ),
      ),
    );

    // 默认应只展示常见项，不应提前堆出钙/维生素D/牛磺酸等输入框
    expect(find.text('能量 (kJ)'), findsOneWidget);
    expect(find.text('蛋白质 (g)'), findsOneWidget);
    expect(find.text('钙 (mg)'), findsNothing);
    expect(find.text('维生素D (µg)'), findsNothing);

    // 模拟 OCR 解析出液态基准 + 饱和脂肪/糖 + 钙/维生素D
    ctrl.applyParsedOcr(
      const OcrParsedResult(
        fullText: '营养成分表...',
        detectedBasis: FoodForm.liquid,
        coreNutrition: {
          'energyKj': 159,
          'proteinG': 1.0,
          'saturatedFatG': 1.0,
          'sugarG': 5.3,
          'sodiumMg': 70,
        },
        extraNutrition: {
          'CALCIUM': 120,
          'VIT_D': 1.5,
        },
      ),
    );
    await tester.pumpAndSettle();

    expect(ctrl.isLiquid, isTrue);
    expect(find.text('已根据包装“每100mL”自动切换'), findsOneWidget);
    // 饱和脂肪/糖识别到后次级常见项自动展开可见
    expect(find.text('饱和脂肪 (g)'), findsOneWidget);
    expect(find.text('糖 (g)'), findsOneWidget);
    // 多成分按需动态展示
    expect(find.text('钙 (mg)'), findsOneWidget);
    expect(find.text('维生素D (µg)'), findsOneWidget);

    final built = ctrl.buildNutritionFacts()!;
    expect(built.basis, FoodForm.liquid);
    expect(built.energyKj, 159);
    expect(built.saturatedFatG, 1.0);
    expect(built.sugarG, 5.3);
    expect(built.extraNutrients['CALCIUM'], 120.0);
    expect(built.extraNutrients['VIT_D'], 1.5);

    // 通过弹窗选择器手动再添加一种扩展成分（铁）
    final addBtn = find.text('添加其他营养成分（钙/铁/维生素/胆固醇等）');
    await tester.ensureVisible(addBtn);
    await tester.tap(addBtn);
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).last, '铁');
    await tester.pumpAndSettle();
    await tester.tap(find.text('铁 (mg)'));
    await tester.pumpAndSettle();

    expect(find.text('铁 (mg)'), findsOneWidget);
  });

  test('NutritionFormController.mergeParsedOcr 多面合并补全而不覆盖已有数值', () {
    final ctrl = NutritionFormController();
    addTearDown(ctrl.dispose);

    // 第一面拍到营养表核心项 + 钙
    ctrl.applyParsedOcr(
      const OcrParsedResult(
        fullText: '营养成分表...',
        detectedBasis: FoodForm.liquid,
        coreNutrition: {
          'energyKj': 200,
          'proteinG': 3.0,
        },
        extraNutrition: {'CALCIUM': 100.0},
      ),
    );

    // 第二面补拍到补充的钠、维生素D（不应把第一面的 200kJ / 钙100 抹掉）
    ctrl.mergeParsedOcr(
      const OcrParsedResult(
        fullText: '补充面...',
        coreNutrition: {
          'energyKj': 999, // 已有值不覆盖
          'sodiumMg': 45, // 缺失项补全
        },
        extraNutrition: {
          'CALCIUM': 888.0, // 已有值不覆盖
          'VIT_D': 2.0, // 缺失项补全
        },
      ),
    );

    final built = ctrl.buildNutritionFacts()!;
    expect(built.basis, FoodForm.liquid);
    expect(built.energyKj, 200);
    expect(built.proteinG, 3.0);
    expect(built.sodiumMg, 45);
    expect(built.extraNutrients['CALCIUM'], 100.0);
    expect(built.extraNutrients['VIT_D'], 2.0);
  });

  testWidgets('蛋白质/脂肪/碳水超过 100g 时弹出丢小数点核对提示并支持一键÷10', (tester) async {
    final ctrl = NutritionFormController();
    addTearDown(ctrl.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: NutritionEditorSection(controller: ctrl),
          ),
        ),
      ),
    );

    ctrl.protein.text = '105';
    await tester.pump();

    expect(find.text('蛋白质每 100g 超过 100g（105.0），是否漏识了小数点？'), findsOneWidget);
    final fixBtn = find.text('一键改为 10.5 g');
    expect(fixBtn, findsOneWidget);
    await tester.ensureVisible(fixBtn);
    await tester.tap(fixBtn);
    await tester.pump();

    expect(ctrl.protein.text, '10.5');
    expect(find.text('一键改为 10.5 g'), findsNothing);
  });
}
