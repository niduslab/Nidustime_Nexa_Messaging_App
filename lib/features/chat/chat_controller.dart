import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/api/json.dart';
import '../../core/auth/auth_state.dart';
import '../../core/cache/cache_store.dart';
import '../../core/realtime/reverb_client.dart';
import '../../core/safety/ai_consent.dart';
import '../../core/safety/blocked_users.dart';
import '../inbox/inbox_controller.dart' show inboxProvider;
import 'models.dart';

/// Header data for a conversation.
class ConvInfo {
  const ConvInfo({
    required this.title,
    this.subtitle = '',
    this.avatarUser,
    this.isGroup = false,
    this.isNexa = false,
    this.isChannel = false,
    this.channelType,
    this.membersCount = 0,
    this.otherUserId,
    this.readOnly = false,
    this.canPost = true,
    this.canPin = false,
    this.disappearing,
    this.otherLastReadAt,
    this.otherLastDeliveredAt,
    this.iconUrl,
    this.members = const [],
  });

  final String title;
  final String subtitle;
  final ChatUser? avatarUser;
  final bool isGroup;
  final bool isNexa;
  final bool isChannel;
  final String? channelType;
  final int membersCount;
  final int? otherUserId;
  final bool readOnly;
  final bool canPost;

  /// Channel owner/admin, or anyone in a group DM (1:1 DMs cannot pin).
  final bool canPin;
  final int? disappearing;

  /// 1:1 DM read/delivered watermarks of the other person (ticks).
  final DateTime? otherLastReadAt;
  final DateTime? otherLastDeliveredAt;

  /// Uploaded channel / group picture.
  final String? iconUrl;

  /// People who can be @mentioned here (not me).
  final List<ChatUser> members;
}

class ChatState {
  const ChatState({
    this.messages = const [],
    this.loading = true,
    this.loadingOlder = false,
    this.hasOlder = true,
    this.info,
    this.typing = const {},
    this.streaming = const {},
    this.nexaStatus,
    this.error,
    this.pinned = const [],
    this.drafts = const [],
  });

  /// Pinned messages, newest pin first.
  final List<ChatMessage> pinned;

  /// Nexa action drafts waiting for my confirm / cancel (Nexa chat only).
  final List<NexaDraft> drafts;

  /// Oldest first.
  final List<ChatMessage> messages;
  final bool loading;
  final bool loadingOlder;
  final bool hasOlder;
  final ConvInfo? info;

  /// userId -> name of people typing right now.
  final Map<int, String> typing;

  /// Nexa reply ids still streaming in.
  final Set<int> streaming;

  /// "looking_up" while Nexa runs a lookup.
  final String? nexaStatus;
  final String? error;

  ChatState copyWith({
    List<ChatMessage>? messages,
    bool? loading,
    bool? loadingOlder,
    bool? hasOlder,
    ConvInfo? info,
    Map<int, String>? typing,
    Set<int>? streaming,
    String? nexaStatus,
    bool clearNexaStatus = false,
    String? error,
    bool clearError = false,
    List<ChatMessage>? pinned,
    List<NexaDraft>? drafts,
  }) =>
      ChatState(
        messages: messages ?? this.messages,
        loading: loading ?? this.loading,
        loadingOlder: loadingOlder ?? this.loadingOlder,
        hasOlder: hasOlder ?? this.hasOlder,
        info: info ?? this.info,
        typing: typing ?? this.typing,
        streaming: streaming ?? this.streaming,
        nexaStatus: clearNexaStatus ? null : (nexaStatus ?? this.nexaStatus),
        error: clearError ? null : (error ?? this.error),
        pinned: pinned ?? this.pinned,
        drafts: drafts ?? this.drafts,
      );
}

class ChatController extends StateNotifier<ChatState> {
  ChatController(this.ref, this.conv, {this.threadOf}) : super(const ChatState()) {
    final s = ref.read(sessionProvider);
    _cache = CacheStore('${s.tenant}:${s.userId}');
    // Blocking hides what is already loaded; unblocking brings it back from the server.
    ref.listen<BlockedState>(blockedProvider, (prev, next) {
      if (!mounted) return;
      if (prev != null && prev.users.keys.any((id) => !next.users.containsKey(id))) {
        _loadLatest();
      } else {
        state = state.copyWith();
      }
    });
    // Awaited by the send layer: must never throw.
    _initDone = _init().catchError((Object _) {});
  }

  final Ref ref;
  final ConvRef conv;
  late final Future<void> _initDone;

  /// Nothing written by a blocked person is ever kept in the state the
  /// screens read: thread, replies, quotes, pins and the typing indicator.
  @override
  set state(ChatState value) {
    final blocked = ref.read(blockedProvider).ids;
    if (blocked.isEmpty) {
      super.state = value;
      return;
    }
    final messages = hideBlockedMessages(value.messages, blocked);
    final pinned = hideBlockedMessages(value.pinned, blocked);
    final typing = value.typing.keys.any(blocked.contains)
        ? Map<int, String>.fromEntries(value.typing.entries.where((e) => !blocked.contains(e.key)))
        : value.typing;
    super.state = identical(messages, value.messages) && identical(pinned, value.pinned) && identical(typing, value.typing)
        ? value
        : value.copyWith(messages: messages, pinned: pinned, typing: typing);
  }

