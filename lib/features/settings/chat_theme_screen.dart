import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/chat_theme.dart';

/// WhatsApp-style theme picker: presets (wallpaper + bubble), own bubble
/// colour, own photo with blur/dim, global or for one chat. Live preview.
class ChatThemeScreen extends ConsumerStatefulWidget {
  const ChatThemeScreen({super.key, this.chatKey});

  /// "dm:12" to theme one chat; null = default for all chats.
  final String? chatKey;

  @override
  ConsumerState<ChatThemeScreen> createState() => _ChatThemeScreenState();
}

class _ChatThemeScreenState extends ConsumerState<ChatThemeScreen> {
  late ChatAppearance _draft;

  static const _bubbleColors = [
    Color(0xFF2563EB),
    Color(0xFF0EA5E9),
    Color(0xFF059669),
    Color(0xFFD9FDD3),
    Color(0xFF7C3AED),
    Color(0xFFDB2777),
    Color(0xFFE8542F),
    Color(0xFFF59E0B),
    Color(0xFF111827),
    Color(0xFFE5E7EB),
  ];

  @override
  void initState() {
    super.initState();
    _draft = ref.read(chatThemeProvider).forChat(widget.chatKey);
  }

  Future<void> _pickPhoto() async {
    final file = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1280, maxHeight: 1280, imageQuality: 72);
    if (file == null) return;
    final bytes = await file.readAsBytes();
    setState(() => _draft = _draft.copyWith(photo: bytes, dim: _draft.dim < 0.15 ? 0.25 : _draft.dim));
  }

  Future<void> _save() async {
    await ref.read(chatThemeProvider.notifier).update(widget.chatKey, _draft);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final b = Theme.of(context).brightness;
    final resolved = resolveChatTheme(_draft, b);
    final perChat = widget.chatKey != null && ref.watch(chatThemeProvider).perChat.containsKey(widget.chatKey);

    Widget label(String t) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
          child: Text(t, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.text2)),
        );

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.chatKey == null ? 'Chat theme' : 'Theme for this chat'),
        actions: [TextButton(onPressed: _save, child: const Text('Save'))],
      ),
      body: ListView(padding: const EdgeInsets.only(bottom: 32), children: [
        // Live preview.
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: SizedBox(
              height: 230,
              child: ChatWallpaper(
                theme: resolved,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(children: [
                    Align(alignment: Alignment.centerLeft, child: _PreviewBubble(text: 'Meeting at 3 today?', color: resolved.inBubble, fg: resolved.inText, mine: false)),
                    const SizedBox(height: 8),
                    Align(alignment: Alignment.centerRight, child: _PreviewBubble(text: 'Yes, see you in room 2 👍', color: resolved.outBubble, fg: resolved.outText, mine: true)),
                    const SizedBox(height: 8),
                    Align(alignment: Alignment.centerLeft, child: _PreviewBubble(text: 'Great! I will share the deck.', color: resolved.inBubble, fg: resolved.inText, mine: false)),
                  ]),
                ),
              ),
            ),
          ),
        ),
        label('THEMES'),
        SizedBox(
          height: 128,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: chatPresets.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (_, i) {
              final p = chatPresets[i];
              final selected = _draft.presetId == p.id && _draft.photo == null;
              final t = resolveChatTheme(ChatAppearance(presetId: p.id), b);
              return GestureDetector(
                onTap: () => setState(() => _draft = _draft.copyWith(presetId: p.id, clearPhoto: true, clearOut: true)),
                child: Column(children: [
                  Container(
                    width: 82,
                    height: 100,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: selected ? c.primary : c.divider, width: selected ? 2.5 : 1),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: ChatWallpaper(
                        theme: t,
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: Column(children: [
                            Align(alignment: Alignment.centerLeft, child: _MiniBubble(color: t.inBubble, width: 42)),
                            const SizedBox(height: 6),
                            Align(alignment: Alignment.centerRight, child: _MiniBubble(color: t.outBubble, width: 48)),
                            if (selected) ...[
                              const Spacer(),
                              CircleAvatar(radius: 10, backgroundColor: c.primary, child: const Icon(Icons.check_rounded, size: 14, color: Colors.white)),
                            ],
                          ]),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(p.name, style: TextStyle(fontSize: 12, fontWeight: selected ? FontWeight.w700 : FontWeight.w500, color: c.text)),
                ]),
              );
            },
          ),
        ),
        label('YOUR BUBBLE COLOUR'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(spacing: 10, runSpacing: 10, children: [
            GestureDetector(
              onTap: () => setState(() => _draft = _draft.copyWith(clearOut: true)),
              child: _ColorDot(color: presetById(_draft.presetId).of(b).outBubble, selected: _draft.outBubble == null, label: 'Auto'),
            ),
            for (final col in _bubbleColors)
              GestureDetector(
                onTap: () => setState(() => _draft = _draft.copyWith(outBubble: col)),
                child: _ColorDot(color: col, selected: _draft.outBubble == col),
              ),
          ]),
        ),
        label('WALLPAPER'),
        ListTile(
          leading: Icon(Icons.photo_library_outlined, color: c.text),
          title: Text(_draft.photo == null ? 'Choose a photo' : 'Change photo'),
          subtitle: const Text('Use your own picture as the chat background'),
          onTap: _pickPhoto,
          trailing: _draft.photo == null
              ? null
              : IconButton(icon: const Icon(Icons.delete_outline_rounded), onPressed: () => setState(() => _draft = _draft.copyWith(clearPhoto: true))),
        ),
        _Slider(
          icon: Icons.brightness_6_outlined,
          label: 'Dim',
          value: _draft.dim,
          max: 0.7,
          onChanged: (v) => setState(() => _draft = _draft.copyWith(dim: v)),
        ),
        if (_draft.photo != null)
          _Slider(
            icon: Icons.blur_on_rounded,
            label: 'Blur',
            value: _draft.blur,
            max: 12,
            onChanged: (v) => setState(() => _draft = _draft.copyWith(blur: v)),
          ),
        if (perChat)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: OutlinedButton.icon(
              icon: const Icon(Icons.restart_alt_rounded),
              label: const Text('Use the default theme for this chat'),
              onPressed: () async {
                await ref.read(chatThemeProvider.notifier).resetChat(widget.chatKey!);
                if (context.mounted) Navigator.of(context).pop();
              },
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
          child: Text(
            'Light and dark versions are applied automatically. Text colour adjusts so messages stay readable on any colour.',
            style: TextStyle(fontSize: 12.5, color: c.text2),
          ),
        ),
      ]),
    );
  }
}

