import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

enum NexaEmotion { neutral, happy, thinking, surprised, sad, angry, love }

/// Nexa, the white owl with the glowing headset (same character as the
/// landing page). Floats and rolls, blinks, glances around, chatters, and the
/// headset glows. Shows [emotion]; with [cycle] it also drifts into a random
/// mood every few seconds. Drawn in the 200x190 space of the web SVG.
class NexaMascot extends StatefulWidget {
  const NexaMascot({super.key, this.emotion = NexaEmotion.neutral, this.cycle = false, this.animate = true});

  final NexaEmotion emotion;
  final bool cycle;
  final bool animate;

  @override
  State<NexaMascot> createState() => _NexaMascotState();
}

class _Model extends ChangeNotifier {
  double t = 0;
  double k = 1; // 0..1 strength of [shown]
  NexaEmotion shown = NexaEmotion.neutral;
  void ping() => notifyListeners();
}

class _NexaMascotState extends State<NexaMascot> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final _m = _Model();
  final _rng = math.Random();
  Duration _last = Duration.zero;
  NexaEmotion _want = NexaEmotion.neutral;
  double _nextCycle = 5;
  double _cycleUntil = 0;

  static const _moods = [NexaEmotion.happy, NexaEmotion.thinking, NexaEmotion.surprised, NexaEmotion.love, NexaEmotion.sad, NexaEmotion.angry];

  @override
  void initState() {
    super.initState();
    _want = widget.emotion;
    _m.shown = widget.emotion;
    _ticker = createTicker(_tick);
    if (widget.animate) _ticker.start();
  }

  void _tick(Duration d) {
    final dt = ((d - _last).inMicroseconds / 1e6).clamp(0.0, 0.1);
    _last = d;
    final t = d.inMicroseconds / 1e6;
    _m.t = t;

    var want = widget.emotion;
    if (widget.cycle && widget.emotion == NexaEmotion.neutral) {
      if (t >= _nextCycle) {
        _want = _moods[_rng.nextInt(_moods.length)];
        _cycleUntil = t + 2.4;
        _nextCycle = t + 7 + _rng.nextDouble() * 4;
      }
      want = t < _cycleUntil ? _want : NexaEmotion.neutral;
    }

    // Ease out of the old mood, switch, ease into the new one.
    if (_m.shown != want) {
      _m.k -= dt * 5;
      if (_m.k <= 0) {
        _m.k = 0;
        _m.shown = want;
      }
    } else if (_m.k < 1) {
      _m.k = math.min(1, _m.k + dt * 5);
    }
    _m.ping();
  }

  @override
  void didUpdateWidget(NexaMascot old) {
    super.didUpdateWidget(old);
    if (widget.animate && !_ticker.isActive) _ticker.start();
    if (!widget.animate && _ticker.isActive) _ticker.stop();
    if (!widget.animate) {
      _m.shown = widget.emotion;
      _m.k = 1;
      _m.ping();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _m.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AspectRatio(
        aspectRatio: 200 / 190,
        child: RepaintBoundary(child: CustomPaint(painter: _NexaPainter(_m))),
      );
}

class _Face {
  const _Face({
    this.browLift = 0,
    this.browTilt = 0,
    this.browLiftL,
    this.lidTop = 0,
    this.lidBottom = 0,
    this.pupil = 1,
    this.look = Offset.zero,
    this.jaw = 0,
    this.hearts = false,
  });

  final double browLift; // px, negative = up
  final double browTilt; // radians, + lowers the inner ends
  final double? browLiftL; // left brow only (thinking)
  final double lidTop; // fraction of the eye covered from above
  final double lidBottom; // fraction covered from below (smile squint)
  final double pupil; // pupil/iris scale
  final Offset look; // forced gaze
  final double jaw; // beak open px
  final bool hearts;

  static const neutral = _Face();

  static _Face of(NexaEmotion e) => switch (e) {
        NexaEmotion.neutral => neutral,
        NexaEmotion.happy => const _Face(browLift: -4, lidBottom: 0.32, jaw: 2.5),
        NexaEmotion.thinking => const _Face(browLift: -2, browLiftL: -8, lidTop: 0.1, look: Offset(6, -5)),
        NexaEmotion.surprised => const _Face(browLift: -10, pupil: 0.7, jaw: 6),
        NexaEmotion.sad => const _Face(browLift: 1, browTilt: -0.26, lidTop: 0.3, look: Offset(0, 5)),
        NexaEmotion.angry => const _Face(browLift: 3, browTilt: 0.28, lidTop: 0.28),
        NexaEmotion.love => const _Face(browLift: -3, hearts: true, jaw: 1.5),
      };
}

class _NexaPainter extends CustomPainter {
  _NexaPainter(this.m) : super(repaint: m);

  final _Model m;

  static const _ink = Color(0xFF1F2937);
  static const _cyan = Color(0xFF22D3EE);
  static const _lid = Color(0xFFF3F5F9);

  /// 0..1 pulse that is 1 for [open] seconds at the start of every [period].
  static double _burst(double t, double period, double open, [double offset = 0]) {
    final p = (t + offset) % period;
    if (p > open) return 0;
    return math.sin(p / open * math.pi);
  }

  static Path _heart(Offset c, double s) {
    final p = Path()..moveTo(c.dx, c.dy + s * 0.9);
    p.cubicTo(c.dx - s * 1.5, c.dy - s * 0.1, c.dx - s * 0.7, c.dy - s * 1.2, c.dx, c.dy - s * 0.45);
    p.cubicTo(c.dx + s * 0.7, c.dy - s * 1.2, c.dx + s * 1.5, c.dy - s * 0.1, c.dx, c.dy + s * 0.9);
    return p;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final t = m.t;
    final k = Curves.easeInOut.transform(m.k.clamp(0.0, 1.0));
    final f = _Face.of(m.shown);
    double mix(double v) => v * k;

    canvas.save();
    canvas.scale(size.width / 200, size.height / 190);

    final float = -3.5 + math.sin(t * 2 * math.pi / 3.8) * 3.5; // 0 .. -7
    final roll = math.sin(t * 2 * math.pi / 6.2) * 3 * math.pi / 180;
    final hopBoost = m.shown == NexaEmotion.happy || m.shown == NexaEmotion.love ? 1 + k : 1;
    final hop = -_burst(t, 7, 0.55, 2) * 9 * hopBoost - (m.shown == NexaEmotion.surprised ? k * 5 : 0);
    final glow = 0.65 + 0.35 * math.sin(t * 2 * math.pi / 1.8);
    final micOn = (t * 1.8).floor().isEven;
    final blink = _burst(t, 3.6, 0.2);
    final forced = f.look != Offset.zero;
    final lookX = math.sin(t * 0.9) * 4 * (1 - (forced ? k : 0)) + f.look.dx * k;
    final lookY = math.cos(t * 0.7) * 2.5 * (1 - (forced ? k : 0)) + f.look.dy * k;
    final chatter = _burst(t, 3.2, 0.6, 1.1) * 3.5 * (0.5 + 0.5 * math.sin(t * 28)).abs();
    final jaw = math.max(chatter, mix(f.jaw));
    final browL = _burst(t, 4.2, 0.5) * 6 * math.pi / 180;
    final browR = _burst(t, 4.6, 0.5, 1.5) * 6 * math.pi / 180;
    final tilt = mix(f.browTilt);
    final pupilScale = 1 + (f.pupil - 1) * k;

    // ground shadow
    final shadowScale = 1 - (float.abs() / 7) * 0.2;
    canvas.drawOval(
      Rect.fromCenter(center: const Offset(100, 176), width: 104 * shadowScale, height: 14),
      Paint()..color = const Color(0xFF0F172A).withValues(alpha: 0.16),
    );

    canvas.translate(0, float + hop);
    canvas.translate(100, 110);
    canvas.rotate(roll);
    canvas.translate(-100, -110);

    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = _ink;

    // headband
    canvas.drawPath(
      Path()
        ..moveTo(36, 98)
        ..cubicTo(30, 22, 170, 22, 164, 98),
      stroke..strokeWidth = 6,
    );

    // body
    const bodyRect = Rect.fromLTWH(36, 44, 128, 128);
    canvas.drawCircle(
      const Offset(100, 108),
      64,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-0.24, -0.4),
          radius: 0.85,
          colors: [Color(0xFFFFFFFF), Color(0xFFDDE3EC)],
        ).createShader(bodyRect),
    );
    canvas.drawCircle(const Offset(100, 108), 64, Paint()..style = PaintingStyle.stroke..strokeWidth = 1.5..color = const Color(0xFFCBD5E1));

    // mic boom
    canvas.drawPath(
      Path()
        ..moveTo(168, 118)
        ..quadraticBezierTo(166, 152, 130, 149),
      stroke
        ..strokeWidth = 4
        ..color = _ink,
    );

    // headset cups + glow (angry = red, love = pink)
    final glowColor = Color.lerp(_cyan, switch (m.shown) { NexaEmotion.angry => const Color(0xFFF43F5E), NexaEmotion.love => const Color(0xFFF472B6), _ => _cyan }, k)!;
    for (final cx in [34.0, 168.0]) {
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(cx - 8, 82, 16, 40), const Radius.circular(8)), Paint()..color = _ink);
      final ring = Rect.fromCenter(center: Offset(cx, 102), width: 11 * (0.9 + 0.12 * glow), height: 30 * (0.9 + 0.12 * glow));
      canvas.drawOval(
        ring,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = glowColor.withValues(alpha: glow)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
      );
      canvas.drawOval(
        ring,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = glowColor.withValues(alpha: glow),
      );
    }

    // brows
    void brow(Path p, double angle, Offset pivot, double lift) {
      canvas.save();
      canvas.translate(0, lift);
      canvas.translate(pivot.dx, pivot.dy);
      canvas.rotate(angle);
      canvas.translate(-pivot.dx, -pivot.dy);
      canvas.drawPath(p, Paint()..color = Colors.white);
      canvas.drawPath(p, Paint()..style = PaintingStyle.stroke..strokeWidth = 1.5..strokeJoin = StrokeJoin.round..color = const Color(0xFFCBD5E1));
      canvas.restore();
    }

    brow(
      Path()
        ..moveTo(46, 58)
        ..cubicTo(62, 44, 80, 48, 92, 66)
        ..cubicTo(74, 62, 60, 60, 46, 58)
        ..close(),
      browL + tilt,
      const Offset(86, 62),
      mix(f.browLiftL ?? f.browLift),
    );
    brow(
      Path()
        ..moveTo(154, 58)
        ..cubicTo(138, 44, 120, 48, 108, 66)
        ..cubicTo(126, 62, 140, 60, 154, 58)
        ..close(),
      -browR - tilt,
      const Offset(114, 62),
      mix(f.browLift),
    );

    // eyes
    for (final ex in [76.0, 124.0]) {
      final c = Offset(ex, 94);
      canvas.drawOval(Rect.fromCenter(center: c, width: 50, height: 54), Paint()..color = Colors.white);
      canvas.drawOval(Rect.fromCenter(center: c, width: 50, height: 54), Paint()..style = PaintingStyle.stroke..strokeWidth = 2..color = const Color(0xFFE2E8F0));

      final inner = Rect.fromCenter(center: c, width: 44, height: 48);
      canvas.save();
      canvas.clipPath(Path()..addOval(inner));
      final ic = Offset(ex + lookX, 96 + lookY);
      if (f.hearts && k > 0.02) {
        final a = k;
        canvas.drawPath(_heart(Offset(ex, 95), 13 * (0.85 + 0.15 * math.sin(t * 6)) * a), Paint()..color = const Color(0xFFF43F5E));
        canvas.drawCircle(Offset(ex - 5, 90), 2.4 * a, Paint()..color = Colors.white.withValues(alpha: 0.85));
      } else {
        canvas.drawCircle(
          ic,
          19 * pupilScale.clamp(0.8, 1.0),
          Paint()
            ..shader = const RadialGradient(center: Alignment(-0.2, -0.3), radius: 0.8, colors: [Color(0xFF3B5BDB), Color(0xFF15286B)])
                .createShader(Rect.fromCircle(center: ic, radius: 19)),
        );
        canvas.drawCircle(ic, 9 * pupilScale, Paint()..color = const Color(0xFF0B1020));
        canvas.drawCircle(ic + const Offset(5, -7), 4.5, Paint()..color = Colors.white);
        canvas.drawCircle(ic + const Offset(-5, 6), 2, Paint()..color = Colors.white.withValues(alpha: 0.8));
      }
      // eyelids: blink + mood (from above), smile squint (from below)
      final top = math.max(blink, mix(f.lidTop));
      canvas.drawRect(Rect.fromLTWH(ex - 24, 68, 48, 52 * top), Paint()..color = _lid);
      final bottom = mix(f.lidBottom);
      if (bottom > 0) {
        final h = 48 * bottom;
        canvas.drawPath(
          Path()
            ..moveTo(ex - 24, 118)
            ..lineTo(ex - 24, 118 - h)
            ..quadraticBezierTo(ex, 118 - h - 12 * bottom, ex + 24, 118 - h)
            ..lineTo(ex + 24, 118)
            ..close(),
          Paint()..color = _lid,
        );
      }
      canvas.restore();

      canvas.drawPath(
        Path()
          ..moveTo(ex - 22, 80)
          ..quadraticBezierTo(ex, 66, ex + 22, 80),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 3.5
          ..color = const Color(0xFF111827).withValues(alpha: 0.85),
      );
    }

    // beak + jaw
    canvas.drawPath(
      Path()
        ..moveTo(91, 112)
        ..quadraticBezierTo(100, 108, 109, 112)
        ..lineTo(100, 128)
        ..close(),
      Paint()..color = const Color(0xFFF59E0B),
    );
    canvas.save();
    canvas.translate(0, jaw);
    canvas.drawPath(
      Path()
        ..moveTo(94, 121)
        ..quadraticBezierTo(100, 134, 106, 121)
        ..close(),
      Paint()..color = const Color(0xFFEA580C),
    );
    canvas.restore();

    // mic tip
    final mic = glowColor.withValues(alpha: micOn ? 1 : 0.3);
    canvas.drawCircle(const Offset(126, 148), 5, Paint()..color = mic..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3));
    canvas.drawCircle(const Offset(126, 148), 5, Paint()..color = mic);

    canvas.restore();
  }

  @override
  bool shouldRepaint(_NexaPainter old) => false; // repaints via the model
}
