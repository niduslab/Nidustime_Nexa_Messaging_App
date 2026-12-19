import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/api/json.dart';
import '../../core/auth/auth_state.dart';
import '../../core/realtime/reverb_client.dart';
import '../../core/theme/app_colors.dart';
import '../../core/ui/kit.dart';

// ------------------------------------------------------------ capabilities

/// What Nexa may look at for me (`ai/capabilities`): scope label + starter
/// questions that match my role.
class NexaCapabilities {
  const NexaCapabilities({required this.scope, required this.suggestions, this.tools = const []});
  final String scope;
  final List<String> suggestions;

  /// Backend tools this person may use; shapes the "/" and "@" menus.
  final List<String> tools;

  String get scopeLabel => switch (scope) {
        'all' => 'Full HR access',
        'team' => 'You and your team',
        _ => 'Your information',
      };

  factory NexaCapabilities.fromJson(Map<String, dynamic> j) => NexaCapabilities(
        scope: asStr(j['scope']),
        suggestions: asList(j['suggestions']).map(asStr).where((s) => s.isNotEmpty).toList(),
        tools: asList(j['tools']).map(asStr).where((s) => s.isNotEmpty).toList(),
      );
}

final nexaCapabilitiesProvider = FutureProvider<NexaCapabilities?>((ref) async {
  try {
    return NexaCapabilities.fromJson(asMap(unwrap(await ref.watch(apiProvider).get('ai/capabilities'))));
  } catch (_) {
    return null;
  }
});

// ------------------------------------------------------------ alerts

/// Something Nexa noticed for me (missed punch, pending approvals, ...).
class NexaAlert {
  NexaAlert({required this.id, required this.title, required this.body, required this.severity, required this.createdAt, this.readAt});
  final int id;
  final String title;
  final String body;

  /// info | warning | critical
  final String severity;
  final DateTime createdAt;
  DateTime? readAt;

  bool get unread => readAt == null;

  factory NexaAlert.fromJson(Map<String, dynamic> j) => NexaAlert(
        id: asInt(j['id']),
        title: asStr(j['title']),
        body: asStr(j['body']),
        severity: asStr(j['severity']).isEmpty ? 'info' : asStr(j['severity']),
        createdAt: DateTime.tryParse(asStr(j['created_at']))?.toLocal() ?? DateTime.now(),
        readAt: DateTime.tryParse(asStr(j['read_at']))?.toLocal(),
      );
}

class NexaAlertsState {
  const NexaAlertsState({this.alerts = const [], this.unread = 0, this.loading = true});
  final List<NexaAlert> alerts;
  final int unread;
  final bool loading;
}

/// Alerts list + unread count, kept live from
/// `tenant.{tenant}.user.{id}.ai-alerts` (`ai.alert.created`).
class NexaAlertsController extends StateNotifier<NexaAlertsState> {
  NexaAlertsController(this._ref) : super(const NexaAlertsState()) {
    final s = _ref.read(sessionProvider);
    _unsub = _ref.read(realtimeProvider).subscribe('tenant.${s.tenantId}.user.${s.userId}.ai-alerts', (event, data) {
      if (event != 'ai.alert.created' || !mounted) return;
      final a = NexaAlert.fromJson(data);
      if (state.alerts.any((x) => x.id == a.id)) return;
      state = NexaAlertsState(alerts: [a, ...state.alerts], unread: state.unread + 1, loading: false);
    });
    load();
  }

  final Ref _ref;
  VoidCallback? _unsub;
  ApiClient get _api => _ref.read(apiProvider);

  Future<void> load() async {
    try {
      final d = asMap(unwrap(await _api.get('ai/alerts', query: {'limit': 50})));
      if (!mounted) return;
      state = NexaAlertsState(
        alerts: asList(d['alerts']).map((a) => NexaAlert.fromJson(asMap(a))).toList(),
        unread: asInt(d['unread_count']),
        loading: false,
      );
    } catch (_) {
      if (mounted) state = NexaAlertsState(alerts: state.alerts, unread: state.unread, loading: false);
    }
  }

  Future<void> markRead(NexaAlert a) async {
    if (!a.unread) return;
    a.readAt = DateTime.now();
    state = NexaAlertsState(alerts: [...state.alerts], unread: (state.unread - 1).clamp(0, 1 << 30), loading: false);
    try {
      await _api.post('ai/alerts/${a.id}/read');
    } catch (_) {}
  }

  Future<void> markAllRead() async {
    final now = DateTime.now();
    for (final a in state.alerts) {
      a.readAt ??= now;
    }
    state = NexaAlertsState(alerts: [...state.alerts], unread: 0, loading: false);
    try {
      await _api.post('ai/alerts/read-all');
    } catch (_) {}
  }

  @override
  void dispose() {
    _unsub?.call();
    super.dispose();
  }
}

final nexaAlertsProvider = StateNotifierProvider<NexaAlertsController, NexaAlertsState>((ref) {
  ref.watch(sessionProvider);
  return NexaAlertsController(ref);
});

/// Bell with unread badge for the Nexa chat header.
class NexaAlertsButton extends ConsumerWidget {
  const NexaAlertsButton({super.key, required this.onAsk});

  /// "Ask about this": the alert text goes to Nexa as a question.
  final void Function(String question) onAsk;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unread = ref.watch(nexaAlertsProvider.select((s) => s.unread));
    return IconButton(
      tooltip: 'Alerts',
      onPressed: () async {
        final q = await Navigator.of(context, rootNavigator: true).push<String>(MaterialPageRoute(builder: (_) => const NexaAlertsScreen()));
        if (q != null) onAsk(q);
      },
      icon: Stack(clipBehavior: Clip.none, children: [
        const Icon(Icons.notifications_none_rounded),
        if (unread > 0) Positioned(top: -6, right: -8, child: CountBadge(unread)),
      ]),
    );
  }
}

