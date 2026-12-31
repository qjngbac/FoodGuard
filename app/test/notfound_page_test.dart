import 'package:fangxinyong/data/providers.dart';
import 'package:fangxinyong/presentation/notfound/notfound_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Offline not-found page enables networking and requests retry', (tester) async {
    SharedPreferences.setMockInitialValues({'setting_network_lookup': false});
    final container = ProviderContainer();
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: NotFoundPage(barcode: '6901234567892'),
        ),
      ),
    );
    await tester.pump();

    final button = find.text('开启联网查询并重试');
    expect(button, findsOneWidget);
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pump();

    expect(container.read(networkLookupProvider), isTrue);
    expect(container.read(domesticLookupProvider), isTrue);
  });
}
