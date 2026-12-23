import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../features/chat/models.dart';
import '../auth/auth_state.dart';

/// "tenant:userId" of the signed-in account; null when signed out. Safety
/// choices (blocked people, terms, AI consent) are stored per account.
final accountKeyProvider = Provider<String?>((ref) {
  final s = ref.watch(authProvider.select((a) => a.session));
  return s == null ? null : '${s.tenant}:${s.userId}';
});

/// Preference key holding the names of blocked people for the app-closed
/// push handler (it runs in its own isolate and has no account context).
const kBlockedNamesPrefKey = 'safety.blocked.names';

const kBlockedQuotePlaceholder = 'Message from a blocked user';

class BlockedState {
  const BlockedState({this.users = const {}, this.loaded = false});

  /// user id -> name at the time of blocking (for the "Blocked users" list).
  final Map<int, String> users;
  final bool loaded;

  bool has(int? userId) => userId != null && users.containsKey(userId);
  Set<int> get ids => users.keys.toSet();
}

/// People this account blocked. The backend has no block endpoint, so the
/// list lives on this device only; server push from a blocked person can
/// still arrive, but nothing from them is shown inside the app.
class BlockedUsersNotifier extends StateNotifier<BlockedState> {
  BlockedUsersNotifier(this.scope) : super(const BlockedState()) {
    ready = _load();
  }

  final String? scope;
  late final Future<void> ready;

  String get _key => 'safety.blocked.$scope';

  Future<void> _load() async {
    var users = <int, String>{};
    try {
      if (scope != null) {
        final raw = (await SharedPreferences.getInstance()).getString(_key);
        if (raw != null) {
          final m = jsonDecode(raw) as Map;
          users = {for (final e in m.entries) int.parse('${e.key}'): '${e.value}'};
        }
      }
    } catch (_) {
      // Unreadable store: start empty rather than never finish loading.
    }
    if (mounted) state = BlockedState(users: users, loaded: true);
    try {
      await _mirror(users);
    } catch (_) {}
  }

  Future<void> block(int userId, String name) async {
    await ready;
    if (scope == null || state.has(userId)) return;
    await _save({...state.users, userId: name});
  }

  Future<void> unblock(int userId) async {
    await ready;
    if (!state.has(userId)) return;
    await _save({...state.users}..remove(userId));
  }

  Future<void> _save(Map<int, String> users) async {
    state = BlockedState(users: users, loaded: true);
    final p = await SharedPreferences.getInstance();
    await p.setString(_key, jsonEncode({for (final e in users.entries) '${e.key}': e.value}));
    await _mirror(users);
  }

  /// Copy for the app-closed push handler. Signed out: cleared, so a later
  /// account never inherits it.
  Future<void> _mirror(Map<int, String> users) async {
    final p = await SharedPreferences.getInstance();
    if (scope == null) {
      await p.remove(kBlockedNamesPrefKey);
      return;
    }
    await p.setStringList(kBlockedNamesPrefKey, users.values.toList());
  }
}

final blockedProvider = StateNotifierProvider<BlockedUsersNotifier, BlockedState>((ref) {
  return BlockedUsersNotifier(ref.watch(accountKeyProvider));
});

/// [messages] without anything written by a blocked person; quotes of a
/// blocked person's message in someone else's reply are masked. Assistant
/// messages are never hidden.
List<ChatMessage> hideBlockedMessages(List<ChatMessage> messages, Set<int> blocked) {
  if (blocked.isEmpty) return messages;
  final out = <ChatMessage>[];
  var removed = false;
  var masked = false;
  for (final m in messages) {
    if (!m.isBot && blocked.contains(m.user.id)) {
      removed = true;
      continue;
    }
    if (m.parentPreview != null && !m.quoteHidden && blocked.contains(m.parentAuthorId)) {
      out.add(m.withQuoteHidden());
      masked = true;
      continue;
    }
    out.add(m);
  }
  return removed || masked ? out : messages;
}
