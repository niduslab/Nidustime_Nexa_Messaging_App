import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/ui/kit.dart';
import '../../nexa/assistant_commands.dart';
import '../models.dart';
import 'voice.dart';

enum _Rec { idle, holding, locked }

/// Message composer: pill text field with attach / camera, and a round
/// button that sends text or, when empty, records a voice note (hold to
/// record, slide up to lock, slide left to cancel). Reply / edit preview
/// strip above it.
class InputBar extends StatefulWidget {
  const InputBar({
    super.key,
    required this.onSend,
    required this.onTyping,
    this.onAttach,
    this.onCamera,
    this.onVoice,
    this.onError,
    this.replyTo,
    this.editing,
    this.onCancelContext,
    this.hint = 'Message',
    this.accent,
    this.mentionables = const [],
    this.mentionNexa = false,
    this.commands,
    this.searchPeople,
    this.persona = 'employee',
  });

  /// Timo chat only: shapes the "/" group headings (Team vs People).
  final String persona;

  /// Timo chat only: "/" commands for the typed query (null = no "/" menu).
  final List<SlashCommand> Function(String query)? commands;

  /// Timo chat only: directory lookup for "@" (replaces the member list).
  final Future<List<AssistantPerson>> Function(String query)? searchPeople;

  /// People offered after typing "@".
  final List<ChatUser> mentionables;

  /// Offer "@nexa" too (groups and channels; Nexa answers there).
  final bool mentionNexa;

  final void Function(String text) onSend;
  final VoidCallback onTyping;

  /// Null hides the button (e.g. the Nexa chat).
  final VoidCallback? onAttach;
  final VoidCallback? onCamera;
  final void Function(PickedMedia note)? onVoice;
  final void Function(String message)? onError;
  final ChatMessage? replyTo;
  final ChatMessage? editing;
  final VoidCallback? onCancelContext;
  final String hint;

  /// Send button colour (follows the chat theme's own-bubble colour).
  final Color? accent;

  @override
  State<InputBar> createState() => InputBarState();
}

class InputBarState extends State<InputBar> with SingleTickerProviderStateMixin {
  final _text = TextEditingController();
  final focus = FocusNode();
  final _rec = VoiceRecorder();
  late final AnimationController _blink;

  _Rec _phase = _Rec.idle;
  Offset _drag = Offset.zero;
  Future<String?>? _starting;

  static const _cancelAt = -110.0;
  static const _lockAt = -80.0;

  bool get _hasText => _text.text.trim().isNotEmpty;
  bool get _canRecord => widget.onVoice != null && widget.editing == null && !_hasText;

  @override
  void initState() {
    super.initState();
    // Created here, not lazily: a lazy controller was first built inside
    // dispose() (when no voice note was recorded) and threw.
    _blink = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
    _rec.addListener(() => mounted ? setState(() {}) : null);
  }

