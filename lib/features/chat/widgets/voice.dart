import 'dart:async';
import 'dart:math';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../models.dart';

/// Wraps the recorder: elapsed time and a live level meter for the
/// waveform. One per composer.
class VoiceRecorder extends ChangeNotifier {
  final _rec = AudioRecorder();
  StreamSubscription<Amplitude>? _ampSub;
  Timer? _tick;
  DateTime? _startedAt;
  bool _starting = false;

  bool recording = false;
  Duration elapsed = Duration.zero;

  /// 0..1 levels, newest last.
  final List<double> levels = [];

  /// Returns an error message, or null once recording.
  Future<String?> start() async {
    if (recording || _starting) return null;
    _starting = true;
    try {
      if (!await _rec.hasPermission()) return 'Microphone permission is needed to record voice messages';
      // Browsers record Opus in WebM; phones record AAC in M4A.
      final encoder = kIsWeb
          ? (await _rec.isEncoderSupported(AudioEncoder.opus) ? AudioEncoder.opus : AudioEncoder.wav)
          : AudioEncoder.aacLc;
      await _rec.start(RecordConfig(encoder: encoder, numChannels: 1, bitRate: 64000), path: kIsWeb ? '' : await _tempPath(encoder));
      _encoder = encoder;
      recording = true;
      levels.clear();
      _startedAt = DateTime.now();
      elapsed = Duration.zero;
      _tick = Timer.periodic(const Duration(milliseconds: 200), (_) {
        elapsed = DateTime.now().difference(_startedAt!);
        notifyListeners();
      });
      _ampSub = _rec.onAmplitudeChanged(const Duration(milliseconds: 100)).listen((a) {
        // dBFS: about -50 is silence for speech, 0 is the loudest.
        levels.add(((a.current + 50) / 50).clamp(0.06, 1.0));
        if (levels.length > 300) levels.removeAt(0);
      });
      notifyListeners();
      return null;
    } catch (e) {
      return 'Could not start recording';
    } finally {
      _starting = false;
    }
  }

  AudioEncoder _encoder = AudioEncoder.aacLc;

  /// Phones record to a file; the web records to a blob URL instead.
  Future<String> _tempPath(AudioEncoder e) async =>
      '${(await getTemporaryDirectory()).path}/voice_${DateTime.now().millisecondsSinceEpoch}.m4a';

  void _stopTimers() {
    _tick?.cancel();
    _ampSub?.cancel();
    _tick = null;
    _ampSub = null;
    recording = false;
  }

  /// Stops and returns the note, or null when too short (under 1s).
  Future<PickedMedia?> finish() async {
    if (!recording) return null;
    final took = DateTime.now().difference(_startedAt!);
    _stopTimers();
    final path = await _rec.stop();
    notifyListeners();
    if (path == null || took < const Duration(seconds: 1)) return null;
    final bytes = await XFile(path).readAsBytes();
    final (ext, mime) = switch (_encoder) {
      AudioEncoder.opus => ('webm', 'audio/webm'),
      AudioEncoder.wav => ('wav', 'audio/wav'),
      _ => ('m4a', 'audio/mp4'),
    };
    return PickedMedia(
      bytes: bytes,
      name: 'voice-${DateTime.now().millisecondsSinceEpoch}.$ext',
      mime: mime,
      durationSeconds: max(1, (took.inMilliseconds / 1000).round()),
    );
  }

  Future<void> cancel() async {
    if (!recording) return;
    _stopTimers();
    try {
      await _rec.cancel();
    } catch (_) {}
    notifyListeners();
  }

  @override
  void dispose() {
    _stopTimers();
    _rec.dispose();
    super.dispose();
  }
}

String fmtClock(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

/// Bar waveform. [progress] (0..1) colours the played part.
class Waveform extends StatelessWidget {
  const Waveform({super.key, required this.levels, required this.color, required this.playedColor, this.progress = 0, this.height = 28});
  final List<double> levels;
  final Color color;
  final Color playedColor;
  final double progress;
  final double height;

  @override
  Widget build(BuildContext context) =>
      SizedBox(height: height, child: CustomPaint(painter: _WavePainter(levels, color, playedColor, progress), size: Size.infinite));
}

class _WavePainter extends CustomPainter {
  _WavePainter(this.levels, this.color, this.played, this.progress);
  final List<double> levels;
  final Color color;
  final Color played;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    if (levels.isEmpty) return;
    const bar = 3.0, gap = 2.0;
    final count = max(1, (size.width / (bar + gap)).floor());
    // Resample to fit, keeping the newest samples while recording.
    final src = levels.length > count ? levels.sublist(levels.length - count) : levels;
    final p = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = bar;
    for (var i = 0; i < src.length; i++) {
      final x = i * (bar + gap) + bar / 2;
      final h = max(bar, src[i] * size.height);
      p.color = (i + 0.5) / src.length <= progress ? played : color;
      canvas.drawLine(Offset(x, (size.height - h) / 2 + bar / 2), Offset(x, (size.height + h) / 2 - bar / 2), p);
    }
  }

  @override
  bool shouldRepaint(_WavePainter o) => o.progress != progress || o.levels.length != levels.length || o.color != color;
}

