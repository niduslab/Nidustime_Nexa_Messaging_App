import 'package:flutter/material.dart';
import 'timu_mascot.dart';
import 'package:intl/intl.dart';

import '../theme/app_colors.dart';

/// Chat-list time: 10:42 · Yesterday · Mon · 12/10/26
String listTime(DateTime t) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(t.year, t.month, t.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return DateFormat.jm().format(t);
  if (diff == 1) return 'Yesterday';
  if (diff < 7) return DateFormat.E().format(t);
  return DateFormat('dd/MM/yy').format(t);
}

/// Date chip in a conversation: Today · Yesterday · Monday, 14 Oct
String dayLabel(DateTime t) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final diff = today.difference(DateTime(t.year, t.month, t.day)).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  if (diff < 7) return DateFormat.EEEE().format(t);
  return DateFormat(t.year == now.year ? 'EEE, d MMM' : 'd MMM yyyy').format(t);
}

String bubbleTime(DateTime t) => DateFormat.jm().format(t);

bool sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

/// Gradient pairs for letter avatars (stable per name).
const _avatarGradients = [
  [Color(0xFF60A5FA), Color(0xFF2563EB)],
  [Color(0xFFF472B6), Color(0xFFDB2777)],
  [Color(0xFF34D399), Color(0xFF059669)],
  [Color(0xFFFBBF24), Color(0xFFD97706)],
  [Color(0xFFA78BFA), Color(0xFF7C3AED)],
  [Color(0xFFF87171), Color(0xFFDC2626)],
  [Color(0xFF22D3EE), Color(0xFF0891B2)],
  [Color(0xFFFB923C), Color(0xFFEA580C)],
];

String initials(String name) {
  final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
  if (parts.isEmpty) return '?';
  final a = parts.first.characters.first;
  final b = parts.length > 1 ? parts.last.characters.first : '';
  return (a + b).toUpperCase();
}

enum AvatarKind { person, group, channel, nexa }

class Avatar extends StatelessWidget {
  const Avatar({
    super.key,
    required this.name,
    this.imageUrl,
    this.size = 50,
    this.online = false,
    this.kind = AvatarKind.person,
    this.channelPrivate = false,
    this.animate = false,
    this.emotion = TimuEmotion.neutral,
  });

  final String name;
  final String? imageUrl;
  final double size;
  final bool online;
  final AvatarKind kind;
  final bool channelPrivate;

  /// Nexa only: animate the owl (use for a few big avatars, not list rows).
  final bool animate;
  final TimuEmotion emotion;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final g = _avatarGradients[name.codeUnits.fold<int>(0, (a, b) => a + b) % _avatarGradients.length];

    // The bot user also arrives as a plain person named "Nexa".
    final effKind = kind == AvatarKind.person && name.trim().toLowerCase() == 'nexa' || name.trim().toLowerCase() == 'timo' ? AvatarKind.nexa : kind;

