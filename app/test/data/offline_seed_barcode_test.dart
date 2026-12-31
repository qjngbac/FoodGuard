import 'dart:io';

import 'package:fangxinyong/core/util/checksum.dart';
import 'package:fangxinyong/data/knowledge_repository.dart';
import 'package:fangxinyong/domain/entity/ingredient.dart';
import 'package:fangxinyong/domain/entity/nutrition_facts.dart';
import 'package:fangxinyong/domain/entity/score_result.dart';
import 'package:fangxinyong/domain/entity/user_profile.dart';
import 'package:fangxinyong/domain/service/additive_matcher.dart';
import 'package:fangxinyong/domain/service/ingredient_parser.dart';
import 'package:fangxinyong/domain/service/scoring_engine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Offline Seed Barcode Tests', () {
    late KnowledgeRepository repo;

    setUp(() {
      repo = KnowledgeRepository();
    });

    tearDown(() {
      repo.close();
    });

    test('Only real verified/OFF products are queried offline; synthetic SEED_OFFLINE barcodes are excluded', () async {
      final dbFile = File('assets/knowledge/foodguard.db');
      expect(dbFile.existsSync(), isTrue, reason: 'assets/knowledge/foodguard.db must exist');

      // 合成种子条码不再返回，扫码未命中时将引导用户拍配料表
      expect(await repo.findProductByBarcode('6901001000003'), isNull);
      expect(await repo.findProductByBarcode('6902083881405'), isNull);

      // 真实核验与 OFF 商品正常命中
      final verified = await repo.findProductByBarcode('6907992502588');
      expect(verified, isNotNull);
      expect(verified!.source, 'VERIFIED_LABEL');
      expect(verified.hasIngredients, isTrue);
      expect(BarcodeChecksum.isValidEan13(verified.barcode), isTrue);

      final milk = await repo.findProductByBarcode('4710088434593');
      expect(milk, isNotNull);
      expect(milk!.source, 'OFF_CHINA');
      expect(milk.hasIngredients, isTrue);

      // 查询不存在的条码应返回 null
      expect(await repo.findProductByBarcode('9999999999999'), isNull);
    });

    test('Real OFF milk product can be scored accurately by ScoringEngine', () async {
      final pack = await repo.load();
      final p1 = await repo.findProductByBarcode('6928804013672'); // 冰露纯悦 (OFF_CHINA)
      expect(p1, isNotNull);

      final parsed = IngredientParser().parse(p1!.ingredientsText!);
      expect(parsed, isNotEmpty);

      final items = AdditiveMatcher(pack).match(parsed);
      final result = ScoringEngine(pack).evaluate(
        ScoreInput(
          ingredients: items,
          nutrition: p1.nutrition,
          foodForm: FoodForm.liquid,
          categoryCode: p1.categoryHint,
          profile: const UserProfile(),
          knowledgeVersion: pack.version,
        ),
      );

      expect(result.score, greaterThan(80));
      expect(['A', 'B'], contains(result.personalGrade.label));
    });

    test('findHealthyAlternatives returns only real verified/OFF products and never synthetic SEED_OFFLINE', () async {
      final alts = await repo.findHealthyAlternatives('14.0', limit: 3);
      expect(alts, isNotEmpty);
      for (final item in alts) {
        expect(item.source, isNot(equals('SEED_OFFLINE')));
        expect(item.novaGroup, lessThanOrEqualTo(2));
      }
    });

    test('Nestle classic coffee ingredients match as rawMaterial and not unknown', () async {
      final pack = await repo.load();
      final parsed = IngredientParser().parse('速溶咖啡、咖啡豆提取物');
      expect(parsed.length, 2);

      final items = AdditiveMatcher(pack).match(parsed);
      for (final item in items) {
        expect(item.kind, isNot(equals(IngredientKind.unknown)),
            reason: '${item.rawText} should be recognized as raw material or known');
      }
    });

    test('searchProductsByName returns only real products and deduplicates identical recipes', () async {
      final results = await repo.searchProductsByName('优酸乳 250ml 礼盒装', brand: '伊利', limit: 5);
      expect(results, isNotEmpty);
      expect(results.first.nameZh, contains('优酸乳'));
      expect(results.first.hasIngredients, isTrue);
      expect(results.first.source, 'NAME_SEARCH_REF');

      // 合成商品“特仑苏”不再出现在离线检索结果中
      final synthResults = await repo.searchProductsByName('特仑苏', limit: 5);
      expect(synthResults, isEmpty);

      // 相同品牌 + 相同配料文本的规格变体应当去重
      final keys = results.map((e) => '${e.brand ?? ''}|${e.ingredientsText?.trim() ?? ''}').toSet();
      expect(keys.length, results.length);
    });
  });
}
