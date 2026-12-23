import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/api/json.dart';
import '../../core/auth/auth_state.dart';
import '../../core/cache/cache_store.dart';
import '../../core/realtime/reverb_client.dart';
import '../../core/notify/in_app_notice.dart';
import '../../core/safety/blocked_users.dart';
import '../chat/models.dart';
import '../chat/widgets/pinned.dart' show messagePreview;

/// Conversation currently on screen (its new messages are not counted unread).
final activeConvProvider = StateProvider<ConvRef?>((ref) => null);

enum InboxFilter { all, unread, groups, channels, favorites }

class InboxState {
  const InboxState({
    this.items = const [],
    this.loading = true,
    this.loadingMore = false,
    this.hasMore = false,
    this.error,
    this.totalUnread = 0,
  });

  final List<InboxItem> items;
  final bool loading;
  final bool loadingMore;
  final bool hasMore;
  final String? error;
  final int totalUnread;

  InboxState copyWith({List<InboxItem>? items, bool? loading, bool? loadingMore, bool? hasMore, String? error, bool clearError = false, int? totalUnread}) =>
      InboxState(
        items: items ?? this.items,
        loading: loading ?? this.loading,
        loadingMore: loadingMore ?? this.loadingMore,
        hasMore: hasMore ?? this.hasMore,
        error: clearError ? null : (error ?? this.error),
        totalUnread: totalUnread ?? this.totalUnread,
      );
}

class InboxController extends StateNotifier<InboxState> with WidgetsBindingObserver {
  InboxController(this.ref, {required this.archived}) : super(const InboxState()) {
    final s = ref.read(sessionProvider);
    _cache = CacheStore('${s.tenant}:${s.userId}');
    _init();
  }

  final Ref ref;
  final bool archived;
  late final CacheStore _cache;
  int _page = 1;
  VoidCallback? _unsub;
  StreamSubscription<bool>? _connSub;
  int _refreshSeq = 0;

