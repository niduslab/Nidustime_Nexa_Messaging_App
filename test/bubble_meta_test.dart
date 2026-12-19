import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nidustime_nexa_msg_app/core/theme/app_theme.dart';
import 'package:nidustime_nexa_msg_app/core/theme/chat_theme.dart';
import 'package:nidustime_nexa_msg_app/core/ui/kit.dart';
import 'package:nidustime_nexa_msg_app/features/chat/models.dart';
import 'package:nidustime_nexa_msg_app/features/chat/widgets/message_bubble.dart';

void main() {
  // The time sits over the end of the last text line; the text must reserve
  // real room for it (trailing spaces were dropped on web and overlapped).
  for (final mine in [true, false]) {
    testWidgets('short text leaves room for the time (mine: $mine)', (t) async {
      final m = ChatMessage.fromJson({
        'id': 1,
        'user': {'id': mine ? 9 : 2, 'name': 'A'},
        'content': 'hi',
        'created_at': '2026-10-28T10:00:00Z',
        'delivery_status': 'read',
      }, const ConvRef(ConvKind.dm, 1));
      await t.pumpWidget(MaterialApp(
        theme: buildTheme(Brightness.light),
        home: Scaffold(
          body: MessageBubble(
            message: m,
            mine: mine,
            group: const BubbleGroup(first: true, last: true),
            theme: resolveChatTheme(const ChatAppearance(), Brightness.light),
            showSender: false,
            onReply: () {},
            onLongPress: () {},
            onRetry: () {},
            onReact: (_) {},
            myId: 9,
          ),
        ),
      ));
      final textRect = t.getRect(find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText().startsWith('hi')));
      final timeRect = t.getRect(find.text(bubbleTime(m.createdAt)));
      final word = TextPainter(text: const TextSpan(text: 'hi', style: TextStyle(fontSize: 15)), textDirection: TextDirection.ltr)..layout();
      // The visible word ends before the time starts.
      expect(textRect.left + word.width, lessThanOrEqualTo(timeRect.left));
    });
  }
}
