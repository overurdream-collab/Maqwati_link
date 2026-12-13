import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/services/app_state.dart';
import 'package:qat_link/theme/app_theme.dart';
import 'package:qat_link/widgets/financial_queue_preview.dart';

void main() {
  for (final merchant in [true, false]) {
    testWidgets(
      '${merchant ? 'merchant' : 'customer'} sees the pending link badge until resolved',
      (tester) async {
        final state = AppState()..financialMerchant = merchant;
        addTearDown(state.dispose);
        await tester.pumpWidget(MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(body: FinancialQueuePreview(state: state)),
        ));

        final card = find.byKey(const Key('financial_all_relationships'));
        Finder inside(Finder match) =>
            find.descendant(of: card, matching: match);
        expect(
          inside(find.text(merchant
              ? 'طلبات ارتباط العملاء'
              : 'طلبات ارتباط التجار')),
          findsOneWidget,
        );

        state.financialPreview.value = {
          'queue_counts': {'relationships': '1'},
          'home_queues': {
            'relationships': {
              'items': [
                {
                  'contact_name': 'عميل اختباري',
                  'merchant_name': 'تاجر اختباري',
                },
              ],
            },
          },
        };
        await tester.pump();
        expect(inside(find.text('1')), findsOneWidget);
        expect(
          inside(find.text(merchant ? 'عميل اختباري' : 'تاجر اختباري')),
          findsOneWidget,
        );

        state.financialPreview.value = {
          'queue_counts': {'relationships': '0'},
          'home_queues': {'relationships': {'items': []}},
        };
        await tester.pump();
        expect(inside(find.text('1')), findsNothing);
        expect(inside(find.text('لا توجد طلبات ارتباط معلقة.')), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
