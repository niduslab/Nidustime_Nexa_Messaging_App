import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Message text with @mentions and links highlighted.
class MessageText extends StatelessWidget {
  const MessageText(this.text, {super.key, required this.style, required this.mentionColor, required this.linkColor, this.mentionBg, this.trailingWidth});

  final String text;
  final TextStyle style;
  final Color mentionColor;
  final Color linkColor;
  final Color? mentionBg;

  /// Width kept free at the end of the last line for the time/ticks
  /// (WhatsApp style). A real box, because browsers drop trailing spaces
  /// from line width and the time then overlapped the text.
  final double? trailingWidth;

  static final _token = RegExp(r'(@"[^"]+"|@[\w.\-]+|https?://[^\s]+)');

  @override
  Widget build(BuildContext context) {
    final spans = <InlineSpan>[];
    var last = 0;
    for (final m in _token.allMatches(text)) {
      if (m.start > last) spans.add(TextSpan(text: text.substring(last, m.start)));
      final t = m.group(0)!;
      if (t.startsWith('@')) {
        spans.add(TextSpan(
          text: t.replaceAll('"', ''),
          style: TextStyle(color: mentionColor, fontWeight: FontWeight.w600, backgroundColor: mentionBg),
        ));
      } else {
        spans.add(TextSpan(
          text: t,
          style: TextStyle(color: linkColor, decoration: TextDecoration.underline, decorationColor: linkColor),
          recognizer: TapGestureRecognizer()..onTap = () {},
        ));
      }
      last = m.end;
    }
    if (last < text.length) spans.add(TextSpan(text: text.substring(last)));
    if (trailingWidth != null) {
      spans.add(WidgetSpan(child: SizedBox(width: trailingWidth, height: 1)));
    }
    return Text.rich(TextSpan(children: spans), style: style);
  }
}

/// Light Markdown for Nexa replies: headings, bullet / numbered lists,
/// fenced code, inline `code`, **bold**, *italic* / _italic_, links and
/// @mentions. Anything else shows as plain text.
class NexaMarkdown extends StatelessWidget {
  const NexaMarkdown(this.text, {super.key, required this.style, required this.linkColor, required this.codeBg, this.trailingWidth});

  final String text;
  final TextStyle style;
  final Color linkColor;
  final Color codeBg;

  /// Room for the time on the last line (see [MessageText.trailingWidth]).
  final double? trailingWidth;

  static final _bullet = RegExp(r'^\s*[-*•]\s+(.*)$');
  static final _numbered = RegExp(r'^\s*(\d+)[.)]\s+(.*)$');
  static final _heading = RegExp(r'^(#{1,6})\s+(.*)$');
  static final _inline = RegExp(r'(`[^`]+`|\*\*[^*]+\*\*|__[^_]+__|\*[^*\s][^*]*\*|_[^_\s][^_]*_|https?://[^\s)]+|@"[^"]+"|@[\w.\-]+)');

  static final _tableRule = RegExp(r'^\|?\s*:?-{2,}:?\s*(\|\s*:?-{2,}:?\s*)*\|?$');
  static final _hr = RegExp(r'^(-{3,}|\*{3,}|_{3,})$');

  static bool _isRow(String l) => l.trim().startsWith('|') && l.trim().length > 1;

  static List<String> _cells(String l) {
    var t = l.trim();
    if (t.startsWith('|')) t = t.substring(1);
    if (t.endsWith('|')) t = t.substring(0, t.length - 1);
    return t.split('|').map((c) => c.trim()).toList();
  }