class _PreviewBubble extends StatelessWidget {
  const _PreviewBubble({required this.text, required this.color, required this.fg, required this.mine});
  final String text;
  final Color color;
  final Color fg;
  final bool mine;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(18),
            topRight: const Radius.circular(18),
            bottomLeft: Radius.circular(mine ? 18 : 6),
            bottomRight: Radius.circular(mine ? 6 : 18),
          ),
        ),
        child: Text(text, style: TextStyle(color: fg, fontSize: 14)),
      );
}

class _MiniBubble extends StatelessWidget {
  const _MiniBubble({required this.color, required this.width});
  final Color color;
  final double width;

  @override
  Widget build(BuildContext context) => Container(width: width, height: 14, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(7)));
}

class _ColorDot extends StatelessWidget {
  const _ColorDot({required this.color, required this.selected, this.label});
  final Color color;
  final bool selected;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: selected ? c.primary : c.divider, width: selected ? 3 : 1),
      ),
      child: label != null
          ? Center(child: Text(label!, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: onColor(color))))
          : (selected ? Icon(Icons.check_rounded, size: 18, color: onColor(color)) : null),
    );
  }
}

class _Slider extends StatelessWidget {
  const _Slider({required this.icon, required this.label, required this.value, required this.max, required this.onChanged});
  final IconData icon;
  final String label;
  final double value;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(children: [
        Icon(icon, color: c.text2),
        const SizedBox(width: 12),
        SizedBox(width: 44, child: Text(label, style: TextStyle(color: c.text))),
        Expanded(child: Slider(value: value.clamp(0, max), max: max, onChanged: onChanged)),
      ]),
    );
  }
}
