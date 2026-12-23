import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/chat_theme.dart';
import '../../../core/ui/kit.dart';
import '../../../core/safety/blocked_users.dart' show kBlockedQuotePlaceholder;
import '../models.dart';
import 'media.dart';
import 'poll.dart';
import 'rich_text.dart';

/// Position of a message inside a run of messages from the same sender;
/// only the last one gets the tail (and the avatar in groups).
class BubbleGroup {
  const BubbleGroup({required this.first, required this.last});
  final bool first;
  final bool last;
}

/// DM / group bubble.
class MessageBubble extends StatefulWidget {
  const MessageBubble({
    super.key,
    required this.message,
    required this.mine,
    required this.group,
    required this.theme,
    required this.showSender,
    required this.onReply,
    required this.onLongPress,
    required this.onRetry,
    required this.onReact,
    this.onShowReactors,
    required this.myId,
    this.streaming = false,
    this.baseUrl = '',
    this.onVote,
    this.onClosePoll,
  });

  final ChatMessage message;
  final bool mine;
  final void Function(Set<int> optionIds)? onVote;
  final VoidCallback? onClosePoll;
  final BubbleGroup group;
  final ResolvedChatTheme theme;

  /// Group chats: name above the first bubble of someone else's run.
  final bool showSender;
  final VoidCallback onReply;
  final VoidCallback onLongPress;
  final VoidCallback onRetry;
  final void Function(String emoji) onReact;

  /// Long-press on a reaction chip: who reacted.
  final VoidCallback? onShowReactors;
  final int myId;
  final bool streaming;
  final String baseUrl;

  @override
  State<MessageBubble> createState() => _MessageBubbleState();
}

class _MessageBubbleState extends State<MessageBubble> {
  double _drag = 0;
  bool _armed = false;
  static const _threshold = 64.0;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final m = widget.message;
    final t = widget.theme;
    final mine = widget.mine;
    final isNexa = m.isBot;

    final bg = isNexa ? (t.brightness == Brightness.dark ? c.nexaSoft : Colors.white) : (mine ? t.outBubble : t.inBubble);
    final fg = isNexa ? c.text : (mine ? t.outText : t.inText);
    final meta = mine && !isNexa ? t.outMeta(c) : c.text2;

    final r = Radius.circular(Rd.bubble);
    final tail = Radius.circular(widget.group.last ? Rd.bubbleTail : Rd.bubble);
    final radius = BorderRadius.only(
      topLeft: r,
      topRight: r,
      bottomLeft: mine ? r : tail,
      bottomRight: mine ? tail : r,
    );

    final maxW = MediaQuery.sizeOf(context).width * 0.78;