  /// Root message id when this controller shows a channel thread.
  final int? threadOf;

  String get _cacheKey => threadOf == null ? 'msgs.${conv.key}' : 'msgs.${conv.key}.t$threadOf';

  /// Channel main view lists thread roots only; a thread lists its replies.
  Map<String, dynamic> get _scope => threadOf != null ? {'parent_id': threadOf} : (_isDm ? const {} : const {'threads_only': 1});
  late final CacheStore _cache;
  VoidCallback? _unsub;
  StreamSubscription<bool>? _connSub;
  final Map<int, Timer> _typingTimers = {};
  Timer? _syncDebounce;
  Timer? _pinDebounce;
  DateTime _lastTypingSent = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime? _lastSync;
  int _localSeq = 0;

  ApiClient get _api => ref.read(apiProvider);
  Session get _session => ref.read(sessionProvider);
  bool get _isDm => conv.kind == ConvKind.dm;
  String get _base => _isDm ? 'chat/direct/${conv.id}' : 'chat/channels/${conv.id}';

  Future<void> _init() async {
    final cached = await _cache.read(_cacheKey);
    if (cached is List && mounted) {
      state = state.copyWith(messages: cached.map((e) => ChatMessage.fromJson(asMap(e), conv)).toList());
    }

    final rt = ref.read(realtimeProvider);
    _unsub = rt.subscribe(_isDm ? Channels.dm(_session, conv.id) : Channels.channel(_session, conv.id), _onEvent);
    // Catch up on whatever was missed while the socket was down.
    _connSub = rt.connection.listen((up) {
      if (up && !state.loading) _scheduleSync();
    });

    await Future.wait([_loadInfo(), _loadLatest(), if (threadOf == null) loadPinned()]);
  }

  // ---------------------------------------------------------------- loading

  /// "Clear chat": hides everything so far for me only, then starts empty.
  Future<void> clearHistory() async {
    await _api.post('$_base/clear');
    if (!mounted) return;
    state = state.copyWith(messages: const [], hasOlder: false, pinned: const []);
    _cache.write(_cacheKey, const []);
  }

  /// Re-read the header (after a rename or member change).
  Future<void> reloadInfo() => _loadInfo();

  Future<void> _loadInfo() async {
    try {
      final data = asMap(unwrap(await _api.get(_isDm ? 'chat/direct/${conv.id}' : 'chat/channels/${conv.id}')));
      if (!mounted) return;
      state = state.copyWith(info: _isDm ? _dmInfo(data) : _channelInfo(data));
      if (state.info?.isNexa == true) loadDrafts();
    } catch (_) {}
  }

  // ---------------------------------------------------------------- Nexa

  /// Action drafts Nexa prepared (leave request, etc.) awaiting my decision.
  Future<void> loadDrafts() async {
    try {
      final rows = asList(asMap(unwrap(await _api.get('ai/actions/pending')))['drafts']);
      if (mounted) state = state.copyWith(drafts: rows.map((r) => NexaDraft.fromJson(asMap(r))).where((d) => d.status == 'pending').toList());
    } catch (_) {}
  }

  /// Confirms or cancels a draft; returns the server's message.
  Future<String> decideDraft(NexaDraft d, {required bool confirm}) async {
    // Confirming runs the assistant's prepared action; only with consent.
    if (confirm && !await ref.read(aiConsentProvider.notifier).isAllowed()) return 'Allow the Timo assistant in Me to continue';
    try {
      final res = asMap(await _api.post('ai/actions/${d.id}/${confirm ? 'confirm' : 'cancel'}'));
      state = state.copyWith(drafts: state.drafts.where((x) => x.id != d.id).toList());
      final msg = asStr(res['message']);
      return msg.isNotEmpty ? msg : (confirm ? 'Done' : 'Cancelled');
    } on ApiException catch (e) {
      loadDrafts();
      return e.message;
    }
  }

  /// "New conversation" with Nexa: a divider, and Nexa starts fresh.
  Future<String?> newNexaTopic() async {
    try {
      final res = asMap(await _api.post('chat/nexa/new-topic'));
      _upsert(ChatMessage.fromJson(asMap(res['data']), conv));
      _persist();
      return null;
    } on ApiException catch (e) {
      return e.message;
    }
  }

