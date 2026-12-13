import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/models/app_models.dart';
import 'package:qat_link/screens/customer_app_shell.dart';
import 'package:qat_link/services/app_state.dart';
import 'package:qat_link/theme/app_theme.dart';

void main() {
  final product = CustomerStudioProduct(
    minPrice: Decimal.parse('5000'),
    maxPrice: Decimal.parse('7000'),
    currency: CurrencyCode.yer,
    weightGrams: 250,
    additionalImages: [
      MemoryImage(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+Xr2sAAAAASUVORK5CYII=',
        ),
      ),
    ],
  );
  CustomerStudioPost post(String id, {CustomerStudioProduct? product}) =>
      CustomerStudioPost(
        id: id,
        merchantId: 'test-publisher',
        merchantName: 'متجر الاختبار',
        caption: 'منشور تجريبي',
        createdAt: DateTime.utc(2026, 12, 13),
        product: product,
      );

  Future<void> openStudio(WidgetTester tester, CustomerStudioPost item) async {
    tester.view.physicalSize = const Size(390, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final state = AppState();
    addTearDown(state.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: CustomerAppShell(
          isDark: false,
          onToggleTheme: () {},
          state: state,
          publicStores: const [
            CustomerPublicStore(
              merchantId: 'test-publisher',
              name: 'متجر الاختبار',
              governorate: 'صنعاء',
              market: 'سوق تجريبي',
              isOpen: true,
              acceptsBookings: false,
            ),
          ],
          studioPosts: [item],
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('customer_nav_2')));
    await tester.pumpAndSettle();
  }

  testWidgets('product opens details only from cart; checkout fails closed', (
    tester,
  ) async {
    await openStudio(tester, post('product', product: product));
    final sheet = find.byKey(const Key('customer_studio_product_sheet'));
    await tester.tapAt(
      tester.getTopLeft(
            find.byKey(const Key('customer_studio_media_product')),
          ) +
          const Offset(16, 32),
    );
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    final cart = find.byKey(const Key('customer_studio_cart_product'));
    expect(
      tester.getCenter(cart).dy,
      greaterThan(tester.getCenter(find.byTooltip('مشاركة')).dy),
    );
    await tester.tap(cart);
    await tester.pumpAndSettle();
    expect(sheet, findsOneWidget);
    expect(tester.getSize(sheet).height, lessThanOrEqualTo(390));
    expect(
      tester
          .widget<Text>(find.byKey(const Key('customer_studio_product_price')))
          .data,
      allOf(contains('5'), contains('7'), contains('السعر')),
    );
    expect(find.text('الوزن: 250 جم'), findsOneWidget);
    expect(find.byKey(const Key('customer_studio_gallery_0')), findsOneWidget);
    final pay = find.byKey(const Key('customer_studio_book_pay'));
    expect(tester.widget<FilledButton>(pay).onPressed, isNull);
    expect(
      find.text('الحجز والدفع من الاستوديو غير متاحين حاليًا.'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('customer_studio_product_merchant')));
    await tester.pumpAndSettle();
    expect(find.byType(CustomerPublicStoreDetailsScreen), findsOneWidget);
    expect(sheet, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('promotional media does not navigate; merchant name does', (
    tester,
  ) async {
    await openStudio(tester, post('promotion'));
    expect(
      find.byKey(const Key('customer_studio_cart_promotion')),
      findsNothing,
    );
    await tester.tap(find.byKey(const Key('customer_studio_media_promotion')));
    await tester.pumpAndSettle();
    expect(find.byType(CustomerPublicStoreDetailsScreen), findsNothing);
    expect(
      find.byKey(const Key('customer_studio_product_sheet')),
      findsNothing,
    );
    await tester.tap(
      find.byKey(const Key('customer_studio_merchant_promotion')),
    );
    await tester.pumpAndSettle();
    expect(find.byType(CustomerPublicStoreDetailsScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('invalid product metadata never displays an actionable cart', (
    tester,
  ) async {
    final invalid = CustomerStudioProduct(
      minPrice: Decimal.parse('7000'),
      maxPrice: Decimal.parse('5000'),
      currency: CurrencyCode.yer,
      weightGrams: 250,
    );
    await openStudio(tester, post('invalid', product: invalid));
    expect(find.byKey(const Key('customer_studio_cart_invalid')), findsNothing);
  });
}
