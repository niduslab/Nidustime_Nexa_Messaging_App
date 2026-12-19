import 'dart:async';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

/// Call tones, synthesised in code (no asset files): outgoing ringback,
/// incoming ringtone, busy/failed beeps, a connect pip and an end beep.
/// Every method swallows its own errors; a sound must never break a call.
class CallSounds {
  CallSounds._();
  static final CallSounds I = CallSounds._();

  /// Tests switch the player off (no audio plugin in unit tests).
  static bool enabled = true;

  static const _rate = 22050;

  AudioPlayer? _loop;
  AudioPlayer? _shot;

  // Built lazily and cached.
  late final Uint8List _ringback = _build([_Tone([440, 480], 1000, 0.45), _Tone.gap(2000)]);
  late final Uint8List _ringtone = _build([
    _Tone([659], 170, 0.7, warm: true),
    _Tone.gap(60),
    _Tone([784], 170, 0.7, warm: true),
    _Tone.gap(60),
    _Tone([659], 170, 0.7, warm: true),
    _Tone.gap(60),
    _Tone([784], 260, 0.7, warm: true),
    _Tone.gap(1500),
  ]);
  late final Uint8List _failed = _build([
    for (var i = 0; i < 3; i++) ...[_Tone([480, 620], 260, 0.5), _Tone.gap(230)],
  ]);
  late final Uint8List _end = _build([_Tone([480], 120, 0.5), _Tone.gap(70), _Tone([360], 190, 0.5)]);
  late final Uint8List _connected = _build([_Tone([880], 90, 0.45), _Tone.gap(40), _Tone([1175], 90, 0.45)]);

  /// Caller side: "tuuu … tuuu" while the other phone rings.
  Future<void> startRingback() => _playLoop(_ringback, usage: AndroidUsageType.voiceCommunicationSignalling);

  /// Callee side: a melodic ringtone on the ringtone stream.
  Future<void> startRingtone() => _playLoop(_ringtone, usage: AndroidUsageType.notificationRingtone);

  /// Busy, declined, no answer, connection lost.
  Future<void> playFailed() => _playShot(_failed);

  /// Normal hang-up.
  Future<void> playEnded() => _playShot(_end);

  /// The other side picked up.
  Future<void> playConnected() => _playShot(_connected);

  /// Stops any looping tone (ringback / ringtone).
  Future<void> stop() async {
    if (!enabled) return;
    _gen++; // cancels any loop still starting up
    await _disposeLoop();
  }

  int _gen = 0;
  Timer? _watchdog;

  /// Drops the loop player entirely. A fresh player per call avoids a stale
  /// native player (after WebRTC changed audio mode) staying silent on call 2+.
  Future<void> _disposeLoop() async {
    _watchdog?.cancel();
    _watchdog = null;
    final p = _loop;
    _loop = null;
    if (p == null) return;
    try {
      await p.stop();
    } catch (e) {
      _log('stop', e);
    }
    try {
      await p.dispose();
    } catch (e) {
      _log('dispose', e);
    }
  }

  Future<void> stopAll() async {
    await stop();
    if (!enabled) return;
    try {
      await _shot?.stop();
    } catch (e) {
      _log('stopAll', e);
    }
  }

  // ---- playback ----------------------------------------------------------

  Future<void> _playLoop(Uint8List wav, {required AndroidUsageType usage}) async {
    if (!enabled) return;
    final gen = ++_gen;
    try {
      await _disposeLoop();
      if (gen != _gen) return;
      final p = AudioPlayer();
      _loop = p;
      await p.setReleaseMode(ReleaseMode.loop);
      await p.setAudioContext(_context(usage));
      if (gen != _gen) return; // stop() arrived meanwhile; it disposes p
      await p.play(BytesSource(wav, mimeType: 'audio/wav'), volume: 1.0);
      if (gen != _gen) {
        await p.stop();
        return;
      }
      _armWatchdog(gen, wav, usage);
    } catch (e) {
      _log('loop', e);
    }
  }

