import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nidustime_nexa_msg_app/core/theme/app_theme.dart';
import 'package:nidustime_nexa_msg_app/features/chat/models.dart';
import 'package:nidustime_nexa_msg_app/features/chat/widgets/message_bubble.dart';

ChatMessage _root({int replies = 3}) => ChatMessage.fromJson({
      'id': 1,
      'user': {'id': 2, 'name': 'Rahim'},
      'content': 'Deploy kal kokhon?',
      'created_at': '2026-10-28T10:00:00Z',
      'replies_count': replies,
    }, const ConvRef(ConvKind.channel, 4));

Future<void> _pump(WidgetTester t, ChatMessage m, {VoidCallback? onOpenThread}) => t.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: Scaffold(
        body: ChannelRow(
          message: m,
          group: const BubbleGroup(first: true, last: true),
          myId: 9,
          baseUrl: '',
          onLongPress: () {},
          onReply: () {},
          onRetry: () {},
          onReact: (_) {},
          onOpenThread: onOpenThread,
        ),
      ),
    ));

void main() {
  testWidgets('replies link opens the thread', (t) async {
    var opened = 0;
    await _pump(t, _root(), onOpenThread: () => opened++);
    await t.tap(find.text('3 replies'));
    expect(opened, 1);
  });

  testWidgets('no link inside the thread or without replies', (t) async {
    await _pump(t, _root());
    expect(find.text('3 replies'), findsNothing);
    await _pump(t, _root(replies: 0), onOpenThread: () {});
    expect(find.textContaining('repl'), findsNothing);
  });

  test('reply count is mutable for realtime bumps', () {
    final m = _root(replies: 1);
    m.repliesCount++;
    expect(m.repliesCount, 2);
  });
}
