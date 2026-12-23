import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/chat/models.dart';
import '../theme/app_colors.dart';
import '../ui/kit.dart';
import 'blocked_users.dart';

/// Confirms, then blocks [user] on this device. True when blocked.
Future<bool> confirmBlock(BuildContext context, WidgetRef ref, ChatUser user) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Block ${user.name}?'),
      content: const Text(
        'You will not see their messages or calls in Nexa, and you cannot message them in a direct chat. '
        'They are not told. You can unblock them any time in Me, Blocked users.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text('Block', style: TextStyle(color: ctx.c.danger))),
      ],
    ),
  );
  if (ok != true) return false;
  await ref.read(blockedProvider.notifier).block(user.id, user.name);
  if (context.mounted) _toast(context, '${user.name} blocked');
  return true;
}

/// Confirms, then unblocks [userId]. True when unblocked.
Future<bool> confirmUnblock(BuildContext context, WidgetRef ref, int userId, String name) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Unblock $name?'),
      content: const Text('Their messages and calls will show again, and you can message them.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Unblock')),
      ],
    ),
  );
  if (ok != true) return false;
  await ref.read(blockedProvider.notifier).unblock(userId);
  if (context.mounted) _toast(context, '$name unblocked');
  return true;
}

void _toast(BuildContext context, String msg) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(msg), duration: const Duration(seconds: 2)));

/// Me, Blocked users: who is blocked on this device, with Unblock.
class BlockedUsersScreen extends ConsumerWidget {
  const BlockedUsersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.c;
    final blocked = ref.watch(blockedProvider);
    final rows = blocked.users.entries.toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Blocked users')),
      body: !blocked.loaded
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
          : rows.isEmpty
              ? const EmptyState(icon: Icons.block_rounded, title: 'No blocked users', message: 'People you block are hidden from your chats and calls.')
              : ListView.separated(
                  itemCount: rows.length,
                  separatorBuilder: (_, _) => const Divider(indent: 16, endIndent: 16),
                  itemBuilder: (_, i) {
                    final e = rows[i];
                    return ListTile(
                      leading: Avatar(name: e.value, size: 40),
                      title: Text(e.value, style: const TextStyle(fontWeight: FontWeight.w600)),
                      trailing: TextButton(
                        onPressed: () => confirmUnblock(context, ref, e.key, e.value),
                        child: Text('Unblock', style: TextStyle(color: c.primary)),
                      ),
                    );
                  },
                ),
    );
  }
}
