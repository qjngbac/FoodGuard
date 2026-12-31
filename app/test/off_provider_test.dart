import 'dart:convert';

import 'package:fangxinyong/data/remote/off_provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('Blank Chinese fields fall back to English product data', () async {
    final client = MockClient((request) async {
      return http.Response(
        jsonEncode({
          'status': 1,
          'product': {
            'product_name_zh': '',
            'generic_name_zh': '   ',
            'product_name': 'Whole Milk',
            'ingredients_text_zh': '',
            'ingredients_text': 'Fresh milk',
          },
        }),
        200,
      );
    });
    final provider = OpenFoodFactsProvider(client: client);

    final result = await provider.fetch('012345678905');

    expect(result, isNotNull);
    expect(result!.nameZh, 'Whole Milk');
    expect(result.ingredientsText, 'Fresh milk');
    expect(result.hasIngredients, isTrue);
    provider.dispose();
  });
}
