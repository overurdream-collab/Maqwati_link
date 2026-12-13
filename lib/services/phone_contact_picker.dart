import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class PickedPhoneContact {
  const PickedPhoneContact({required this.phone, this.name});

  final String phone;
  final String? name;
}

/// Reads only the number the user explicitly selects in Android's picker.
/// Does not inspect the phonebook, request broad permission, or save anything.
abstract final class PhoneContactPicker {
  static const _channel = MethodChannel('com.maqwati.qat_link/phone_contact');

  static bool get isAvailable =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<PickedPhoneContact?> pick() async {
    if (!isAvailable) {
      throw UnsupportedError('Phone contacts are only available on Android.');
    }
    final selected = await _channel.invokeMapMethod<String, Object?>('pick');
    if (selected == null) return null;
    final phone = selected['phone'];
    if (phone is! String || phone.trim().isEmpty) {
      throw PlatformException(code: 'contact_selection_invalid');
    }
    final name = selected['name'];
    return PickedPhoneContact(
      phone: phone.trim(),
      name: name is String && name.trim().isNotEmpty ? name.trim() : null,
    );
  }
}