  /// WebRTC grabs audio focus / switches the audio mode while the caller waits,
  /// and the looping player then stops after one cycle (ring once, silence).
  /// Poll and restart it for as long as this loop is still wanted.
  void _armWatchdog(int gen, Uint8List wav, AndroidUsageType usage) {
    _watchdog?.cancel();
    _watchdog = Timer.periodic(const Duration(milliseconds: 1500), (t) async {
      if (gen != _gen) return t.cancel();
      final p = _loop;
      if (p == null || p.state == PlayerState.playing) return;
      try {
        await p.setAudioContext(_context(usage));
        if (gen != _gen) return;
        await p.play(BytesSource(wav, mimeType: 'audio/wav'), volume: 1.0);
      } catch (e) {
        _log('watchdog', e);
      }
    });
  }

  Future<void> _playShot(Uint8List wav) async {
    if (!enabled) return;
    try {
      _gen++;
      await _disposeLoop();
      final old = _shot;
      _shot = null;
      try {
        await old?.dispose();
      } catch (_) {}
      final p = _shot = AudioPlayer();
      await p.setReleaseMode(ReleaseMode.release);
      await p.setAudioContext(_context(AndroidUsageType.voiceCommunicationSignalling));
      await p.play(BytesSource(wav, mimeType: 'audio/wav'), volume: 1.0);
    } catch (e) {
      _log('shot', e);
    }
  }

  AudioContext _context(AndroidUsageType usage) => AudioContext(
        android: AudioContextAndroid(
          // Loud and unmistakable: the user has to hear it without holding
          // the phone to their ear. In-call audio is routed separately.
          isSpeakerphoneOn: true,
          stayAwake: true,
          contentType: AndroidContentType.sonification,
          usageType: usage,
          // No focus request: WebRTC owns focus during a call and would
          // silence a player that holds it.
          audioFocus: AndroidAudioFocus.none,
        ),
        iOS: AudioContextIOS(category: AVAudioSessionCategory.playback),
      );

  void _log(String what, Object e) {
    if (kDebugMode) debugPrint('call sound $what failed: $e');
  }

  // ---- synthesis ---------------------------------------------------------

  static Uint8List _build(List<_Tone> tones) {
    final samples = <int>[];
    for (final t in tones) {
      final n = (_rate * t.ms / 1000).round();
      for (var i = 0; i < n; i++) {
        if (t.freqs.isEmpty) {
          samples.add(0);
          continue;
        }
        // 8 ms fade in/out so tones never click.
        final fade = math.min(1.0, math.min(i, n - 1 - i) / (_rate * 0.008));
        var v = 0.0;
        for (final f in t.freqs) {
          v += math.sin(2 * math.pi * f * i / _rate);
          if (t.warm) v += 0.3 * math.sin(4 * math.pi * f * i / _rate);
        }
        v = v / t.freqs.length / (t.warm ? 1.3 : 1.0) * t.amp * fade;
        samples.add((v * 32767).round().clamp(-32768, 32767));
      }
    }
    return _wav(samples);
  }

  static Uint8List _wav(List<int> samples) {
    final dataLen = samples.length * 2;
    final b = ByteData(44 + dataLen);
    void ascii(int o, String s) {
      for (var i = 0; i < s.length; i++) {
        b.setUint8(o + i, s.codeUnitAt(i));
      }
    }

    ascii(0, 'RIFF');
    b.setUint32(4, 36 + dataLen, Endian.little);
    ascii(8, 'WAVE');
    ascii(12, 'fmt ');
    b.setUint32(16, 16, Endian.little);
    b.setUint16(20, 1, Endian.little); // PCM
    b.setUint16(22, 1, Endian.little); // mono
    b.setUint32(24, _rate, Endian.little);
    b.setUint32(28, _rate * 2, Endian.little);
    b.setUint16(32, 2, Endian.little);
    b.setUint16(34, 16, Endian.little);
    ascii(36, 'data');
    b.setUint32(40, dataLen, Endian.little);
    for (var i = 0; i < samples.length; i++) {
      b.setInt16(44 + i * 2, samples[i], Endian.little);
    }
    return b.buffer.asUint8List();
  }
}

class _Tone {
  _Tone(this.freqs, this.ms, this.amp, {this.warm = false});
  _Tone.gap(this.ms)
      : freqs = const [],
        amp = 0,
        warm = false;

  final List<double> freqs;
  final int ms;
  final double amp;
  final bool warm;
}