/// The server keeps no waveform, so a received note gets a stable,
/// speech-like shape derived from its id.
List<double> seededLevels(int seed, int n) {
  final r = Random(seed);
  var v = 0.4;
  return List.generate(n, (_) {
    v = (v + (r.nextDouble() - 0.5) * 0.5).clamp(0.12, 1.0);
    return v;
  });
}

/// Play/pause, seekable waveform, elapsed/total and speed for a voice note.
/// Only one note plays at a time.
class VoiceNotePlayer extends StatefulWidget {
  const VoiceNotePlayer({super.key, required this.attachment, required this.fg, required this.meta, required this.accent});
  final Attachment attachment;
  final Color fg;
  final Color meta;
  final Color accent;

  @override
  State<VoiceNotePlayer> createState() => _VoiceNotePlayerState();
}

class _VoiceNotePlayerState extends State<VoiceNotePlayer> {
  static _VoiceNotePlayerState? _current;

  AudioPlayer? _player;
  final List<StreamSubscription<dynamic>> _subs = [];
  PlayerState _ps = PlayerState.stopped;
  Duration _pos = Duration.zero;
  Duration? _dur;
  double _speed = 1;
  bool _loading = false;
  bool _failed = false;
  late final List<double> _levels = seededLevels(widget.attachment.id, 40);

  Duration get _total => (_dur != null && _dur! > Duration.zero)
      ? _dur!
      : Duration(seconds: widget.attachment.durationSeconds ?? 0);

  Future<AudioPlayer> _ensure() async {
    final p = _player;
    if (p != null) return p;
    final n = AudioPlayer();
    _subs
      ..add(n.onPlayerStateChanged.listen((s) => mounted ? setState(() => _ps = s) : null))
      ..add(n.onPositionChanged.listen((d) => mounted ? setState(() => _pos = d) : null))
      // WebM from browsers often reports no (or infinite) duration.
      ..add(n.onDurationChanged.listen((d) => mounted && d.inHours < 10 ? setState(() => _dur = d) : null))
      ..add(n.onPlayerComplete.listen((_) => mounted ? setState(() => _pos = Duration.zero) : null));
    _player = n;
    return n;
  }

  Future<void> _toggle() async {
    final p = await _ensure();
    if (_ps == PlayerState.playing) {
      await p.pause();
      return;
    }
    if (_current != this) await _current?._player?.pause();
    _current = this;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      if (_ps == PlayerState.paused) {
        await p.resume();
      } else {
        await p.setPlaybackRate(_speed);
        await p.play(UrlSource(widget.attachment.url), position: _pos > Duration.zero ? _pos : null);
      }
    } catch (_) {
      _failed = true;
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _seek(double fraction) async {
    final t = _total;
    if (t == Duration.zero) return;
    final to = t * fraction.clamp(0.0, 1.0);
    setState(() => _pos = to);
    await _player?.seek(to);
  }

  void _cycleSpeed() {
    setState(() => _speed = _speed == 1 ? 1.5 : (_speed == 1.5 ? 2 : 1));
    _player?.setPlaybackRate(_speed);
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    if (_current == this) _current = null;
    _player?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final playing = _ps == PlayerState.playing;
    final total = _total;
    final progress = total.inMilliseconds == 0 ? 0.0 : (_pos.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);
    final shown = playing || _pos > Duration.zero ? _pos : total;

    return SizedBox(
      width: 240,
      child: Row(children: [
        SizedBox(
          width: 40,
          height: 40,
          child: _loading
              ? Padding(padding: const EdgeInsets.all(10), child: CircularProgressIndicator(strokeWidth: 2, color: widget.fg))
              : IconButton(
                  padding: EdgeInsets.zero,
                  tooltip: playing ? 'Pause' : 'Play',
                  icon: Icon(_failed ? Icons.error_outline_rounded : (playing ? Icons.pause_rounded : Icons.play_arrow_rounded), size: 32, color: widget.fg),
                  onPressed: _toggle,
                ),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            LayoutBuilder(
              builder: (context, box) => GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) => _seek(d.localPosition.dx / box.maxWidth),
                onHorizontalDragUpdate: (d) => _seek(d.localPosition.dx / box.maxWidth),
                child: Waveform(levels: _levels, color: widget.meta.withValues(alpha: 0.55), playedColor: widget.accent, progress: progress, height: 26),
              ),
            ),
            const SizedBox(height: 2),
            Row(children: [
              Text(fmtClock(shown), style: TextStyle(fontSize: 11, color: widget.meta, fontFeatures: const [FontFeature.tabularFigures()])),
              const Spacer(),
              if (playing || _speed != 1)
                GestureDetector(
                  onTap: _cycleSpeed,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(color: widget.meta.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(8)),
                    child: Text('${_speed == 1.5 ? '1.5' : _speed.toInt()}×', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: widget.fg)),
                  ),
                ),
            ]),
          ]),
        ),
      ]),
    );
  }
}