    Widget content;
    if (m.isDeleted) {
      content = Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.block_rounded, size: 15, color: meta),
        const SizedBox(width: 6),
        Flexible(child: Text('This message was deleted', style: TextStyle(fontStyle: FontStyle.italic, color: meta, fontSize: 14.5))),
        const SizedBox(width: 8),
        _Meta(message: m, mine: mine, color: meta, tick: c.tick, onRetry: widget.onRetry),
      ]);
    } else {
      final hasMedia = m.attachments.isNotEmpty || m.uploads.isNotEmpty || m.poll != null;
      final showText = m.poll == null && m.content.trim().isNotEmpty && m.content.trim() != kAttachmentPlaceholder;
      final accent = mine && !isNexa ? _tickColor(t, c) : c.primary;
      content = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        if (widget.showSender && !mine)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Text(m.user.name, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: _nameColor(m.user.name))),
          ),
        if (isNexa)
          Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(m.noticeCode != null ? Icons.info_outline_rounded : Icons.auto_awesome_rounded, size: 13, color: m.noticeCode != null ? c.away : c.nexa),
              const SizedBox(width: 4),
              Text(m.noticeCode != null ? _noticeLabel(m.noticeCode!) : 'Timo',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: m.noticeCode != null ? c.away : c.nexa)),
            ]),
          ),
        if (m.isForwarded)
          Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.shortcut_rounded, size: 14, color: meta),
              const SizedBox(width: 3),
              Text('Forwarded', style: TextStyle(fontSize: 12, fontStyle: FontStyle.italic, color: meta)),
            ]),
          ),
        if (m.parentPreview != null) _Quote(author: m.quoteHidden ? '' : m.parentAuthor ?? '', text: m.quoteHidden ? kBlockedQuotePlaceholder : m.parentPreview!, mine: mine && !isNexa, theme: t),
        if (m.poll != null)
          PollCard(poll: m.poll!, fg: fg, meta: meta, accent: accent, onVote: widget.onVote ?? (_) {}, onClose: widget.onClosePoll),
        if (m.attachments.isNotEmpty || m.uploads.isNotEmpty) MessageMedia(message: m, fg: fg, meta: meta, accent: accent, onRetry: widget.onRetry),
        if (showText || !hasMedia)
          Stack(children: [
            Padding(
              padding: const EdgeInsets.only(right: 2),
              child: isNexa
                  ? NexaMarkdown(
                      m.content.isEmpty && widget.streaming ? ' ' : m.content + (widget.streaming ? ' ▍' : ''),
                      style: TextStyle(fontSize: 15, height: 1.38, color: fg),
                      linkColor: c.primary,
                      codeBg: c.surface2,
                      trailingWidth: _metaWidth(context, m, mine),
                    )
                  : MessageText(
                      m.content.isEmpty && widget.streaming ? ' ' : m.content + (widget.streaming ? ' ▍' : ''),
                      style: TextStyle(fontSize: 15, height: 1.38, color: fg),
                      mentionColor: mine ? fg : c.primary,
                      linkColor: mine ? fg : c.primary,
                      trailingWidth: _metaWidth(context, m, mine),
                    ),
            ),
            Positioned(right: 0, bottom: 0, child: _Meta(message: m, mine: mine, color: meta, tick: mine ? _tickColor(t, c) : c.tick, onRetry: widget.onRetry)),
          ])
        else
          Align(alignment: Alignment.centerRight, child: _Meta(message: m, mine: mine, color: meta, tick: c.tick, onRetry: widget.onRetry)),
      ]);
    }

    final bubble = Container(
      constraints: BoxConstraints(maxWidth: maxW),
      padding: const EdgeInsets.fromLTRB(11, 7, 9, 6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: radius,
        border: isNexa ? Border.all(color: (m.noticeCode != null ? c.away : c.nexa).withValues(alpha: 0.45)) : null,
        boxShadow: [
          if (t.brightness == Brightness.light) BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 2, offset: const Offset(0, 1)),
        ],
      ),
      child: content,
    );

    final withReactions = Column(
      crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        bubble,
        if (m.reactions.isNotEmpty)
          Transform.translate(
            offset: const Offset(0, -4),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Wrap(spacing: 4, children: [
                for (final r in m.reactions)
                  GestureDetector(
                    onTap: () => widget.onReact(r.emoji),
                    onLongPress: widget.onShowReactors,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: r.userIds.contains(widget.myId) ? c.primarySoft : c.surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: c.divider),
                      ),
                      child: Text(r.count > 1 ? '${r.emoji} ${r.count}' : r.emoji, style: TextStyle(fontSize: 12.5, color: c.text)),
                    ),
                  ),
              ]),
            ),
          ),
      ],
    );

    // Swipe right to reply (haptic tick at the threshold).
    return GestureDetector(
      onLongPress: m.isDeleted || m.isLocal ? null : widget.onLongPress,
      onHorizontalDragUpdate: m.isDeleted || m.isLocal
          ? null
          : (d) {
              setState(() => _drag = (_drag + d.delta.dx).clamp(0, 90));
              if (!_armed && _drag >= _threshold) {
                _armed = true;
                HapticFeedback.selectionClick();
              }
            },
      onHorizontalDragEnd: (_) {
        if (_armed) widget.onReply();
        setState(() {
          _drag = 0;
          _armed = false;
        });
      },
      child: Padding(
        padding: EdgeInsets.only(top: widget.group.first ? 6 : 1.5, left: 8, right: 8),
        child: Stack(alignment: Alignment.centerLeft, children: [
          Opacity(
            opacity: (_drag / _threshold).clamp(0, 1),
            child: Padding(
              padding: const EdgeInsets.only(left: 8),
              child: CircleAvatar(radius: 15, backgroundColor: c.surface, child: Icon(Icons.reply_rounded, size: 18, color: c.text2)),
            ),
          ),
          AnimatedContainer(
            duration: Duration(milliseconds: _drag == 0 ? 180 : 0),
            transform: Matrix4.translationValues(_drag, 0, 0),
            child: Align(alignment: mine ? Alignment.centerRight : Alignment.centerLeft, child: withReactions),
          ),
        ]),
      ),
    );
  }

  Color _tickColor(ResolvedChatTheme t, AppColors c) {
    // On a blue bubble the blue tick disappears; use a light cyan instead.
    final out = t.outBubble;
    return out.computeLuminance() < 0.3 ? const Color(0xFF7DD3FC) : c.tick;
  }

  /// Room for the meta row ("edited 10:42 AM, ticks") on the last text
  /// line, measured so it fits any time format and text scale. Keep in
  /// step with _Meta. Real width, because browsers drop trailing spaces.
  double _metaWidth(BuildContext context, ChatMessage m, bool mine) {
    final tp = TextPainter(
      text: TextSpan(text: '${m.isEdited ? 'edited ' : ''}${bubbleTime(m.createdAt)}', style: DefaultTextStyle.of(context).style.copyWith(fontSize: 11)),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    var w = tp.width + 8; // gap between text and meta
    tp.dispose();
    if (mine && !m.isBot) w += 19; // tick (16) + spacing
    if (m.isStarred) w += 13;
    if (m.isPinned) w += 13;
    if (m.expiresAt != null) w += 13;
    return w;
  }
}

