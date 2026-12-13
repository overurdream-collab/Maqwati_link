import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/services/phone_contact_picker.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.maqwati.qat_link/phone_contact');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.android);
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  test('requests the Android picker without sending phonebook data', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'pick');
      expect(call.arguments, isNull);
      return {'phone': ' +1 202-555-0101 ', 'name': ' جهة اختبار '};
    });
    expect(PhoneContactPicker.isAvailable, isTrue);
    final selected = await PhoneContactPicker.pick();
    expect(selected?.phone, '+1 202-555-0101');
    expect(selected?.name, 'جهة اختبار');
  });

  test('returns null when the user cancels', () async {
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    expect(await PhoneContactPicker.pick(), isNull);
  });

  test('can fill the number without a selected name', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => {'phone': '2025550101', 'name': ' '},
    );
    final selected = await PhoneContactPicker.pick();
    expect(selected?.phone, '2025550101');
    expect(selected?.name, isNull);
  });

  test('rejects a picker response with no number', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => {'phone': ' ', 'name': 'جهة اختبار'},
    );
    await expectLater(
      PhoneContactPicker.pick(),
      throwsA(
        isA<PlatformException>().having(
          (error) => error.code,
          'code',
          'contact_selection_invalid',
        ),
      ),
    );
  });

  test(
    'non-Android leaves manual entry available without opening a picker',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      messenger.setMockMethodCallHandler(
        channel,
        (_) => fail('unexpected picker'),
      );
      expect(PhoneContactPicker.isAvailable, isFalse);
      await expectLater(PhoneContactPicker.pick(), throwsUnsupportedError);
    },
  );
}