  ConvInfo _dmInfo(Map<String, dynamic> d) {
    final me = _session.userId;
    final participants = asList(d['participants']).map((p) => asMap(p)).toList();
    final others = participants.where((p) => asInt(p['id']) != me).toList();
    final isGroup = asStr(d['conversation_type']) == 'group';
    final other = others.isEmpty ? null : ChatUser.fromJson(others.first);
    final isNexa = !isGroup && other?.isBot == true;
    final my = asMap(d['my_settings']);
    return ConvInfo(
      title: isNexa
          ? 'Timo'
          : (asStr(d['name']).isNotEmpty ? asStr(d['name']) : others.map((o) => asStr(o['name'])).take(3).join(', ')),
      subtitle: isNexa ? 'AI assistant' : (isGroup ? '${participants.length} members' : ''),
      avatarUser: isGroup ? null : other,
      isGroup: isGroup,
      isNexa: isNexa,
      membersCount: participants.length,
      members: others.where((p) => p['has_left'] != true).map(ChatUser.fromJson).where((u) => !u.isBot).toList(),
      otherUserId: isGroup ? null : other?.id,
      canPost: my['left_at'] == null,
      canPin: my['left_at'] == null,
      disappearing: d['disappearing_messages_duration'] == null ? null : asInt(d['disappearing_messages_duration']),
      iconUrl: asStr(d['icon_url']).isEmpty ? null : asStr(d['icon_url']),
      otherLastReadAt: isGroup || others.isEmpty ? null : DateTime.tryParse(asStr(others.first['last_read_at']))?.toLocal(),
      otherLastDeliveredAt: isGroup || others.isEmpty ? null : DateTime.tryParse(asStr(others.first['last_delivered_at']))?.toLocal(),
    );
  }

  ConvInfo _channelInfo(Map<String, dynamic> c) {
    final role = asStr(asMap(c['my_settings'])['role']);
    final readOnly = c['is_read_only'] == true;
    final members = asList(c['members']).map((m) => ChatUser.fromJson(asMap(m))).toList();
    // `show` loads members but not members_count.
    final count = c['members_count'] == null ? members.length : asInt(c['members_count']);
    return ConvInfo(
      title: asStr(c['name']),
      subtitle: '$count members',
      isChannel: true,
      channelType: asStr(c['type']),
      membersCount: count,
      members: members.where((u) => u.id != _session.userId && !u.isBot).toList(),
      readOnly: readOnly,
      canPost: !readOnly || role == 'owner' || role == 'admin',
      canPin: role == 'owner' || role == 'admin',
      disappearing: c['disappearing_messages_duration'] == null ? null : asInt(c['disappearing_messages_duration']),
      iconUrl: asStr(c['icon_url']).isEmpty ? null : asStr(c['icon_url']),
    );
  }

  /// Older servers ignore the cursor params and answer page 1 (oldest
  /// first); then we page backwards from the last page instead.
  int? _legacyPage;

  Future<void> _loadLatest() async {
    try {
      var res = asMap(await _api.get('$_base/messages', query: {..._scope, 'latest': 1, 'limit': 40}));
      var meta = asMap(res['meta']);
      if (meta['mode'] == null && asInt(meta['last_page']) > 1) {
        _legacyPage = asInt(meta['last_page']);
        res = asMap(await _api.get('$_base/messages', query: {..._scope, 'page': _legacyPage, 'per_page': 50}));
        meta = {'has_more': _legacyPage! > 1};
      } else if (meta['mode'] == null) {
        _legacyPage = 1;
        meta = {'has_more': false};
      }
      final fresh = asList(res['data']).map((e) => ChatMessage.fromJson(asMap(e), conv)).toList();
      _lastSync = DateTime.now().toUtc();
      if (!mounted) return;
      // Keep unsent local messages at the bottom.
      final pending = state.messages.where((m) => m.isLocal).toList();
      state = state.copyWith(messages: [...fresh, ...pending], loading: false, hasOlder: meta['has_more'] == true, clearError: true);
      _persist();
      _markRead();
    } catch (e) {
      if (mounted) state = state.copyWith(loading: false, error: '$e');
    }
  }

  Future<void> loadOlder() async {
    if (state.loadingOlder || !state.hasOlder) return;
    final oldest = state.messages.where((m) => !m.isLocal).firstOrNull;
    if (oldest == null) return;
    state = state.copyWith(loadingOlder: true);
    try {
      if (_legacyPage != null) {
        final page = _legacyPage! - 1;
        if (page < 1) {
          state = state.copyWith(loadingOlder: false, hasOlder: false);
          return;
        }
        final res = asMap(await _api.get('$_base/messages', query: {..._scope, 'page': page, 'per_page': 50}));
        final seen = state.messages.map((m) => m.id).toSet();
        final older = asList(res['data']).map((e) => ChatMessage.fromJson(asMap(e), conv)).where((m) => !seen.contains(m.id)).toList();
        _legacyPage = page;
        if (mounted) state = state.copyWith(messages: [...older, ...state.messages], loadingOlder: false, hasOlder: page > 1);
        return;
      }
      final res = asMap(await _api.get('$_base/messages', query: {..._scope, 'before_id': oldest.id, 'limit': 40, 'no_mark_read': 1}));
      final older = asList(res['data']).map((e) => ChatMessage.fromJson(asMap(e), conv)).toList();
      if (!mounted) return;
      state = state.copyWith(
        messages: [...older, ...state.messages],
        loadingOlder: false,
        hasOlder: asMap(res['meta'])['has_more'] == true,
      );
    } catch (_) {
      if (mounted) state = state.copyWith(loadingOlder: false);
    }
  }

  void _scheduleSync() {
    _syncDebounce?.cancel();
    _syncDebounce = Timer(const Duration(milliseconds: 250), _sync);
  }