    Widget inner;
    switch (effKind) {
      case AvatarKind.nexa:
        inner = DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.white,
            border: Border.all(color: const Color(0xFF22D3EE).withValues(alpha: 0.35), width: size > 40 ? 2 : 1.2),
          ),
          child: Padding(
            padding: EdgeInsets.all(size * 0.1),
            // The in-app assistant is Timu (the HR bot); Nexa is the app itself.
            child: ClipOval(child: TimuMascot(animate: animate, cycle: animate, emotion: emotion)),
          ),
        );
      case AvatarKind.channel:
        inner = DecoratedBox(
          decoration: BoxDecoration(shape: BoxShape.circle, color: c.primarySoft),
          child: Center(
            child: Icon(channelPrivate ? Icons.lock_outline_rounded : Icons.tag_rounded, color: c.primary, size: size * 0.46),
          ),
        );
      case AvatarKind.group:
        inner = DecoratedBox(
          decoration: BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(colors: g, begin: Alignment.topLeft, end: Alignment.bottomRight)),
          child: Center(child: Icon(Icons.groups_rounded, color: Colors.white, size: size * 0.5)),
        );
      case AvatarKind.person:
        final letters = DecoratedBox(
          decoration: BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(colors: g, begin: Alignment.topLeft, end: Alignment.bottomRight)),
          child: Center(
            child: Text(initials(name), style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: size * 0.36)),
          ),
        );
        inner = (imageUrl ?? '').isEmpty
            ? letters
            : ClipOval(
                child: Image.network(
                  imageUrl!,
                  fit: BoxFit.cover,
                  width: size,
                  height: size,
                  errorBuilder: (_, _, _) => letters,
                ),
              );
    }

    // Channels and groups can have an uploaded icon; the glyph is the fallback.
    if ((kind == AvatarKind.channel || kind == AvatarKind.group) && (imageUrl ?? '').isNotEmpty) {
      final glyph = inner;
      inner = ClipOval(child: Image.network(imageUrl!, fit: BoxFit.cover, width: size, height: size, errorBuilder: (_, _, _) => glyph));
    }

    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(child: inner),
          if (online)
            Positioned(
              right: 0,
              bottom: 0,
              child: Container(
                width: size * 0.28,
                height: size * 0.28,
                decoration: BoxDecoration(color: c.online, shape: BoxShape.circle, border: Border.all(color: c.bg, width: 2)),
              ),
            ),
        ],
      ),
    );
  }
}

/// Unread count pill (muted chats use a grey pill).
class CountBadge extends StatelessWidget {
  const CountBadge(this.count, {super.key, this.muted = false});
  final int count;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Container(
      constraints: const BoxConstraints(minWidth: 22),
      height: 22,
      padding: const EdgeInsets.symmetric(horizontal: 7),
      alignment: Alignment.center,
      decoration: BoxDecoration(color: muted ? c.text3 : c.unread, borderRadius: BorderRadius.circular(11)),
      child: Text(count > 999 ? '999+' : '$count', style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
    );
  }
}

/// Grey placeholder shapes while the first load runs (no spinners).
class SkeletonTile extends StatelessWidget {
  const SkeletonTile({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    Widget bar(double w, double h) => Container(width: w, height: h, decoration: BoxDecoration(color: c.surface2, borderRadius: BorderRadius.circular(6)));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
      child: Row(children: [
        Container(width: 50, height: 50, decoration: BoxDecoration(color: c.surface2, shape: BoxShape.circle)),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [bar(140, 13), const SizedBox(height: 8), bar(220, 11)]),
        ),
      ]),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, this.message, this.action, this.onAction});
  final IconData icon;
  final String title;
  final String? message;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(color: c.primarySoft, shape: BoxShape.circle),
            child: Icon(icon, color: c.primary, size: 30),
          ),
          const SizedBox(height: 14),
          Text(title, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: c.text), textAlign: TextAlign.center),
          if (message != null) ...[
            const SizedBox(height: 6),
            Text(message!, style: TextStyle(fontSize: 14, color: c.text2), textAlign: TextAlign.center),
          ],
          if (action != null) ...[
            const SizedBox(height: 16),
            TextButton(onPressed: onAction, child: Text(action!)),
          ],
        ]),
      ),
    );
  }
}

/// Thin banner while the realtime socket is reconnecting.
class ConnectionBanner extends StatelessWidget {
  const ConnectionBanner({super.key, required this.visible});
  final bool visible;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return AnimatedSize(
      duration: const Duration(milliseconds: 200),
      child: visible
          ? Container(
              width: double.infinity,
              color: c.surface2,
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.6, color: c.text2)),
                const SizedBox(width: 8),
                Text('Connecting…', style: TextStyle(fontSize: 12.5, color: c.text2, fontWeight: FontWeight.w500)),
              ]),
            )
          : const SizedBox(width: double.infinity),
    );
  }
}
