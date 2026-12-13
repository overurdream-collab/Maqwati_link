import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/widgets/financial_decision_confirmation.dart';

void main() {
  testWidgets('reject requires a trimmed reason, acceptance needs no reason',
      (tester) async {
    final results = <String?>[];
    final confirmation = find.byKey(const Key('financial_confirm_decision'));
    final input = find.byKey(const Key('financial_rejection_reason'));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(builder: (context) {
          return Column(children: [
            for (final value in [false, true])
              TextButton(
                onPressed: () async => results.add(
                  await showFinancialDecisionConfirmation(
                    context, accept: value, title: 'طلب تجريبي', summary: 'تفاصيل',
                  ),
                ),
                child: Text(value ? 'موافقة' : 'رفض'),
              ),
          ]);
        }),
      ),
    ));
    await tester.tap(find.text('رفض'));
    await tester.pumpAndSettle();
    await tester.enterText(input, '  ');
    await tester.tap(confirmation);
    await tester.pumpAndSettle();
    expect(results, isEmpty);
    expect(find.textContaining('اكتب سبب الرفض'), findsOneWidget);
    await tester.enterText(input, '  المبلغ غير مطابق  ');
    await tester.tap(confirmation);
    await tester.pumpAndSettle();
    expect(results, ['المبلغ غير مطابق']);
    await tester.tap(find.text('موافقة'));
    await tester.pumpAndSettle();
    expect(input, findsNothing);
    await tester.tap(confirmation);
    await tester.pumpAndSettle();
    expect(results, ['المبلغ غير مطابق', '']);
  });
}
