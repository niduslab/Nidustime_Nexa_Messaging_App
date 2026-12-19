import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

/// Moods Timu can show (same set as the landing page).
enum TimuEmotion { neutral, happy, love, laugh, surprised, sad, angry, thinking, sleepy, wink, hi, thumbs, confused }

/// Timu, the blue HR-bot owl, cropped to head and shoulders. Same layered
/// artwork and behaviour as the web `TimuCharacter`: he breathes, blinks,
/// glances around, cocks his head like a parrot, shows moods (face only here;
/// no floating symbols), waves hello, and now and then gives a thumbs-up.
///
/// [animate] false draws one still frame (cheap for list rows). [emotion]
/// plays that mood (and replays it while it is held); [cycle] lets him show a
/// random mood or thumbs-up on his own every few seconds.
class TimuMascot extends StatefulWidget {
  const TimuMascot({super.key, this.animate = true, this.emotion = TimuEmotion.neutral, this.cycle = true});

  final bool animate;
  final TimuEmotion emotion;
  final bool cycle;

  @override
  State<TimuMascot> createState() => _TimuMascotState();
}

// ---------------------------------------------------------------------------
// Artwork (1254x1254 source, web "head" crop = viewBox 157 -110 940 940)

class _Art {
  _Art(this.body, this.thumb);
  final ui.Image body;
  final ui.Image thumb;

  static Future<_Art>? _load;

  static Future<_Art> load() => _load ??= () async {
        Future<ui.Image> decode(String path) async {
          final data = await rootBundle.load(path);
          final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
          return (await codec.getNextFrame()).image;
        }

        final imgs = await Future.wait([decode('assets/images/timu.webp'), decode('assets/images/timu_thumb.webp')]);
        return _Art(imgs[0], imgs[1]);
      }();
}

const _s = 1254.0;
const _vx = 157.0, _vy = -110.0, _vw = 940.0;

class _Eye {
  const _Eye(this.sx, this.sy, this.rx, this.ry, this.ix, this.iy, this.ir);
  final double sx, sy, rx, ry, ix, iy, ir;
}

const _eyes = [_Eye(495, 364, 118, 110, 515, 368, 84), _Eye(830, 440, 128, 110, 790, 418, 84)];
const _wingL = Offset(385, 715);
const _wingR = Offset(850, 720);

class _Mood {
  const _Mood(this.lid, this.look, this.head, {this.hop = 0, this.shake = 0, this.hold = 2.2, this.thumbs = false, this.wave = false});
  final List<double> lid; // [top, tilt deg, bottom] x 2 eyes
  final Offset look;
  final List<double> head; // [tilt deg, y]
  final double hop, shake, hold;
  final bool thumbs, wave;
}

const _moods = <TimuEmotion, _Mood>{
  TimuEmotion.happy: _Mood([0.28, 0, 0.34, 0.28, 0, 0.34], Offset(0, -6), [3, -6], hop: 22, hold: 2.2),
  TimuEmotion.love: _Mood([0.2, 0, 0.3, 0.2, 0, 0.3], Offset(0, -10), [-3, -4], hold: 2.6),
  TimuEmotion.laugh: _Mood([0.5, 0, 0.42, 0.5, 0, 0.42], Offset(0, 0), [0, -4], shake: 7, hold: 1.8),
  TimuEmotion.surprised: _Mood([0, 0, 0, 0, 0, 0], Offset(0, -4), [0, -16], hop: 30, hold: 1.8),
  TimuEmotion.sad: _Mood([0.42, -14, 0, 0.42, 14, 0], Offset(0, 18), [-2, 12], hold: 2.8),
  TimuEmotion.angry: _Mood([0.44, 16, 0, 0.44, -16, 0], Offset(0, 4), [0, 8], shake: 4, hold: 2.2),
  TimuEmotion.thinking: _Mood([0.12, 0, 0, 0.12, 0, 0], Offset(-24, -20), [-5, -2], hold: 2.6),
  TimuEmotion.sleepy: _Mood([0.72, 0, 0, 0.72, 0, 0], Offset(0, 12), [4, 16], hold: 3.2),
  TimuEmotion.wink: _Mood([0.05, 0, 0, 1, 0, 0], Offset(8, -4), [3, -4], hold: 1.5),
  TimuEmotion.hi: _Mood([0.2, 0, 0.22, 0.2, 0, 0.22], Offset(0, -4), [3, -5], wave: true, hold: 2.4),
  TimuEmotion.thumbs: _Mood([0.26, 0, 0.3, 0.26, 0, 0.3], Offset(-10, -2), [-2, -4], thumbs: true, hold: 3.2),
  TimuEmotion.confused: _Mood([0.18, 5, 0, 0.05, -5, 0], Offset(26, -4), [6, 0], hold: 2.4),
};

