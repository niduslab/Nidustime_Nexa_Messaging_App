import 'package:flutter_test/flutter_test.dart';
import 'package:nidustime_nexa_msg_app/features/chat/models.dart';

void main() {
  test('forwarded message drops the duplicate "Forwarded from" text line', () {
    final m = ChatMessage.fromJson({
      'id': 1,
      'user': {'id': 2, 'name': 'Bob'},
      'content': '📨 Forwarded from Alice:\n\nhello there',
      'is_forwarded': true,
      'created_at': '2026-11-25T10:00:00Z',
    }, const ConvRef(ConvKind.dm, 5));
    expect(m.isForwarded, true);
    expect(m.content, 'hello there');
  });

  test('normal message keeps its text even if it looks like the prefix', () {
    final m = ChatMessage.fromJson({
      'id': 2,
      'user': {'id': 2, 'name': 'Bob'},
      'content': '📨 Forwarded from Alice:\n\nhi',
      'created_at': '2026-11-25T10:00:00Z',
    }, const ConvRef(ConvKind.dm, 5));
    expect(m.content, contains('Forwarded from'));
  });
}
