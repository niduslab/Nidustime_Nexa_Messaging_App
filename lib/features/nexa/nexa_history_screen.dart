import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/api/json.dart';
import '../../core/auth/auth_state.dart';
import '../../core/theme/app_colors.dart';
import '../../core/ui/kit.dart';
import '../chat/widgets/rich_text.dart';

/// My past Nexa conversations (one per "New conversation" topic, plus web
/// assistant chats), newest first. From `ai/conversations`.
final nexaHistoryProvider = FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final data = asMap(unwrap(await ref.watch(apiProvider).get('ai/conversations')));
  return asList(data['conversations']).map(asMap).toList();
});

class NexaHistoryScreen extends ConsumerWidget {
  const NexaHistoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.c;
    final async = ref.watch(nexaHistoryProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Past conversations')),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(nexaHistoryProvider.future),
        child: async.when(
          loading: () => ListView(children: List.generate(6, (_) => const SkeletonTile())),
          error: (e, _) => ListView(children: [EmptyState(icon: Icons.history_rounded, title: 'Could not load history', message: '$e')]),
          data: (rows) => rows.isEmpty
              ? ListView(children: const [
                  EmptyState(icon: Icons.history_rounded, title: 'No past conversations', message: 'Conversations with Timo show up here.'),
                ])
              : ListView.separated(
                  itemCount: rows.length,
                  separatorBuilder: (_, _) => Divider(height: 1, indent: 68, color: c.divider),
                  itemBuilder: (_, i) {
                    final r = rows[i];
                    final at = DateTime.tryParse(asStr(r['last_message_at'] ?? r['created_at']))?.toLocal();
                    final title = asStr(r['title']).isEmpty ? 'Conversation' : asStr(r['title']);
                    return Dismissible(
                      key: ValueKey(r['id']),
                      direction: DismissDirection.endToStart,
                      background: Container(
                        color: c.danger,
                        alignment: Alignment.centerRight,
                        padding: const EdgeInsets.only(right: 20),
                        child: const Icon(Icons.delete_outline_rounded, color: Colors.white),
                      ),
                      confirmDismiss: (_) async {
                        try {
                          await ref.read(apiProvider).delete('ai/conversations/${r['id']}');
                          return true;
                        } on ApiException catch (e) {
                          if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
                          return false;
                        }
                      },
                      child: ListTile(
                        leading: const Avatar(name: 'Timo', kind: AvatarKind.nexa, size: 40),
                        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: Text('${asInt(r['message_count'])} messages', style: TextStyle(color: c.text3, fontSize: 12.5)),
                        trailing: at == null ? null : Text(dayLabel(at), style: TextStyle(fontSize: 12, color: c.text3)),
                        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => _Transcript(id: asInt(r['id']), title: title))),
                      ),
                    );
                  },
                ),
        ),
      ),
    );
  }
}

/// Read-only transcript of one past conversation.
class _Transcript extends ConsumerWidget {
  const _Transcript({required this.id, required this.title});
  final int id;
  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.c;
    return Scaffold(
      appBar: AppBar(title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: FutureBuilder<dynamic>(
        future: ref.read(apiProvider).get('ai/conversations/$id'),
        builder: (context, snap) {
          if (snap.hasError) return EmptyState(icon: Icons.error_outline_rounded, title: 'Could not open it', message: '${snap.error}');
          if (!snap.hasData) return const Center(child: CircularProgressIndicator(strokeWidth: 2));
          final msgs = asList(asMap(unwrap(snap.data))['messages']).map(asMap).toList();
          return ListView.builder(
            padding: const EdgeInsets.symmetric(vertical: 10),
            itemCount: msgs.length,
            itemBuilder: (_, i) {
              final m = msgs[i];
              final mine = asStr(m['role']) == 'user';
              return Align(
                alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(
                  constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.8),
                  margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                  padding: const EdgeInsets.fromLTRB(11, 8, 11, 8),
                  decoration: BoxDecoration(
                    color: mine ? c.primary : c.surface,
                    borderRadius: BorderRadius.circular(16),
                    border: mine ? null : Border.all(color: c.nexa.withValues(alpha: 0.35)),
                  ),
                  child: mine
                      ? Text(asStr(m['content']), style: TextStyle(fontSize: 15, height: 1.38, color: c.onPrimary))
                      : NexaMarkdown(asStr(m['content']), style: TextStyle(fontSize: 15, height: 1.38, color: c.text), linkColor: c.primary, codeBg: c.surface2),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