// ---------------------------------------------------------------------------
// Animation state

class _Pose extends ChangeNotifier {
  double breathe = 0; // 0..1 yoyo
  double blink = 0;
  final List<double> lid = List.filled(6, 0); // t,rot,b per eye
  Offset look = Offset.zero;
  double headRot = 0, headX = 0, headY = 0; // deg, units
  double hopY = 0, shakeX = 0;
  double wingLAlpha = 1, wave = 0;
  double thumbAlpha = 0, thumbY = 90, thumbRot = 18;
  _Art? art;
  void ping() => notifyListeners();
}

class _TimuMascotState extends State<TimuMascot> with SingleTickerProviderStateMixin {
  final _pose = _Pose();
  final _rng = math.Random();
  Ticker? _ticker;
  Duration _last = Duration.zero;

  // scheduled events
  double _nextBlink = 1.5, _nextGlance = 1, _nextCock = 3, _nextThumb = 8, _nextMood = 5;
  double _blinkT0 = -9, _blink2T0 = -9;
  Offset _glance = Offset.zero;
  double _cockT0 = -9, _cockDir = 1, _cockRot = 5, _cockHold = 1;
  TimuEmotion? _mood;
  double _moodT0 = 0;
  double _thumbT0 = -9; // thumbs-up program start (-9 = idle)
  double _waveT0 = -9;
  double _lastHeldPlay = -99;

  @override
  void initState() {
    super.initState();
    _Art.load().then((a) {
      if (!mounted) return;
      _pose.art = a;
      _pose.ping();
    }).catchError((_) {});
    if (widget.animate) {
      _ticker = createTicker(_tick)..start();
    }
    if (widget.emotion != TimuEmotion.neutral) _pendingPlay = widget.emotion;
  }

  TimuEmotion? _pendingPlay;

  @override
  void didUpdateWidget(TimuMascot old) {
    super.didUpdateWidget(old);
    if (widget.animate && _ticker == null) {
      _ticker = createTicker(_tick)..start();
    } else if (!widget.animate && _ticker != null) {
      _ticker!.dispose();
      _ticker = null;
      _resetStill();
    }
    if (widget.emotion != old.emotion && widget.emotion != TimuEmotion.neutral) _pendingPlay = widget.emotion;
  }

  void _resetStill() {
    _pose
      ..blink = 0
      ..look = Offset.zero
      ..headRot = 0
      ..headX = 0
      ..headY = 0
      ..hopY = 0
      ..shakeX = 0
      ..wingLAlpha = 1
      ..wave = 0
      ..thumbAlpha = 0;
    _pose.lid.fillRange(0, 6, 0);
    _pose.ping();
  }

  @override
  void dispose() {
    _ticker?.dispose();
    _pose.dispose();
    super.dispose();
  }

  // ---- easing helpers ----
  static double _clamp01(double v) => v < 0 ? 0 : (v > 1 ? 1 : v);
  static double _easeOut(double v) => 1 - math.pow(1 - _clamp01(v), 3).toDouble();
  static double _easeIn(double v) => math.pow(_clamp01(v), 2).toDouble();
  static double _easeInOut(double v) {
    v = _clamp01(v);
    return v < 0.5 ? 2 * v * v : 1 - math.pow(-2 * v + 2, 2) / 2;
  }

  static double _backOut(double v) {
    v = _clamp01(v);
    const c1 = 1.6, c3 = c1 + 1;
    return 1 + c3 * math.pow(v - 1, 3) + c1 * math.pow(v - 1, 2);
  }

  double _r(double a, double b) => a + _rng.nextDouble() * (b - a);

