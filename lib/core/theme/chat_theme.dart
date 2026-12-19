import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_colors.dart';

enum WallpaperKind { solid, doodle, gradient, photo }

/// Wallpaper + bubble colours for one brightness.
@immutable
class ChatPalette {
  const ChatPalette({
    required this.kind,
    required this.wallpaper,
    this.wallpaper2,
    this.doodle = const Color(0x00000000),
    required this.outBubble,
    required this.inBubble,
  });

  final WallpaperKind kind;
  final Color wallpaper;

  /// Second gradient stop.
  final Color? wallpaper2;

  /// Doodle icon colour (usually a low-alpha tint of the wallpaper).
  final Color doodle;
  final Color outBubble;
  final Color inBubble;
}

@immutable
class ChatThemePreset {
  const ChatThemePreset({required this.id, required this.name, required this.light, required this.dark});
  final String id;
  final String name;
  final ChatPalette light;
  final ChatPalette dark;

  ChatPalette of(Brightness b) => b == Brightness.dark ? dark : light;
}

const chatPresets = <ChatThemePreset>[
  ChatThemePreset(
    id: 'default',
    name: 'Default',
    light: ChatPalette(kind: WallpaperKind.solid, wallpaper: Color(0xFFF4F6FA), outBubble: Color(0xFF2563EB), inBubble: Color(0xFFFFFFFF)),
    dark: ChatPalette(kind: WallpaperKind.solid, wallpaper: Color(0xFF0E131C), outBubble: Color(0xFF2F6FEB), inBubble: Color(0xFF1C2330)),
  ),
  ChatThemePreset(
    id: 'doodle',
    name: 'Doodle',
    light: ChatPalette(kind: WallpaperKind.doodle, wallpaper: Color(0xFFEFEAE2), doodle: Color(0x14000000), outBubble: Color(0xFFD9FDD3), inBubble: Color(0xFFFFFFFF)),
    dark: ChatPalette(kind: WallpaperKind.doodle, wallpaper: Color(0xFF0B141A), doodle: Color(0x0FFFFFFF), outBubble: Color(0xFF005C4B), inBubble: Color(0xFF202C33)),
  ),
  ChatThemePreset(
    id: 'ocean',
    name: 'Ocean',
    light: ChatPalette(kind: WallpaperKind.gradient, wallpaper: Color(0xFFE0F2FE), wallpaper2: Color(0xFFEDE9FE), outBubble: Color(0xFF0369A1), inBubble: Color(0xFFFFFFFF)),
    dark: ChatPalette(kind: WallpaperKind.gradient, wallpaper: Color(0xFF082F49), wallpaper2: Color(0xFF1E1B4B), outBubble: Color(0xFF0369A1), inBubble: Color(0xFF16213A)),
  ),
  ChatThemePreset(
    id: 'sakura',
    name: 'Sakura',
    light: ChatPalette(kind: WallpaperKind.doodle, wallpaper: Color(0xFFFDF0EC), doodle: Color(0x18E8542F), outBubble: Color(0xFFC2410C), inBubble: Color(0xFFFFFFFF)),
    dark: ChatPalette(kind: WallpaperKind.doodle, wallpaper: Color(0xFF1F1412), doodle: Color(0x14FFB4A2), outBubble: Color(0xFFC2410C), inBubble: Color(0xFF2A1D1A)),
  ),
  ChatThemePreset(
    id: 'forest',
    name: 'Forest',
    light: ChatPalette(kind: WallpaperKind.gradient, wallpaper: Color(0xFFECFDF5), wallpaper2: Color(0xFFF7FEE7), outBubble: Color(0xFF047857), inBubble: Color(0xFFFFFFFF)),
    dark: ChatPalette(kind: WallpaperKind.gradient, wallpaper: Color(0xFF052E26), wallpaper2: Color(0xFF14260B), outBubble: Color(0xFF047857), inBubble: Color(0xFF15302A)),
  ),
  ChatThemePreset(
    id: 'lavender',
    name: 'Lavender',
    light: ChatPalette(kind: WallpaperKind.doodle, wallpaper: Color(0xFFF5F3FF), doodle: Color(0x187C3AED), outBubble: Color(0xFF7C3AED), inBubble: Color(0xFFFFFFFF)),
    dark: ChatPalette(kind: WallpaperKind.doodle, wallpaper: Color(0xFF15102A), doodle: Color(0x14C4B5FD), outBubble: Color(0xFF6D28D9), inBubble: Color(0xFF221A3D)),
  ),
  ChatThemePreset(
    id: 'midnight',
    name: 'Midnight',
    light: ChatPalette(kind: WallpaperKind.gradient, wallpaper: Color(0xFF1E293B), wallpaper2: Color(0xFF312E81), outBubble: Color(0xFF4F46E5), inBubble: Color(0xFFF8FAFC)),
    dark: ChatPalette(kind: WallpaperKind.gradient, wallpaper: Color(0xFF020617), wallpaper2: Color(0xFF1E1B4B), outBubble: Color(0xFF4F46E5), inBubble: Color(0xFF1E293B)),
  ),
  ChatThemePreset(
    id: 'mono',
    name: 'Mono',
    light: ChatPalette(kind: WallpaperKind.solid, wallpaper: Color(0xFFFFFFFF), outBubble: Color(0xFF111827), inBubble: Color(0xFFF2F4F7)),
    dark: ChatPalette(kind: WallpaperKind.solid, wallpaper: Color(0xFF000000), outBubble: Color(0xFFE5E7EB), inBubble: Color(0xFF1C1C1E)),
  ),
];