  /// New messages after the newest we have, plus edits/deletes since last sync.
  Future<void> _sync() async {
    final newest = state.messages.lastWhere((m) => !m.isLocal, orElse: () => ChatMessage(
          id: 0, conv: conv, user: const ChatUser(id: 0, name: ''), content: '', type: 'text', createdAt: DateTime(2000)));
    try {
      final since = _lastSync;
      _lastSync = DateTime.now().toUtc();
      final newer = asList(asMap(await _api.get('$_base/messages', query: {..._scope, 'after_id': newest.id, 'limit': 100}))['data'])
          .map((e) => ChatMessage.fromJson(asMap(e), conv))
          .toList();
      for (final m in newer) {
        _upsert(m);
      }
      if (since != null) {
        final changed = asList(asMap(await _api.get('$_base/messages', query: {..._scope, 
          'updated_since': since.subtract(const Duration(seconds: 2)).toIso8601String(),
          'limit': 100,
          'no_mark_read': 1,
        }))['data'])
            .map((e) => ChatMessage.fromJson(asMap(e), conv));
        for (final m in changed) {
          if (state.messages.any((x) => x.id == m.id)) _upsert(m);
        }
      }
      _persist();
      if (newer.isNotEmpty) _markRead();
    } catch (_) {}
  }

  // ---------------------------------------------------------------- realtime

  void _onEvent(String event, Map<String, dynamic> d) {
    switch (event) {
      case 'dm.sent':
        final m = asMap(d['message']);
        if (m.isNotEmpty) {
          _upsert(ChatMessage.fromJson(m, conv));
          _clearTyping(asInt(asMap(m['user'])['id']));
          _persist();
          _markRead();
        }
      case 'dm.edited':
        final m = asMap(d['message']);
        if (m.isNotEmpty) _upsert(ChatMessage.fromJson(m, conv));
      case 'dm.deleted':
      case 'message.deleted':
        _markDeleted(asInt(d['message_id']));
      case 'message.sent':
        // A thread reply is not in the main list; bump its root's count.
        final parent = asMap(d['message'])['parent_message_id'];
        if (parent != null && threadOf == null) {
          _patchMessage(asInt(parent), (m) => m.repliesCount++);
        } else {
          _scheduleSync();
        }
      case 'reaction.added':
      case 'reaction.removed':
      case 'dm.reaction.added':
      case 'dm.reaction.removed':
        _onReaction(event, d);
      case 'message.edited':
        // Channel payloads are not the full resource; re-read from the API.
        _scheduleSync();
      case 'message.pinned':
      case 'message.unpinned':
      case 'dm.pinned':
      case 'dm.unpinned':
        _pinDebounce?.cancel();
        _pinDebounce = Timer(const Duration(milliseconds: 300), loadPinned);
        _scheduleSync();
      case 'poll.voted':
        // Votes do not touch the message row, so updated_since misses them.
        _patchPoll(asInt(d['poll_id']), (p) => p.applyCounts(d, myId: _session.userId));
      case 'poll.closed':
        final p = asMap(d['poll']);
        _patchPoll(asInt(p['id']), (x) => x.applyCounts({...p, 'is_closed': true}, myId: _session.userId));
      case 'user.typing':
        final u = asMap(d['user']);
        final id = u.isNotEmpty ? asInt(u['id']) : asInt(d['user_id']);
        final name = u.isNotEmpty ? asStr(u['name']) : asStr(d['user_name']);
        if (id != _session.userId && !ref.read(blockedProvider).has(id)) _setTyping(id, name);
      case 'dm.read':
        final at = DateTime.tryParse(asStr(d['read_at']))?.toLocal() ?? DateTime.now();
        if (asInt(d['user_id']) != _session.userId) _applyTicks(readAt: at);
      case 'dm.delivered':
        final at = DateTime.tryParse(asStr(d['delivered_at']))?.toLocal() ?? DateTime.now();
        if (asInt(d['user_id']) != _session.userId) _applyTicks(deliveredAt: at);
      case 'nexa.status' || 'nexa.stream' || 'nexa.done' when !_ownsNexaEvent(d):
        break;
      case 'nexa.status':
        state = state.copyWith(nexaStatus: asStr(d['status']), streaming: {...state.streaming, asInt(d['message_id'])});
      case 'nexa.stream':
        final id = asInt(d['message_id']);
        _patchMessage(id, (m) => m.content = asStr(d['content']));
        state = state.copyWith(streaming: {...state.streaming, id}, clearNexaStatus: true);
      case 'nexa.done':
        final id = asInt(d['message_id']);
        final notice = asMap(d['notice']);
        _patchMessage(id, (m) {
          m.content = asStr(d['content']);
          if (notice.isNotEmpty) m.noticeCode = asInt(notice['code']);
        });
        state = state.copyWith(streaming: {...state.streaming}..remove(id), clearNexaStatus: true);
        _persist();
        // Nexa prepared something to confirm (leave request, ...).
        if (asList(d['drafts']).isNotEmpty) loadDrafts();
      case 'conversation.updated' || 'channel.updated':
        // Rename / new picture: refresh the header.
        _loadInfo();
      case 'channel.member_removed':
      case 'conversation.member_removed':
        if (asInt(d['user_id']) == _session.userId) {
          state = state.copyWith(info: state.info == null ? null : _withCanPost(state.info!, false));
        }
    }
  }