  void _play(TimuEmotion e, double t) {
    if (e == TimuEmotion.neutral) return;
    _mood = e;
    _moodT0 = t;
    final m = _moods[e]!;
    if (m.thumbs && _thumbT0 < 0) _thumbT0 = t;
    if (m.wave) _waveT0 = t;
  }

  void _tick(Duration d) {
    final t = d.inMicroseconds / 1e6;
    final dt = ((d - _last).inMicroseconds / 1e6).clamp(0.0, 0.05);
    _last = d;
    final p = _pose;

    // idle breathing / wing sway
    p.breathe = 0.5 - 0.5 * math.cos(t * 2 * math.pi / 4.4);

    // events
    if (_pendingPlay != null) {
      _play(_pendingPlay!, t);
      _pendingPlay = null;
      _lastHeldPlay = t;
    }
    final idle = _mood == null && _thumbT0 < 0;
    if (t >= _nextBlink) {
      _blinkT0 = t;
      _nextBlink = t + _r(1.8, 4.6);
      if (_rng.nextDouble() < 0.25) _blink2T0 = t + 0.32;
    }
    if (t >= _nextGlance) {
      _nextGlance = t + _r(0.9, 2.6);
      _glance = _rng.nextDouble() < 0.3 ? Offset.zero : Offset(_r(-26, 26), _r(-18, 18));
    }
    if (idle && t >= _nextCock) {
      _nextCock = t + _r(2.2, 4.5);
      _cockT0 = t;
      _cockDir = _rng.nextBool() ? -1 : 1;
      _cockRot = _r(4, 7);
      _cockHold = _r(0.7, 1.6);
    }
    if (widget.animate && widget.cycle && idle) {
      if (t >= _nextThumb) {
        _nextThumb = t + _r(7, 12);
        _thumbT0 = t;
      } else if (t >= _nextMood) {
        _nextMood = t + _r(4.5, 8);
        final names = TimuEmotion.values;
        final e = names[1 + _rng.nextInt(names.length - 1)];
        if (e == TimuEmotion.thumbs) {
          _thumbT0 = t;
        } else {
          _play(e, t);
        }
      }
    }
    // A held emotion (e.g. "thinking" while Nexa works) replays so it never goes blank.
    if (widget.emotion != TimuEmotion.neutral && _mood == null && _thumbT0 < 0 && t - _lastHeldPlay > 0.8) {
      _play(widget.emotion, t);
      _lastHeldPlay = t;
    }

    // blink
    double blinkAt(double t0) {
      final x = t - t0;
      if (x < 0 || x > 0.21) return 0;
      return x < 0.07 ? _easeIn(x / 0.07) : 1 - _easeOut((x - 0.07) / 0.14);
    }

    p.blink = math.max(blinkAt(_blinkT0), blinkAt(_blink2T0));

    // head cock (neutral)
    var cock = 0.0;
    final cx = t - _cockT0;
    if (cx >= 0) {
      cock = cx < 0.4 ? _easeOut(cx / 0.4) : (cx < 0.4 + _cockHold ? 1 : 1 - _easeInOut((cx - 0.4 - _cockHold) / 0.7));
    }

    // mood envelope
    var k = 0.0;
    _Mood? m;
    if (_mood != null) {
      m = _moods[_mood]!;
      final x = t - _moodT0;
      final end = m.hold + 0.3;
      if (x > end + 0.5) {
        _mood = null;
        m = null;
      } else {
        k = x < 0.3 ? _easeOut(x / 0.3) : (x <= end ? 1 : 1 - _easeInOut((x - end) / 0.4));
      }
    }

    for (var i = 0; i < 6; i++) {
      p.lid[i] = m == null ? 0 : m.lid[i] * k;
    }

    final lookTarget = Offset.lerp(_glance, m?.look ?? _glance, k)!;
    p.look = Offset.lerp(p.look, lookTarget, 1 - math.exp(-dt * 14))!;

    final cockRot = _cockDir * _cockRot * cock;
    p.headRot = ui.lerpDouble(cockRot, m?.head[0] ?? 0, k)!;
    p.headY = ui.lerpDouble(-3 * cock, m?.head[1] ?? 0, k)!;
    p.headX = _cockDir * 10 * cock * (1 - k);

    // hop + shake
    p.hopY = 0;
    p.shakeX = 0;
    if (m != null) {
      final x = t - _moodT0;
      if (m.hop > 0) {
        if (x >= 0.1 && x < 0.25) {
          p.hopY = -m.hop * _easeOut((x - 0.1) / 0.15);
        } else if (x >= 0.25 && x < 0.7) {
          final f = (x - 0.25) / 0.45;
          p.hopY = -m.hop * (1 - f) * (1 + 0.25 * math.cos(f * math.pi * 3)).clamp(0.0, 1.5);
        }
      }
      if (m.shake > 0 && x >= 0.3 && x < 0.3 + m.hold) {
        p.shakeX = m.shake * math.sin((x - 0.3) / 0.12 * math.pi);
      }
    }

    // thumbs-up: left wing folds away, arm rises, wiggles, drops
    if (_thumbT0 >= 0) {
      final x = t - _thumbT0;
      if (x > 2.9) {
        _thumbT0 = -9;
        p.thumbAlpha = 0;
        p.wingLAlpha = 1;
      } else {
        // wiggle: -6/-12 -> 2/0 -> -6/-12 -> 0/0, each 0.14s from 0.65s
        double ty = 0, tr = 0;
        double lerpTo(double a, double b, double f) => a + (b - a) * _clamp01(f);
        if (x < 0.5) {
          final f = _backOut(x / 0.5);
          ty = lerpTo(90, 0, f);
          tr = lerpTo(18, 0, f);
          p.thumbAlpha = _clamp01(x / 0.5);
        } else {
          p.thumbAlpha = 1;
          if (x < 0.65) {
            ty = 0;
            tr = 0;
          } else if (x < 0.79) {
            final f = _easeOut((x - 0.65) / 0.14);
            ty = lerpTo(0, -12, f);
            tr = lerpTo(0, -6, f);
          } else if (x < 0.93) {
            final f = _easeIn((x - 0.79) / 0.14);
            ty = lerpTo(-12, 0, f);
            tr = lerpTo(-6, 2, f);
          } else if (x < 1.07) {
            final f = _easeOut((x - 0.93) / 0.14);
            ty = lerpTo(0, -12, f);
            tr = lerpTo(2, -6, f);
          } else if (x < 1.27) {
            final f = _easeIn((x - 1.07) / 0.2);
            ty = lerpTo(-12, 0, f);
            tr = lerpTo(-6, 0, f);
          } else if (x < 2.37) {
            ty = 0;
            tr = 0;
          } else {
            final f = _easeIn((x - 2.37) / 0.45);
            ty = lerpTo(0, 90, f);
            tr = lerpTo(0, 18, f);
            p.thumbAlpha = 1 - f;
          }
        }
        p.thumbY = ty;
        p.thumbRot = tr;
        p.wingLAlpha = x < 0.25 ? 1 - x / 0.25 : (x < 2.57 ? 0 : _clamp01((x - 2.57) / 0.3));
      }
    } else {
      p.thumbAlpha = 0;
      p.wingLAlpha = 1;
    }

    // wave hello: right wing lifts and waves
    p.wave = 0;
    if (_waveT0 >= 0) {
      final x = t - _waveT0;
      if (x < 0.35) {
        p.wave = 100 * _easeOut(x / 0.35);
      } else if (x < 0.35 + 8 * 0.17) {
        p.wave = 88 + 12 * math.cos((x - 0.35) / 0.17 * math.pi);
      } else if (x < 0.35 + 8 * 0.17 + 0.45) {
        p.wave = 100 * (1 - _easeInOut((x - 0.35 - 8 * 0.17) / 0.45));
      } else {
        _waveT0 = -9;
      }
    }

    p.ping();
  }