  /// Back in the foreground: events may have been missed while suspended.
  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) refresh();
  }

  String get _cacheKey => archived ? 'inbox.archived' : 'inbox';
  int get _me => ref.read(sessionProvider).userId;

  Future<void> _init() async {
    final cached = await _cache.read(_cacheKey);
    if (cached is List && mounted && state.items.isEmpty) {
      state = state.copyWith(items: _parse(cached), loading: true);
    }
    if (!archived) {
      final s = ref.read(sessionProvider);
      final rt = ref.read(realtimeProvider);
      _unsub = rt.subscribe(Channels.inbox(s), _onEvent);
      // Socket came back after a drop: pull what the events missed so the
      // list previews catch up with the real latest messages.
      _connSub = rt.connection.listen((up) {
        if (up && mounted) refresh();
      });
      WidgetsBinding.instance.addObserver(this);
    }
    await refresh();
  }

  List<InboxItem> _parse(List raw) => raw.map((e) => InboxItem.fromJson(asMap(e), _me)).whereType<InboxItem>().toList();

  /// Servers without the mobile chat API (no `chat/inbox` yet): build the
  /// same row shape from the older DM and channel lists.
  Future<List<dynamic>> _legacyInbox() async {
    final api = ref.read(apiProvider);
    final dms = asList(asMap(await api.get('chat/direct'))['data']);
    final channels = asList(asMap(await api.get('chat/channels'))['data']);
    final rows = [
      for (final d in dms) {'kind': 'dm', 'activity_at': asMap(d)['updated_at'], 'conversation': d},
      for (final c in channels) {'kind': 'channel', 'activity_at': asMap(c)['updated_at'], 'channel': c},
    ];
    rows.sort((a, b) => asStr(b['activity_at']).compareTo(asStr(a['activity_at'])));
    return rows;
  }

  Future<void> refresh() async {
    if (_legacy) {
      await _refreshLegacy();
      return;
    }
    final seq = ++_refreshSeq;
    try {
      final res = await ref.read(apiProvider).get('chat/inbox', query: {'page': 1, 'limit': 30, if (archived) 'archived': 1});
      // A newer refresh started meanwhile: this answer is already stale.
      if (seq != _refreshSeq) return;
      final data = asList(asMap(res)['data']);
      final meta = asMap(asMap(res)['meta']);
      _page = 1;
      if (!mounted) return;
      state = state.copyWith(
        items: _parse(data),
        loading: false,
        hasMore: meta['has_more'] == true,
        totalUnread: meta['total_unread'] == null ? state.totalUnread : asInt(meta['total_unread']),
        clearError: true,
      );
      await _cache.write(_cacheKey, data);
    } on ApiException catch (e) {
      if (e.statusCode == 404 && !archived) {
        _legacy = true;
        await _refreshLegacy();
      } else if (mounted) {
        state = state.copyWith(loading: false, error: '$e');
      }
    } catch (e) {
      if (mounted) state = state.copyWith(loading: false, error: '$e');
    }
  }

  bool _legacy = false;

  Future<void> _refreshLegacy() async {
    try {
      final rows = await _legacyInbox();
      final items = _parse(rows);
      if (!mounted) return;
      state = state.copyWith(
        items: items,
        loading: false,
        hasMore: false,
        totalUnread: items.fold<int>(0, (a, i) => a + i.unread),
        clearError: true,
      );
      await _cache.write(_cacheKey, rows);
    } catch (e) {
      if (mounted) state = state.copyWith(loading: false, error: '$e');
    }
  }

  Future<void> loadMore() async {
    if (state.loadingMore || !state.hasMore) return;
    state = state.copyWith(loadingMore: true);
    try {
      final res = await ref.read(apiProvider).get('chat/inbox', query: {'page': _page + 1, 'limit': 30, if (archived) 'archived': 1});
      final more = _parse(asList(asMap(res)['data']));
      _page++;
      final seen = state.items.map((i) => i.ref).toSet();
      state = state.copyWith(
        items: [...state.items, ...more.where((i) => !seen.contains(i.ref))],
        loadingMore: false,
        hasMore: asMap(asMap(res)['meta'])['has_more'] == true,
      );
    } catch (_) {
      state = state.copyWith(loadingMore: false);
    }
  }

  void _onEvent(String event, Map<String, dynamic> data) {
    switch (event) {
      case 'inbox.message':
        _onMessage(data);
      case 'conversation.created':
      case 'channel.member_added':
      case 'channel.member_removed':
      case 'conversation.member_removed':
      case 'conversation.member_left':
        refresh();
      case 'conversation.settings_changed':
        final ref0 = _refFrom(data);
        final s = asMap(data['settings']);
        _patch(ref0, (i) {
          i.pinned = s['pinned_at'] != null;
          i.archived = s['is_archived'] == true;
          i.markedUnread = s['marked_unread'] == true;
          i.muted = s['is_muted'] == true;
        });
        if (ref0 != null && state.items.any((i) => i.ref == ref0 && i.archived != archived)) refresh();
    }
  }

  ConvRef? _refFrom(Map<String, dynamic> d) {
    final kind = asStr(d['kind']);
    if (kind == 'dm') return ConvRef(ConvKind.dm, asInt(d['conversation_id']));
    if (kind == 'channel') return ConvRef(ConvKind.channel, asInt(d['channel_id'] ?? d['conversation_id']));
    return null;
  }

  void _onMessage(Map<String, dynamic> data) {
    final r = _refFrom(data);
    if (r == null) return;
    final idx = state.items.indexWhere((i) => i.ref == r);
    if (idx < 0) {
      // A chat we do not have yet (new DM, unarchived): reload the list.
      refresh();
      return;
    }

    final item = state.items[idx];
    final msgJson = asMap(data['message']);
    if (msgJson.isNotEmpty) {
      // Events can arrive out of order; never replace a newer preview with an older one.
      final incoming = ChatMessage.fromJson(msgJson, r);
      final cur = item.lastMessage;
      if (cur == null || cur.id <= 0 || incoming.id >= cur.id) item.lastMessage = incoming;
    }
    item.activityAt = DateTime.now();
    final fromMe = item.lastMessage?.user.id == _me;
    final open = ref.read(activeConvProvider) == r;
    final last = item.lastMessage;
    // Messages from a blocked person do not count as unread and raise no notice.
    final blockedSender = last != null && !last.isBot && ref.read(blockedProvider).has(last.user.id);
    if (!fromMe && !open && !blockedSender) item.unread++;

    final list = [...state.items]..removeAt(idx);
    // Pinned chats stay on top; the bumped chat goes right below them.
    final firstUnpinned = list.indexWhere((i) => !i.pinned);
    list.insert(item.pinned ? 0 : (firstUnpinned < 0 ? list.length : firstUnpinned), item);
    state = state.copyWith(items: list, totalUnread: !fromMe && !open && !blockedSender ? state.totalUnread + 1 : state.totalUnread);

    if (!fromMe && !open && !blockedSender && !item.muted && item.lastMessage != null) _notify(item, item.lastMessage!);
  }

  /// In-app banner for a chat that is not on screen (if enabled).
  void _notify(InboxItem item, ChatMessage m) {
    final s = ref.read(notifySettingsProvider);
    if (!s.enabled || !s.inAppBanner || m.type == 'system') return;
    final text = s.preview ? messagePreview(m) : 'New message';
    final shared = item.isGroup || item.ref.kind == ConvKind.channel;
    ref.read(inAppNoticeProvider.notifier).state = InAppNotice(
      ref: item.ref,
      title: item.ref.kind == ConvKind.channel ? '# ${item.title}' : item.title,
      body: shared && !m.isBot && s.preview ? '${m.user.name}: $text' : text,
      isNexa: item.isNexa,
      isChannel: item.ref.kind == ConvKind.channel,
    );
  }

  void _patch(ConvRef? r, void Function(InboxItem) fn) {
    if (r == null) return;
    final idx = state.items.indexWhere((i) => i.ref == r);
    if (idx < 0) return;
    fn(state.items[idx]);
    state = state.copyWith(items: [...state.items]);
  }

  /// Opening a chat clears its badge locally (the server marks it read).
  void markOpened(ConvRef r) {
    final idx = state.items.indexWhere((i) => i.ref == r);
    if (idx < 0) return;
    final item = state.items[idx];
    final had = item.unread;
    item.unread = 0;
    item.markedUnread = false;
    state = state.copyWith(items: [...state.items], totalUnread: (state.totalUnread - had).clamp(0, 1 << 30));
  }

  /// Pin / mute / archive / mark unread. Optimistic; server confirms.
  Future<void> updateSettings(InboxItem item, Map<String, dynamic> body) async {
    final path = item.ref.kind == ConvKind.dm ? 'chat/direct/${item.ref.id}/settings' : 'chat/channels/${item.ref.id}/settings';
    _patch(item.ref, (i) {
      if (body.containsKey('is_pinned')) i.pinned = body['is_pinned'] == true;
      if (body.containsKey('is_muted')) i.muted = body['is_muted'] == true;
      if (body.containsKey('marked_unread')) i.markedUnread = body['marked_unread'] == true;
      if (body.containsKey('is_archived')) i.archived = body['is_archived'] == true;
    });
    if (body.containsKey('is_archived')) {
      state = state.copyWith(items: state.items.where((i) => i.ref != item.ref).toList());
    }
    try {
      await ref.read(apiProvider).put(path, body: body);
    } finally {
      if (body.containsKey('is_pinned') || body.containsKey('is_archived')) await refresh();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _connSub?.cancel();
    _unsub?.call();
    super.dispose();
  }
}

final inboxProvider = StateNotifierProvider<InboxController, InboxState>((ref) {
  ref.watch(sessionProvider);
  return InboxController(ref, archived: false);
});

final archivedInboxProvider = StateNotifierProvider.autoDispose<InboxController, InboxState>((ref) {
  return InboxController(ref, archived: true);
});