  /// Channel Nexa answers in a thread belong to that thread's view only.
  /// Older servers send no parent id; then every view takes the event.
  bool _ownsNexaEvent(Map<String, dynamic> d) {
    if (!d.containsKey('parent_message_id') || conv.kind == ConvKind.dm) return true;
    final p = d['parent_message_id'];
    return threadOf == null ? p == null : (p != null && asInt(p) == threadOf);
  }

  ConvInfo _withCanPost(ConvInfo i, bool v) => ConvInfo(
        title: i.title,
        subtitle: i.subtitle,
        avatarUser: i.avatarUser,
        isGroup: i.isGroup,
        isNexa: i.isNexa,
        isChannel: i.isChannel,
        channelType: i.channelType,
        membersCount: i.membersCount,
        otherUserId: i.otherUserId,
        readOnly: i.readOnly,
        canPost: v,
        canPin: v && i.canPin,
        disappearing: i.disappearing,
        iconUrl: i.iconUrl,
        members: i.members,
      );

  void _upsert(ChatMessage m) {
    final list = [...state.messages];
    var idx = list.indexWhere((x) => x.id == m.id);
    if (idx < 0 && m.clientId != null) idx = list.indexWhere((x) => x.clientId == m.clientId);
    // Our own message echoed back before its files finished uploading:
    // keep the local bubble (it shows progress); _deliver swaps it after.
    if (idx >= 0 && list[idx].isLocal && list[idx].uploading) return;
    if (idx >= 0) {
      list[idx] = m;
    } else {
      // Insert in time order before any still-sending local messages.
      final firstLocal = list.indexWhere((x) => x.isLocal);
      list.insert(firstLocal < 0 ? list.length : firstLocal, m);
    }
    if (mounted) state = state.copyWith(messages: list);
  }

  void _patchMessage(int id, void Function(ChatMessage) fn) {
    final idx = state.messages.indexWhere((m) => m.id == id);
    if (idx < 0) {
      _scheduleSync();
      return;
    }
    fn(state.messages[idx]);
    state = state.copyWith(messages: [...state.messages]);
  }

  void _markDeleted(int id) => _patchMessage(id, (m) {
        m.isDeleted = true;
        m.content = '';
        m.attachments = const [];
      });

  void _applyTicks({DateTime? readAt, DateTime? deliveredAt}) {
    var changed = false;
    for (final m in state.messages) {
      if (m.user.id != _session.userId || m.isLocal) continue;
      if (readAt != null && !m.createdAt.isAfter(readAt) && m.deliveryStatus != 'read') {
        m.deliveryStatus = 'read';
        changed = true;
      } else if (deliveredAt != null && !m.createdAt.isAfter(deliveredAt) && m.deliveryStatus == 'sent') {
        m.deliveryStatus = 'delivered';
        changed = true;
      }
    }
    if (changed) state = state.copyWith(messages: [...state.messages]);
  }

  void _setTyping(int userId, String name) {
    _typingTimers[userId]?.cancel();
    _typingTimers[userId] = Timer(const Duration(seconds: 5), () => _clearTyping(userId));
    state = state.copyWith(typing: {...state.typing, userId: name});
  }

  void _clearTyping(int userId) {
    _typingTimers.remove(userId)?.cancel();
    if (state.typing.containsKey(userId) && mounted) {
      state = state.copyWith(typing: {...state.typing}..remove(userId));
    }
  }

  // ---------------------------------------------------------------- actions

  String _clientId() {
    // nextInt's max must stay below 2^31: on web `1 << 32` is 0 (JS bitwise)
    // and threw a RangeError before the message was ever sent.
    final r = Random.secure();
    return 'm-${DateTime.now().microsecondsSinceEpoch}-${r.nextInt(1 << 30).toRadixString(36)}${r.nextInt(1 << 30).toRadixString(36)}';
  }

  /// Optimistic send: the bubble appears at once with a clock, and turns
  /// into ✓ when the server answers. Retrying reuses the same client id, so
  /// a request that did reach the server is not duplicated.
  Future<void> send(String text, {ChatMessage? replyTo}) async {
    final body = text.trim();
    if (body.isEmpty || await _cannotSendHere()) return;
    if (!await _mayReachAssistant(body, replyTo)) return;
    final me = _session;
    final local = ChatMessage(
      id: -(++_localSeq),
      conv: conv,
      user: ChatUser(id: me.userId, name: me.userName, email: me.email),
      content: body,
      type: 'text',
      createdAt: DateTime.now(),
      clientId: _clientId(),
      parentId: replyTo?.id ?? threadOf,
      parentPreview: replyTo?.content,
      parentAuthor: replyTo?.user.name,
      sendState: SendState.sending,
    );
    state = state.copyWith(messages: [...state.messages, local]);
    await _deliver(local);
  }

  Future<void> retry(ChatMessage m) async {
    if (await _cannotSendHere() || !await _mayReachAssistant(m.content, null)) return;
    m.sendState = SendState.sending;
    state = state.copyWith(messages: [...state.messages]);
    await _deliver(m);
  }

