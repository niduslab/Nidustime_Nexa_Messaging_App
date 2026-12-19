import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nidustime_nexa_msg_app/core/theme/app_colors.dart';
import 'package:nidustime_nexa_msg_app/core/theme/chat_theme.dart';
import 'package:nidustime_nexa_msg_app/features/chat/models.dart';

void main() {
  group('chat theme', () {
    test('bubble text stays readable on every preset, light and dark', () {
      for (final p in chatPresets) {
        for (final b in Brightness.values) {
          final t = resolveChatTheme(ChatAppearance(presetId: p.id), b);
          expect(_contrast(t.outBubble, t.outText), greaterThan(4.5), reason: '${p.id} $b out');
          expect(_contrast(t.inBubble, t.inText), greaterThan(4.5), reason: '${p.id} $b in');
        }
      }
    });

    test('custom bubble colour picks a readable text colour', () {
      expect(onColor(const Color(0xFFD9FDD3)), const Color(0xFF111827));
      expect(onColor(const Color(0xFF111827)), Colors.white);
    });

    test('appearance survives a save/load round trip', () {
      final a = ChatAppearance(presetId: 'sakura', outBubble: const Color(0xFF059669), photo: Uint8List.fromList([1, 2, 3]), dim: 0.4, blur: 3);
      final b = ChatAppearance.fromJson(a.toJson());
      expect(b.presetId, 'sakura');
      expect(b.outBubble, const Color(0xFF059669));
      expect(b.photo, [1, 2, 3]);
      expect(b.dim, 0.4);
      expect(b.blur, 3);
    });
  });

  group('models', () {
    test('DM inbox row: Nexa bot conversation is recognised', () {
      final item = InboxItem.fromJson({
        'kind': 'dm',
        'activity_at': '2026-10-28T10:00:00Z',
        'conversation': {
          'id': 5,
          'conversation_type': 'direct',
          'participants': [
            {'id': 1, 'name': 'Me'},
            {'id': 99, 'name': 'Nexa', 'is_bot': true},
          ],
          'unread_count': 2,
          'my_settings': {'is_muted': true, 'pinned_at': '2026-10-28T09:00:00Z'},
        },
      }, 1)!;
      expect(item.isNexa, isTrue);
      expect(item.title, 'Nexa');
      expect(item.unread, 2);
      expect(item.muted, isTrue);
      expect(item.pinned, isTrue);
    });

    test('timed mute in the past is not muted', () {
      final item = InboxItem.fromJson({
        'kind': 'channel',
        'channel': {
          'id': 3,
          'name': 'dev',
          'my_settings': {'is_muted': true, 'muted_until': '2000-01-01T00:00:00Z'},
        },
      }, 1)!;
      expect(item.muted, isFalse);
    });

    test('message JSON round trip keeps reply, reactions and ticks', () {
      const conv = ConvRef(ConvKind.dm, 5);
      final m = ChatMessage.fromJson({
        'id': 10,
        'user': {'id': 1, 'name': 'Rahim'},
        'content': 'hi',
        'message_type': 'text',
        'created_at': '2026-10-28T10:00:00Z',
        'parent_message_id': 9,
        'parent_message': {'content': 'hello', 'user': {'name': 'Karim'}},
        'reactions': [
          {'emoji': '👍', 'count': 2, 'reactor_ids': [1, 2]},
        ],
        'delivery_status': 'read',
      }, conv);
      final back = ChatMessage.fromJson(m.toJson(), conv);
      expect(back.parentId, 9);
      expect(back.parentPreview, 'hello');
      expect(back.parentAuthor, 'Karim');
      expect(back.reactions.single.userIds, [1, 2]);
      expect(back.deliveryStatus, 'read');
    });
  });
}

double _contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}
