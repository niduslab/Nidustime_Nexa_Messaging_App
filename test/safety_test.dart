import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nidustime_nexa_msg_app/core/api/api_client.dart';
import 'package:nidustime_nexa_msg_app/core/auth/auth_state.dart';
import 'package:nidustime_nexa_msg_app/core/env.dart';
import 'package:nidustime_nexa_msg_app/core/realtime/reverb_client.dart';
import 'package:nidustime_nexa_msg_app/core/safety/ai_consent.dart';
import 'package:nidustime_nexa_msg_app/core/safety/blocked_users.dart';
import 'package:nidustime_nexa_msg_app/core/safety/report.dart';
import 'package:nidustime_nexa_msg_app/core/safety/terms.dart';
import 'package:nidustime_nexa_msg_app/features/calls/call_controller.dart';
import 'package:nidustime_nexa_msg_app/features/chat/chat_controller.dart';
import 'package:nidustime_nexa_msg_app/features/chat/models.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'call_controller_test.dart' show FakeApi, callJson;

const _dm = ConvRef(ConvKind.dm, 5);

ChatMessage _msg(int id, int userId, {String text = 'hi', Map<String, dynamic> extra = const {}}) => ChatMessage.fromJson({
      'id': id,
      'user': {'id': userId, 'name': 'User $userId'},
      'content': text,
      'created_at': '2026-10-28T10:00:00Z',
      ...extra,
    }, _dm);

/// Records what would be sent to the server; answers the DM header.
class _ChatApi extends ApiClient {
  _ChatApi({this.bot = false, this.headerFails = false}) : super(baseUrl: 'http://x', tenant: 't');
  final bool bot;
  final bool headerFails;
  final posts = <String>[];

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async {
    if (path == 'chat/direct/5') {
      if (headerFails) throw Exception('offline');
      return {
        'data': {
          'id': 5,
          'participants': [
            {'id': 1, 'name': 'Me'},
            {'id': 2, 'name': bot ? 'Timo' : 'Rahim', 'is_bot': bot},
          ],
        },
      };
    }
    return {'data': <dynamic>[]};
  }

