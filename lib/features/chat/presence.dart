import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/json.dart';
import '../../core/auth/auth_state.dart';
import '../../core/realtime/reverb_client.dart';

/// Who is online right now. Seeded from `status/online-users`, kept live by
/// the tenant status channel, and this device sends a heartbeat so others
/// see us online (the backend counts last_seen within 3 minutes).
class PresenceController extends StateNotifier<Set<int>> {
  PresenceController(this.ref) : super(const {}) {
    _start();
  }

  final Ref ref;
  Timer? _heartbeat;
  VoidCallback? _unsub;

  Future<void> _start() async {
    final s = ref.read(sessionProvider);
    _unsub = ref.read(realtimeProvider).subscribe(Channels.status(s), (event, d) {
      if (event != 'user.status.changed') return;
      final id = asInt(d['user_id']);
      final active = ['online', 'away', 'busy'].contains(asStr(d['status']));
      state = active ? {...state, id} : ({...state}..remove(id));
    });

    final api = ref.read(apiProvider);
    try {
      await api.post('chat/status/online');
    } catch (_) {}
    await refresh();
    _heartbeat = Timer.periodic(const Duration(seconds: 90), (_) {
      api.post('chat/status/last-seen').catchError((_) => null);
    });
  }

  Future<void> refresh() async {
    try {
      final list = asList(unwrap(await ref.read(apiProvider).get('chat/status/online-users')));
      if (mounted) state = list.map((u) => asInt(asMap(u)['id'] ?? asMap(u)['user_id'])).toSet();
    } catch (_) {}
  }

  @override
  void dispose() {
    _heartbeat?.cancel();
    _unsub?.call();
    super.dispose();
  }
}

final presenceProvider = StateNotifierProvider<PresenceController, Set<int>>((ref) {
  ref.watch(sessionProvider);
  return PresenceController(ref);
});
