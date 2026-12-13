import 'package:flutter/material.dart';

/// Null cancels, empty string confirms acceptance, nonempty confirms rejection.
Future<String?> showFinancialDecisionConfirmation(
  BuildContext context, {
  required bool accept,
  required String title,
  required String summary,
  String? confirmLabel,
  Key? confirmKey,
}) {
  final form = GlobalKey<FormState>();
  var reason = '';
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      scrollable: true,
      title: Text(title),
      content: Form(
        key: form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(summary),
            if (!accept) ...[
              const SizedBox(height: 12),
              TextFormField(
                key: const Key('financial_rejection_reason'),
                decoration: const InputDecoration(
                  labelText: 'سبب الرفض (مطلوب)',
                  helperText: 'لا تكتب بيانات الدخول أو رمز التحقق.',
                ),
                maxLength: 500,
                minLines: 2,
                maxLines: 4,
                onChanged: (value) => reason = value.trim(),
                validator: (value) => (value ?? '').trim().length < 3
                    ? 'اكتب سبب الرفض (٣ أحرف على الأقل).'
                    : null,
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('إلغاء'),
        ),
        FilledButton(
          key: confirmKey ?? const Key('financial_confirm_decision'),
          onPressed: () {
            if (form.currentState?.validate() == true) {
              Navigator.pop(ctx, accept ? '' : reason);
            }
          },
          child: Text(confirmLabel ?? (accept ? 'تأكيد الموافقة' : 'تأكيد الرفض')),
        ),
      ],
    ),
  );
}
