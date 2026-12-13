import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/services/fin08_api_client.dart';
import 'package:qat_link/widgets/customers/customer_download_invite_dialog.dart';
import 'package:qat_link/widgets/customers/merchant_add_contact_dialog.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../screens/fin08_merchant_book_screen_test.dart'
    show MerchantGatewayFake;

class _Gateway extends MerchantGatewayFake {
  _Gateway(this.registration, {this.localQueued = false});
  final bool? registration;
  final bool localQueued;

  @override
  Future<Fin08MerchantContact> createMerchantContact({
    required String name,
    required String phone,
  }) async =>
      Fin08MerchantContact(
        id: 'test',
        name: name,
        phone: phone,
        createdAt: DateTime.utc(2026),
        hasVerifiedAppAccount: registration,
        localQueued: localQueued,
      );
}

const download = 'https://download.example/maqwati';

void main() {
  test('only valid HTTPS release links are accepted', () {
    expect(customerDownloadUri(download).toString(), download);
    expect(
      customerDownloadUri(
        'https://play.google.com/store/apps/details?id=com.maqwati.qat_link',
      ),
      isNotNull,
    );
    for (final invalid in [
      '',
      'file:///app.apk',
      'http://example.com',
      'https://127.0.0.1/app.apk',
      'https://user@example.com/app',
      'https://test.trycloudflare.com/app.apk',
    ]) {
      expect(customerDownloadUri(invalid), isNull, reason: invalid);
    }
  });

  for (final status in [false, true, null]) {
    testWidgets(
      'save contact, prompt only for confirmed unregistered: $status',
      (tester) async {
        bool? saved;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    saved = await showDialog<bool>(
                      context: context,
                      builder: (_) => MerchantAddContactDialog(
                        gateway: _Gateway(status),
                        initialPhone: '+967770123456',
                        downloadLink: download,
                      ),
                    );
                  },
                  child: const Text('افتح'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('افتح'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('fin08_contact_name')),
          'عميل اختبار',
        );
        await tester.tap(find.byKey(const Key('fin08_save_contact')));
        await tester.pumpAndSettle();
        final title = find.text('دعوة العميل لتحميل مقوتي');
        if (status == false) {
          expect(title, findsOneWidget);
          expect(
            tester.widget<QrImageView>(find.byType(QrImageView)).semanticsLabel,
            'رمز رابط تحميل مقوتي لينك',
          );
          await tester.tap(find.text('تم'));
          await tester.pumpAndSettle();
        }
        expect(title, findsNothing);
        expect(saved, isTrue);
      },
    );
  }

  testWidgets('send opens only the chosen composer without account data', (
    tester,
  ) async {
    final opened = <Uri>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CustomerDownloadInviteDialog(
            phone: '+967770123456',
            confirmedUnregistered: true,
            downloadLink: download,
            onDone: () {},
            launcher: (uri) async {
              opened.add(uri);
              return true;
            },
          ),
        ),
      ),
    );
    expect(opened, isEmpty);
    await tester.tap(find.byKey(const Key('customer_invite_whatsapp')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('customer_invite_sms')));
    await tester.pumpAndSettle();
    expect(opened.map((uri) => uri.scheme), ['https', 'sms']);
    expect(opened[0].host, 'wa.me');
    expect(opened[0].path, '/967770123456');
    expect(opened[1].path, '+967770123456');
    expect(opened[0].queryParameters['text'], contains(download));
    expect(
      opened[1].queryParameters['body'],
      opened[0].queryParameters['text'],
    );
  });

  testWidgets('no fake link, QR or send action without a release URL', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CustomerDownloadInviteDialog(
            phone: '+967770123456',
            confirmedUnregistered: true,
            downloadLink: ' ',
            onDone: () {},
          ),
        ),
      ),
    );
    expect(
      find.text('رابط التحميل الرسمي غير متاح في هذه النسخة.'),
      findsOneWidget,
    );
    expect(find.byType(QrImageView), findsNothing);
    expect(find.byKey(const Key('customer_invite_whatsapp')), findsNothing);
    expect(find.byKey(const Key('customer_invite_sms')), findsNothing);
  });
  testWidgets('offline save offers invite without asserting registration',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
      body: MerchantAddContactDialog(
        gateway: _Gateway(null, localQueued: true),
        initialPhone: '+967770123456',
        downloadLink: download,
      ),
    )));
    await tester.enterText(
        find.byKey(const Key('fin08_contact_name')), 'عميل اختبار');
    await tester.tap(find.byKey(const Key('fin08_save_contact')));
    await tester.pumpAndSettle();
    expect(find.textContaining('لم يتم التحقق من تسجيله'), findsOneWidget);
    expect(find.textContaining('لا يوجد حساب موثّق'), findsNothing);
    expect(find.byKey(const Key('customer_invite_sms')), findsOneWidget);
  });
}
