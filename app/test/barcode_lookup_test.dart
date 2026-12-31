import 'package:fangxinyong/data/history_repository.dart';
import 'package:fangxinyong/data/knowledge_repository.dart';
import 'package:fangxinyong/data/local_store.dart';
import 'package:fangxinyong/data/providers.dart';
import 'package:fangxinyong/data/remote/off_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _EmptyHistoryRepository extends HistoryRepository {
  @override
  Future<ScanRecord?> findByBarcode(String barcode) async => null;
}

class _NameOnlyKnowledgeRepository extends KnowledgeRepository {
  @override
  Future<ProductLookup?> findProductByBarcode(String barcode) async => null;

  @override
  Future<ProductLookup?> findProductNameFromDict(String barcode) async {
    return ProductLookup(
      barcode: barcode,
      nameZh: '测试牛奶',
      source: 'DICT_OFFLINE',
    );
  }
}

class _FakeOffProvider extends OpenFoodFactsProvider {
  _FakeOffProvider(this.result);

  final ProductLookup? result;
  int calls = 0;

  @override
  Future<ProductLookup?> fetch(String barcode) async {
    calls++;
    return result;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Name-only dictionary result continues to Open Food Facts', () async {
    SharedPreferences.setMockInitialValues({'setting_network_lookup': true});
    final store = LocalStore.inMemory();
    final off = _FakeOffProvider(
      const ProductLookup(
        barcode: '6901234567892',
        nameZh: '测试牛奶',
        ingredientsText: '生牛乳',
      ),
    );
    final container = ProviderContainer(
      overrides: [
        localStoreProvider.overrideWith((ref) async => store),
        historyRepoProvider.overrideWithValue(_EmptyHistoryRepository()),
        knowledgeRepoProvider.overrideWithValue(_NameOnlyKnowledgeRepository()),
        offProvider.overrideWithValue(off),
        networkLookupProvider.overrideWith((ref) {
          final controller = NetworkLookupController();
          controller.setEnabled(true);
          return controller;
        }),
      ],
    );
    addTearDown(() {
      container.dispose();
      off.dispose();
      store.close();
    });

    final result = await container.read(barcodeLookupProvider)('6901234567892');

    expect(off.calls, 1);
    expect(result, isNotNull);
    expect(result!.source, 'OFF');
    expect(result.ingredientsText, '生牛乳');
  });

  test('Name-only dictionary result remains available when offline', () async {
    SharedPreferences.setMockInitialValues({'setting_network_lookup': false});
    final store = LocalStore.inMemory();
    final off = _FakeOffProvider(null);
    final container = ProviderContainer(
      overrides: [
        localStoreProvider.overrideWith((ref) async => store),
        historyRepoProvider.overrideWithValue(_EmptyHistoryRepository()),
        knowledgeRepoProvider.overrideWithValue(_NameOnlyKnowledgeRepository()),
        offProvider.overrideWithValue(off),
      ],
    );
    addTearDown(() {
      container.dispose();
      off.dispose();
      store.close();
    });

    final result = await container.read(barcodeLookupProvider)('6901234567892');

    expect(off.calls, 0);
    expect(result, isNotNull);
    expect(result!.source, 'DICT_OFFLINE');
    expect(result.nameZh, '测试牛奶');
  });
}
