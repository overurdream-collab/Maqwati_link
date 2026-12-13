import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/services/customer_contact_code.dart';

void main() {
  test('contact picker can normalize saved local and international formats',
      () {
    for (final raw in [
      '٧٧٠ ١٢٣ ٤٥٦',
      '00967 770-123-456',
      '967770123456',
      '(770) 123456',
      '+967 770 123456'
    ]) {
      expect(normalizeCustomerContactPhone(raw), '+967770123456');
    }
    expect(normalizeCustomerContactPhone('+966 555 123 456'), '+966555123456');
    for (final raw in [
      '77012345',
      '1234',
      '+967770123456;ext=2',
      'account 770123456'
    ]) {
      expect(normalizeCustomerContactPhone(raw), isNull);
    }
  });

  test('only the normalized Maqwati contact QR preloads a phone', () {
    final code = CustomerContactCode.build('770123456');
    expect(code, 'maqwati:contact:v1:+967770123456');
    expect(CustomerContactCode.read(code!), '+967770123456');
    for (final raw in [
      'https://example.test/activate',
      'tel:+967770123456',
      'maqwati:contact:v1:770123456',
      'maqwati:contact:v1:+967770123456;approved=yes',
      'maqwati:contact:v1:+967770123456\n',
      'maqwati:contact:v2:+967770123456',
      '0770123456',
    ]) {
      expect(CustomerContactCode.read(raw), isNull);
    }
  });
}
