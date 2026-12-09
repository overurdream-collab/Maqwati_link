import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:qat_link/models/app_models.dart';
import 'package:qat_link/services/fin08_api_client.dart';
import 'package:qat_link/services/movement_report.dart';
import 'package:qat_link/widgets/movement/movement_report_pdf.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final from = DateTime(2026, 12, 3);
  final to = DateTime(2026, 12, 5);

  Map<String, dynamic> row(int i, {String currency = 'YER'}) => {
        'id': 'op-$i',
        'source': 'operation',
        'currency': currency,
        'type': i.isEven ? 'payment' : 'debt',
        'status': i.isEven ? 'approved' : 'pending',
        'amount': '23.0005',
        'occurred_at': '2026-12-02T21:00:00Z',
        'contact_name': 'عميل اصطناعي',
        'merchant_name': 'متجر اصطناعي',
        'description': 'حركة اختبار',
      };

  Fin08HttpClaimsGateway gateway(
          Future<http.Response> Function(http.Request) handle) =>
      Fin08HttpClaimsGateway(
        baseUri: Uri.parse('https://example.test/'),
        accessToken: () async => 'test-session',
        client: MockClient(handle),
      );

  test(
      'loads every pinned page and produces one paginated PDF per currency scope',
      () async {
    var calls = 0;
    final api = gateway((request) async {
      expect(request.url.path, '/v1/financial/records');
      expect(request.headers['authorization'], 'Bearer test-session');
      final params = request.url.queryParameters;
      expect(params['from'], '2026-12-03');
      expect(params['to'], '2026-12-05');
      expect(params['report'], '1');
      expect(params['currency'], isNull);
      expect(params['status'], isNull);
      final first = calls++ == 0;
      if (first) {
        expect(params['cursor'], isNull);
      } else {
        expect(params['cursor'], 'next');
        expect(params['report_version'], '8');
      }
      return http.Response(
          jsonEncode({
            'report_version': '8',
            'items': first
                ? [for (var i = 0; i < 16; i++) row(i)]
                : [row(16, currency: 'USD'), row(17, currency: 'SAR')],
            'next_cursor': first ? 'next' : null,
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'});
    });
    final report = await MovementReport.load(api,
        from: from, to: to, currency: null, merchant: false);
    expect(calls, 2);
    expect(report.rows, hasLength(18));
    expect(report.rows.first.party, 'متجر اصطناعي');
    expect(movementReportDate(report.rows.first.recordedAt), '2026-12-03');
    expect(report.rows.first.amount.toString(), '23.0005');
    expect(report.rows.last.status, MovementStatus.pending);
    final pdf = await MovementReportPdf.create(report);
    expect(ascii.decode(pdf.sublist(0, 5)), '%PDF-');
    expect(RegExp(r'/Type\s*/Page\b').allMatches(latin1.decode(pdf)),
        hasLength(4));
  });

  test('fails closed on an older, offline, or changing ledger', () async {
    for (final stale in [false, true]) {
      var calls = 0;
      final api = gateway((_) async {
        final first = calls++ == 0;
        return http.Response(
            jsonEncode({
              if (stale) 'report_version': first ? '8' : '9',
              'items': [row(calls)],
              'next_cursor': first ? 'next' : null,
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'});
      });
      await expectLater(
          MovementReport.load(api,
              from: from, to: to, currency: CurrencyCode.yer, merchant: true),
          throwsA(isA<Fin08ApiError>()));
      expect(calls, stale ? 2 : 1);
    }
  });
}
