import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/json.dart';
import '../../core/auth/auth_state.dart';
import '../../core/safety/blocked_users.dart';
import '../../core/theme/app_colors.dart';
import '../../core/ui/kit.dart';

final starredProvider = FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  return asList(asMap(await ref.watch(apiProvider).get('chat/starred'))['data']).map(asMap).toList();
});

class StarredScreen extends ConsumerWidget {
  const StarredScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.c;
    return Scaffold(
      appBar: AppBar(title: const Text('Starred messages')),
      body: ref.watch(starredProvider).when(
            loading: () => ListView(children: List.generate(6, (_) => const SkeletonTile())),
            error: (e, _) => EmptyState(icon: Icons.wifi_off_rounded, title: 'Could not load', message: '$e'),
            data: (all) {
              final blocked = ref.watch(blockedProvider);
              final items = all.where((it) => !blocked.has(asInt(asMap(asMap(it['message'])['user'])['id']))).toList();
              return items.isEmpty
                ? const EmptyState(icon: Icons.star_outline_rounded, title: 'No starred messages', message: 'Long-press a message and tap Star to keep it here.')
                : ListView.separated(
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const Divider(indent: 16, endIndent: 16),
                    itemBuilder: (_, i) {
                      final it = items[i];
                      final m = asMap(it['message']);
                      final user = asMap(m['user']);
                      final isDm = asStr(it['kind']) == 'dm';
                      final where = isDm ? 'Direct message' : '# ${asStr(asMap(it['channel'])['name'])}';
                      final convId = isDm ? asInt(it['conversation_id']) : asInt(asMap(it['channel'])['id']);
                      final at = DateTime.tryParse(asStr(m['created_at']))?.toLocal();
                      return ListTile(
                        leading: Avatar(name: asStr(user['name']), size: 40),
                        title: Row(children: [
                          Expanded(child: Text(asStr(user['name']), style: const TextStyle(fontWeight: FontWeight.w600))),
                          if (at != null) Text(listTime(at), style: TextStyle(fontSize: 12, color: c.text2)),
                        ]),
                        subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(where, style: TextStyle(fontSize: 12, color: c.primary)),
                          Text(asStr(m['content']), maxLines: 3, overflow: TextOverflow.ellipsis),
                        ]),
                        onTap: () => context.push('/chat/${isDm ? 'dm' : 'channel'}/$convId?msg=${m['id']}'),
                      );
                    },
                  );
            },
          ),
    );
  }
}
