import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nidustime_nexa_msg_app/core/theme/app_theme.dart';
import 'package:nidustime_nexa_msg_app/features/chat/models.dart';
import 'package:nidustime_nexa_msg_app/features/chat/widgets/message_actions.dart';
import 'package:nidustime_nexa_msg_app/features/chat/widgets/rich_text.dart';
import 'package:nidustime_nexa_msg_app/features/nexa/nexa_extras.dart';

const _conv = ConvRef(ConvKind.channel, 1);

void main() {
  group('reactions', () {
    final server = Reaction.listFromJson([
      {
        'emoji': '👍',
        'count': 2,
        'users': [
          {'id': 1, 'name': 'Me'},
          {'id': 2, 'name': 'Rahim'},
        ],
      },
    ]);

    test('names come from the server groups and survive the cache', () {
      expect(server.single.userIds, [1, 2]);
      expect(server.single.names[2], 'Rahim');
      final m = ChatMessage.fromJson({
        'id': 9,
        'user': {'id': 2, 'name': 'Rahim'},
        'content': 'hi',
        'created_at': '2026-10-29T10:00:00Z',
        'reactions': [
          {'emoji': '👍', 'count': 1, 'users': [{'id': 2, 'name': 'Rahim'}]},
        ],
      }, _conv);
      expect(ChatMessage.fromJson(m.toJson(), _conv).reactions.single.names[2], 'Rahim');
    });

    test('one reaction per person: same emoji removes, another replaces', () {
      final removed = Reaction.apply(server, emoji: '👍', userId: 1, add: false);
      expect(removed.single.userIds, [2]);
      expect(removed.single.count, 1);

      final switched = Reaction.apply(server, emoji: '❤️', userId: 1, name: 'Me', add: true);
      expect(switched.firstWhere((r) => r.emoji == '👍').userIds, [2]);
      expect(switched.firstWhere((r) => r.emoji == '❤️').userIds, [1]);

      final gone = Reaction.apply(Reaction.apply(removed, emoji: '👍', userId: 2, add: false), emoji: '👍', userId: 2, add: false);
      expect(gone, isEmpty);
    });
  });

  test('Nexa draft reads the structured summary', () {
    final d = NexaDraft.fromJson({
      'id': 4,
      'action_key': 'leave.request',
      'status': 'pending',
      'expires_at': DateTime.now().subtract(const Duration(minutes: 1)).toUtc().toIso8601String(),
      'summary': {
        'title': 'Annual leave',
        'lines': [
          {'label': 'From', 'value': '3 Nov'},
          {'label': 'Days', 'value': '2'},
        ],
        'warnings': ['Overlaps a holiday'],
        'warning': 'Nothing is sent until you confirm.',
      },
    });
    expect(d.title, 'Annual leave');
    expect(d.lines, [('From', '3 Nov'), ('Days', '2')]);
    expect(d.warnings, ['Overlaps a holiday']);
    expect(d.note, 'Nothing is sent until you confirm.');
    expect(d.expired, isTrue);
  });

  test('capabilities scope label', () {
    final c = NexaCapabilities.fromJson({'scope': 'team', 'suggestions': ['Who is in today?', '']});
    expect(c.scopeLabel, 'You and your team');
    expect(c.suggestions, ['Who is in today?']);
    expect(NexaAlert.fromJson({'id': 1, 'title': 'Missed punch', 'created_at': '2026-10-29T08:00:00Z'}).unread, isTrue);
  });

  testWidgets('markdown table becomes label/value cards', (t) async {
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: const Scaffold(
        body: NexaMarkdown(
          'Team today:\n\n| Name | Status |\n|---|---|\n| Rahim | Present |\n| Karim | On leave |\n\n---\nDone',
          style: TextStyle(fontSize: 15, color: Colors.black),
          linkColor: Colors.blue,
          codeBg: Color(0x11000000),
        ),
      ),
    ));
    expect(find.textContaining('Rahim'), findsOneWidget);
    expect(find.textContaining('Status: On leave'), findsOneWidget);
    expect(find.textContaining('|'), findsNothing);
    expect(find.textContaining('---'), findsNothing);
  });

  testWidgets('message menu: more emojis, message privately, select', (t) async {
    final m = ChatMessage.fromJson({
      'id': 9,
      'user': {'id': 2, 'name': 'Rahim Uddin'},
      'content': 'hi',
      'created_at': '2026-10-29T10:00:00Z',
    }, _conv);
    (MessageAction?, String?)? got;
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: Builder(
        builder: (ctx) => Scaffold(
          body: TextButton(onPressed: () async => got = await showMessageActions(ctx, m, mine: false, canMessagePrivately: true), child: const Text('open')),
        ),
      ),
    ));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.text('Message Rahim privately'), findsOneWidget);
    expect(find.text('Select'), findsOneWidget);

    await t.tap(find.byIcon(Icons.add_rounded));
    await t.pumpAndSettle();
    await t.tap(find.text('🤩'));
    await t.pumpAndSettle();
    expect(got, (null, '🤩'));
  });
}