  /// Photos, videos, files or a voice note as one message. The message is
  /// created first (the server needs one to attach to), then each file goes
  /// up with progress shown on the local bubble.
  Future<void> sendMedia(List<PickedMedia> files, {String caption = '', ChatMessage? replyTo}) async {
    if (files.isEmpty || await _cannotSendHere()) return;
    if (!await _mayReachAssistant(caption, replyTo)) return;
    final me = _session;
    final text = caption.trim();
    final local = ChatMessage(
      id: -(++_localSeq),
      conv: conv,
      user: ChatUser(id: me.userId, name: me.userName, email: me.email),
      content: text.isEmpty ? kAttachmentPlaceholder : text,
      type: files.first.type,
      createdAt: DateTime.now(),
      clientId: _clientId(),
      parentId: replyTo?.id ?? threadOf,
      parentPreview: replyTo?.content,
      parentAuthor: replyTo?.user.name,
      sendState: SendState.sending,
      uploads: files.map(PendingUpload.new).toList(),
    );
    state = state.copyWith(messages: [...state.messages, local]);
    await _deliver(local);
  }

  /// What kind of DM this is: the loaded header, else the inbox row.
  ({bool isNexa, bool group, int? other})? _dmKind() {
    final i = state.info;
    if (i != null) return (isNexa: i.isNexa, group: i.isGroup, other: i.otherUserId);
    final row = ref.read(inboxProvider).items.where((x) => x.ref == conv).firstOrNull;
    return row == null ? null : (isNexa: row.isNexa, group: row.isGroup, other: row.otherUserId);
  }

  /// True once the kind of this chat is known (retries the header once).
  /// Channels need no header for the checks below.
  Future<bool> _knowsChat() async {
    if (!_isDm || _dmKind() != null) return true;
    await _initDone;
    if (_dmKind() == null) await _loadInfo();
    return _dmKind() != null;
  }

  /// Nothing may be sent into a 1:1 chat with someone I blocked. When the
  /// chat cannot be identified, nothing is sent either.
  Future<bool> _cannotSendHere() async {
    try {
      await ref.read(blockedProvider.notifier).ready;
    } catch (_) {}
    if (!_isDm) return false;
    if (!await _knowsChat()) return true;
    final k = _dmKind()!;
    return !k.group && ref.read(blockedProvider).has(k.other);
  }

  /// Whether [text] (or a reply to a Timo message) goes to the Timo assistant: its own
  /// chat, or an @nexa / @timo mention. Null when the chat cannot be
  /// identified (header did not load): the caller must send nothing.
  Future<bool?> targetsAssistant(String text, {ChatMessage? replyTo}) async {
    if (mentionsAssistant(text) || replyTo?.isBot == true) return true;
    if (!_isDm) return false;
    if (!await _knowsChat()) return null;
    return _dmKind()!.isNexa;
  }

  /// Lowest send layer: every path into the assistant passes here, so
  /// without consent no request is made, whatever the screen did.
  Future<bool> _mayReachAssistant(String text, ChatMessage? replyTo) async {
    final t = await targetsAssistant(text, replyTo: replyTo);
    if (t == null) return false;
    if (!t) return true;
    return ref.read(aiConsentProvider.notifier).isAllowed();
  }

  String get _attachBase => _isDm ? 'chat/direct/messages' : 'chat/messages';

  Future<void> _uploadAll(ChatMessage local, ChatMessage saved) async {
    for (final u in local.uploads) {
      if (u.result != null) continue;
      var shown = 0.0;
      final res = asMap(await _api.upload(
        '$_attachBase/${saved.id}/attachments',
        bytes: u.media.bytes,
        filename: u.media.name,
        mime: u.media.mime,
        fields: {'duration_seconds': u.media.durationSeconds, 'width': u.media.width, 'height': u.media.height},
        onProgress: (p) {
          u.progress = p;
          // Repaint every 3% instead of on every chunk.
          if (p - shown >= 0.03 || p >= 1) {
            shown = p;
            if (mounted) state = state.copyWith(messages: [...state.messages]);
          }
        },
      ));
      u.result = Attachment.fromJson(asMap(res['data']));
    }
    saved.attachments = [...saved.attachments, ...local.uploads.map((u) => u.result!).where((a) => !saved.attachments.any((x) => x.id == a.id))];
  }

  Future<void> _deliver(ChatMessage local) async {
    try {
      final saved = local.posted ??= ChatMessage.fromJson(
          asMap(asMap(await _api.post('$_base/messages', body: {
            'content': local.content,
            'client_message_id': local.clientId,
            if (local.parentId != null) 'parent_message_id': local.parentId,
          }))['data']),
          conv);
      if (local.uploads.isNotEmpty) await _uploadAll(local, saved);
      final list = [...state.messages];
      final idx = list.indexWhere((m) => m.clientId == local.clientId);
      // A realtime echo may already have inserted the server copy.
      final dup = list.indexWhere((m) => m.id == saved.id);
      if (dup >= 0 && dup != idx) list.removeAt(dup);
      final at = list.indexWhere((m) => m.clientId == local.clientId);
      if (at >= 0) {
        list[at] = saved..deliveryStatus ??= 'sent';
      } else {
        list.add(saved);
      }
      if (mounted) state = state.copyWith(messages: list);
      _persist();
    } catch (e) {
      local.sendState = SendState.failed;
      if (mounted) state = state.copyWith(messages: [...state.messages]);
    }
  }