ChatThemePreset presetById(String? id) => chatPresets.firstWhere((p) => p.id == id, orElse: () => chatPresets.first);

/// What the user picked (globally, or for one chat).
@immutable
class ChatAppearance {
  const ChatAppearance({this.presetId = 'default', this.outBubble, this.photo, this.dim = 0.25, this.blur = 0});

  final String presetId;

  /// Custom own-bubble colour; null = preset colour.
  final Color? outBubble;

  /// Custom wallpaper photo (JPEG bytes, downscaled on pick).
  final Uint8List? photo;

  /// Darkens the wallpaper (applied in dark mode, and to photos always).
  final double dim;
  final double blur;

  ChatAppearance copyWith({String? presetId, Color? outBubble, bool clearOut = false, Uint8List? photo, bool clearPhoto = false, double? dim, double? blur}) =>
      ChatAppearance(
        presetId: presetId ?? this.presetId,
        outBubble: clearOut ? null : (outBubble ?? this.outBubble),
        photo: clearPhoto ? null : (photo ?? this.photo),
        dim: dim ?? this.dim,
        blur: blur ?? this.blur,
      );

  Map<String, dynamic> toJson() => {
        'preset': presetId,
        if (outBubble != null) 'out': outBubble!.toARGB32(),
        if (photo != null) 'photo': base64Encode(photo!),
        'dim': dim,
        'blur': blur,
      };

  static ChatAppearance fromJson(Map<String, dynamic> j) => ChatAppearance(
        presetId: '${j['preset'] ?? 'default'}',
        outBubble: j['out'] is int ? Color(j['out'] as int) : null,
        photo: j['photo'] is String ? base64Decode(j['photo'] as String) : null,
        dim: (j['dim'] as num?)?.toDouble() ?? 0.25,
        blur: (j['blur'] as num?)?.toDouble() ?? 0,
      );
}

/// Everything a chat screen needs to paint itself.
@immutable
class ResolvedChatTheme {
  const ResolvedChatTheme({required this.palette, required this.appearance, required this.brightness});
  final ChatPalette palette;
  final ChatAppearance appearance;
  final Brightness brightness;

  Color get outBubble => appearance.outBubble ?? palette.outBubble;
  Color get inBubble => palette.inBubble;
  Color get outText => onColor(outBubble);
  Color get inText => onColor(inBubble);

  /// Meta text (time, ticks) inside a bubble.
  Color outMeta(AppColors c) => outText.withValues(alpha: 0.72);
  Color inMeta(AppColors c) => c.text2;

  bool get hasPhoto => appearance.photo != null;

  /// Text drawn straight on the wallpaper (date chips, system lines).
  Color chipBg(AppColors c) => brightness == Brightness.dark ? const Color(0xCC1C2330) : const Color(0xE6FFFFFF);
}

class ChatThemeState {
  const ChatThemeState({this.global = const ChatAppearance(), this.perChat = const {}});
  final ChatAppearance global;

  /// Keyed by "dm:12" / "channel:5".
  final Map<String, ChatAppearance> perChat;

  ChatAppearance forChat(String? key) => (key != null ? perChat[key] : null) ?? global;
}

class ChatThemeNotifier extends StateNotifier<ChatThemeState> {
  ChatThemeNotifier() : super(const ChatThemeState()) {
    _load();
  }

  static const _key = 'chatTheme.v1';

