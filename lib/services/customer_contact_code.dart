/// Contact-entry normalization, intentionally separate from OTP validation.
String? normalizeCustomerContactPhone(String raw) {
  var value = raw.trim().replaceAll(RegExp(r'[\s\-()]'), '');
  value = String.fromCharCodes(value.runes.map((point) {
    if (point >= 0x0660 && point <= 0x0669) return 0x30 + point - 0x0660;
    if (point >= 0x06f0 && point <= 0x06f9) return 0x30 + point - 0x06f0;
    return point;
  }));
  if (RegExp(r'^7[0-9]{8}$').hasMatch(value)) {
    value = '+967$value';
  } else if (RegExp(r'^00967[0-9]{9}$').hasMatch(value)) {
    value = '+${value.substring(2)}';
  } else if (RegExp(r'^9677[0-9]{8}$').hasMatch(value)) {
    value = '+$value';
  }
  return RegExp(r'^\+[1-9][0-9]{8,14}$').hasMatch(value) ? value : null;
}

/// QR is only an entry shortcut, not proof of identity, consent, or a claim.
abstract final class CustomerContactCode {
  static const _prefix = 'maqwati:contact:v1:';

  static String? build(String phone) {
    final normalized = normalizeCustomerContactPhone(phone);
    return normalized == null ? null : '$_prefix$normalized';
  }

  static String? read(String payload) {
    if (payload.length > _prefix.length + 16 || !payload.startsWith(_prefix)) {
      return null;
    }
    final raw = payload.substring(_prefix.length);
    final phone = normalizeCustomerContactPhone(raw);
    return phone == raw ? phone : null;
  }
}
