import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/models/app_models.dart';
import 'package:qat_link/services/fin08_api_client.dart';
import 'package:qat_link/widgets/customers/merchant_quick_contact_picker.dart';

import '../screens/fin08_merchant_book_screen_test.dart' show MerchantGatewayFake;

class _DelayedDirectory extends MerchantGatewayFake {
  final initial = Completer<Fin08Page<Fin08MerchantContact>>();
  final queries = <(String?, String?)>[];

  @override
  Future<Fin08Page<Fin08MerchantContact>> merchantContacts({
    String? cursor,
    int limit = 50,
    String? search,
    MovementType? type,
    CurrencyCode? currency,
    String? from,
    String? to,
    String sort = 'newest',
  }) async {
    queries.add((cursor, search));
    if (search == null) return initial.future;
    return Fin08Page(
      [
        contact,
        if (cursor != null)
          Fin08MerchantContact(
            id: 'more-test-record',
            name: 'عميل ثان مطابق',
            phone: '+967700000002',
            createdAt: DateTime.utc(2026, 12, 8),
          ),
      ],
      cursor == null ? 'next' : null,
    );
  }
}

void main() {
  testWidgets('late results cannot replace the active search, and paging deduplicates',
      (tester) async {
    final gateway = _DelayedDirectory();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MerchantQuickContactPicker(
          gateway: gateway, type: MovementType.debt,
        ),
      ),
    ));
    await tester.enterText(find.byKey(const Key('quick_contact_search')), 'عميل');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text(gateway.contact.name), findsOneWidget);
    gateway.initial.complete(const Fin08Page([], null));
    await tester.pumpAndSettle();
    expect(find.text(gateway.contact.name), findsOneWidget);

    await tester.tap(find.text('المزيد من العملاء'));
    await tester.pumpAndSettle();
    expect(gateway.queries.last, ('next', 'عميل'));
    expect(find.text(gateway.contact.name), findsOneWidget);
    expect(find.text('عميل ثان مطابق'), findsOneWidget);
    expect(find.text('المزيد من العملاء'), findsNothing);
    expect(gateway.attempts, 0);
  });
}