  Future<void> _load() async {
    final raw = (await SharedPreferences.getInstance()).getString(_key);
    if (raw == null) return;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      state = ChatThemeState(
        global: ChatAppearance.fromJson(Map<String, dynamic>.from(j['global'] as Map? ?? {})),
        perChat: (j['chats'] as Map? ?? {}).map((k, v) => MapEntry('$k', ChatAppearance.fromJson(Map<String, dynamic>.from(v as Map)))),
      );
    } catch (_) {}
  }

  Future<void> _save() async {
    (await SharedPreferences.getInstance()).setString(
      _key,
      jsonEncode({'global': state.global.toJson(), 'chats': state.perChat.map((k, v) => MapEntry(k, v.toJson()))}),
    );
  }

  /// [chatKey] null = the default for every chat.
  Future<void> update(String? chatKey, ChatAppearance value) async {
    state = chatKey == null
        ? ChatThemeState(global: value, perChat: state.perChat)
        : ChatThemeState(global: state.global, perChat: {...state.perChat, chatKey: value});
    await _save();
  }

  Future<void> resetChat(String chatKey) async {
    state = ChatThemeState(global: state.global, perChat: {...state.perChat}..remove(chatKey));
    await _save();
  }
}

final chatThemeProvider = StateNotifierProvider<ChatThemeNotifier, ChatThemeState>((ref) => ChatThemeNotifier());

ResolvedChatTheme resolveChatTheme(ChatAppearance a, Brightness b) =>
    ResolvedChatTheme(palette: presetById(a.presetId).of(b), appearance: a, brightness: b);

/// Paints the chat background: solid, gradient, doodle pattern or a photo
/// (with blur and dim).
class ChatWallpaper extends StatelessWidget {
  const ChatWallpaper({super.key, required this.theme, this.child});
  final ResolvedChatTheme theme;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final p = theme.palette;
    final a = theme.appearance;
    final dark = theme.brightness == Brightness.dark;

    Widget layer;
    if (a.photo != null) {
      Widget img = Image.memory(a.photo!, fit: BoxFit.cover, gaplessPlayback: true, width: double.infinity, height: double.infinity);
      if (a.blur > 0) {
        img = ImageFiltered(imageFilter: ui.ImageFilter.blur(sigmaX: a.blur, sigmaY: a.blur), child: img);
      }
      layer = Stack(fit: StackFit.expand, children: [
        img,
        ColoredBox(color: Colors.black.withValues(alpha: (dark ? a.dim + 0.15 : a.dim).clamp(0.0, 0.85))),
      ]);
    } else {
      final decoration = switch (p.kind) {
        WallpaperKind.gradient => BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [p.wallpaper, p.wallpaper2 ?? p.wallpaper],
            ),
          ),
        _ => BoxDecoration(color: p.wallpaper),
      };
      layer = DecoratedBox(
        decoration: decoration,
        child: p.kind == WallpaperKind.doodle
            ? RepaintBoundary(child: CustomPaint(painter: DoodlePainter(p.doodle), size: Size.infinite))
            : const SizedBox.expand(),
      );
    }

    return Stack(fit: StackFit.expand, children: [layer, ?child]);
  }
}

/// Work-themed doodle pattern (our own, not WhatsApp's): chat bubbles,
/// clocks, calendars, briefcases... drawn from the icon font.
class DoodlePainter extends CustomPainter {
  DoodlePainter(this.color);
  final Color color;

  static const _icons = <IconData>[
    Icons.chat_bubble_outline_rounded,
    Icons.schedule_rounded,
    Icons.work_outline_rounded,
    Icons.event_outlined,
    Icons.coffee_outlined,
    Icons.emoji_emotions_outlined,
    Icons.star_outline_rounded,
    Icons.lightbulb_outline_rounded,
    Icons.rocket_launch_outlined,
    Icons.favorite_border_rounded,
    Icons.music_note_outlined,
    Icons.mail_outline_rounded,
  ];

  @override
  void paint(Canvas canvas, Size size) {
    if (color.a == 0) return;
    const cell = 64.0;
    final rnd = math.Random(7);
    var row = 0;
    for (var y = -cell / 2; y < size.height + cell; y += cell, row++) {
      final offset = row.isOdd ? cell / 2 : 0.0;
      for (var x = -cell / 2 + offset; x < size.width + cell; x += cell) {
        final icon = _icons[rnd.nextInt(_icons.length)];
        final tp = TextPainter(
          text: TextSpan(
            text: String.fromCharCode(icon.codePoint),
            style: TextStyle(fontFamily: icon.fontFamily, package: icon.fontPackage, fontSize: 22 + rnd.nextDouble() * 6, color: color),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        canvas.save();
        canvas.translate(x, y);
        canvas.rotate((rnd.nextDouble() - 0.5) * 0.9);
        tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
        canvas.restore();
      }
    }
  }

  @override
  bool shouldRepaint(DoodlePainter old) => old.color != color;
}