class _Meta extends StatelessWidget {
  const _Meta({required this.message, required this.mine, required this.color, required this.tick, required this.onRetry});
  final ChatMessage message;
  final bool mine;
  final Color color;
  final Color tick;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final m = message;
    Widget? status;
    if (mine && !m.isBot) {
      status = switch (m.sendState) {
        SendState.sending => Icon(Icons.schedule_rounded, size: 13, color: color),
        SendState.failed => GestureDetector(onTap: onRetry, child: Icon(Icons.error_rounded, size: 15, color: context.c.danger)),
        SendState.sent => switch (m.deliveryStatus) {
            'read' => Icon(Icons.done_all_rounded, size: 16, color: tick),
            'delivered' => Icon(Icons.done_all_rounded, size: 16, color: color),
            _ => Icon(Icons.done_rounded, size: 16, color: color),
          },
      };
    }
    return Row(mainAxisSize: MainAxisSize.min, children: [
      if (m.expiresAt != null && !m.isDeleted) ...[Icon(Icons.timer_outlined, size: 11, color: color), const SizedBox(width: 2)],
      if (m.isPinned && !m.isDeleted) ...[Icon(Icons.push_pin_rounded, size: 11, color: color), const SizedBox(width: 2)],
      if (m.isStarred) ...[Icon(Icons.star_rounded, size: 11, color: color), const SizedBox(width: 2)],
      if (m.isEdited && !m.isDeleted) Text('edited ', style: TextStyle(fontSize: 11, color: color)),
      Text(bubbleTime(m.createdAt), style: TextStyle(fontSize: 11, color: color)),
      if (status != null) ...[const SizedBox(width: 3), status],
    ]);
  }
}

class _Quote extends StatelessWidget {
  const _Quote({required this.author, required this.text, required this.mine, required this.theme});
  final String author;
  final String text;
  final bool mine;
  final ResolvedChatTheme theme;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final fg = mine ? theme.outText : c.text;
    final accent = mine ? theme.outText : c.primary;
    return Container(
      margin: const EdgeInsets.only(bottom: 5),
      padding: const EdgeInsets.fromLTRB(8, 5, 8, 5),
      decoration: BoxDecoration(
        color: (mine ? Colors.black : c.primary).withValues(alpha: mine ? 0.12 : 0.07),
        borderRadius: BorderRadius.circular(8),
        border: Border(left: BorderSide(color: accent, width: 3)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(author, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: accent), maxLines: 1),
        Text(text, style: TextStyle(fontSize: 13, color: fg.withValues(alpha: 0.85)), maxLines: 2, overflow: TextOverflow.ellipsis),
      ]),
    );
  }
}

/// Stable per-person name colour in groups and channels.
Color _nameColor(String name) {
  const palette = [
    Color(0xFF2563EB),
    Color(0xFFDB2777),
    Color(0xFF059669),
    Color(0xFFD97706),
    Color(0xFF7C3AED),
    Color(0xFFDC2626),
    Color(0xFF0891B2),
    Color(0xFFEA580C),
  ];
  return palette[name.codeUnits.fold<int>(0, (a, b) => a + b) % palette.length];
}

Color nameColor(String name) => _nameColor(name);

/// Header of a Nexa reply that is not an answer.
String _noticeLabel(int code) => switch (code) {
      429 => 'Timo · limit reached',
      403 => 'Timo · unavailable',
      _ => 'Timo · could not answer',
    };

/// Channel layout: flat rows (avatar, coloured name, time, text). Easier to
/// read than bubbles when many people talk.
class ChannelRow extends StatelessWidget {
  const ChannelRow({
    super.key,
    required this.message,
    required this.group,
    required this.onLongPress,
    required this.onReply,
    required this.onRetry,
    required this.onReact,
    this.onShowReactors,
    required this.myId,
    required this.baseUrl,
    this.streaming = false,
    this.onVote,
    this.onClosePoll,
    this.onOpenThread,
  });

  final void Function(Set<int> optionIds)? onVote;
  final VoidCallback? onClosePoll;

