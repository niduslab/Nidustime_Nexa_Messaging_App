import 'package:flutter_test/flutter_test.dart';
import 'package:nidustime_nexa_msg_app/core/auth/sso_link.dart';

void main() {
  final code = 'A1b2' * 8; // 32 chars
  test('accepts a valid link', () {
    final l = SsoLink.parse(Uri.parse('nexa://sso?tenant=acme-co1&code=$code'));
    expect(l?.tenant, 'acme-co1');
    expect(l?.code, code);
  });
  test('rejects bad links', () {
    for (final u in [
      'nexa://sso?tenant=acme',
      'nexa://sso?code=$code',
      'nexa://sso?tenant=acme&code=short',
      'nexa://sso?tenant=Acme&code=$code',
      'nexa://sso?tenant=a/b&code=$code',
      'nexa://sso?tenant=acme&code=${code}_!',
      'nexa://sso?tenant=acme&code=${'a' * 65}',
      'nexa://open?tenant=acme&code=$code',
      'https://sso?tenant=acme&code=$code',
    ]) {
      expect(SsoLink.parse(Uri.parse(u)), isNull, reason: u);
    }
  });
}
