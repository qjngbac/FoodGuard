import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fangxinyong/data/local_store.dart';
import 'package:fangxinyong/data/remote/ai_vision_provider.dart';
import 'package:fangxinyong/data/remote/crowd_pack_sync_service.dart';
import 'package:fangxinyong/domain/entity/nutrition_facts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AiVisionProvider.parseModelOutput', () {
    test('parses clean JSON with ingredients, barcode, and nutrition', () {
      const raw = '''
{
  "productName": "伊利优酸乳蓝莓味",
  "brand": "伊利",
  "barcode": "6907992502588",
  "ingredientsText": "饮用水、生牛乳、白砂糖、浓缩蓝莓汁",
  "traceText": "本产品含有乳制品",
  "nutrition": {
    "basis": "liquid",
    "energyKj": 159,
    "proteinG": 1.0,
    "fatG": 1.3,
    "carbohydrateG": 5.5,
    "sugarG": 5.3,
    "sodiumMg": 70
  }
}
''';
      final res = AiVisionProvider.parseModelOutput(raw);
      expect(res.isSuccess, isTrue);
      expect(res.productName, '伊利优酸乳蓝莓味');
      expect(res.brand, '伊利');
      expect(res.parsed?.barcode, '6907992502588');
      expect(res.parsed?.ingredientsText, '饮用水、生牛乳、白砂糖、浓缩蓝莓汁');
      expect(res.parsed?.traceText, '本产品含有乳制品');
      expect(res.parsed?.detectedBasis, FoodForm.liquid);
      expect(res.parsed?.coreNutrition['energyKj'], 159.0);
      expect(res.parsed?.coreNutrition['sodiumMg'], 70.0);
    });

    test('handles markdown code fence and traditional Chinese conversion', () {
      const raw = '''
```json
{
  "productName": "純牛奶",
  "brand": "蒙牛",
  "barcode": "https://example.com/01/06907992502588",
  "ingredientsText": "配料：生牛乳、濃縮藍莓汁",
  "nutrition": {
    "basis": "100mL",
    "proteinG": "3.6g",
    "sodiumMg": "55mg"
  }
}
```
''';
      final res = AiVisionProvider.parseModelOutput(raw);
      expect(res.isSuccess, isTrue);
      expect(res.productName, '纯牛奶');
      expect(res.parsed?.barcode, '6907992502588');
      expect(res.parsed?.ingredientsText, contains('生牛乳'));
      expect(res.parsed?.ingredientsText, contains('浓缩蓝莓汁'));
      expect(res.parsed?.coreNutrition['proteinG'], 3.6);
      expect(res.parsed?.coreNutrition['sodiumMg'], 55.0);
    });

    test('returns error on malformed or empty content', () {
      final malformed = AiVisionProvider.parseModelOutput('not valid json');
      expect(malformed.isSuccess, isFalse);
      expect(malformed.errorMessage, isNotNull);

      final emptyFields = AiVisionProvider.parseModelOutput(
        '{"productName": "测试", "ingredientsText": null, "nutrition": {}}',
      );
      expect(emptyFields.isSuccess, isFalse);
      expect(emptyFields.errorMessage, isNotNull);
    });
  });

  group('CrowdPackSyncService.syncFromUrl', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('rejects invalid URL without hitting network', () async {
      final store = LocalStore.inMemory();
      var called = false;
      final svc = CrowdPackSyncService(
        client: MockClient((_) async {
          called = true;
          return http.Response('', 200);
        }),
      );
      try {
        final res = await svc.syncFromUrl('not-a-url', store);
        expect(res.isSuccess, isFalse);
        expect(called, isFalse);
      } finally {
        svc.dispose();
        store.db.close();
      }
    });

    test('imports valid JSON crowd pack from static URL into LocalStore',
        () async {
      final store = LocalStore.inMemory();
      final payload = jsonEncode({
        'schema': 'foodguard_crowd_pack_v1',
        'products': [
          {
            'barcode': '6907992502588',
            'nameZh': '伊利优酸乳蓝莓味',
            'brand': '伊利',
            'ingredientsText': '饮用水、生牛乳、白砂糖、浓缩蓝莓汁',
          },
          {
            'barcode': '1234567890123', // invalid checksum
            'nameZh': '无效条码商品',
            'ingredientsText': '水',
          },
        ],
      });

      final svc = CrowdPackSyncService(
        client: MockClient((_) async => http.Response.bytes(
              utf8.encode(payload),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            )),
      );
      try {
        const url = 'https://raw.githubusercontent.com/demo/repo/main/pack.json';
        final res = await svc.syncFromUrl(url, store);
        expect(res.isSuccess, isTrue);
        expect(res.imported, 1);
        expect(res.skipped, 1);
        final saved = store.getCustomProduct('6907992502588');
        expect(saved, isNotNull);
        expect(saved?.nameZh, '伊利优酸乳蓝莓味');
        expect(await svc.loadLastUrl(), url);
      } finally {
        svc.dispose();
        store.db.close();
      }
    });

    test('reports HTTP error status clearly', () async {
      final store = LocalStore.inMemory();
      final svc = CrowdPackSyncService(
        client: MockClient((_) async => http.Response('Not Found', 404)),
      );
      try {
        final res = await svc.syncFromUrl(
          'https://example.com/missing.json',
          store,
        );
        expect(res.isSuccess, isFalse);
        expect(res.errorMessage, contains('404'));
      } finally {
        svc.dispose();
        store.db.close();
      }
    });
  });
}