class NexaAlertsScreen extends ConsumerWidget {
  const NexaAlertsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.c;
    final s = ref.watch(nexaAlertsProvider);
    final ctl = ref.read(nexaAlertsProvider.notifier);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Timo alerts'),
        actions: [if (s.unread > 0) TextButton(onPressed: ctl.markAllRead, child: const Text('Mark all read'))],
      ),
      body: s.loading && s.alerts.isEmpty
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
          : s.alerts.isEmpty
              ? const EmptyState(icon: Icons.notifications_none_rounded, title: 'No alerts', message: 'Timo tells you here when something needs your attention.')
              : RefreshIndicator(
                  onRefresh: ctl.load,
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemCount: s.alerts.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 2),
                    itemBuilder: (_, i) {
                      final a = s.alerts[i];
                      final tone = a.severity == 'critical' ? c.danger : (a.severity == 'warning' ? const Color(0xFFD97706) : c.nexa);
                      return InkWell(
                        onTap: () => ctl.markRead(a),
                        child: Container(
                          color: a.unread ? c.nexaSoft.withValues(alpha: 0.5) : null,
                          padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
                          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Icon(a.severity == 'info' ? Icons.auto_awesome_rounded : Icons.warning_amber_rounded, color: tone, size: 20),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Row(children: [
                                  Expanded(child: Text(a.title, style: TextStyle(fontWeight: a.unread ? FontWeight.w700 : FontWeight.w600, fontSize: 14.5, color: c.text))),
                                  Text('${dayLabel(a.createdAt)} ${bubbleTime(a.createdAt)}', style: TextStyle(fontSize: 11.5, color: c.text3)),
                                ]),
                                if (a.body.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 3), child: Text(a.body, style: TextStyle(fontSize: 13.5, color: c.text2, height: 1.35))),
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: TextButton.icon(
                                    style: TextButton.styleFrom(foregroundColor: c.nexa, visualDensity: VisualDensity.compact, padding: EdgeInsets.zero),
                                    icon: const Icon(Icons.chat_bubble_outline_rounded, size: 16),
                                    label: const Text('Ask about this'),
                                    onPressed: () {
                                      ctl.markRead(a);
                                      Navigator.pop(context, a.body.isEmpty ? a.title : '${a.title}: ${a.body}');
                                    },
                                  ),
                                ),
                              ]),
                            ),
                          ]),
                        ),
                      );
                    },
                  ),
                ),
    );
  }
}

// ------------------------------------------------------------ memories

/// "What does Nexa remember about me?" with forget one / forget all.
class NexaMemoriesScreen extends ConsumerStatefulWidget {
  const NexaMemoriesScreen({super.key});

  @override
  ConsumerState<NexaMemoriesScreen> createState() => _NexaMemoriesScreenState();
}

class _NexaMemoriesScreenState extends ConsumerState<NexaMemoriesScreen> {
  List<Map<String, dynamic>>? _rows;
  String? _error;

  ApiClient get _api => ref.read(apiProvider);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = asMap(unwrap(await _api.get('ai/memories')));
      if (mounted) setState(() => _rows = asList(d['memories']).map(asMap).toList());
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _forget(Map<String, dynamic> m) async {
    setState(() => _rows!.remove(m));
    try {
      await _api.delete('ai/memories/${asInt(m['id'])}');
    } on ApiException catch (e) {
      _toast(e.message);
      _load();
    }
  }

  Future<void> _forgetAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Forget everything?'),
        content: const Text('Timo will forget everything it remembers about you. This cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text('Forget all', style: TextStyle(color: context.c.danger))),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _rows = []);
    try {
      await _api.delete('ai/memories');
    } on ApiException catch (e) {
      _toast(e.message);
      _load();
    }
  }

  void _toast(String m) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final rows = _rows;
    return Scaffold(
      appBar: AppBar(
        title: const Text('What Timo remembers'),
        actions: [if (rows != null && rows.isNotEmpty) TextButton(onPressed: _forgetAll, child: Text('Forget all', style: TextStyle(color: c.danger)))],
      ),
      body: _error != null
          ? EmptyState(icon: Icons.error_outline_rounded, title: 'Could not load', message: _error!, action: 'Try again', onAction: () {
              setState(() => _error = null);
              _load();
            })
          : rows == null
              ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
              : rows.isEmpty
                  ? const EmptyState(icon: Icons.psychology_outlined, title: 'Nothing remembered', message: 'Timo keeps short notes from your chats (like preferences) to answer better. They show up here.')
                  : ListView(children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                        child: Text('Timo uses these notes to answer you. Swipe or tap the bin to forget one.', style: TextStyle(fontSize: 13, color: c.text2)),
                      ),
                      for (final m in rows)
                        Dismissible(
                          key: ValueKey(m['id']),
                          direction: DismissDirection.endToStart,
                          background: Container(color: c.danger, alignment: Alignment.centerRight, padding: const EdgeInsets.only(right: 20), child: const Icon(Icons.delete_outline, color: Colors.white)),
                          onDismissed: (_) => _forget(m),
                          child: ListTile(
                            title: Text(asStr(m['key']), style: const TextStyle(fontWeight: FontWeight.w600)),
                            subtitle: Text([
                              asStr(m['value']),
                              if (m['expired'] == true) 'expired' else if (asStr(m['expires_at']).isNotEmpty) 'until ${asStr(m['expires_at'])}',
                            ].join(' · ')),
                            trailing: IconButton(tooltip: 'Forget', icon: Icon(Icons.delete_outline_rounded, color: c.text2), onPressed: () => _forget(m)),
                          ),
                        ),
                    ]),
    );
  }
}
