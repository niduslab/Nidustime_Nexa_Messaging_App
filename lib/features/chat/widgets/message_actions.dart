import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/ui/kit.dart';
import '../models.dart';

enum MessageAction { reply, copy, forward, pin, star, edit, info, messagePrivately, select, deleteForMe, deleteForEveryone, report, block }

/// Long-press menu: quick reactions on top, actions below.
Future<(MessageAction?, String?)> showMessageActions(BuildContext context, ChatMessage m, {required bool mine, bool canPin = false, bool canForward = true, bool canMessagePrivately = false, bool canSelect = true, bool canReport = false}) async {
  HapticFeedback.mediumImpact();
  const quick = ['👍', '❤️', '😂', '😮', '😢', '🙏'];
  final c = context.c;

  final result = await showModalBottomSheet<(MessageAction?, String?)>(
    context: context,
    useRootNavigator: true,
    // Up to ~10 actions: let the sheet grow and scroll on short screens.
    isScrollControlled: true,
    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
    builder: (ctx) {
      Widget action(IconData icon, String label, MessageAction a, {Color? color}) => ListTile(
            dense: true,
            leading: Icon(icon, color: color ?? c.text),
            title: Text(label, style: TextStyle(fontSize: 15, color: color ?? c.text, fontWeight: FontWeight.w500)),
            onTap: () => Navigator.pop(ctx, (a, null)),
          );

      return SafeArea(
        child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          // Preview of what the actions apply to.
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
            child: Row(children: [
              Text('${m.user.name} · ${bubbleTime(m.createdAt)}', style: TextStyle(fontSize: 12.5, color: c.text2, fontWeight: FontWeight.w600)),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(color: c.surface2, borderRadius: BorderRadius.circular(30)),
              child: Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
                for (final e in quick)
                  InkResponse(
                    onTap: () => Navigator.pop(ctx, (null, e)),
                    radius: 24,
                    child: Padding(padding: const EdgeInsets.all(4), child: Text(e, style: const TextStyle(fontSize: 26))),
                  ),
                InkResponse(
                  onTap: () async {
                    final e = await showEmojiGrid(ctx);
                    if (e != null && ctx.mounted) Navigator.pop(ctx, (null, e));
                  },
                  radius: 24,
                  child: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(color: c.surface, shape: BoxShape.circle),
                    child: Icon(Icons.add_rounded, color: c.text2),
                  ),
                ),
              ]),
            ),
          ),
          const SizedBox(height: 8),
          action(Icons.reply_rounded, 'Reply', MessageAction.reply),
          if (m.content.trim().isNotEmpty && m.content.trim() != kAttachmentPlaceholder && m.poll == null)
            action(Icons.copy_rounded, 'Copy', MessageAction.copy),
          // Polls are not forwarded (the server would copy only the question).
          if (canForward && m.poll == null) action(Icons.shortcut_rounded, 'Forward', MessageAction.forward),
          if (canPin) action(m.isPinned ? Icons.push_pin_outlined : Icons.push_pin_rounded, m.isPinned ? 'Unpin' : 'Pin', MessageAction.pin),
          action(m.isStarred ? Icons.star_rounded : Icons.star_outline_rounded, m.isStarred ? 'Unstar' : 'Star', MessageAction.star),
          if (mine && m.attachments.isEmpty && m.poll == null && !m.isBot) action(Icons.edit_outlined, 'Edit', MessageAction.edit),
          if (mine && !m.isBot) action(Icons.info_outline_rounded, 'Message info', MessageAction.info),
          if (canMessagePrivately && !mine && !m.isBot) action(Icons.person_outline_rounded, 'Message ${m.user.name.split(' ').first} privately', MessageAction.messagePrivately),
          if (canSelect && !m.isLocal) action(Icons.check_circle_outline_rounded, 'Select', MessageAction.select),
          action(Icons.delete_outline_rounded, 'Delete for me', MessageAction.deleteForMe, color: c.danger),
          if (mine && !m.isBot) action(Icons.delete_forever_outlined, 'Delete for everyone', MessageAction.deleteForEveryone, color: c.danger),
          if (canReport && !mine && !m.isBot && !m.isLocal) ...[
            action(Icons.flag_outlined, 'Report', MessageAction.report, color: c.danger),
            action(Icons.block_rounded, 'Block ${m.user.name.split(' ').first}', MessageAction.block, color: c.danger),
          ],
          const SizedBox(height: 6),
        ])),
      );
    },
  );
  return result ?? (null, null);
}

/// Bigger emoji choice than the quick row (no package, works offline).
Future<String?> showEmojiGrid(BuildContext context) {
  const groups = {
    'Smileys': '😀 😃 😄 😁 😆 😅 🤣 😂 🙂 😉 😊 😇 🥰 😍 🤩 😘 😋 😛 😜 🤪 🤗 🤭 🤫 🤔 🤐 😐 😑 😶 😏 😒 🙄 😬 😌 😔 😪 😴 😷 🤒 🤕 🤢 🥵 🥶 😵 🤯 🥳 😎 🤓 😕 😟 🙁 😮 😯 😲 😳 🥺 😦 😧 😨 😰 😥 😢 😭 😱 😖 😣 😞 😓 😩 😫 🥱 😤 😡 😠 🤬',
    'Gestures': '👍 👎 👌 ✌️ 🤞 🤟 🤘 🤙 👈 👉 👆 👇 ☝️ ✋ 🤚 🖐️ 🖖 👋 👏 🙌 👐 🤲 🤝 🙏 💪 ✍️ 🫡 🫶',
    'Hearts': '❤️ 🧡 💛 💚 💙 💜 🖤 🤍 🤎 💔 ❣️ 💕 💞 💓 💗 💖 💘 💝',
    'Work': '✅ ☑️ ✔️ ❌ ❗ ❓ ⚠️ 🔥 ⭐ 🌟 ✨ 💯 🎉 🎊 🏆 🥇 🎯 🚀 💡 📌 📎 📅 ⏰ ⌛ 💼 📊 📈 📉 📝 💬 👀 🤖',
    'Food': '☕ 🍵 🍰 🎂 🍕 🍔 🍟 🌮 🍜 🍛 🍚 🍎 🍌 🍉 🍇 🥭 🍫 🍩 🍪 🥤',
  };
  final c = context.c;
  return showModalBottomSheet<String>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.6),
    builder: (ctx) => SafeArea(
      child: ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), children: [
        for (final g in groups.entries) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
            child: Text(g.key, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: c.text2)),
          ),
          Wrap(children: [
            for (final e in g.value.split(' '))
              InkResponse(
                onTap: () => Navigator.pop(ctx, e),
                radius: 22,
                child: SizedBox(width: 44, height: 44, child: Center(child: Text(e, style: const TextStyle(fontSize: 26)))),
              ),
          ]),
        ],
      ]),
    ),
  );
}
