import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/models/app_models.dart';
import 'package:qat_link/models/merchant_pending_models.dart';
import 'package:qat_link/screens/merchant_approval_center_screen.dart';
import 'package:qat_link/services/app_state.dart';
import 'package:qat_link/theme/app_theme.dart';

void main() {
  testWidgets('approval inbox separates directions and never fakes a decision',
      (tester) async {
    final state = AppState();
    addTearDown(state.dispose);

    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: MerchantApprovalCenterScreen(state: state),
    ));

    expect(find.text('تحتاج موافقتي'), findsOneWidget);
    expect(find.text('لا توجد عمليات تنتظر قرارك'), findsOneWidget);
    expect(find.text('اعتماد'), findsNothing);
    expect(find.text('رفض'), findsNothing);
    await tester.tap(find.text('بانتظار العميل'));
    await tester.pumpAndSettle();
    expect(find.text('لا توجد عمليات بانتظار العميل'), findsOneWidget);
    expect(find.textContaining('لا يمكن اعتماد أو رفض عملية'), findsOneWidget);
  });

  testWidgets('waiting view includes private merchant claims', (tester) async {
    final state = AppState();
    addTearDown(state.dispose);
    final createdAt = DateTime(2026, 11, 24);
    state.addMerchantContact(MerchantPendingContact(
      id: 'contact-1',
      merchantId: 'merchant-1',
      name: 'علي حمود',
      phone: '+967700990808',
      createdAt: createdAt,
    ));
    state.addMerchantPendingPayment(MerchantPendingPayment(
      id: 'payment-1',
      merchantId: 'merchant-1',
      contactId: 'contact-1',
      amount: Decimal.parse('500'),
      currency: CurrencyCode.sar,
      createdAt: createdAt,
    ));

    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: MerchantApprovalCenterScreen(state: state, initialView: 1),
    ));

    expect(find.text('علي حمود'), findsOneWidget);
    expect(find.textContaining('تسديد خاص'), findsOneWidget);
    expect(find.text('عالقة'), findsOneWidget);
    expect(find.text('لا توجد عمليات بانتظار العميل'), findsNothing);
  });
}
