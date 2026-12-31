import 'package:fangxinyong/data/history_repository.dart';
import 'package:fangxinyong/data/knowledge_repository.dart';
import 'package:fangxinyong/data/local_store.dart';
import 'package:fangxinyong/data/providers.dart';
import 'package:fangxinyong/data/remote/off_provider.dart';
import 'package:fangxinyong/domain/entity/nutrition_facts.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _EmptyHistoryRepo extends HistoryRepository {
  @override
  Future<ScanRecord?> findByBarcode(String barcode) async => null;
}

class _NullKnowledgeRepo extends KnowledgeRepository {
  @override
  Future<ProductLookup?> findProductByBarcode(String barcode) async => null;

  @override
  Future<ProductLookup?> findProductNameFromDict(String barcode) async => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('本机永久自建条码库 & 众包分享包导入导出', () {
    test('自建条码写入后不受 clearCache 影响，且条码查询优先命中', () async {
      SharedPreferences.setMockInitialValues({'setting_network_lookup': false});
      final store = LocalStore.inMemory();

      store.saveCustomProduct(
        const ProductLookup(
          barcode: '6907992502588',
          nameZh: '伊利 优酸乳 蓝莓味 250mL',
          brand: '伊利',
          categoryHint: '14.0',
          ingredientsText: '饮用水、生牛乳、白砂糖、蓝莓汁',
          nutrition: NutritionFacts(
            basis: FoodForm.liquid,
            energyKj: 159,
            proteinG: 1.0,
            extraNutrients: {'CALCIUM': 80.0},
          ),
          source: 'local_custom',
        ),
      );
      store.clearCache();

      final container = ProviderContainer(
        overrides: [
          localStoreProvider.overrideWith((ref) async => store),
          historyRepoProvider.overrideWithValue(_EmptyHistoryRepo()),
          knowledgeRepoProvider.overrideWithValue(_NullKnowledgeRepo()),
        ],
      );
      addTearDown(() {
        container.dispose();
        store.close();
      });

      final hit = await container.read(barcodeLookupProvider)('6907992502588');
      expect(hit, isNotNull);
      expect(hit!.nameZh, '伊利 优酸乳 蓝莓味 250mL');
      expect(hit.brand, '伊利');
      expect(hit.nutrition?.extraNutrients['CALCIUM'], 80.0);
    });

    test('JSON 与 CSV 众包分享包导出/导入往返，并自动剔除非法条码与无配料条目', () {
      final storeA = LocalStore.inMemory();
      storeA.saveCustomProduct(
        const ProductLookup(
          barcode: '6907992502588',
          nameZh: '伊利 优酸乳 蓝莓味',
          brand: '伊利',
          categoryHint: '14.0',
          ingredientsText: '饮用水、生牛乳、白砂糖',
          nutrition: NutritionFacts(
            basis: FoodForm.liquid,
            energyKj: 159,
            sodiumMg: 70,
            extraNutrients: {'CALCIUM': 95.0},
          ),
        ),
      );
      final jsonPack = storeA.exportCustomProductsJson();
      final csvPack = storeA.exportCustomProductsCsv();
      storeA.close();

      // 验证 JSON 往返导入
      final storeB = LocalStore.inMemory();
      final jsonRes = storeB.importCrowdPack(jsonPack);
      expect(jsonRes.imported, 1);
      expect(jsonRes.skipped, 0);
      final hitB = storeB.getCustomProduct('6907992502588');
      expect(hitB?.nameZh, '伊利 优酸乳 蓝莓味');
      expect(hitB?.nutrition?.extraNutrients['CALCIUM'], 95.0);
      storeB.close();

      // 验证 CSV 往返 + 脏数据拦截（含非法校验位与空配料）
      final storeC = LocalStore.inMemory();
      final dirtyCsv = '$csvPack\n'
          '6907992502581,校验位错误商品,牌子,14.0,生牛乳,,1,CROWD_LOCAL\n'
          '6902083881405,缺配料商品,娃哈哈,14.0,,,1,CROWD_LOCAL\n';
      final csvRes = storeC.importCrowdPack(dirtyCsv);
      expect(csvRes.imported, 1);
      expect(csvRes.skipped, 2);
      expect(storeC.customProductCount, 1);
      storeC.close();
    });
  });
}