  /// Throttled to one request per 3s while the user types.
  void typing() {
    final now = DateTime.now();
    if (now.difference(_lastTypingSent) < const Duration(seconds: 3)) return;
    _lastTypingSent = now;
    _api.post('$_base/typing').catchError((_) => null);
  }

  Future<void> _markRead() async {
    if (_isDm) return; // opening the DM message list already marks it read
    final last = state.messages.lastWhere((m) => !m.isLocal && m.user.id != _session.userId, orElse: () => ChatMessage(
          id: 0, conv: conv, user: const ChatUser(id: 0, name: ''), content: '', type: 'text', createdAt: DateTime(2000)));
    if (last.id <= 0) return;
    try {
      await _api.post('chat/messages/${last.id}/read');
    } catch (_) {}
  }

  /// Toggles my reaction right away (same emoji again removes it, another
  /// emoji replaces it); reverts if the server refuses. Reactions do not
  /// change the message's updated_at, so delta sync would never pick them up.
  Future<void> react(ChatMessage m, String emoji) async {
    if (m.isLocal) return;
    final me = _session.userId;
    final before = m.reactions;
    final had = before.any((r) => r.emoji == emoji && r.userIds.contains(me));
    _patchMessage(m.id, (x) => x.reactions = Reaction.apply(x.reactions, emoji: emoji, userId: me, name: _session.userName, add: !had));
    final path = _isDm ? 'chat/direct/messages/${m.id}/reactions' : 'chat/messages/${m.id}/reactions';
    try {
      await _api.post(path, body: {'emoji': emoji});
      _persist();
    } catch (_) {
      _patchMessage(m.id, (x) => x.reactions = before);
    }
  }

  /// Someone (maybe me, echoed back) reacted. Channel events carry the full
  /// grouped list; DM events carry just the one change.
  void _onReaction(String event, Map<String, dynamic> d) {
    final id = asInt(d['message_id']);
    if (!state.messages.any((m) => m.id == id)) return;
    if (d['reactions'] is List) {
      _patchMessage(id, (m) => m.reactions = Reaction.listFromJson(d['reactions']));
    } else {
      final r = asMap(d['reaction']);
      final emoji = asStr(d['emoji']).isNotEmpty ? asStr(d['emoji']) : asStr(r['emoji']);
      final userId = asInt(d['user_id']) != 0 ? asInt(d['user_id']) : asInt(asMap(r['user'])['id']);
      if (emoji.isEmpty || userId == 0) return _scheduleSync();
      final name = asStr(d['user_name']).isNotEmpty ? asStr(d['user_name']) : null;
      _patchMessage(id, (m) => m.reactions = Reaction.apply(m.reactions, emoji: emoji, userId: userId, name: name, add: event.endsWith('added')));
    }
    _persist();
  }

  Future<void> deleteForEveryone(ChatMessage m) async {
    _markDeleted(m.id);
    try {
      await _api.delete(_isDm ? 'chat/direct/messages/${m.id}' : 'chat/messages/${m.id}');
    } catch (_) {
      _scheduleSync();
    }
  }

  Future<void> deleteForMe(ChatMessage m) async {
    state = state.copyWith(messages: state.messages.where((x) => x.id != m.id).toList());
    if (m.isLocal) return;
    try {
      await _api.post(_isDm ? 'chat/direct/messages/${m.id}/hide' : 'chat/messages/${m.id}/hide');
      _persist();
    } catch (_) {}
  }

  Future<void> edit(ChatMessage m, String text) async {
    final old = m.content;
    _patchMessage(m.id, (x) {
      x.content = text;
      x.isEdited = true;
    });
    try {
      await _api.put(_isDm ? 'chat/direct/messages/${m.id}' : 'chat/messages/${m.id}', body: {'content': text});
    } catch (_) {
      _patchMessage(m.id, (x) => x.content = old);
    }
  }

  Future<void> toggleStar(ChatMessage m) async {
    final path = _isDm ? 'chat/direct/messages/${m.id}/star' : 'chat/messages/${m.id}/star';
    final next = !m.isStarred;
    _patchMessage(m.id, (x) => x.isStarred = next);
    try {
      next ? await _api.post(path) : await _api.delete(path);
    } catch (_) {
      _patchMessage(m.id, (x) => x.isStarred = !next);
    }
  }

  // ---------------------------------------------------------------- pins

  Future<void> loadPinned() async {
    try {
      final rows = asList(unwrap(await _api.get('$_base/pinned')));
      if (mounted) state = state.copyWith(pinned: rows.map((e) => ChatMessage.fromJson(asMap(e), conv)).toList());
    } catch (_) {}
  }