  @override
  Future<dynamic> post(String path, {Object? body}) async {
    posts.add(path);
    return {
      'data': {'id': 99, 'user': {'id': 1, 'name': 'Me'}, 'content': (body as Map?)?['content'] ?? '', 'created_at': '2026-10-28T10:00:00Z'},
    };
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('report email', () {
    const draft = ReportDraft(
      organization: 'Niduslab',
      reporterName: 'Me Myself',
      reporterId: 1,
      reporterEmail: 'me@x.com',
      reportedName: 'Rahim Uddin',
      reportedId: 2,
      messageId: 42,
      conversation: 'dm:5',
      reason: ReportReason.harassment,
      details: 'Keeps insulting me',
    );

    test('goes to support and holds every field, with %20 not +', () {
      final uri = draft.mailto;
      expect(uri.scheme, 'mailto');
      expect(uri.path, kSupportEmail);
      final raw = uri.toString();
      expect(raw, isNot(contains('+')));
      expect(raw, contains('%20'));
      final body = uri.queryParameters['body']!;
      expect(body, contains('Organization: Niduslab'));
      expect(body, contains('Reporter: Me Myself (id 1, me@x.com)'));
      expect(body, contains('Reported user: Rahim Uddin (id 2)'));
      expect(body, contains('Message id: 42'));
      expect(body, contains('Reason: ${ReportReason.harassment.label}'));
      expect(body, contains('Details: Keeps insulting me'));
    });

    test('user report has no message id and empty details show a dash', () {
      const d = ReportDraft(organization: 'O', reporterName: 'A', reporterId: 1, reportedName: 'B', reportedId: 2, reason: ReportReason.spam);
      expect(d.body, isNot(contains('Message id')));
      expect(d.body, contains('Details: -'));
      expect(d.subject, contains('Report user'));
    });

    test('sendReport is false when no mail app opens', () async {
      expect(await sendReport(draft, open: (_) async => false), isFalse);
      expect(await sendReport(draft, open: (_) async => throw Exception('no handler')), isFalse);
      Uri? sent;
      expect(await sendReport(draft, open: (u) async { sent = u; return true; }), isTrue);
      expect(sent, draft.mailto);
    });
  });

  group('block', () {
    test('hides messages and masks quotes of a blocked user, keeps others', () {
      final quoted = _msg(3, 3, extra: {
        'parent_message': {'id': 1, 'content': 'secret', 'user': {'id': 2, 'name': 'User 2'}},
      });
      final list = [_msg(1, 2), _msg(2, 1), quoted];
      final out = hideBlockedMessages(list, {2});
      expect(out.map((m) => m.id), [2, 3]);
      expect(out.last.quoteHidden, isTrue);
      // The original message is not changed, so unblocking brings the quote back.
      expect(quoted.quoteHidden, isFalse);
      expect(quoted.parentPreview, 'secret');
      expect(hideBlockedMessages([quoted], <int>{}).single.quoteHidden, isFalse);
      expect(hideBlockedMessages([_msg(2, 1)], {2}).length, 1);
    });

    test('list is kept per account and survives a restart', () async {
      SharedPreferences.setMockInitialValues({});
      final a = BlockedUsersNotifier('t:1');
      await a.ready;
      await a.block(2, 'Rahim');
      expect(a.state.has(2), isTrue);
      final again = BlockedUsersNotifier('t:1');
      await again.ready;
      expect(again.state.has(2), isTrue);
      final other = BlockedUsersNotifier('t:9');
      await other.ready;
      expect(other.state.has(2), isFalse);
      await again.unblock(2);
      final last = BlockedUsersNotifier('t:1');
      await last.ready;
      expect(last.state.has(2), isFalse);
    });

    Future<(ProviderContainer, _ChatApi)> chat({bool bot = false, Map<String, Object> prefs = const {}}) async {
      SharedPreferences.setMockInitialValues(prefs);
      final api = _ChatApi(bot: bot);
      final c = ProviderContainer(overrides: [
        apiProvider.overrideWithValue(api),
        sessionProvider.overrideWithValue(Session(server: ServerProfile.fallback, tenant: 't', token: 'x', userId: 1, userName: 'Me', tenantId: 't')),
        realtimeProvider.overrideWithValue(ReverbClient(url: '', appKey: '', api: api)),
        accountKeyProvider.overrideWithValue('t:1'),
      ]);
      addTearDown(c.dispose);
      await c.read(blockedProvider.notifier).ready;
      await c.read(aiConsentProvider.notifier).ready;
      return (c, api);
    }

    test('a DM with a blocked user cannot be messaged', () async {
      final (c, api) = await chat();
      final sub = c.listen(chatProvider(_dm), (_, _) {});
      final ctl = c.read(chatProvider(_dm).notifier);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await ctl.send('hello', replyTo: null);
      expect(api.posts.where((p) => p.endsWith('/messages')), hasLength(1));
      await c.read(blockedProvider.notifier).block(2, 'Rahim');
      await ctl.send('hello again');
      expect(api.posts.where((p) => p.endsWith('/messages')), hasLength(1));
      sub.close();
    });

    test('a blocked caller does not ring and is declined quietly', () async {
      final api = FakeApi();
      final c = ProviderContainer(overrides: [apiProvider.overrideWithValue(api)]);
      addTearDown(c.dispose);
      final ctl = CallController(c.read(Provider((r) => r)), listen: false, me: 2, isBlocked: (id) => id == 1);
      ctl.onEvent('call.incoming', callJson());
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(ctl.state.phase, CallPhase.idle);
      expect(api.posts, contains('chat/calls/7/decline'));
    });
  });

  group('terms', () {
    test('asked until accepted, once per account', () async {
      SharedPreferences.setMockInitialValues({});
      final a = TermsNotifier('t:1');
      await a.ready;
      expect(a.state.loaded, isTrue);
      expect(a.state.accepted, isFalse);
      await a.accept();
      expect(a.state.accepted, isTrue);
      final restored = TermsNotifier('t:1');
      await restored.ready;
      expect(restored.state.accepted, isTrue);
      final other = TermsNotifier('t:2');
      await other.ready;
      expect(other.state.accepted, isFalse);
    });

    test('an older rules version asks again', () async {
      SharedPreferences.setMockInitialValues({'safety.terms.t:1': kCommunityRulesVersion - 1});
      final a = TermsNotifier('t:1');
      await a.ready;
      expect(a.state.accepted, isFalse);
    });
  });

  group('assistant consent', () {
    test('mention detection', () {
      expect(mentionsAssistant('hey @Timo what is my leave'), isTrue);
      expect(mentionsAssistant('@nexa help'), isTrue);
      expect(mentionsAssistant('mail me@timo.com'), isFalse);
      expect(mentionsAssistant('hello team'), isFalse);
    });

    test('choice is kept per account and can be withdrawn', () async {
      SharedPreferences.setMockInitialValues({});
      final a = AiConsentNotifier('t:1');
      await a.ready;
      expect(await a.isAllowed(), isFalse);
      await a.set(true);
      expect(await AiConsentNotifier('t:1').isAllowed(), isTrue);
      expect(await AiConsentNotifier('t:2').isAllowed(), isFalse);
      await a.set(false);
      expect(await AiConsentNotifier('t:1').isAllowed(), isFalse);
    });

    Future<(ProviderContainer, _ChatApi)> assistantChat(Map<String, Object> prefs) async {
      SharedPreferences.setMockInitialValues(prefs);
      final api = _ChatApi(bot: true);
      final c = ProviderContainer(overrides: [
        apiProvider.overrideWithValue(api),
        sessionProvider.overrideWithValue(Session(server: ServerProfile.fallback, tenant: 't', token: 'x', userId: 1, userName: 'Me', tenantId: 't')),
        realtimeProvider.overrideWithValue(ReverbClient(url: '', appKey: '', api: api)),
        accountKeyProvider.overrideWithValue('t:1'),
      ]);
      addTearDown(c.dispose);
      await c.read(blockedProvider.notifier).ready;
      await c.read(aiConsentProvider.notifier).ready;
      c.listen(chatProvider(_dm), (_, _) {});
      await Future<void>.delayed(const Duration(milliseconds: 50));
      return (c, api);
    }

    int sent(_ChatApi api) => api.posts.where((p) => p.endsWith('/messages')).length;

    test('nothing reaches the assistant until allowed', () async {
      final (c, api) = await assistantChat({});
      final ctl = c.read(chatProvider(_dm).notifier);
      await ctl.send('How many leave days do I have?');
      expect(sent(api), 0);
      expect(c.read(chatProvider(_dm)).messages, isEmpty);
      final reply = await ctl.decideDraft(NexaDraft.fromJson({'id': 1, 'status': 'pending'}), confirm: true);
      expect(reply, contains('Allow'));
      expect(api.posts.where((p) => p.startsWith('ai/actions')), isEmpty);
    });

    test('after Allow the message is sent', () async {
      final (c, api) = await assistantChat({'safety.ai.t:1': true});
      await c.read(chatProvider(_dm).notifier).send('How many leave days do I have?');
      expect(sent(api), 1);
    });

    test('withdrawing stops sending again', () async {
      final (c, api) = await assistantChat({'safety.ai.t:1': true});
      await c.read(aiConsentProvider.notifier).set(false);
      await c.read(chatProvider(_dm).notifier).send('hello');
      expect(sent(api), 0);
    });

    test('chat that cannot be identified sends nothing and never asks consent', () async {
      SharedPreferences.setMockInitialValues({});
      final api = _ChatApi(headerFails: true);
      final c = ProviderContainer(overrides: [
        apiProvider.overrideWithValue(api),
        sessionProvider.overrideWithValue(Session(server: ServerProfile.fallback, tenant: 't', token: 'x', userId: 1, userName: 'Me', tenantId: 't')),
        realtimeProvider.overrideWithValue(ReverbClient(url: '', appKey: '', api: api)),
        accountKeyProvider.overrideWithValue('t:1'),
      ]);
      addTearDown(c.dispose);
      c.listen(chatProvider(_dm), (_, _) {});
      final ctl = c.read(chatProvider(_dm).notifier);
      expect(await ctl.targetsAssistant('hello'), isNull);
      await ctl.send('hello');
      expect(sent(api), 0);
      // An @mention is known to be for the assistant even without the header.
      expect(await ctl.targetsAssistant('@timo leave?'), isTrue);
    });

    test('a normal DM is not gated', () async {
      SharedPreferences.setMockInitialValues({});
      final api = _ChatApi();
      final c = ProviderContainer(overrides: [
        apiProvider.overrideWithValue(api),
        sessionProvider.overrideWithValue(Session(server: ServerProfile.fallback, tenant: 't', token: 'x', userId: 1, userName: 'Me', tenantId: 't')),
        realtimeProvider.overrideWithValue(ReverbClient(url: '', appKey: '', api: api)),
        accountKeyProvider.overrideWithValue('t:1'),
      ]);
      addTearDown(c.dispose);
      c.listen(chatProvider(_dm), (_, _) {});
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await c.read(chatProvider(_dm).notifier).send('hello');
      expect(sent(api), 1);
    });
  });
}
