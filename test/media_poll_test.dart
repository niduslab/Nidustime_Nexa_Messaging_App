import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nidustime_nexa_msg_app/features/chat/models.dart';
import 'package:nidustime_nexa_msg_app/features/chat/widgets/poll.dart';
import 'package:nidustime_nexa_msg_app/features/chat/widgets/voice.dart';

Map<String, dynamic> _pollJson({bool multiple = false, bool mineFirst = false}) => {
      'id': 7,
      'question': 'Lunch?',
      'allow_multiple_answers': multiple,
      'is_anonymous': false,
      'is_closed': false,
      'created_by': {'id': 1, 'name': 'A'},
      'options': [
        {'id': 1, 'option_text': 'Rice', 'vote_count': 2, 'has_voted': mineFirst},
        {'id': 2, 'option_text': 'Noodles', 'vote_count': 1, 'has_voted': false},
      ],
    };

void main() {
  group('media', () {
    test('mime and type from file name', () {
      expect(mimeFromName('a.JPG'), 'image/jpeg');
      expect(mediaType(mimeFromName('clip.mov')), 'video');
      expect(mediaType(mimeFromName('voice.m4a')), 'audio');
      expect(mediaType(mimeFromName('report.pdf')), 'file');
      expect(mimeFromName('noext'), 'application/octet-stream');
    });

    test('clock format', () {
      expect(fmtClock(const Duration(seconds: 65)), '1:05');
      expect(fmtClock(Duration.zero), '0:00');
    });

    test('seeded waveform is stable and in range', () {
      final a = seededLevels(42, 40), b = seededLevels(42, 40);
      expect(a, b);
      expect(a.every((v) => v >= 0.12 && v <= 1), isTrue);
    });
  });

  group('poll', () {
    test('parses message poll and survives the cache round trip', () {
      const conv = ConvRef(ConvKind.dm, 3);
      final m = ChatMessage.fromJson({
        'id': 10,
        'user': {'id': 1, 'name': 'A'},
        'content': 'Lunch?',
        'message_type': 'poll',
        'created_at': '2026-10-28T10:00:00Z',
        'poll': _pollJson(mineFirst: true),
      }, conv);
      expect(m.poll!.totalVotes, 3);
      expect(m.poll!.hasVoted, isTrue);
      final again = ChatMessage.fromJson(m.toJson(), conv);
      expect(again.poll!.options.map((o) => o.text), ['Rice', 'Noodles']);
      expect(again.poll!.options.first.mine, isTrue);
      expect(again.poll!.creatorId, 1);
    });

    test('realtime counts keep my own vote unless I voted', () {
      final p = Poll.fromJson(_pollJson(mineFirst: true));
      final event = {
        'poll_id': 7,
        'voter_id': 99,
        'voter_option_ids': [2],
        'options': [
          {'id': 1, 'vote_count': 2},
          {'id': 2, 'vote_count': 2},
        ],
      };
      p.applyCounts(event, myId: 1);
      expect(p.options[1].votes, 2);
      expect(p.options.first.mine, isTrue);
      expect(p.options[1].mine, isFalse);

      p.applyCounts({...event, 'voter_id': 1}, myId: 1);
      expect(p.options.first.mine, isFalse);
      expect(p.options[1].mine, isTrue);
    });

    test('expired poll counts as closed', () {
      final p = Poll.fromJson({..._pollJson(), 'closes_at': DateTime.now().subtract(const Duration(minutes: 1)).toIso8601String()});
      expect(p.isClosed, isTrue);
    });

    Future<Set<int>?> tapOption(WidgetTester t, Poll p, String label) async {
      Set<int>? voted;
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: PollCard(poll: p, fg: Colors.black, meta: Colors.grey, accent: Colors.blue, onVote: (ids) => voted = ids),
        ),
      ));
      await t.tap(find.text(label));
      return voted;
    }

    testWidgets('single choice: pick replaces, re-tap takes the vote back', (t) async {
      expect(await tapOption(t, Poll.fromJson(_pollJson(mineFirst: true)), 'Noodles'), {2});
      expect(await tapOption(t, Poll.fromJson(_pollJson(mineFirst: true)), 'Rice'), <int>{});
    });

    testWidgets('multiple choice toggles within the set', (t) async {
      expect(await tapOption(t, Poll.fromJson(_pollJson(multiple: true, mineFirst: true)), 'Noodles'), {1, 2});
    });

    testWidgets('closed poll ignores taps', (t) async {
      expect(await tapOption(t, Poll.fromJson({..._pollJson(), 'is_closed': true}), 'Rice'), isNull);
    });
  });
}