  /// Returns an error message, or null when done. Applied at once.
  Future<String?> togglePin(ChatMessage m) async {
    final next = !m.isPinned;
    final before = state.pinned;
    _patchMessage(m.id, (x) => x.isPinned = next);
    state = state.copyWith(pinned: next ? [m, ...before.where((x) => x.id != m.id)] : before.where((x) => x.id != m.id).toList());
    final path = _isDm ? 'chat/direct/messages/${m.id}/pin' : 'chat/messages/${m.id}/pin';
    try {
      next ? await _api.post(path) : await _api.delete(path);
      return null;
    } on ApiException catch (e) {
      _patchMessage(m.id, (x) => x.isPinned = !next);
      if (mounted) state = state.copyWith(pinned: before);
      return e.message;
    }
  }

  /// Loads older pages until [id] is in the list (for jumping to a pinned
  /// message). False when it cannot be found.
  Future<bool> ensureLoaded(int id) async {
    for (var i = 0; i < 15; i++) {
      if (state.messages.any((m) => m.id == id)) return true;
      if (!state.hasOlder) return false;
      final before = state.messages.length;
      await loadOlder();
      if (state.messages.length == before) return false;
    }
    return state.messages.any((m) => m.id == id);
  }

  // ---------------------------------------------------------------- forward

  /// Forwards to chats of the same kind (the server forwards channel
  /// messages to channels and DMs to DMs). Returns how many it reached.
  Future<int> forward(ChatMessage m, List<int> targetIds) async {
    final res = asMap(await _api.post(
      _isDm ? 'chat/direct/messages/${m.id}/forward' : 'chat/messages/${m.id}/forward',
      body: {_isDm ? 'target_conversation_ids' : 'target_channel_ids': targetIds},
    ));
    final data = asMap(res['data']);
    return data['forwarded_count'] == null ? targetIds.length : asInt(data['forwarded_count']);
  }

  // ---------------------------------------------------------------- polls

  /// Returns an error message, or null when the poll was posted.
  Future<String?> createPoll({
    required String question,
    required List<String> options,
    bool multiple = false,
    bool anonymous = false,
    int? closesInHours,
  }) async {
    try {
      final res = asMap(await _api.post('$_base/polls', body: {
        'question': question,
        'options': options,
        'allow_multiple_answers': multiple,
        'is_anonymous': anonymous,
        'closes_in_hours': ?closesInHours,
        'client_message_id': _clientId(),
      }));
      final msg = asMap(asMap(res['data'])['message']);
      if (msg.isNotEmpty) _upsert(ChatMessage.fromJson(msg, conv)..deliveryStatus ??= 'sent');
      _persist();
      return null;
    } on ApiException catch (e) {
      return e.message;
    }
  }

  void _patchPoll(int pollId, void Function(Poll) fn) {
    final m = state.messages.where((m) => m.poll?.id == pollId).firstOrNull;
    if (m == null) return;
    fn(m.poll!);
    state = state.copyWith(messages: [...state.messages]);
    _persist();
  }

  /// Sets my choice to [optionIds] (empty = take my vote back). Applied at
  /// once, then replaced by the server's counts.
  Future<void> vote(ChatMessage m, Set<int> optionIds) async {
    final p = m.poll;
    if (p == null || p.isClosed) return;
    final before = p.toJson();
    _patchPoll(p.id, (x) {
      for (final o in x.options) {
        final now = optionIds.contains(o.id);
        if (now != o.mine) o.votes += now ? 1 : -1;
        o.mine = now;
      }
    });
    try {
      if (optionIds.isEmpty) {
        await _api.delete('chat/polls/${p.id}/vote');
      } else {
        final res = asMap(await _api.post('chat/polls/${p.id}/vote', body: {'option_ids': optionIds.toList()}));
        _replacePoll(m, Poll.fromJson(asMap(res['data'])));
      }
    } catch (_) {
      _replacePoll(m, Poll.fromJson(before));
    }
  }

  Future<String?> closePoll(ChatMessage m) async {
    final p = m.poll;
    if (p == null) return null;
    try {
      await _api.post('chat/polls/${p.id}/close');
      _patchPoll(p.id, (x) => x.closed = true);
      return null;
    } on ApiException catch (e) {
      return e.message;
    }
  }

  void _replacePoll(ChatMessage m, Poll p) {
    m.poll = p;
    if (mounted) state = state.copyWith(messages: [...state.messages]);
    _persist();
  }

  void _persist() {
    final keep = state.messages.where((m) => !m.isLocal).toList();
    final tail = keep.length > 60 ? keep.sublist(keep.length - 60) : keep;
    _cache.write(_cacheKey, tail.map((m) => m.toJson()).toList());
  }

  @override
  void dispose() {
    _unsub?.call();
    _connSub?.cancel();
    _syncDebounce?.cancel();
    _pinDebounce?.cancel();
    for (final t in _typingTimers.values) {
      t.cancel();
    }
    super.dispose();
  }
}

final chatProvider = StateNotifierProvider.autoDispose.family<ChatController, ChatState, ConvRef>((ref, conv) {
  return ChatController(ref, conv);
});

/// A channel thread: (channel, root message id).
final threadProvider = StateNotifierProvider.autoDispose.family<ChatController, ChatState, (ConvRef, int)>((ref, key) {
  return ChatController(ref, key.$1, threadOf: key.$2);
});