  @override
  void didUpdateWidget(InputBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.editing != null && widget.editing != oldWidget.editing) {
      _text.text = widget.editing!.content;
      _text.selection = TextSelection.collapsed(offset: _text.text.length);
      focus.requestFocus();
    }
    if (widget.replyTo != null && widget.replyTo != oldWidget.replyTo) focus.requestFocus();
  }

  /// Puts text back after a refused send: replaces an empty composer, else
  /// goes after what was typed meanwhile.
  void restoreText(String v) => setText(_text.text.trim().isEmpty ? v : '${_text.text.trimRight()} $v');

  /// Pre-fill (e.g. a question passed to Nexa from search).
  void setText(String v) {
    _text.text = v;
    _text.selection = TextSelection.collapsed(offset: v.length);
    setState(() {});
  }

  void _send() {
    if (!_hasText) return;
    widget.onSend(_text.text);
    _text.clear();
    _debounce?.cancel();
    setState(() {
      _cmds = const [];
      _people = const [];
      _searching = false;
      _peopleQuery = '';
    });
  }

  // ------------------------------------------------------------- mentions

  /// "@query" right before the cursor, or null.
  static final _mentionAt = RegExp(r'(^|\s)@([^\s@]{0,30})$');
  List<ChatUser> _suggestions = const [];

  // Timo chat: "/" commands and the directory-backed "@" picker.
  static final _slashAt = RegExp(r'(^|\s)/([\w-]*)$');
  static final _aiMentionAt = RegExp(r'(^|\s)@([^\s@/]*(?: [^\s@/]*)?)$');
  List<SlashCommand> _cmds = const [];
  List<AssistantPerson> _people = const [];
  bool _searching = false;
  String _peopleQuery = '';
  Timer? _debounce;

  void _updateAssistant() {
    final sel = _text.selection;
    final before = sel.isValid && sel.isCollapsed ? _text.text.substring(0, sel.baseOffset) : null;
    final slash = before == null || widget.commands == null ? null : _slashAt.firstMatch(before);
    final at = before == null || widget.searchPeople == null ? null : _aiMentionAt.firstMatch(before);

    _cmds = slash == null ? const [] : widget.commands!(slash.group(2)!);
    if (at == null) {
      _debounce?.cancel();
      _people = const [];
      _searching = false;
      _peopleQuery = '';
      return;
    }
    final q = at.group(2)!.trim();
    if (q == _peopleQuery) return;
    _peopleQuery = q;
    _debounce?.cancel();
    if (q.isEmpty) {
      _people = const [];
      _searching = false;
      return;
    }
    _searching = true;
    _debounce = Timer(const Duration(milliseconds: 250), () async {
      List<AssistantPerson> found;
      try {
        found = await widget.searchPeople!(q);
      } catch (_) {
        found = const [];
      }
      if (!mounted || q != _peopleQuery) return; // typed on; ignore the stale answer
      setState(() {
        _people = found.take(8).toList();
        _searching = false;
      });
    });
  }

  void _pickCommand(SlashCommand c) {
    final cursor = _text.selection.baseOffset;
    final m = _slashAt.firstMatch(_text.text.substring(0, cursor))!;
    final start = cursor - m.group(2)!.length - 1;
    final before = _text.text.substring(0, start);
    final after = _text.text.substring(cursor);
    if (c.run) {
      HapticFeedback.selectionClick();
      widget.onSend(before + c.prompt + after);
      _text.clear();
      setState(() => _cmds = const []);
      return;
    }
    final body = c.prompt + (c.thenMention ? '@' : '');
    _text.value = TextEditingValue(text: before + body + after, selection: TextSelection.collapsed(offset: (before + body).length));
    setState(() {
      _cmds = const [];
      _updateAssistant(); // "@" right after a command opens the people picker
    });
    focus.requestFocus();
  }

  void _pickPerson(AssistantPerson p) {
    final cursor = _text.selection.baseOffset;
    final before = _text.text.substring(0, cursor);
    final at = before.lastIndexOf('@');
    if (at < 0) return;
    final token = '@${p.name} ';
    _text.value = TextEditingValue(text: _text.text.replaceRange(at, cursor, token), selection: TextSelection.collapsed(offset: at + token.length));
    _debounce?.cancel();
    setState(() {
      _people = const [];
      _searching = false;
      _peopleQuery = '';
    });
    focus.requestFocus();
  }

  Widget _menu(AppColors c, List<Widget> rows) => Container(
        margin: const EdgeInsets.only(bottom: 6, right: 56),
        constraints: const BoxConstraints(maxHeight: 260),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: c.divider),
          boxShadow: [BoxShadow(color: c.shadow, blurRadius: 8)],
        ),
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.symmetric(vertical: 4), children: rows),
      );

  Widget _commandList(AppColors c) {
    final persona = widget.persona;
    String? last;
    final rows = <Widget>[];
    for (final cmd in _cmds) {
      if (cmd.group != last) {
        last = cmd.group;
        rows.add(Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
          child: Text(groupLabel(persona, cmd.group), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: c.text3)),
        ));
      }
      rows.add(ListTile(
        dense: true,
        visualDensity: VisualDensity.compact,
        leading: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(color: c.primarySoft, borderRadius: BorderRadius.circular(10)),
          child: Icon(cmd.icon, size: 18, color: c.primary),
        ),
        title: Row(children: [
          Flexible(child: Text(cmd.title, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w600, color: c.text))),
          const SizedBox(width: 6),
          Text('/${cmd.id}', style: TextStyle(fontSize: 12, color: c.text3)),
        ]),
        subtitle: Text(cmd.hint, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: c.text3)),
        onTap: () => _pickCommand(cmd),
      ));
    }
    return _menu(c, rows);
  }

  Widget _peopleList(AppColors c) => _menu(c, [
        for (final p in _people)
          ListTile(
            dense: true,
            leading: Avatar(name: p.name, size: 30),
            title: Text(p.name, style: TextStyle(fontWeight: FontWeight.w600, color: c.text)),
            subtitle: p.subtitle.isEmpty ? null : Text(p.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: c.text3)),
            onTap: () => _pickPerson(p),
          ),
        if (_searching)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(children: [
              SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 1.6, color: c.text2)),
              const SizedBox(width: 10),
              Text('Searching…', style: TextStyle(fontSize: 13, color: c.text2)),
            ]),
          ),
      ]);

  void _updateMentions() {
    _updateAssistant();
    if (widget.searchPeople != null) {
      _suggestions = const [];
      return;
    }
    final sel = _text.selection;
    if (!sel.isValid || !sel.isCollapsed) {
      _suggestions = const [];
      return;
    }
    final m = _mentionAt.firstMatch(_text.text.substring(0, sel.baseOffset));
    if (m == null) {
      _suggestions = const [];
      return;
    }
    final q = m.group(2)!.toLowerCase();
    final people = widget.mentionables.where((u) => q.isEmpty || u.name.toLowerCase().split(' ').any((w) => w.startsWith(q)) || u.name.toLowerCase().startsWith(q));
    _suggestions = [
      if (widget.mentionNexa && ('timo'.startsWith(q) || 'nexa'.startsWith(q))) const ChatUser(id: -1, name: 'Timo', isBot: true),
      ...people.take(6),
    ];
  }

  void _pickMention(ChatUser u) {
    final cursor = _text.selection.baseOffset;
    final before = _text.text.substring(0, cursor);
    final at = before.lastIndexOf('@');
    if (at < 0) return;
    // The server resolves @"Full Name"; Nexa listens for @nexa.
    final token = u.isBot ? '@nexa ' : (u.name.contains(' ') ? '@"${u.name}" ' : '@${u.name} ');
    final text = _text.text.replaceRange(at, cursor, token);
    _text.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: at + token.length));
    setState(() => _suggestions = const []);
    focus.requestFocus();
  }

  Widget _mentionList(AppColors c) => Container(
        margin: const EdgeInsets.only(bottom: 6, right: 56),
        constraints: const BoxConstraints(maxHeight: 220),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: c.divider),
          boxShadow: [BoxShadow(color: c.shadow, blurRadius: 8)],
        ),
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.symmetric(vertical: 4), children: [
          for (final u in _suggestions)
            ListTile(
              dense: true,
              leading: u.isBot ? const Avatar(name: 'Timo', kind: AvatarKind.nexa, size: 30) : Avatar(name: u.name, size: 30),
              title: Text(u.isBot ? 'Timo' : u.name, style: TextStyle(fontWeight: FontWeight.w600, color: u.isBot ? c.nexa : c.text)),
              subtitle: u.isBot ? Text('Ask the assistant here', style: TextStyle(fontSize: 12, color: c.text3)) : null,
              onTap: () => _pickMention(u),
            ),
        ]),
      );

  // ------------------------------------------------------------- recording

  void _recStart() {
    HapticFeedback.mediumImpact();
    setState(() {
      _phase = _Rec.holding;
      _drag = Offset.zero;
    });
    _blink.repeat(reverse: true);
    _starting = _rec.start().then((err) {
      if (err != null) {
        widget.onError?.call(err);
        _reset();
      }
      return err;
    });
  }

  void _recMove(LongPressMoveUpdateDetails d) {
    if (_phase != _Rec.holding) return;
    final o = d.offsetFromOrigin;
    // Follow one axis at a time, like WhatsApp.
    setState(() => _drag = o.dx.abs() > o.dy.abs() ? Offset(o.dx.clamp(-160, 0), 0) : Offset(0, o.dy.clamp(-120, 0)));
    if (o.dx < _cancelAt) {
      HapticFeedback.lightImpact();
      _recCancel();
    } else if (o.dy < _lockAt) {
      HapticFeedback.selectionClick();
      setState(() {
        _phase = _Rec.locked;
        _drag = Offset.zero;
      });
    }
  }

  void _recRelease() {
    if (_phase == _Rec.holding) _recSend();
  }

  Future<void> _recSend() async {
    final started = await _starting;
    if (started != null) return;
    final note = await _rec.finish();
    _reset();
    if (note == null) {
      widget.onError?.call('Hold to record, release to send');
      return;
    }
    widget.onVoice?.call(note);
  }

  Future<void> _recCancel() async {
    await _starting;
    await _rec.cancel();
    _reset();
  }

  void _reset() {
    _blink.stop();
    if (mounted) {
      setState(() {
        _phase = _Rec.idle;
        _drag = Offset.zero;
      });
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _text.dispose();
    focus.dispose();
    _rec.dispose();
    _blink.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final accent = widget.accent ?? c.primary;
    final ctx = widget.editing ?? widget.replyTo;
    final recording = _phase != _Rec.idle;

    final pill = Container(
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(24),
        boxShadow: [BoxShadow(color: c.shadow, blurRadius: 6, offset: const Offset(0, 1))],
        border: context.isDark ? Border.all(color: c.divider) : null,
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (ctx != null && !recording)
          Container(
            margin: const EdgeInsets.fromLTRB(8, 8, 8, 0),
            padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
            decoration: BoxDecoration(
              color: c.surface2,
              borderRadius: BorderRadius.circular(12),
              border: Border(left: BorderSide(color: accent, width: 3)),
            ),
            child: Row(children: [
              Icon(widget.editing != null ? Icons.edit_rounded : Icons.reply_rounded, size: 18, color: accent),
              const SizedBox(width: 8),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(widget.editing != null ? 'Edit message' : 'Replying to ${ctx.user.name}',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: accent)),
                  Text(ctx.content, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: c.text2)),
                ]),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.close_rounded, size: 18, color: c.text2),
                onPressed: () {
                  if (widget.editing != null) _text.clear();
                  widget.onCancelContext?.call();
                },
              ),
            ]),
          ),
        if (recording) _recordingRow(c) else _textRow(c),
      ]),
    );

    return Material(
      color: Colors.transparent,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (_suggestions.isNotEmpty && !recording) _mentionList(c),
            if (_cmds.isNotEmpty && !recording) _commandList(c),
            if ((_people.isNotEmpty || _searching) && !recording) _peopleList(c),
            Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Expanded(child: pill),
              const SizedBox(width: 8),
              _actionButton(c, accent),
            ]),
          ]),
        ),
      ),
    );
  }

  Widget _textRow(AppColors c) {
    final showExtras = widget.editing == null;
    return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
      if (showExtras && widget.onAttach != null)
        IconButton(
          tooltip: 'Attach',
          icon: Icon(Icons.attach_file_rounded, color: c.text2),
          onPressed: widget.onAttach,
        )
      else
        const SizedBox(width: 16),
      Expanded(
        child: TextField(
          controller: _text,
          focusNode: focus,
          minLines: 1,
          maxLines: 6,
          textCapitalization: TextCapitalization.sentences,
          keyboardType: TextInputType.multiline,
          style: TextStyle(fontSize: 15.5, color: c.text, height: 1.35),
          onChanged: (_) {
            setState(_updateMentions);
            widget.onTyping();
          },
          decoration: InputDecoration(
            hintText: widget.hint,
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(vertical: 13),
          ),
        ),
      ),
      if (showExtras && widget.onCamera != null && !_hasText)
        IconButton(tooltip: 'Camera', icon: Icon(Icons.photo_camera_outlined, color: c.text2), onPressed: widget.onCamera)
      else
        const SizedBox(width: 12),
    ]);
  }

  Widget _recordingRow(AppColors c) {
    final time = Text(fmtClock(_rec.elapsed), style: TextStyle(fontSize: 15, color: c.text, fontFeatures: const [FontFeature.tabularFigures()]));
    if (_phase == _Rec.locked) {
      return SizedBox(
        height: 48,
        child: Row(children: [
          IconButton(tooltip: 'Delete', icon: Icon(Icons.delete_outline_rounded, color: c.danger), onPressed: _recCancel),
          time,
          const SizedBox(width: 10),
          Expanded(child: Waveform(levels: _rec.levels, color: c.text3, playedColor: c.text3, height: 26)),
          const SizedBox(width: 14),
        ]),
      );
    }
    // Holding: the hint slides with the finger and fades towards cancel.
    final pull = (_drag.dx / _cancelAt).clamp(0.0, 1.0);
    return SizedBox(
      height: 48,
      child: Row(children: [
        const SizedBox(width: 14),
        FadeTransition(opacity: _blink, child: Icon(Icons.mic_rounded, color: c.danger, size: 22)),
        const SizedBox(width: 6),
        time,
        Expanded(
          child: Transform.translate(
            offset: Offset(_drag.dx * 0.6, 0),
            child: Opacity(
              opacity: 1 - pull * 0.8,
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(Icons.chevron_left_rounded, color: c.text3, size: 20),
                Text('Slide to cancel', style: TextStyle(color: c.text2, fontSize: 14)),
              ]),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _actionButton(AppColors c, Color accent) {
    Widget circle({required Widget icon, required Color bg, VoidCallback? onTap, double size = 48}) => Material(
          color: bg,
          shape: const CircleBorder(),
          child: InkWell(customBorder: const CircleBorder(), onTap: onTap, child: SizedBox(width: size, height: size, child: Center(child: icon))),
        );

    if (_phase == _Rec.locked) {
      return circle(icon: Icon(Icons.send_rounded, color: onColor(accent), size: 22), bg: accent, onTap: _recSend);
    }

    if (_canRecord || _phase == _Rec.holding) {
      final holding = _phase == _Rec.holding;
      final lockPull = (_drag.dy / _lockAt).clamp(0.0, 1.0);
      final mic = RawGestureDetector(
        gestures: {
          // Starts after a short hold so a tap can show the hint instead.
          LongPressGestureRecognizer: GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
            () => LongPressGestureRecognizer(duration: const Duration(milliseconds: 180)),
            (r) => r
              ..onLongPressStart = ((_) => _recStart())
              ..onLongPressMoveUpdate = _recMove
              ..onLongPressEnd = ((_) => _recRelease())
              ..onLongPressCancel = (() => _phase == _Rec.holding ? _recCancel() : null),
          ),
          TapGestureRecognizer: GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
            TapGestureRecognizer.new,
            (r) => r.onTap = () => widget.onError?.call('Hold to record, release to send'),
          ),
        },
        child: Transform.translate(
          offset: _drag,
          child: AnimatedScale(
            scale: holding ? 1.35 : 1,
            duration: const Duration(milliseconds: 140),
            child: Tooltip(
              message: 'Hold to record',
              child: Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
                child: Icon(Icons.mic_rounded, color: onColor(accent), size: 24),
              ),
            ),
          ),
        ),
      );
      return Stack(clipBehavior: Clip.none, alignment: Alignment.bottomCenter, children: [
        if (holding)
          Positioned(
            bottom: 70 - _drag.dy * 0.3,
            child: IgnorePointer(
              child: Container(
                width: 40,
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(
                  color: c.surface,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [BoxShadow(color: c.shadow, blurRadius: 8)],
                ),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(lockPull > 0.9 ? Icons.lock_rounded : Icons.lock_open_rounded, size: 20, color: Color.lerp(c.text2, accent, lockPull)),
                  const SizedBox(height: 4),
                  Icon(Icons.keyboard_arrow_up_rounded, size: 20, color: c.text3),
                ]),
              ),
            ),
          ),
        mic,
      ]);
    }

    return AnimatedScale(
      scale: _hasText ? 1 : 0.88,
      duration: const Duration(milliseconds: 160),
      child: circle(
        icon: Icon(widget.editing != null ? Icons.check_rounded : Icons.send_rounded, color: _hasText ? onColor(accent) : c.text3, size: 22),
        bg: _hasText ? accent : c.surface2,
        onTap: _hasText ? _send : null,
      ),
    );
  }
}
