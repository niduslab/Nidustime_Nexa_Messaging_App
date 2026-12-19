import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/ui/kit.dart';
import '../models.dart';

/// One-line preview of a message (text, or what kind of media it is).
String messagePreview(ChatMessage m) {
  if (m.poll != null) return '📊 ${m.poll!.question}';
  final text = m.content.trim();
  if (text.isNotEmpty && text != kAttachmentPlaceholder) return text.replaceAll('\n', ' ');
  final a = m.attachments.isEmpty ? null : m.attachments.first;
  return switch (a?.type) {
    'image' => '📷 Photo',
    'video' => '🎥 Video',
    'audio' => '🎤 Voice message',
    null => '',
    _ => '📄 ${a!.name}',
  };
}

/// Strip under the app bar with the latest pin. Tapping jumps to it; with
/// several pins each tap moves to the next older one (like WhatsApp).
class PinnedBar extends StatefulWidget {
  const PinnedBar({super.key, required this.pinned, required this.onJump, required this.onOpenList});
  final List<ChatMessage> pinned;
  final void Function(ChatMessage) onJump;
  final VoidCallback onOpenList;

  @override
  State<PinnedBar> createState() => _PinnedBarState();
}

class _PinnedBarState extends State<PinnedBar> {
  int _at = 0;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final n = widget.pinned.length;
    final i = _at % n;
    final m = widget.pinned[i];
    return Material(
      color: c.surface,
      child: InkWell(
        onTap: () {
          widget.onJump(m);
          if (n > 1) setState(() => _at = i + 1);
        },
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.divider))),
          child: Row(children: [
            // Segment marks: which of the pins is shown.
            if (n > 1)
              Column(mainAxisSize: MainAxisSize.min, children: [
                for (var k = 0; k < n.clamp(1, 4); k++)
                  Container(
                    width: 3,
                    height: 28 / n.clamp(1, 4) - 1,
                    margin: const EdgeInsets.only(bottom: 1),
                    decoration: BoxDecoration(color: k == i % 4 ? c.primary : c.divider, borderRadius: BorderRadius.circular(2)),
                  ),
              ])
            else
              Container(width: 3, height: 28, decoration: BoxDecoration(color: c.primary, borderRadius: BorderRadius.circular(2))),
            const SizedBox(width: 10),
            Icon(Icons.push_pin_rounded, size: 16, color: c.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(n > 1 ? 'Pinned message ${i + 1} of $n' : 'Pinned message',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.primary)),
                Text(messagePreview(m), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, color: c.text)),
              ]),
            ),
            IconButton(
              tooltip: 'All pinned messages',
              visualDensity: VisualDensity.compact,
              icon: Icon(Icons.format_list_bulleted_rounded, size: 20, color: c.text2),
              onPressed: widget.onOpenList,
            ),
          ]),
        ),
      ),
    );
  }
}

/// Every pinned message, newest pin first. Returns the message to jump
/// to, or null.
Future<ChatMessage?> showPinnedList(
  BuildContext context, {
  required List<ChatMessage> pinned,
  required String baseUrl,
  Future<String?> Function(ChatMessage)? onUnpin,
}) =>
    Navigator.of(context, rootNavigator: true).push<ChatMessage>(MaterialPageRoute(
      builder: (_) => _PinnedList(pinned: pinned, baseUrl: baseUrl, onUnpin: onUnpin),
    ));

class _PinnedList extends StatefulWidget {
  const _PinnedList({required this.pinned, required this.baseUrl, this.onUnpin});
  final List<ChatMessage> pinned;
  final String baseUrl;
  final Future<String?> Function(ChatMessage)? onUnpin;

  @override
  State<_PinnedList> createState() => _PinnedListState();
}

class _PinnedListState extends State<_PinnedList> {
  late final List<ChatMessage> _items = [...widget.pinned];

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Scaffold(
      appBar: AppBar(title: Text('${_items.length} pinned ${_items.length == 1 ? 'message' : 'messages'}')),
      body: _items.isEmpty
          ? Center(child: Text('No pinned messages', style: TextStyle(color: c.text2)))
          : ListView.separated(
              itemCount: _items.length,
              separatorBuilder: (_, _) => Divider(height: 1, indent: 68, color: c.divider),
              itemBuilder: (_, k) {
                final m = _items[k];
                return ListTile(
                  leading: m.isBot
                      ? const Avatar(name: 'Timo', kind: AvatarKind.nexa, size: 40)
                      : Avatar(name: m.user.name, imageUrl: m.user.imageUrl(widget.baseUrl), size: 40),
                  title: Row(children: [
                    Expanded(child: Text(m.user.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600))),
                    Text('${dayLabel(m.createdAt)} ${bubbleTime(m.createdAt)}', style: TextStyle(fontSize: 12, color: c.text3)),
                  ]),
                  subtitle: Text(messagePreview(m), maxLines: 2, overflow: TextOverflow.ellipsis),
                  trailing: widget.onUnpin == null
                      ? null
                      : IconButton(
                          tooltip: 'Unpin',
                          icon: Icon(Icons.push_pin_outlined, color: c.text2),
                          onPressed: () async {
                            final err = await widget.onUnpin!(m);
                            if (!context.mounted) return;
                            if (err != null) {
                              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
                            } else {
                              setState(() => _items.remove(m));
                            }
                          },
                        ),
                  onTap: () => Navigator.pop(context, m),
                );
              },
            ),
    );
  }
}