  /// Null hides the "N replies" link (e.g. inside the thread itself).
  final VoidCallback? onOpenThread;
  final ChatMessage message;
  final BubbleGroup group;
  final VoidCallback onLongPress;
  final VoidCallback onReply;
  final VoidCallback onRetry;
  final void Function(String emoji) onReact;

  /// Long-press on a reaction chip: who reacted.
  final VoidCallback? onShowReactors;
  final int myId;
  final String baseUrl;
  final bool streaming;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final m = message;
    return InkWell(
      onLongPress: m.isDeleted || m.isLocal ? null : onLongPress,
      child: Container(
        padding: EdgeInsets.fromLTRB(16, group.first ? 10 : 2, 16, 2),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: 38,
            child: group.first
                ? (m.isBot ? const Avatar(name: 'Timo', kind: AvatarKind.nexa, size: 36) : Avatar(name: m.user.name, imageUrl: m.user.imageUrl(baseUrl), size: 36))
                : null,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (group.first)
                Row(children: [
                  Flexible(
                    child: Text(
                      m.isBot ? 'Timo' : m.user.name,
                      style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: m.isBot ? c.nexa : _nameColor(m.user.name)),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(bubbleTime(m.createdAt), style: TextStyle(fontSize: 12, color: c.text3)),
                  if (m.isPinned && !m.isDeleted) ...[const SizedBox(width: 4), Icon(Icons.push_pin_rounded, size: 12, color: c.text3)],
                  if (m.sendState == SendState.sending) ...[const SizedBox(width: 4), Icon(Icons.schedule_rounded, size: 12, color: c.text3)],
                  if (m.sendState == SendState.failed) ...[
                    const SizedBox(width: 4),
                    GestureDetector(onTap: onRetry, child: Icon(Icons.error_rounded, size: 14, color: c.danger)),
                  ],
                ]),
              if (m.parentPreview != null && m.parentId != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2, bottom: 2),
                  child: Text(m.quoteHidden ? '↩ $kBlockedQuotePlaceholder' : '↩ ${m.parentAuthor}: ${m.parentPreview}', style: TextStyle(fontSize: 12.5, color: c.text2), maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
              if (m.isDeleted)
                Text('This message was deleted', style: TextStyle(fontStyle: FontStyle.italic, color: c.text2, fontSize: 14.5))
              else if (m.poll != null)
                Container(
                  margin: const EdgeInsets.only(top: 4),
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                  decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(12), border: Border.all(color: c.divider)),
                  child: PollCard(poll: m.poll!, fg: c.text, meta: c.text2, accent: c.primary, onVote: onVote ?? (_) {}, onClose: onClosePoll),
                )
              else if (m.isBot)
                NexaMarkdown(
                  m.content + (streaming ? ' ▍' : ''),
                  style: TextStyle(fontSize: 15, height: 1.4, color: m.noticeCode != null ? c.away : c.text),
                  linkColor: c.primary,
                  codeBg: c.surface2,
                )
              else if (m.content.trim() != kAttachmentPlaceholder || (m.attachments.isEmpty && m.uploads.isEmpty))
                MessageText(
                  m.content + (streaming ? ' ▍' : ''),
                  style: TextStyle(fontSize: 15, height: 1.4, color: c.text),
                  mentionColor: c.primary,
                  linkColor: c.primary,
                  mentionBg: c.mentionBg,
                ),
              if (m.isEdited && !m.isDeleted) Text('(edited)', style: TextStyle(fontSize: 11.5, color: c.text3)),
              if (!m.isDeleted && (m.attachments.isNotEmpty || m.uploads.isNotEmpty))
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: MessageMedia(message: m, fg: c.text, meta: c.text2, accent: c.primary, onRetry: onRetry),
                ),
              if (m.reactions.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Wrap(spacing: 4, runSpacing: 4, children: [
                    for (final r in m.reactions)
                      GestureDetector(
                        onTap: () => onReact(r.emoji),
                        onLongPress: onShowReactors,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(
                            color: r.userIds.contains(myId) ? c.primarySoft : c.surface2,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: r.userIds.contains(myId) ? c.primary.withValues(alpha: 0.4) : Colors.transparent),
                          ),
                          child: Text('${r.emoji} ${r.count}', style: TextStyle(fontSize: 12.5, color: c.text)),
                        ),
                      ),
                  ]),
                ),
              if (m.repliesCount > 0 && onOpenThread != null)
                InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: onOpenThread,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.forum_outlined, size: 15, color: c.primary),
                      const SizedBox(width: 5),
                      Text('${m.repliesCount} ${m.repliesCount == 1 ? 'reply' : 'replies'}',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.primary)),
                      Icon(Icons.chevron_right_rounded, size: 16, color: c.primary),
                    ]),
                  ),
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}
