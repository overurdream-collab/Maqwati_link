import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:qat_link/models/app_models.dart';
import 'package:qat_link/services/fin08_api_client.dart';
import 'package:qat_link/services/fin13_ledger_gateway.dart';

void main() {
  const from = '2026-12-01';
  const to = '2026-12-31';

  for (final changed in [false, true]) {
    test('complete statement fetches all pages; changed version: $changed',
        () async {
      final requests = <Map<String, String>>[];
      final client = MockClient((request) async {
        final q = request.url.queryParameters;
        requests.add(q);
        final second = q.containsKey('cursor');
        final response = {
          'scope': 'approved_ledger_only',
          'time_zone': 'Asia/Aden',
          'from': from,
          'to': to,
          'currency': 'YER',
          'version': second && changed ? 'v2' : 'v1',
          'next_cursor': second ? null : 'next',
          'opening_balance': '0',
          'approved_debts': '25',
          'approved_payments': '7',
          'closing_balance': '18',
          'items': [
            {
              'movement_id': second ? 'payment' : 'debt',
              'type': second ? 'payment' : 'debt',
              'amount': second ? '7' : '25',
              'currency': 'YER',
              'posted_at': '2026-12-09T12:00:00Z',
              'recorded_at': '2026-12-09T11:00:00Z',
            },
          ],
        };
        return http.Response(jsonEncode(response), 200,
            headers: {'content-type': 'application/json'});
      });
      addTearDown(client.close);
      final gateway = Fin13HttpLedgerGateway(Fin08HttpClaimsGateway(
          baseUri: Uri.parse('https://example.test'),
          client: client,
          accessToken: () async => 'test'));
      final export =
          gateway.completeStatement('test', CurrencyCode.yer, from, to);
      if (changed) {
        await expectLater(export, throwsFormatException);
      } else {
        final (summary, entries) = await export;
        expect(entries.map((entry) => entry.id), ['debt', 'payment']);
        expect(summary.closingBalance.toString(), '18');
      }
      expect(requests, hasLength(2));
      expect(requests.last['version'], 'v1');
      expect(requests.last['cursor'], 'next');
    });
  }
}
