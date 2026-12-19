import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nidustime_nexa_msg_app/core/theme/app_theme.dart';
import 'package:nidustime_nexa_msg_app/core/theme/chat_theme.dart';
import 'package:nidustime_nexa_msg_app/features/chat/models.dart';
import 'package:nidustime_nexa_msg_app/features/chat/widgets/input_bar.dart';
import 'package:nidustime_nexa_msg_app/features/chat/widgets/message_bubble.dart';
import 'package:nidustime_nexa_msg_app/features/chat/widgets/rich_text.dart';

Widget _app(Widget child) => MaterialApp(theme: buildTheme(Brightness.light), home: Scaffold(body: child));

String _plain(WidgetTester t) =>
    t.widgetList<RichText>(find.byType(RichText)).map((r) => r.text.toPlainText()).join('\n');

void main() {
  group('markdown', () {
    testWidgets('bold, code, lists and fences lose their markers', (t) async {
      await t.pumpWidget(_app(const NexaMarkdown(
        'You have **12 days** left.\n\n- Annual: 8\n- Sick: 4\n1. First\n```\nline one\n```\nUse `leave apply`.',
        style: TextStyle(fontSize: 15),
        linkColor: Colors.blue,
        codeBg: Colors.black12,
      )));
      final text = _plain(t);
      expect(text, contains('You have 12 days left.'));
      expect(text, contains('Annual: 8'));
      expect(text, contains('line one'));
      expect(text, contains('Use leave apply.'));
      expect(text, isNot(contains('**')));
      expect(text, isNot(contains('`')));
      expect(find.text('•'), findsNWidgets(2));
      expect(find.text('1.'), findsOneWidget);
    });
  });

  group('mentions', () {
    testWidgets('typing @ offers people and Nexa, picking inserts the mention', (t) async {
      final key = GlobalKey<InputBarState>();
      String? sent;
      await t.pumpWidget(_app(Align(
        alignment: Alignment.bottomCenter,
        child: InputBar(
          key: key,
          onSend: (s) => sent = s,
          onTyping: () {},
          mentionNexa: true,
          mentionables: const [ChatUser(id: 2, name: 'Rahim Khan'), ChatUser(id: 3, name: 'Sumi')],
        ),
      )));
      await t.enterText(find.byType(TextField), 'hi @ra');
      await t.pump();
      expect(find.text('Rahim Khan'), findsOneWidget);
      expect(find.text('Sumi'), findsNothing);
      expect(find.text('Nexa'), findsNothing);

      await t.tap(find.text('Rahim Khan'));
      await t.pump();
      expect(t.widget<TextField>(find.byType(TextField)).controller!.text, 'hi @"Rahim Khan" ');

      await t.enterText(find.byType(TextField), '@ne');
      await t.pump();
      await t.tap(find.text('Nexa'));
      await t.pump();
      expect(t.widget<TextField>(find.byType(TextField)).controller!.text, '@nexa ');
      expect(sent, isNull);
    });
  });

  group('nexa replies', () {
    test('notice code and drafts parse', () {
      final m = ChatMessage.fromJson({
        'id': 5,
        'user': {'id': 1, 'name': 'Nexa', 'is_bot': true},
        'content': 'You are sending messages too quickly.',
        'message_type': 'bot',
        'notice_code': 429,
        'created_at': '2026-10-28T10:00:00Z',
      }, const ConvRef(ConvKind.dm, 1));
      expect(m.noticeCode, 429);
      expect(ChatMessage.fromJson(m.toJson(), m.conv).noticeCode, 429);

      final d = NexaDraft.fromJson({'id': 3, 'action_key': 'leave.apply', 'summary': 'Leave 2–3 Nov', 'status': 'pending'});
      expect(d.title, 'Leave 2–3 Nov');
      expect(d.status, 'pending');
    });

    testWidgets('a notice reply is labelled, not shown as a normal answer', (t) async {
      final m = ChatMessage.fromJson({
        'id': 5,
        'user': {'id': 1, 'name': 'Nexa', 'is_bot': true},
        'content': 'Limit reached for today.',
        'message_type': 'bot',
        'notice_code': 429,
        'created_at': '2026-10-28T10:00:00Z',
      }, const ConvRef(ConvKind.dm, 1));
      await t.pumpWidget(_app(MessageBubble(
        message: m,
        mine: false,
        group: const BubbleGroup(first: true, last: true),
        theme: resolveChatTheme(const ChatAppearance(), Brightness.light),
        showSender: false,
        onReply: () {},
        onLongPress: () {},
        onRetry: () {},
        onReact: (_) {},
        myId: 9,
      )));
      expect(find.text('Nexa · limit reached'), findsOneWidget);
    });
  });
}
