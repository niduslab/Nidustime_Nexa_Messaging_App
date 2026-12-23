import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_state.dart';
import '../../core/safety/blocked_users.dart';
import '../../core/theme/app_colors.dart';
import '../../core/ui/kit.dart';
import '../chat/models.dart';
import '../chat/presence.dart';

class ChatTile extends ConsumerWidget {
  const ChatTile({super.key, required this.item, required this.onTap, this.onLongPress});
  final InboxItem item;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.c;
    final session = ref.watch(sessionProvider);
    final online = item.otherUserId != null && ref.watch(presenceProvider).contains(item.otherUserId);
    final blocked = ref.watch(blockedProvider);
    final last = item.lastMessage;
    // A blocked person's text never shows in the list, and their DM stays quiet.
    final hidden = last != null && !last.isBot && blocked.has(last.user.id);
    final peerBlocked = !item.isGroup && !item.isNexa && item.ref.kind == ConvKind.dm && blocked.has(item.otherUserId);
    final unread = !peerBlocked && (item.unread > 0 || item.markedUnread);
    final isChannel = item.ref.kind == ConvKind.channel;

    final avatar = item.isNexa
        ? Avatar(name: 'Timo', kind: AvatarKind.nexa)
        : isChannel
            ? Avatar(name: item.title, kind: AvatarKind.channel, channelPrivate: item.channelType == 'private', imageUrl: item.iconUrl)
            : item.isGroup
                ? Avatar(name: item.title, kind: AvatarKind.group, imageUrl: item.iconUrl)
                : Avatar(name: item.title, imageUrl: item.avatarUser?.imageUrl(session.server.baseUrl), online: online);

    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
        child: Row(children: [
          avatar,
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                if (isChannel) ...[
                  Text('#', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: c.text2)),
                  const SizedBox(width: 2),
                ],
                Flexible(
                  child: Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 16, fontWeight: unread ? FontWeight.w700 : FontWeight.w600, color: c.text),
                  ),
                ),
                if (item.isNexa) ...[
                  const SizedBox(width: 4),
                  Icon(Icons.verified_rounded, size: 15, color: c.nexa),
                ],
                if (item.muted) ...[
                  const SizedBox(width: 4),
                  Icon(Icons.notifications_off_outlined, size: 15, color: c.text3),
                ],
                const SizedBox(width: 8),
                Text(
                  listTime(item.lastMessage?.createdAt ?? item.activityAt),
                  style: TextStyle(fontSize: 12, fontWeight: unread ? FontWeight.w700 : FontWeight.w500, color: unread && !item.muted ? c.unread : c.text2),
                ),
              ]),
              const SizedBox(height: 4),
              Row(children: [
                Expanded(child: _Preview(item: item, myId: session.userId, unread: unread, hidden: hidden)),
                if (item.pinned) ...[
                  const SizedBox(width: 6),
                  Icon(Icons.push_pin_rounded, size: 15, color: c.text3),
                ],
                if (!peerBlocked && item.unread > 0) ...[

                  const SizedBox(width: 6),
                  CountBadge(item.unread, muted: item.muted),
                ] else if (item.markedUnread) ...[
                  const SizedBox(width: 6),
                  Container(width: 12, height: 12, decoration: BoxDecoration(color: c.unread, shape: BoxShape.circle)),
                ],
              ]),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _Preview extends StatelessWidget {
  const _Preview({required this.item, required this.myId, required this.unread, this.hidden = false});
  final bool hidden;
  final InboxItem item;
  final int myId;
  final bool unread;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final m = item.lastMessage;
    final style = TextStyle(fontSize: 14, color: unread ? c.text : c.text2, fontWeight: unread ? FontWeight.w500 : FontWeight.w400);

    if (hidden) return Text(kBlockedQuotePlaceholder, style: style.copyWith(fontStyle: FontStyle.italic), maxLines: 1, overflow: TextOverflow.ellipsis);
    if (m == null) {
      return Text(item.isNexa ? 'Ask me about leave, attendance, policies…' : 'No messages yet', style: style, maxLines: 1, overflow: TextOverflow.ellipsis);
    }

    final mine = m.user.id == myId;
    final shared = item.isGroup || item.ref.kind == ConvKind.channel;
    final (icon, text) = _describe(m);

    return Row(children: [
      if (mine && !shared && !item.isNexa) ...[
        Icon(m.deliveryStatus == 'sent' ? Icons.done_rounded : Icons.done_all_rounded, size: 16, color: m.deliveryStatus == 'read' ? c.tick : c.text3),
        const SizedBox(width: 3),
      ],
      if (shared && !m.isBot)
        Text(mine ? 'You: ' : '${m.user.name.split(' ').first}: ', style: style.copyWith(fontWeight: FontWeight.w600)),
      if (icon != null) ...[
        Icon(icon, size: 15, color: c.text2),
        const SizedBox(width: 3),
      ],
      Expanded(child: Text(text, style: m.isDeleted ? style.copyWith(fontStyle: FontStyle.italic) : style, maxLines: 1, overflow: TextOverflow.ellipsis)),
    ]);
  }

  (IconData?, String) _describe(ChatMessage m) {
    if (m.isDeleted) return (Icons.block_rounded, 'This message was deleted');
    final placeholder = m.content.trim().isEmpty || m.content.trim() == '📎 Attachment(s)';
    final caption = placeholder ? null : m.content;
    switch (m.type) {
      case 'image':
        return (Icons.photo_outlined, caption ?? 'Photo');
      case 'video':
        return (Icons.videocam_outlined, caption ?? 'Video');
      case 'audio':
        final d = m.attachments.isNotEmpty ? m.attachments.first.durationSeconds : null;
        return (Icons.mic_none_rounded, d == null ? 'Voice message' : 'Voice message (${d ~/ 60}:${(d % 60).toString().padLeft(2, '0')})');
      case 'file':
        return (Icons.insert_drive_file_outlined, caption ?? (m.attachments.isNotEmpty ? m.attachments.first.name : 'File'));
      case 'poll':
        return (Icons.poll_outlined, m.content);
    }
    return (null, m.content.replaceAll('\n', ' '));
  }
}