  @override
  Widget build(BuildContext context) => AspectRatio(
        aspectRatio: 1,
        child: RepaintBoundary(
          child: CustomPaint(painter: _TimuPainter(_pose), isComplex: widget.animate, willChange: widget.animate),
        ),
      );
}

// ---------------------------------------------------------------------------

class _TimuPainter extends CustomPainter {
  _TimuPainter(this.p) : super(repaint: p);

  final _Pose p;

  static const _flankL = LinearGradient(colors: [Color(0xFF2F6DF5), Color(0xFF1B52E4)]);
  static const _flankR = LinearGradient(colors: [Color(0xFF1B52E4), Color(0xFF2F6DF5)]);

  @override
  void paint(Canvas canvas, Size size) {
    final art = p.art;
    if (art == null) return;
    final body = art.body;
    final paintImg = Paint()..filterQuality = FilterQuality.medium;
    final u = size.width / _vw;

    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.scale(u);
    canvas.translate(-_vx, -_vy);

    // emote group (hop / shake) + breathing body scale about (627,1240)
    canvas.translate(p.shakeX, p.hopY);
    final breathe = p.breathe;
    canvas.translate(627, 1240);
    canvas.scale(1 - 0.003 * breathe, 1 + 0.012 * breathe);
    canvas.translate(-627, -1240);

    // flanks (show when the left wing folds away)
    canvas.drawOval(Rect.fromCenter(center: const Offset(408, 925), width: 104, height: 380),
        Paint()..shader = _flankL.createShader(const Rect.fromLTWH(356, 735, 104, 380)));
    canvas.drawOval(Rect.fromCenter(center: const Offset(842, 925), width: 104, height: 380),
        Paint()..shader = _flankR.createShader(const Rect.fromLTWH(790, 735, 104, 380)));

    // base: everything but head and wings
    canvas.save();
    final basePath = Path.combine(
      PathOperation.difference,
      Path.combine(
        PathOperation.difference,
        Path()..addRect(const Rect.fromLTWH(-400, 640, _s + 800, _s + 800)),
        Path()..addRect(const Rect.fromLTWH(-400, 700, 790, 430)),
      ),
      Path()..addRect(const Rect.fromLTWH(845, 700, 800, 430)),
    );
    canvas.clipPath(basePath);
    canvas.drawImage(body, Offset.zero, paintImg);
    canvas.restore();

    // wings (idle sway); left fades out for the thumbs-up
    final sway = (breathe - 0.5) * 3;
    void wing(Offset pivot, double deg, Rect region, Offset gradFrom, Offset gradTo, double alpha) {
      if (alpha <= 0.01) return;
      canvas.save();
      canvas.translate(pivot.dx, pivot.dy);
      canvas.rotate(deg * math.pi / 180);
      canvas.translate(-pivot.dx, -pivot.dy);
      canvas.saveLayer(region.inflate(2), Paint()..color = Color.fromRGBO(255, 255, 255, alpha));
      canvas.clipRect(region);
      canvas.drawImage(body, Offset.zero, paintImg);
      canvas.drawRect(
        region.inflate(2),
        Paint()
          ..blendMode = BlendMode.dstIn
          ..shader = ui.Gradient.linear(gradFrom, gradTo, const [Color(0xFFFFFFFF), Color(0x00FFFFFF)]),
      );
      canvas.restore();
      canvas.restore();
    }

    wing(_wingL, sway, const Rect.fromLTWH(-400, 700, 840, 435), const Offset(392, 0), const Offset(414, 0), p.wingLAlpha);
    wing(_wingR, -(sway + p.wave), const Rect.fromLTWH(790, 700, 800, 435), const Offset(843, 0), const Offset(821, 0), 1);

    // head group
    canvas.save();
    canvas.translate(627 + p.headX, 700 + p.headY);
    canvas.rotate(p.headRot * math.pi / 180);
    canvas.translate(-627, -700);

    const headBox = Rect.fromLTWH(-400, -400, _s + 800, 1190);
    canvas.saveLayer(headBox, Paint());
    canvas.drawImage(body, Offset.zero, paintImg);
    canvas.drawRect(
      headBox,
      Paint()
        ..blendMode = BlendMode.dstIn
        ..shader = ui.Gradient.linear(const Offset(0, 690), const Offset(0, 790), const [Color(0xFFFFFFFF), Color(0x00FFFFFF)]),
    );
    canvas.restore();

    final lineW = math.max(1.2, size.width * 0.012) / u;
    for (var i = 0; i < 2; i++) {
      final e = _eyes[i];
      canvas.save();
      canvas.clipPath(Path()..addOval(Rect.fromCenter(center: Offset(e.sx, e.sy), width: e.rx * 2, height: e.ry * 2)));

      // sclera patch, then the iris (a copy of the art) that glances around
      final sc = Rect.fromCircle(center: Offset(e.ix, e.iy), radius: e.ir + 4);
      canvas.drawOval(
        sc,
        Paint()
          ..shader = ui.Gradient.radial(Offset(sc.left + sc.width * 0.5, sc.top + sc.height * 0.45), sc.width * 0.6,
              const [Color(0xFFFFFFFF), Color(0xFFE9EDF5)]),
      );
      canvas.save();
      canvas.translate(p.look.dx, p.look.dy);
      canvas.clipPath(Path()..addOval(Rect.fromCircle(center: Offset(e.ix, e.iy), radius: e.ir)));
      canvas.drawImage(body, Offset.zero, paintImg);
      canvas.restore();

      // lids: top (blink / mood) and bottom (smile squint)
      final top = math.max(p.lid[i * 3], p.blink);
      final rot = p.lid[i * 3 + 1];
      final bot = p.lid[i * 3 + 2];
      final lidRect = Rect.fromLTWH(e.sx - e.rx - 8, e.sy - e.ry - 8, e.rx * 2 + 16, e.ry * 2 + 16);
      final lidPaint = Paint()..color = const Color(0xFFF1F4FA);
      final linePaint = Paint()
        ..color = const Color(0xBF1E2F66)
        ..strokeWidth = lineW;
      if (top > 0.03) {
        final o = Offset(e.sx, e.sy - e.ry);
        canvas.save();
        canvas.translate(o.dx, o.dy);
        canvas.rotate(rot * math.pi / 180);
        canvas.scale(1, top);
        canvas.translate(-o.dx, -o.dy);
        canvas.drawRect(lidRect, lidPaint);
        canvas.drawLine(Offset(lidRect.left, lidRect.bottom), Offset(lidRect.right, lidRect.bottom), linePaint..strokeWidth = lineW / top);
        canvas.restore();
      }
      if (bot > 0.03) {
        final o = Offset(e.sx, e.sy + e.ry);
        canvas.save();
        canvas.translate(o.dx, o.dy);
        canvas.scale(1, bot);
        canvas.translate(-o.dx, -o.dy);
        canvas.drawRect(lidRect, lidPaint);
        canvas.drawLine(Offset(lidRect.left, lidRect.top), Offset(lidRect.right, lidRect.top), linePaint..strokeWidth = lineW / bot);
        canvas.restore();
      }
      canvas.restore();
    }
    canvas.restore(); // head

    // thumbs-up arm (own art coordinates, feathered into the torso)
    if (p.thumbAlpha > 0.01) {
      canvas.save();
      canvas.translate(390, 1010 + p.thumbY);
      canvas.rotate(p.thumbRot * math.pi / 180);
      canvas.translate(-390, -1010);
      canvas.translate(390, 1010);
      canvas.scale(0.85);
      canvas.translate(-430, -960);
      final a = Color.fromRGBO(255, 255, 255, p.thumbAlpha.clamp(0.0, 1.0));
      final dst = const Rect.fromLTWH(90, 400, 400, 690);
      final src = Rect.fromLTWH(0, 0, art.thumb.width.toDouble(), art.thumb.height.toDouble());
      void part(Rect r, [ui.Gradient? fade]) {
        canvas.saveLayer(r.inflate(1), Paint()..color = a);
        canvas.clipRect(r);
        canvas.drawImageRect(art.thumb, src, dst, paintImg);
        if (fade != null) {
          canvas.drawRect(r.inflate(1), Paint()..blendMode = BlendMode.dstIn..shader = fade);
        }
        canvas.restore();
      }

      part(const Rect.fromLTWH(90, 400, 305, 630));
      part(const Rect.fromLTWH(395, 400, 75, 630),
          ui.Gradient.linear(const Offset(395, 0), const Offset(470, 0), const [Color(0xFFFFFFFF), Color(0x00FFFFFF)]));
      part(const Rect.fromLTWH(90, 1030, 305, 55),
          ui.Gradient.linear(const Offset(0, 1030), const Offset(0, 1085), const [Color(0xFFFFFFFF), Color(0x00FFFFFF)]));
      canvas.restore();
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(_TimuPainter old) => false; // repaints via the pose notifier
}
