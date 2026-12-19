import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nidustime_nexa_msg_app/core/theme/app_theme.dart';
import 'package:nidustime_nexa_msg_app/features/chat/models.dart';
import 'package:nidustime_nexa_msg_app/features/chat/widgets/message_actions.dart';
import 'package:nidustime_nexa_msg_app/features/chat/widgets/pinned.dart';

const _conv = ConvRef(ConvKind.dm, 1);

ChatMessage _msg(int id, String text, {Map<String, dynamic> extra = const {}}) => ChatMessage.fromJson({
      'id': id,
      'user': {'id': 2, 'name': 'Rahim'},
      'content': text,
      'created_at': '2026-10-28T10:00:00Z',
      'is_pinned': true,
      ...extra,
    }, _conv);

Widget _app(Widget child) => MaterialApp(theme: buildTheme(Brightness.light), home: Scaffold(body: child));

void main() {
  test('preview describes media, polls and text', () {
    expect(messagePreview(_msg(1, 'Hello\nthere')), 'Hello there');
    expect(
        messagePreview(_msg(2, kAttachmentPlaceholder, extra: {
          'attachments': [
            {'id': 1, 'file_name': 'a.jpg', 'file_type': 'image'}
          ]
        })),
        '📷 Photo');
    expect(
        messagePreview(_msg(3, 'Lunch?', extra: {
          'poll': {'id': 1, 'question': 'Lunch?', 'options': []}
        })),
        '📊 Lunch?');
  });

  testWidgets('pinned bar jumps and cycles through pins', (t) async {
    final jumped = <int>[];
    final pins = [_msg(10, 'newest pin'), _msg(5, 'older pin')];
    await t.pumpWidget(_app(PinnedBar(pinned: pins, onJump: (m) => jumped.add(m.id), onOpenList: () {})));
    expect(find.text('Pinned message 1 of 2'), findsOneWidget);
    await t.tap(find.text('newest pin'));
    await t.pump();
    expect(find.text('older pin'), findsOneWidget);
    await t.tap(find.text('older pin'));
    await t.pump();
    expect(jumped, [10, 5]);
    expect(find.text('newest pin'), findsOneWidget);
  });

  Future<List<String>> menuLabels(WidgetTester t, ChatMessage m, {bool canPin = false}) async {
    await t.pumpWidget(_app(Builder(
      builder: (ctx) => TextButton(onPressed: () => showMessageActions(ctx, m, mine: false, canPin: canPin), child: const Text('open')),
    )));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    return t.widgetList<ListTile>(find.byType(ListTile)).map((l) => (l.title as Text).data!).toList();
  }

  testWidgets('menu: pin only when allowed, Unpin for pinned', (t) async {
    expect(await menuLabels(t, _msg(1, 'hi')), isNot(contains('Unpin')));
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();
    final labels = await menuLabels(t, _msg(1, 'hi'), canPin: true);
    expect(labels, containsAll(['Forward', 'Unpin']));
  });

  testWidgets('menu: polls cannot be forwarded', (t) async {
    final poll = _msg(1, 'Lunch?', extra: {
      'poll': {'id': 1, 'question': 'Lunch?', 'options': []}
    });
    expect(await menuLabels(t, poll), isNot(contains('Forward')));
  });
}
