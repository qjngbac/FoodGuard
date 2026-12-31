import 'dart:io';

import 'package:fangxinyong/core/util/text_normalizer.dart';
import 'package:fangxinyong/data/ocr/ocr_layout_parser.dart';
import 'package:fangxinyong/domain/data/knowledge_pack.dart';
import 'package:fangxinyong/domain/entity/additive.dart';
import 'package:fangxinyong/domain/entity/ingredient.dart';
import 'package:fangxinyong/domain/entity/nutrition_facts.dart';
import 'package:fangxinyong/domain/service/additive_matcher.dart';
import 'package:fangxinyong/domain/service/ingredient_parser.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  group('OcrLayoutParser 一图同拍版面识别', () {
    test('同一张照片含营养成分表 + 换行配料表 + 说明文字 + 条形码（蓝莓含乳饮料实拍结构）', () {
      // 模拟 OCR 引擎按框返回坐标：顶部 3 列营养成分表，中部自动换行配料表，底部注意事项与条码
      const boxes = <OcrLineBox>[
        OcrLineBox(text: '营养成分表', left: 160, top: 20, right: 260, bottom: 45),
        // 表头三列
        OcrLineBox(text: '项目', left: 50, top: 55, right: 110, bottom: 78),
        OcrLineBox(text: '每100mL', left: 170, top: 55, right: 265, bottom: 78),
        OcrLineBox(text: 'NRV%', left: 320, top: 55, right: 385, bottom: 78),
        // 第1行
        OcrLineBox(text: '能量', left: 50, top: 90, right: 100, bottom: 112),
        OcrLineBox(text: '159kJ', left: 175, top: 90, right: 245, bottom: 112),
        OcrLineBox(text: '2%', left: 330, top: 90, right: 370, bottom: 112),
        // 第2行
        OcrLineBox(text: '蛋白质', left: 50, top: 120, right: 120, bottom: 142),
        OcrLineBox(text: '1.0g', left: 180, top: 120, right: 235, bottom: 142),
        OcrLineBox(text: '2%', left: 330, top: 120, right: 370, bottom: 142),
        // 第3行
        OcrLineBox(text: '脂肪', left: 50, top: 150, right: 105, bottom: 172),
        OcrLineBox(text: '1.3g', left: 180, top: 150, right: 235, bottom: 172),
        OcrLineBox(text: '2%', left: 330, top: 150, right: 370, bottom: 172),
        // 第4行（“—”被误识成汉字“一”）
        OcrLineBox(text: '一饱和脂肪', left: 50, top: 180, right: 155, bottom: 202),
        OcrLineBox(text: '1.0g', left: 180, top: 180, right: 235, bottom: 202),
        OcrLineBox(text: '5%', left: 330, top: 180, right: 370, bottom: 202),
        // 第5行
        OcrLineBox(text: '碳水化合物', left: 50, top: 210, right: 155, bottom: 232),
        OcrLineBox(text: '5.5g', left: 180, top: 210, right: 235, bottom: 232),
        OcrLineBox(text: '2%', left: 330, top: 210, right: 370, bottom: 232),
        // 第6行（无 NRV%）
        OcrLineBox(text: '一糖', left: 50, top: 240, right: 100, bottom: 262),
        OcrLineBox(text: '5.3g', left: 180, top: 240, right: 235, bottom: 262),
        // 第7行
        OcrLineBox(text: '钠', left: 50, top: 270, right: 85, bottom: 292),
        OcrLineBox(text: '70mg', left: 180, top: 270, right: 245, bottom: 292),
        OcrLineBox(text: '4%', left: 330, top: 270, right: 370, bottom: 292),
        OcrLineBox(
          text: '儿童青少年应避免过量摄入盐油糖。',
          left: 45,
          top: 305,
          right: 390,
          bottom: 328,
        ),
        // 配料区块（其中“羧 / 甲基纤维素钠”跨行断裂）
        OcrLineBox(
          text: '配料：饮用水、生牛乳、白砂糖、全脂乳粉、牛奶',
          left: 40,
          top: 350,
          right: 400,
          bottom: 372,
        ),
        OcrLineBox(
          text: '蛋白粉、果葡糖浆、浓缩苹果汁、浓缩蓝莓汁、羧',
          left: 40,
          top: 380,
          right: 400,
          bottom: 402,
        ),
        OcrLineBox(
          text: '甲基纤维素钠、柠檬酸、乳酸、柠檬酸钠、三氯蔗',
          left: 40,
          top: 410,
          right: 400,
          bottom: 432,
        ),
        OcrLineBox(
          text: '糖、安赛蜜、纽甜、食品用香精',
          left: 40,
          top: 440,
          right: 340,
          bottom: 462,
        ),
        // 尾部标签说明
        OcrLineBox(
          text: '本产品含有乳成分 每100mL添加果汁1mL',
          left: 40,
          top: 470,
          right: 390,
          bottom: 492,
        ),
        OcrLineBox(
          text: '产品种类：配制型含乳饮料',
          left: 40,
          top: 500,
          right: 280,
          bottom: 522,
        ),
        OcrLineBox(
          text: '贮存条件：未开启前，常温保存',
          left: 40,
          top: 530,
          right: 310,
          bottom: 552,
        ),
        OcrLineBox(
          text: '切勿带包装置于微波炉中加热',
          left: 40,
          top: 560,
          right: 300,
          bottom: 582,
        ),
      ];

      final res = OcrLayoutParser.parse(boxes, barcode: '6907992502588');

      expect(res.barcode, '6907992502588');
      expect(res.detectedBasis, FoodForm.liquid);
      expect(res.coreNutrition['energyKj'], 159.0);
      expect(res.coreNutrition['proteinG'], 1.0);
      expect(res.coreNutrition['fatG'], 1.3);
      expect(res.coreNutrition['saturatedFatG'], 1.0);
      expect(res.coreNutrition['carbohydrateG'], 5.5);
      expect(res.coreNutrition['sugarG'], 5.3);
      expect(res.coreNutrition['sodiumMg'], 70.0);
      expect(res.extraNutrition, isEmpty);

      expect(res.ingredientsText, isNotNull);
      // 跨行中文必须无缝拼接，不残留空格
      expect(res.ingredientsText, contains('牛奶蛋白粉'));
      expect(res.ingredientsText, contains('羧甲基纤维素钠'));
      expect(res.ingredientsText, contains('三氯蔗糖'));
      expect(res.ingredientsText, contains('食品用香精'));
      // 不得混入营养表及底部非配料说明
      expect(res.ingredientsText, isNot(contains('能量')));
      expect(res.ingredientsText, isNot(contains('159kJ')));
      expect(res.ingredientsText, isNot(contains('本产品含有')));
      expect(res.ingredientsText, isNot(contains('产品种类')));
      expect(res.ingredientsText, isNot(contains('贮存条件')));
      expect(res.ingredientsText, isNot(contains('微波炉')));

      expect(res.traceText, isNotNull);
      expect(res.traceText, contains('乳成分'));
    });

    test('分列阅读顺序（先整列项目再整列数值再整列 NRV%）且含扩展营养成分', () {
      // 模拟 OCR 引擎按竖列识别 block，依次先输出左列全部项目，再输出中列数值，再输出右列 NRV%
      const boxes = <OcrLineBox>[
        OcrLineBox(text: '营养成分表', left: 100, top: 10, right: 240, bottom: 32),
        OcrLineBox(text: '项目', left: 30, top: 45, right: 90, bottom: 65),
        OcrLineBox(text: '能量', left: 30, top: 75, right: 90, bottom: 95),
        OcrLineBox(text: '蛋白质', left: 30, top: 105, right: 100, bottom: 125),
        OcrLineBox(text: '脂肪', left: 30, top: 135, right: 90, bottom: 155),
        OcrLineBox(text: '碳水化合物', left: 30, top: 165, right: 120, bottom: 185),
        OcrLineBox(text: '钠', left: 30, top: 195, right: 70, bottom: 215),
        OcrLineBox(text: '钙', left: 30, top: 225, right: 70, bottom: 245),
        OcrLineBox(text: '维生素D', left: 30, top: 255, right: 105, bottom: 275),

        OcrLineBox(text: '每100mL', left: 160, top: 45, right: 240, bottom: 65),
        OcrLineBox(text: '275kJ', left: 165, top: 75, right: 230, bottom: 95),
        OcrLineBox(text: '3.2g', left: 165, top: 105, right: 220, bottom: 125),
        OcrLineBox(text: '3.8g', left: 165, top: 135, right: 220, bottom: 155),
        OcrLineBox(text: '4.8g', left: 165, top: 165, right: 220, bottom: 185),
        OcrLineBox(text: '55mg', left: 165, top: 195, right: 225, bottom: 215),
        OcrLineBox(text: '120mg', left: 165, top: 225, right: 230, bottom: 245),
        OcrLineBox(text: '1.5µg', left: 165, top: 255, right: 230, bottom: 275),

        OcrLineBox(text: 'NRV%', left: 280, top: 45, right: 340, bottom: 65),
        OcrLineBox(text: '3%', left: 285, top: 75, right: 325, bottom: 95),
        OcrLineBox(text: '5%', left: 285, top: 105, right: 325, bottom: 125),
        OcrLineBox(text: '6%', left: 285, top: 135, right: 325, bottom: 155),
        OcrLineBox(text: '2%', left: 285, top: 165, right: 325, bottom: 185),
        OcrLineBox(text: '3%', left: 285, top: 195, right: 325, bottom: 215),
        OcrLineBox(text: '15%', left: 285, top: 225, right: 325, bottom: 245),
        OcrLineBox(text: '15%', left: 285, top: 255, right: 325, bottom: 275),

        OcrLineBox(
          text: '配料：生牛乳、维生素D、乳酸钙',
          left: 30,
          top: 310,
          right: 320,
          bottom: 335,
        ),
      ];

      final res = OcrLayoutParser.parse(boxes);
      expect(res.detectedBasis, FoodForm.liquid);
      expect(res.coreNutrition['energyKj'], 275.0);
      expect(res.coreNutrition['proteinG'], 3.2);
      expect(res.coreNutrition['fatG'], 3.8);
      expect(res.coreNutrition['carbohydrateG'], 4.8);
      expect(res.coreNutrition['sodiumMg'], 55.0);
      expect(res.extraNutrition['CALCIUM'], 120.0);
      expect(res.extraNutrition['VIT_D'], 1.5);
      expect(res.ingredientsText, '生牛乳、维生素D、乳酸钙');
    });

    test('每份标示自动换算为每100 + 多扩展成分识别', () {
      const raw = '''
营养成分表
项目 每份(250mL) NRV%
能量 400kJ 5%
蛋白质 2.5g 4%
脂肪 0g 0%
碳水化合物 20.0g 7%
钠 100mg 5%
钙 250mg 31%
铁 3.0mg 20%
牛磺酸 50mg
胆固醇 10mg 3%
配料：饮用水、浓缩苹果汁、碳酸钙、柠檬酸铁、牛磺酸
''';
      final res = OcrLayoutParser.parse(const [], fallbackText: raw);
      expect(res.detectedBasis, FoodForm.liquid);
      expect(res.servingSizeNote, contains('250mL'));
      // × (100 / 250) = × 0.4
      expect(res.coreNutrition['energyKj'], 160.0);
      expect(res.coreNutrition['proteinG'], 1.0);
      expect(res.coreNutrition['carbohydrateG'], 8.0);
      expect(res.coreNutrition['sodiumMg'], 40.0);
      expect(res.extraNutrition['CALCIUM'], 100.0);
      expect(res.extraNutrition['IRON'], 1.2);
      expect(res.extraNutrition['TAURINE'], 20.0);
      expect(res.extraNutrition['CHOLESTEROL'], 4.0);
      expect(res.ingredientsText, '饮用水、浓缩苹果汁、碳酸钙、柠檬酸铁、牛磺酸');
    });

    test('回归防护：营养成分表不会被“成分表”前缀误切成配料，钾也不会被山梨酸钾误触发', () {
      const text = '''
营养成分表
能量 1200kJ 14%
蛋白质 6.0g 10%
钠 320mg 16%
配料：小麦粉、白砂糖、山梨酸钾、维生素C、磷酸二氢钾
贮存条件：置于阴凉干燥处
''';
      final cleaned = TextNormalizer.cleanIngredientsText(text);
      expect(cleaned, '小麦粉、白砂糖、山梨酸钾、维生素C、磷酸二氢钾');

      final res = OcrLayoutParser.parse(const [], fallbackText: text);
      expect(res.extraNutrition.containsKey('POTASSIUM'), isFalse);
      expect(res.extraNutrition.containsKey('VIT_C'), isFalse);
      expect(res.extraNutrition.containsKey('PHOSPHORUS'), isFalse);
    });

    test('真实离线知识库端到端匹配：实拍蓝莓含乳饮料 16 种配料零未知且牛奶蛋白粉不误判鸡蛋', () {
      const dbPath = 'assets/knowledge/foodguard.db';
      expect(File(dbPath).existsSync(), isTrue);
      final db = sqlite3.open(dbPath, mode: OpenMode.readOnly);
      try {
        final additives = db
            .select(
              'SELECT id, ins_code, eu_code, name_zh, name_en, function_class, '
              'adi_value, adi_type, risk_level, risk_reason_zh, default_penalty FROM additive',
            )
            .map(
              (r) => Additive(
                id: (r['id'] as num).toInt(),
                insCode: r['ins_code']?.toString(),
                euCode: r['eu_code']?.toString(),
                nameZh: r['name_zh'].toString(),
                nameEn: r['name_en']?.toString(),
                functionClass: r['function_class']?.toString(),
                adiValue: (r['adi_value'] as num?)?.toDouble(),
                adiType: r['adi_type']?.toString() ?? 'UNKNOWN',
                riskLevel: (r['risk_level'] as num).toInt(),
                riskReasonZh: r['risk_reason_zh']?.toString(),
                defaultPenalty: (r['default_penalty'] as num).toDouble(),
              ),
            )
            .toList();

        final rawMaterials = db
            .select('SELECT keyword, category, allergen_code FROM raw_material')
            .map(
              (r) => RawMaterial(
                keyword: r['keyword'].toString(),
                category: r['category'].toString(),
                allergenCode: r['allergen_code']?.toString(),
              ),
            )
            .toList();

        final pack = KnowledgePack(
          additives: additives,
          usageByAdditive: const {},
          categories: const [],
          allergens: const [],
          nutrientRefs: const [],
          nutrientRules: const [],
          novaMarkers: const [],
          populationRules: const [],
          rawMaterials: rawMaterials,
          version: 'test-db',
        );

        for (final r in db.select('SELECT additive_id, alias FROM additive_alias')) {
          pack.addAlias(
            (r['additive_id'] as num).toInt(),
            r['alias'].toString(),
          );
        }

        const label =
            '饮用水、生牛乳、白砂糖、全脂乳粉、牛奶蛋白粉、果葡糖浆、浓缩苹果汁、浓缩蓝莓汁、'
            '羧甲基纤维素钠、柠檬酸、乳酸、柠檬酸钠、三氯蔗糖、安赛蜜、纽甜、食品用香精';
        final parsed = IngredientParser().parse(label);
        final matched = AdditiveMatcher(pack).match(parsed);

        expect(matched.length, 16);
        final unknowns =
            matched.where((i) => i.kind == IngredientKind.unknown).toList();
        expect(unknowns, isEmpty,
            reason: '未识别配料：${unknowns.map((e) => e.rawText).toList()}');

        final milkProtein =
            matched.firstWhere((i) => i.rawText == '牛奶蛋白粉');
        expect(milkProtein.kind, IngredientKind.rawMaterial);
        expect(milkProtein.allergenCode, 'MILK');
        expect(milkProtein.allergenCode, isNot('EGG'));

        final flavor = matched.firstWhere((i) => i.rawText == '食品用香精');
        expect(flavor.kind, IngredientKind.additive);
        expect(flavor.additive?.nameZh, '食用香精');
      } finally {
        db.close();
      }
    });

    test('单锚点左右分栏（左栏无配料头、右栏有保质期与营养表）不串栏且不跨行串值', () {
      // 模拟左右双栏软袋包装：左栏为配料（顶部“配料：”被反光吞掉或误识），右栏为保质期+营养成分表
      // 同时模拟 0g 被 OCR 误识为 Og，NRV% 列丢失 % 号（如 5），且缺失碳水化合物数值时不误抓相邻行
      const boxes = <OcrLineBox>[
        // 左栏：配料（无清晰“配料：”前缀）+ 厂商信息
        OcrLineBox(
          text: '饮用水、白砂糖、魔芋Q果、乳粉、',
          left: 20,
          top: 30,
          right: 460,
          bottom: 58,
        ),
        OcrLineBox(
          text: '香芋粉、卡拉胶、羧甲基纤维素钠、氯化钾、柠檬酸、食用香精',
          left: 20,
          top: 66,
          right: 470,
          bottom: 94,
        ),
        OcrLineBox(
          text: '本产品含乳制品。',
          left: 20,
          top: 102,
          right: 260,
          bottom: 128,
        ),
        OcrLineBox(
          text: '产品标准代号：GB/T 19883',
          left: 20,
          top: 140,
          right: 340,
          bottom: 166,
        ),
        // 右栏：保质期 + 营养成分表
        OcrLineBox(
          text: '保质期：365天',
          left: 560,
          top: 30,
          right: 880,
          bottom: 58,
        ),
        OcrLineBox(
          text: '营养成分表',
          left: 650,
          top: 72,
          right: 810,
          bottom: 98,
        ),
        OcrLineBox(text: '项目', left: 560, top: 108, right: 630, bottom: 132),
        OcrLineBox(text: '每100g', left: 710, top: 108, right: 800, bottom: 132),
        OcrLineBox(text: 'NRV%', left: 840, top: 108, right: 920, bottom: 132),
        // 能量 270kJ 3%
        OcrLineBox(text: '能量', left: 560, top: 144, right: 620, bottom: 168),
        OcrLineBox(text: '270kJ', left: 720, top: 144, right: 800, bottom: 168),
        OcrLineBox(text: '3%', left: 855, top: 144, right: 905, bottom: 168),
        // 蛋白质 0.6g 1%
        OcrLineBox(text: '蛋白质', left: 560, top: 178, right: 640, bottom: 202),
        OcrLineBox(text: '0.6g', left: 725, top: 178, right: 795, bottom: 202),
        OcrLineBox(text: '1%', left: 855, top: 178, right: 905, bottom: 202),
        // 脂肪 Og 0%（0g 被误识为 Og，且不得误抓上一行蛋白质的 0.6g）
        OcrLineBox(text: '脂肪', left: 560, top: 212, right: 620, bottom: 236),
        OcrLineBox(text: 'Og', left: 735, top: 212, right: 785, bottom: 236),
        OcrLineBox(text: '0%', left: 855, top: 212, right: 905, bottom: 236),
        // 一饱和脂肪 Og 0%
        OcrLineBox(text: '一饱和脂肪', left: 560, top: 246, right: 685, bottom: 270),
        OcrLineBox(text: 'Og', left: 735, top: 246, right: 785, bottom: 270),
        OcrLineBox(text: '0%', left: 855, top: 246, right: 905, bottom: 270),
        // 碳水化合物 15.3g 5（NRV% 的 % 被丢掉，不能误识为糖或别的数值）
        OcrLineBox(text: '碳水化合物', left: 560, top: 280, right: 690, bottom: 304),
        OcrLineBox(text: '15.3g', left: 720, top: 280, right: 800, bottom: 304),
        OcrLineBox(text: '5', left: 860, top: 280, right: 895, bottom: 304),
        // 钠 27mg 1%
        OcrLineBox(text: '钠', left: 560, top: 314, right: 600, bottom: 338),
        OcrLineBox(text: '27mg', left: 720, top: 314, right: 800, bottom: 338),
        OcrLineBox(text: '1%', left: 855, top: 314, right: 905, bottom: 338),
      ];

      final res = OcrLayoutParser.parse(boxes);

      expect(res.coreNutrition['energyKj'], 270.0);
      expect(res.coreNutrition['proteinG'], 0.6);
      expect(res.coreNutrition['fatG'], 0.0);
      expect(res.coreNutrition['saturatedFatG'], 0.0);
      expect(res.coreNutrition['carbohydrateG'], 15.3);
      expect(res.coreNutrition['sodiumMg'], 27.0);
      // NRV% 列丢掉 % 的 5 绝不能误判成糖
      expect(res.coreNutrition.containsKey('sugarG'), isFalse);

      // 右栏的“保质期：365天”不得串入左栏配料
      expect(res.ingredientsText, isNotNull);
      expect(res.ingredientsText, contains('卡拉胶'));
      expect(res.ingredientsText, isNot(contains('365')));
      expect(res.ingredientsText, isNot(contains('保质期')));
      expect(res.ingredientsText, isNot(contains('270kJ')));
    });

    test('stripJapaneseKana 移除日文假名噪声但保留中文与圆点分隔符', () {
      const noisy = '配料：阿斯巴甜ス、羧甲基纤维素钠り、DL-苹果酸つ・磷脂';
      final cleaned = TextNormalizer.cleanIngredientsText(noisy);
      expect(cleaned, '阿斯巴甜、羧甲基纤维素钠、DL-苹果酸・磷脂');
      expect(cleaned.contains('ス'), isFalse);
      expect(cleaned.contains('り'), isFalse);
      expect(cleaned.contains('つ'), isFalse);
    });

    test('insertMissingSeparators 在无标点粘连配料串中按词典智能补顿号', () {
      const dict = {
        '阿斯巴甜',
        '羧甲基纤维素钠',
        '巴西棕榈蜡',
        '柠檬黄铝色淀',
        '草莓粉',
        '磷脂',
      };
      const raw = '磷脂阿斯巴甜(含苯丙氨酸)羧甲基纤维素钠巴西棕榈蜡柠檬黄铝色淀草莓粉';
      final polished = IngredientParser.insertMissingSeparators(raw, dict);
      expect(
        polished,
        '磷脂、阿斯巴甜(含苯丙氨酸)、羧甲基纤维素钠、巴西棕榈蜡、柠檬黄铝色淀、草莓粉',
      );
    });

    test('尾部非配料截断增强：过滤过量食用/储藏条件/服务热线等说明文字', () {
      const raw =
          '配料：木糖醇、胶基、山梨糖醇、阿斯巴甜(含苯丙氨酸)过量食用可能引起腹泻消费者服务热线400-800-1234储藏条件：阴凉干燥处';
      final cleaned = TextNormalizer.cleanIngredientsText(raw);
      expect(cleaned, '木糖醇、胶基、山梨糖醇、阿斯巴甜(含苯丙氨酸)');
      expect(cleaned, isNot(contains('过量食用')));
      expect(cleaned, isNot(contains('服务热线')));
      expect(cleaned, isNot(contains('储藏条件')));
    });
  });
}
