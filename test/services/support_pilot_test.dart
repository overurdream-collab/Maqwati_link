import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/services/support_pilot.dart';

void main() {
  const local = 'http://127.0.0.1:39219/support';
  test('only canonical local pilot URL is accepted', () {
    expect(supportPilotUri(local).toString(), local);
    for (final uri in [
      '',
      'https://example.invalid/support',
      'http://127.0.0.1/support',
      'http://127.0.0.1:39219/support?phone=fixture',
      'http://127.0.0.1:39219/support#ticket',
      'http://user@127.0.0.1:39219/support',
      'http://127.0.0.1:39219/settings',
    ]) {
      expect(supportPilotUri(uri), isNull, reason: uri);
    }
  });
  test('release build has no support destination', () {
    expect(supportPilotUri(local, release: true), isNull);
  });
}
