import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:qat_link/models/app_models.dart';
import 'package:qat_link/services/app_state.dart';
import 'package:qat_link/services/fin08_api_client.dart';
import 'package:qat_link/services/financial_records_pager.dart';

Map<String, dynamic> record(int index) => {
      'id': 'request-$index',
      'source': 'claim',
      'contact_id': 'contact',
      'merchant_id': 'merchant',
      'created_by': 'merchant',
      'created_by_role': 'merchant',
      'type': 'debt',
      'status': 'approved',
      'amount': '1.0001',
      'currency': 'YER',
      'occurred_at': DateTime.utc(2026, 12, 1)
          .subtract(Duration(minutes: index))
          .toIso8601String(),
    };
Map<String, dynamic> totals(String currency) => {
      'currency': currency,
      'approved_debts': currency == 'YER' ? '700.0001' : '0.0000',
      'approved_payments': '0.0000',
      'pending_debts': '0.0000',
      'pending_payments': '0.0000',
      'rejected_debts': '0.0000',
      'rejected_payments': '0.0000',
      'approved_count': '700',
      'pending_count': '0',
      'rejected_count': '0',
    };
void main() {
  test(
      'screen pages retain manually loaded history after a live change and use whole-period server totals without replacing shared state',
      () async {
    final queries = <Uri>[];
    final client = MockClient((request) async {
      queries.add(request.url);
      final more = request.url.queryParameters.containsKey('cursor');
      return http.Response(
          jsonEncode({
            'items': List.generate(
                more ? 10 : 50, (i) => record(i + (more ? 50 : 0))),
            'next_cursor': more ? null : 'bound-cursor',
            'currencies': ['YER', 'SAR', 'USD'].map(totals).toList()
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'});
    });
    final gateway = Fin08HttpClaimsGateway(
        baseUri: Uri.parse('https://test.example'),
        client: client,
        accessToken: () async => 'session');
    final state = AppState()
      ..financialGateway = gateway
      ..financialMerchant = true
      ..financialSubject = 'merchant';
    final pager = FinancialRecordsPager(state);
    addTearDown(() {
      pager.dispose();
      client.close();
      state.dispose();
    });
    await pager.load();
    expect(pager.rows.length, 50);
    expect(
        pager.totals[CurrencyCode.yer]!.approvedDebts.toString(), '700.0001');
    await pager.load(more: true);
    expect(pager.rows.length, 60);
    expect(queries.last.queryParameters['cursor'], 'bound-cursor');
    gateway.publishFinancialChanges({
      'items': [
        {...record(55), 'status': 'rejected'}
      ]
    });
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(pager.visibleRows.length, 60);
    expect(
        pager.visibleRows
            .singleWhere((r) => r.id == 'fin08-claim:request-55')
            .status,
        MovementStatus.rejected);
    expect(state.movements.value, isEmpty);
    expect(pager.totals[CurrencyCode.sar]!.approvedDebts.toString(), '0');
  });
}
