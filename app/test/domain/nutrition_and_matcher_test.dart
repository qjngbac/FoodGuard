import 'package:fangxinyong/domain/data/knowledge_pack.dart';
import 'package:fangxinyong/domain/entity/ingredient.dart';
import 'package:fangxinyong/domain/entity/nutrition_facts.dart';
import 'package:fangxinyong/domain/entity/score_result.dart';
import 'package:fangxinyong/domain/entity/user_profile.dart';
import 'package:fangxinyong/domain/service/additive_matcher.dart';
import 'package:fangxinyong/domain/service/ingredient_parser.dart';
import 'package:fangxinyong/domain/service/nutrition_evaluator.dart';
import 'package:fangxinyong/domain/service/scoring_engine.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_pack.dart';

void main() {
  group('配料精准匹配修复（牛奶蛋白粉 / 植物蛋白粉 / 食品用香精）', () {
    test('即使知识库含“蛋白粉(EGG)”且暂未录入“牛奶蛋白粉”，也不得误判为 EGG 过敏原', () {
      final base = buildFakePack();
      final pack = KnowledgePack(
        additives: base.additives,
        usageByAdditive: base.usageByAdditive,
        categories: base.categories,
        allergens: base.allergens,
        nutrientRefs: base.nutrientRefs,
        nutrientRules: base.nutrientRules,
        novaMarkers: base.novaMarkers,
        populationRules: base.populationRules,
        rawMaterials: [
          ...base.rawMaterials,
          const RawMaterial(keyword: '牛奶', category: 'MILK', allergenCode: 'MILK'),
          const RawMaterial(keyword: '蛋白粉', category: 'EGG', allergenCode: 'EGG'),
        ],
        version: base.version,
      );
      pack.addAlias(4, '食品用香精');

      final matcher = AdditiveMatcher(pack);
      final parsed = IngredientParser().parse('生牛乳、牛奶蛋白粉、豌豆蛋白粉、食品用香精');
      final matched = matcher.match(parsed);

      expect(matched.length, 4);

      final milkProtein = matched[1];
      expect(milkProtein.kind, IngredientKind.rawMaterial);
      expect(milkProtein.allergenCode, 'MILK');
      expect(milkProtein.allergenCode, isNot('EGG'));

      // 豌豆蛋白粉不得被“蛋白粉(EGG)”子串劫持误报蛋类过敏原
      final peaProtein = matched[2];
      expect(peaProtein.allergenCode, isNot('EGG'));

      final flavor = matched[3];
      expect(flavor.kind, IngredientKind.additive);
      expect(flavor.additive?.nameZh, '食用香精');
      expect(flavor.matchMethod, 'M2');
    });
  });

  group('扩展多成分 NutritionFacts 与 NutritionEvaluator', () {
    test('NutritionFacts extraNutrients 序列化往返与旧版 JSON 兼容', () {
      const facts = NutritionFacts(
        basis: FoodForm.liquid,
        energyKj: 159,
        proteinG: 1.0,
        fatG: 1.3,
        saturatedFatG: 1.0,
        carbohydrateG: 5.5,
        sugarG: 5.3,
        sodiumMg: 70,
        extraNutrients: {'CALCIUM': 120.0, 'VIT_D': 1.5},
      );

      final json = facts.toJson();
      final decoded = NutritionFacts.fromJson(json)!;
      expect(decoded.basis, FoodForm.liquid);
      expect(decoded.extraNutrients['CALCIUM'], 120.0);
      expect(decoded.extraNutrients['VIT_D'], 1.5);

      // 旧版本无 extraNutrients 字段的 JSON 仍可解析
      final legacyDecoded = NutritionFacts.fromJson(const {
        'basis': 'solid',
        'energyKj': 1800,
      })!;
      expect(legacyDecoded.extraNutrients, isEmpty);
      expect(legacyDecoded.isEmpty, isFalse);

      // 仅含扩展营养素也不算 empty
      const onlyExtra = NutritionFacts(extraNutrients: {'CALCIUM': 100.0});
      expect(onlyExtra.isEmpty, isFalse);
    });

    test('NutritionEvaluator 动态展示扩展营养素并计算 NRV% 与营养标签', () {
      final pack = buildFakePack();
      final evaluator = NutritionEvaluator(pack);

      const facts = NutritionFacts(
        basis: FoodForm.liquid,
        energyKj: 275,
        proteinG: 3.2,
        sodiumMg: 50,
        extraNutrients: {
          'CALCIUM': 120.0, // liquid NRV 800 -> 15% => 触发“高钙”
          'VIT_C': 20.0, // liquid NRV 100 -> 20% => 触发“富含维C”
          'CHOLESTEROL': 180.0, // >= 150 => level = 'mid'
        },
      );

      final eval = evaluator.evaluate(facts, FoodForm.liquid, const []);
      final codes = eval.items.map((e) => e.code).toList();
      expect(codes, containsAll(['ENERGY', 'PROTEIN', 'SODIUM', 'CALCIUM', 'VIT_C', 'CHOLESTEROL']));
      // 未出现的扩展营养素（如 IRON / ZINC）不得强行占行
      expect(codes, isNot(contains('IRON')));
      expect(codes, isNot(contains('ZINC')));

      final ca = eval.items.firstWhere((e) => e.code == 'CALCIUM');
      expect(ca.value, 120.0);
      expect(ca.unit, 'mg');
      expect(ca.nrvPercent, closeTo(15.0, 0.01));

      final chol = eval.items.firstWhere((e) => e.code == 'CHOLESTEROL');
      expect(chol.level, 'mid');

      expect(eval.tags, containsAll(['高钙', '富含维C']));
    });
  });

  group('特殊符号、分包头与克重解析强化', () {
    test('句号/圆点分隔、分包冒号头、带括号功能类别与克重粘连不产生虚假未知词', () {
      final base = buildFakePack();
      final pack = KnowledgePack(
        additives: base.additives,
        usageByAdditive: base.usageByAdditive,
        categories: base.categories,
        allergens: base.allergens,
        nutrientRefs: base.nutrientRefs,
        nutrientRules: base.nutrientRules,
        novaMarkers: base.novaMarkers,
        populationRules: base.populationRules,
        rawMaterials: [
          ...base.rawMaterials,
          const RawMaterial(keyword: '蛋', category: 'EGG', allergenCode: 'EGG'),
          const RawMaterial(keyword: '鲜虾', category: 'SEAFOOD'),
        ],
        version: base.version,
      );
      pack.addAlias(1, '碳酸氢钠');
      pack.addAlias(2, '柠檬酸');
      pack.addAlias(4, '食用香精');

      const label =
          '面饼：小麦粉•植物油、蛋0.15克、膨松剂（碳酸氢钠）。'
          '酱包：水·白砂糖·鲜虾（不低于8%）。'
          '油包平均1.3克：植物油。'
          '菜包：淀粉（高温熟化）、食品添加剂：柠檬酸、食用香精';

      final parsed = IngredientParser(dictionary: pack.allKnownNames.toSet()).parse(label);
      final matched = AdditiveMatcher(pack).match(parsed);
      final result = ScoringEngine(pack).evaluate(
        ScoreInput(
          ingredients: matched,
          profile: const UserProfile(),
          knowledgeVersion: pack.version,
        ),
      );

      expect(result.unknownIngredients, isEmpty,
          reason: '不应产生虚假未知词：${result.unknownIngredients}');
      expect(matched.any((i) => i.rawText == '面饼' || i.rawText == '酱包' || i.rawText == '菜包' || i.rawText == '食品添加剂'), isFalse);
      expect(matched.any((i) => i.additive?.nameZh == '碳酸氢钠'), isTrue);
      expect(matched.any((i) => i.additive?.nameZh == '柠檬酸'), isTrue);
      expect(matched.any((i) => i.rawText.contains('蛋') && i.allergenCode == 'EGG'), isTrue);
      // 膨松剂带括号展开后不应被误罚 classOnlyNames
      expect(result.highlights.any((h) => h.contains('只标功能类别名')), isFalse);
    });

    test('单写功能类别名（无括号）仍按规则扣分，但不污染“未收录错字”列表', () {
      final pack = buildFakePack();
      final parsed = IngredientParser().parse('小麦粉、增稠剂、白砂糖');
      final matched = AdditiveMatcher(pack).match(parsed);
      final result = ScoringEngine(pack).evaluate(
        ScoreInput(
          ingredients: matched,
          profile: const UserProfile(),
          knowledgeVersion: pack.version,
        ),
      );

      expect(result.unknownIngredients, isEmpty);
      expect(result.breakdown.additive, closeTo(2.0, 0.01));
    });
  });
}
