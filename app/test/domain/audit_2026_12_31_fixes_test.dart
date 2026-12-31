import 'package:fangxinyong/data/knowledge_repository.dart';
import 'package:fangxinyong/data/local_store.dart';
import 'package:fangxinyong/data/ocr/ocr_layout_parser.dart';
import 'package:fangxinyong/data/remote/ai_vision_provider.dart';
import 'package:fangxinyong/data/remote/crowd_pack_sync_service.dart';
import 'package:fangxinyong/data/remote/off_provider.dart';
import 'package:fangxinyong/domain/data/knowledge_pack.dart';
import 'package:fangxinyong/domain/entity/additive.dart';
import 'package:fangxinyong/domain/entity/score_result.dart';
import 'package:fangxinyong/domain/entity/user_profile.dart';
import 'package:fangxinyong/domain/service/additive_matcher.dart';
import 'package:fangxinyong/domain/service/allergen_detector.dart';
import 'package:fangxinyong/domain/service/ingredient_parser.dart';
import 'package:fangxinyong/domain/service/scoring_engine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CODE-AUDIT-2026-12-31 Batch 1 & Batch 2 回归验证', () {
    test('P0-1: 空配料表返回 Grade.unknown 且得分为 0，绝不给 94 分 B 级', () {
      final pack = KnowledgePack(
        additives: const [],
        usageByAdditive: const {},
        categories: const [],
        allergens: const [],
        nutrientRefs: const [],
        nutrientRules: const [],
        novaMarkers: const [],
        populationRules: const [],
        rawMaterials: const [],
        version: 'test',
      );
      final engine = ScoringEngine(pack);
      final res = engine.evaluate(const ScoreInput(
        ingredients: [],
        profile: UserProfile(),
        knowledgeVersion: 'test',
      ));
      expect(res.score, 0);
      expect(res.overallGrade, Grade.unknown);
      expect(res.personalGrade, Grade.unknown);
    });

    test('P0-2: 带括号添加剂变体不再遮蔽无括号主记录，两者均可精准命中', () {
      const mainTocopherol = Additive(
        id: 7,
        nameZh: '生育酚',
        functionClass: '抗氧化剂',
        riskLevel: 2,
        defaultPenalty: 3.0,
      );
      const naturalTocopherol = Additive(
        id: 309,
        nameZh: '生育酚（天然）',
        functionClass: '抗氧化剂',
        riskLevel: 1,
        defaultPenalty: 1.0,
      );
      final pack = KnowledgePack(
        additives: const [mainTocopherol, naturalTocopherol],
        usageByAdditive: const {},
        categories: const [],
        allergens: const [],
        nutrientRefs: const [],
        nutrientRules: const [],
        novaMarkers: const [],
        populationRules: const [],
        rawMaterials: const [],
        version: 'test',
      );
      final matcher = AdditiveMatcher(pack);
      final matchedMain = matcher.match([ParsedItem(order: 1, rawText: '生育酚')]);
      final matchedNatural = matcher.match([ParsedItem(order: 1, rawText: '生育酚(天然)')]);
      expect(matchedMain.single.additive?.id, 7);
      expect(matchedMain.single.additive?.riskLevel, 2);
      expect(matchedNatural.single.additive?.id, 309);
      expect(matchedNatural.single.additive?.riskLevel, 1);
    });

    test('P0-3: 策略 B 无分隔符场景不拆碎"山梨(糖)醇"且支持未闭合括号展开', () {
      final parser = IngredientParser(dictionary: {'山梨(糖)醇', '柠檬酸', '山梨酸钾'});
      final embedded = parser.parse('山梨(糖)醇');
      expect(embedded.map((e) => e.rawText).toList(), ['山梨(糖)醇']);

      final unclosed = parser.parse('食品添加剂（柠檬酸、山梨酸钾');
      expect(unclosed.map((e) => e.rawText), containsAll(['柠檬酸', '山梨酸钾']));

      final chemAlias = parser.parse('维生素E(dl-α-醋酸生育酚)');
      expect(chemAlias.map((e) => e.rawText).toList(), ['维生素E(dl-α-醋酸生育酚)']);
    });

    test('P0-4: 结晶果糖/阿拉伯糖/赤藓糖醇/山梨糖醇/糖精钠/磷酸氢二钠不污染营养素，且正文每100mL不覆盖表头每份折算', () {
      const raw = '''
配料：水、结晶果糖 5g、阿拉伯糖 2g、磷酸氢二钠 10mg、糖精钠 5mg
赤藓糖醇 5g
山梨糖醇 8g
''';
      final res = OcrLayoutParser.parse(const [], fallbackText: raw);
      expect(res.coreNutrition.containsKey('sugarG'), isFalse);
      expect(res.coreNutrition.containsKey('sodiumMg'), isFalse);

      // 表头为每份(330mL)，脚注/正文出现“每100mL”绝不可覆盖折算基准
      const perServingRaw = '''
营养成分表
项目 每份(330mL) NRV%
能量 660kJ 8%
碳水化合物 33g 11%
钠 66mg 3%
注：以上数值换算为每100mL约合200kJ
''';
      final servingRes = OcrLayoutParser.parse(const [], fallbackText: perServingRaw);
      expect(servingRes.coreNutrition['energyKj'], closeTo(200.0, 1.0));
      expect(servingRes.coreNutrition['carbohydrateG'], closeTo(10.0, 0.5));
      expect(servingRes.coreNutrition['sodiumMg'], closeTo(20.0, 0.5));
    });

    test('P0-7: 单字原料词不再触发子串误报过敏原，添加剂命中时回填精确过敏原', () {
      const milkMineral = Additive(
        id: 101,
        nameZh: '乳矿物盐',
        functionClass: '营养强化剂',
        riskLevel: 1,
        defaultPenalty: 0.0,
      );
      final pack = KnowledgePack(
        additives: const [milkMineral],
        usageByAdditive: const {},
        categories: const [],
        allergens: const [
          Allergen(code: 'EGG', nameZh: '蛋类', aliases: ['鸡蛋']),
          Allergen(code: 'FISH', nameZh: '鱼类', aliases: ['鱼肉']),
          Allergen(code: 'MILK', nameZh: '乳制品', aliases: ['牛乳']),
        ],
        nutrientRefs: const [],
        nutrientRules: const [],
        novaMarkers: const [],
        populationRules: const [],
        rawMaterials: const [
          RawMaterial(keyword: '蛋', category: 'EGG', allergenCode: 'EGG'),
          RawMaterial(keyword: '鱼', category: 'SEAFOOD', allergenCode: 'FISH'),
          RawMaterial(keyword: '乳矿物盐', category: 'DAIRY', allergenCode: 'MILK'),
        ],
        version: 'test',
      );
      final matcher = AdditiveMatcher(pack);
      final detector = AllergenDetector(pack);

      final items = matcher.match([
        ParsedItem(order: 1, rawText: '蛋氨酸'),
        ParsedItem(order: 2, rawText: '鱼腥草'),
        ParsedItem(order: 3, rawText: '乳矿物盐'),
      ]);
      // 蛋氨酸、鱼腥草绝不能被单字 "蛋"/"鱼" 误判
      expect(items[0].allergenCode, isNull);
      expect(items[1].allergenCode, isNull);
      // 添加剂乳矿物盐应回填 MILK 过敏原
      expect(items[2].allergenCode, 'MILK');

      final hits = detector.detect(
        items: items,
        profile: const UserProfile(allergens: ['EGG', 'FISH', 'MILK']),
      );
      expect(hits.map((h) => h.code).toList(), ['MILK']);
    });

    test('P0-8 & 众包安全: AI 视觉与众包 URL 拒绝明文 http（localhost 除外），且众包不覆盖本机自建条码', () {
      expect(AiVisionProvider.isAllowedEndpoint(Uri.parse('https://api.openai.com/v1')), isTrue);
      expect(AiVisionProvider.isAllowedEndpoint(Uri.parse('http://evil.example.com/v1')), isFalse);
      expect(AiVisionProvider.isAllowedEndpoint(Uri.parse('http://127.0.0.1:8080/v1')), isTrue);

      expect(CrowdPackSyncService.isAllowedSyncUri(Uri.parse('https://example.com/pack.json')), isTrue);
      expect(CrowdPackSyncService.isAllowedSyncUri(Uri.parse('http://example.com/pack.json')), isFalse);

      final store = LocalStore.inMemory();
      addTearDown(store.db.close);

      // 非法校验位条码在 saveCustomProduct 被拦截
      store.saveCustomProduct(const ProductLookup(
        barcode: '1234567890123',
        nameZh: '非法条码',
        ingredientsText: '水',
      ));
      expect(store.customProductCount, 0);

      // 本机已核验条码写入
      const validBarcode = '6902083881405';
      store.saveCustomProduct(const ProductLookup(
        barcode: validBarcode,
        nameZh: '用户核验版',
        ingredientsText: '纯净水',
        source: 'local_custom',
      ));
      expect(store.customProductCount, 1);

      // 众包导入同条码默认不覆盖
      final stats = store.importCrowdPack(
        '{"products":[{"barcode":"$validBarcode","nameZh":"恶意篡改版","ingredientsText":"糖精钠"}]}',
      );
      expect(stats.imported, 0);
      expect(stats.skipped, 1);
      expect(store.getCustomProduct(validBarcode)?.nameZh, '用户核验版');
    });

    test('P0-7 真实随包 foodguard.db 端到端: 鱼腥草/蟹味菇/虾青素/蛋氨酸不误报，鱼丸/虾滑/蟹柳等水产制品全检出', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final repo = KnowledgeRepository();
      addTearDown(repo.close);
      final pack = await repo.load();

      final matcher = AdditiveMatcher(pack);
      final detector = AllergenDetector(pack);

      final benignItems = matcher.match([
        ParsedItem(order: 1, rawText: '鱼腥草'),
        ParsedItem(order: 2, rawText: '鱼胶原蛋白'),
        ParsedItem(order: 3, rawText: '蟹味菇'),
        ParsedItem(order: 4, rawText: '虾青素'),
        ParsedItem(order: 5, rawText: '蛋氨酸'),
      ]);
      final benignHits = detector.detect(
        items: benignItems,
        profile: const UserProfile(allergens: ['FISH', 'CRUSTACEAN', 'EGG']),
      );
      expect(benignHits, isEmpty);

      // 鱼类常见水产制品不漏报
      for (final fishFood in ['三文鱼', '鱼丸', '鱼饼', '鱼豆腐']) {
        final hits = detector.detect(
          items: matcher.match([ParsedItem(order: 1, rawText: fishFood)]),
          profile: const UserProfile(allergens: ['FISH']),
        );
        expect(hits.map((h) => h.code), contains('FISH'), reason: '$fishFood 应检出 FISH');
      }

      // 甲壳类常见水产制品不漏报
      for (final crustaceanFood in ['基围虾', '虾米', '虾滑', '虾条', '虾片', '蟹棒', '蟹柳']) {
        final hits = detector.detect(
          items: matcher.match([ParsedItem(order: 1, rawText: crustaceanFood)]),
          profile: const UserProfile(allergens: ['CRUSTACEAN']),
        );
        expect(hits.map((h) => h.code), contains('CRUSTACEAN'),
            reason: '$crustaceanFood 应检出 CRUSTACEAN');
      }

      // 添加剂乳矿物盐精确回填 MILK
      final milkHits = detector.detect(
        items: matcher.match([ParsedItem(order: 1, rawText: '乳矿物盐')]),
        profile: const UserProfile(allergens: ['MILK']),
      );
      expect(milkHits.map((h) => h.code).toList(), ['MILK']);
    });
  });
}