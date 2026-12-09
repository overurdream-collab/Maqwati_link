import 'dart:convert';
import 'package:decimal/decimal.dart';
import 'package:qat_link/services/fin13_ledger_gateway.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/models/app_models.dart';
import 'package:qat_link/models/merchant_pending_models.dart';
import 'package:qat_link/widgets/customers/customer_statement_columns.dart';
import 'package:qat_link/widgets/customers/merchant_pending_statement_pdf.dart';
import 'package:qat_link/widgets/customers/customer_statement_calculator.dart';
import 'package:qat_link/widgets/customers/customer_statement_pdf.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('offline Arabic statement renderer outputs a real PDF document',
      () async {
    final date = DateTime(2026, 11, 15);
    final customer = CustomerModel(
      id: 'client-one',
      name: 'محمد عبدالله',
      phone: '771234567',
      primaryCurrency: CurrencyCode.yer,
      createdAt: date,
      updatedAt: date,
    );
    final relationship = RelationshipModel(
      id: 'r1', merchantId: 'm1', customerId: 'client-one',
      createdBy: 'm1', createdByRole: ParticipantRole.merchant,
      createdAt: date,
      approvals: [
        ApprovalRecord(
          actorId: 'm1', role: ParticipantRole.merchant,
          decision: ApprovalDecision.declared, decidedAt: date),
        ApprovalRecord(
          actorId: 'client-one', role: ParticipantRole.customer,
          decision: ApprovalDecision.approved, decidedAt: date),
      ],
    );
    final statement = CustomerStatementCalculator.calculate(
      customerId: 'client-one',
      merchantId: 'm1',
      currency: CurrencyCode.yer,
      from: DateTime(2026, 1, 1),
      to: DateTime(2026, 12, 31),
      relationships: [relationship],
      movements: [],
    );
    final pdf = await CustomerStatementPdf.create(
      customer: customer, statement: statement);
    expect(pdf.length, greaterThan(1500));
    expect(ascii.decode(pdf.sublist(0, 4)), '%PDF');
    expect(statement.openingBalance.toString(), '0');
    expect(statement.closingBalance.toString(), '0');
  });

  test('merchant-only PDF uses the shared right-to-left columns', () async {
    expect(CustomerStatementColumn.values.map((column) => column.title), [
      'التاريخ', 'البيان', 'المبلغ', 'الحالة', 'النوع',
    ]);
    for (var i = 1; i < CustomerStatementColumn.values.length; i++) {
      final previous = CustomerStatementColumn.values[i - 1].pdfBounds;
      final current = CustomerStatementColumn.values[i].pdfBounds;
      expect(current.$1, lessThan(previous.$1 - previous.$2));
      expect(current.$1 - current.$2, greaterThanOrEqualTo(36));
    }
    final day = DateTime(2026, 12, 8);
    final contact = MerchantPendingContact(
        id: 'test-contact', merchantId: 'test-merchant',
        name: 'عميل اصطناعي', phone: '700000001', createdAt: day);
    final debt = MerchantPendingDebt(
        id: 'test-debt', merchantId: contact.merchantId, contactId: contact.id,
        amount: Decimal.parse('10.0001'), currency: CurrencyCode.yer,
        createdAt: day, description: 'بيان اصطناعي');
    final pdf = await MerchantPendingStatementPdf.create(MerchantPendingStatement(
      contact: contact, from: day, to: day,
      rows: [debt], byCurrency: {CurrencyCode.yer: debt.amount},
    ));
    expect(ascii.decode(pdf.sublist(0, 5)), '%PDF-');
  });

  test('approved ledger exports the complete list of pages as a PDF', () async {
    final recorded = DateTime.utc(2026, 12, 9, 10);
    final posted = DateTime.utc(2026, 12, 9, 12);
    const unit = CurrencyCode.sar;
    final entries = [
      for (var i = 0; i < 18; i++)
        Fin13Entry('entry-$i', MovementType.debt, Decimal.one, unit,
            posted, null, recordedAt: recorded),
    ];
    final statement = Fin13Statement(unit, '2026-12-01', '2026-12-31',
        Decimal.zero, Decimal.fromInt(18), Decimal.zero, Decimal.fromInt(18),
        entries.take(10).toList(), nextCursor: 'page-2', version: 'v1');
    final pdf = await CustomerStatementPdf.createApprovedLedger(
        relationshipId: 'synthetic-relationship',
        source: statement,
        entries: entries,
    );
    expect(ascii.decode(pdf.sublist(0, 5)), '%PDF-');
    final body = latin1.decode(pdf);
    expect(RegExp(r'/Type\s*/Page\b').allMatches(body), hasLength(2));
  });
}