  Widget _codeBlock(List<String> code) => Container(
        width: double.infinity,
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(color: codeBg, borderRadius: BorderRadius.circular(8)),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Text(code.join('\n'), style: style.copyWith(fontFamily: 'monospace', fontSize: (style.fontSize ?? 15) - 1.5, height: 1.35)),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final blocks = <Widget>[];
    final lines = text.replaceAll('\r\n', '\n').split('\n');
    var i = 0;
    final para = <String>[];
    String? lastPara;
    var lastParaAt = -1;

    void flushPara() {
      if (para.isEmpty) return;
      lastPara = para.join('\n');
      lastParaAt = blocks.length;
      blocks.add(_rich(lastPara!, style));
      para.clear();
    }

    while (i < lines.length) {
      final line = lines[i];
      if (line.trimLeft().startsWith('```')) {
        flushPara();
        final code = <String>[];
        i++;
        while (i < lines.length && !lines[i].trimLeft().startsWith('```')) {
          code.add(lines[i]);
          i++;
        }
        i++; // closing fence
        blocks.add(_codeBlock(code));
        continue;
      }
      // Markdown table: too wide for a bubble, so each row becomes a small
      // card of "header: value" lines.
      if (_isRow(line) && i + 1 < lines.length && _tableRule.hasMatch(lines[i + 1].trim())) {
        flushPara();
        final head = _cells(line);
        i += 2;
        while (i < lines.length && _isRow(lines[i])) {
          final row = _cells(lines[i]);
          blocks.add(Container(
            width: double.infinity,
            margin: const EdgeInsets.symmetric(vertical: 3),
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
            decoration: BoxDecoration(color: codeBg, borderRadius: BorderRadius.circular(8)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (var k = 0; k < row.length; k++)
                if (row[k].isNotEmpty)
                  k == 0
                      ? _rich(row[k], style.copyWith(fontWeight: FontWeight.w700))
                      : _rich(k < head.length && head[k].isNotEmpty ? '**${head[k]}:** ${row[k]}' : row[k], style),
            ]),
          ));
          i++;
        }
        continue;
      }
      // Horizontal rules only add noise in a bubble.
      if (_hr.hasMatch(line.trim())) {
        flushPara();
        i++;
        continue;
      }
      final h = _heading.firstMatch(line);
      final b = _bullet.firstMatch(line);
      final n = _numbered.firstMatch(line);
      if (h != null) {
        flushPara();
        blocks.add(Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 2),
          child: _rich(h.group(2)!, style.copyWith(fontWeight: FontWeight.w700, fontSize: (style.fontSize ?? 15) + (h.group(1)!.length <= 2 ? 1.5 : 0.5))),
        ));
      } else if (b != null || n != null) {
        flushPara();
        blocks.add(Padding(
          padding: const EdgeInsets.only(left: 2, top: 1, bottom: 1),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 20, child: Text(b != null ? '•' : '${n!.group(1)}.', style: style.copyWith(fontWeight: FontWeight.w600))),
            Expanded(child: _rich(b != null ? b.group(1)! : n!.group(2)!, style)),
          ]),
        ));
      } else if (line.trim().isEmpty) {
        flushPara();
        if (blocks.isNotEmpty) blocks.add(const SizedBox(height: 6));
      } else {
        para.add(line);
      }
      i++;
    }
    flushPara();
    while (blocks.isNotEmpty && blocks.last is SizedBox) {
      blocks.removeLast();
    }
    if (trailingWidth != null) {
      // Keep the time clear of the text: inline after a closing paragraph,
      // otherwise on a line of its own.
      if (lastParaAt >= 0 && lastParaAt == blocks.length - 1) {
        blocks[lastParaAt] = _rich(lastPara!, style, trailing: trailingWidth);
      } else {
        blocks.add(SizedBox(width: trailingWidth, height: 14));
      }
    }
    if (blocks.length == 1) return blocks.single;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: blocks);
  }

  Widget _rich(String s, TextStyle base, {double? trailing}) {
    final spans = <InlineSpan>[];
    var last = 0;
    for (final m in _inline.allMatches(s)) {
      if (m.start > last) spans.add(TextSpan(text: s.substring(last, m.start)));
      final t = m.group(0)!;
      if (t.startsWith('`')) {
        spans.add(TextSpan(
          text: t.substring(1, t.length - 1),
          style: TextStyle(fontFamily: 'monospace', backgroundColor: codeBg, fontSize: (base.fontSize ?? 15) - 1),
        ));
      } else if (t.startsWith('**') || t.startsWith('__')) {
        spans.add(TextSpan(text: t.substring(2, t.length - 2), style: const TextStyle(fontWeight: FontWeight.w700)));
      } else if (t.startsWith('*') || t.startsWith('_')) {
        spans.add(TextSpan(text: t.substring(1, t.length - 1), style: const TextStyle(fontStyle: FontStyle.italic)));
      } else if (t.startsWith('http')) {
        spans.add(TextSpan(text: t, style: TextStyle(color: linkColor, decoration: TextDecoration.underline, decorationColor: linkColor)));
      } else {
        spans.add(TextSpan(text: t.replaceAll('"', ''), style: TextStyle(color: linkColor, fontWeight: FontWeight.w600)));
      }
      last = m.end;
    }
    if (last < s.length) spans.add(TextSpan(text: s.substring(last)));
    if (trailing != null) spans.add(WidgetSpan(child: SizedBox(width: trailing, height: 1)));
    return Text.rich(TextSpan(children: spans), style: base);
  }
}
