import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:record/record.dart';

import '../../core/api/api_client.dart';
import '../../core/api/json.dart';
import '../../core/auth/auth_state.dart';
import '../../core/notify/push_background.dart';
import '../../core/realtime/reverb_client.dart';
import '../../core/safety/blocked_users.dart';
import 'call_peer.dart';
import 'call_sounds.dart';

enum CallPhase { idle, calling, incoming, connecting, live, ended }

class CallInfo {
  const CallInfo({required this.id, required this.conversationId, required this.callerId, required this.callerName, required this.calleeId, this.status = 'ringing', this.ringExpiresAt});
  final int id;
  final int conversationId;
  final int callerId;
  final String callerName;
  final int calleeId;
  final String status;
  final DateTime? ringExpiresAt;

  factory CallInfo.from(Map<String, dynamic> j) {
    final caller = asMap(j['caller']);
    return CallInfo(
      id: asInt(j['call_id']),
      conversationId: asInt(j['conversation_id']),
      callerId: asInt(caller['id']),
      callerName: asStr(caller['name']),
      calleeId: asInt(j['callee_id']),
      status: asStr(j['status']),
      ringExpiresAt: DateTime.tryParse(asStr(j['ring_expires_at'])),
    );
  }
}

class CallState {
  const CallState({this.phase = CallPhase.idle, this.call, this.peerName = '', this.peerImage, this.muted = false, this.speaker = false, this.seconds = 0, this.message});
  final CallPhase phase;
  final CallInfo? call;
  final String peerName;
  final String? peerImage;
  final bool muted;
  final bool speaker;
  final int seconds;

  /// Short result / error line ("Call declined", "Connection lost").
  final String? message;

  bool get active => phase != CallPhase.idle;

  CallState copyWith({CallPhase? phase, CallInfo? call, String? peerName, String? peerImage, bool? muted, bool? speaker, int? seconds, String? message, bool clearMessage = false}) => CallState(
        phase: phase ?? this.phase,
        call: call ?? this.call,
        peerName: peerName ?? this.peerName,
        peerImage: peerImage ?? this.peerImage,
        muted: muted ?? this.muted,
        speaker: speaker ?? this.speaker,
        seconds: seconds ?? this.seconds,
        message: clearMessage ? null : (message ?? this.message),
      );
}

/// Owns the single active call: signalling, the peer connection and the UI state.
///
/// Events arrive on the per-user channel (`call.incoming|accepted|ended|signal`).
/// TODO(push): when Firebase is configured, route FCM data messages of
/// type `call` / `call_ended` to [handlePush].
class CallController extends StateNotifier<CallState> {
  CallController(this.ref, {CallPeerFactory? peerFactory, bool listen = true, this.micCheck, int? me, this.isBlocked, this.blockedReady}) : super(const CallState()) {
    _factory = peerFactory ?? WebRtcPeer.new;
    if (me != null) _me = me;
    if (listen) {
      final s = ref.read(sessionProvider);
      _me = s.userId;
      _unsub = ref.read(realtimeProvider).subscribe(Channels.inbox(s), onEvent);
      recover();
    }
  }

  final Ref ref;
  late final CallPeerFactory _factory;

  /// Whether a caller is blocked on this device, and when that list is loaded.
  final bool Function(int callerId)? isBlocked;
  final Future<void> Function()? blockedReady;

  /// Overridable microphone permission check (tests).
  final Future<bool> Function()? micCheck;
  VoidCallback? _unsub;
  int _me = 0;

  CallPeer? _peer;
  Future<void>? _peerReady;
  bool _remoteSet = false;
  final List<Map<String, dynamic>> _pendingSignals = [];
  final List<Map<String, dynamic>> _pendingCandidates = [];
  Future<void> _queue = Future.value();
  Timer? _ringTimer, _tick, _lostTimer, _clearTimer, _ringtone;

  ApiClient get _api => ref.read(apiProvider);
  static const _base = 'chat/calls';

  // ---- user actions ------------------------------------------------------

  /// Returns an error message to show, or null on success.
  Future<String?> startCall(int conversationId, String peerName, {String? peerImage}) async {
    if (state.active && state.phase != CallPhase.ended) return 'You are already in a call';
    _reset();
    if (!await _hasMic()) return 'Microphone permission is needed to make calls';
    try {
      final res = asMap(unwrap(await _api.post('chat/direct/$conversationId/calls')));
      final call = CallInfo.from(res);
      if (call.status == 'busy') {
        state = CallState(phase: CallPhase.ended, call: call, peerName: peerName, peerImage: peerImage, message: '$peerName is busy');
        unawaited(CallSounds.I.playFailed());
        _scheduleClear();
        return null;
      }
      state = CallState(phase: CallPhase.calling, call: call, peerName: peerName, peerImage: peerImage);
      unawaited(CallSounds.I.startRingback());
      _armRing(call);
      _peerReady = _setupPeer();
      await _peerReady;
      return null;
    } on ApiException catch (e) {
      state = const CallState();
      return e.statusCode == 409 ? 'You are already in a call' : (e.statusCode == 422 ? 'This chat cannot be called' : e.message);
    } catch (_) {
      // Mic unavailable / peer setup failed after the call was created.
      await _finish('Could not start the call', post: 'cancel');
      return 'Could not start the call. Check your microphone.';
    }
  }

  Future<void> accept() async {
    final call = state.call;
    if (call == null || state.phase != CallPhase.incoming) return;
    _stopRinging();
    if (!await _hasMic()) {
      await _finish('Microphone permission is needed', post: 'decline');
      return;
    }
    state = state.copyWith(phase: CallPhase.connecting);
    _armConnectTimeout();
    try {
      await _api.post('$_base/${call.id}/accept');
    } on ApiException catch (e) {
      if (e.statusCode == 409) return _syncAfterConflict(call.id);
      return _finish(e.message);
    } catch (e) {
      return _finish('$e');
    }
    if (state.call?.id != call.id || state.phase != CallPhase.connecting) return; // ended meanwhile
    _peerReady = _setupPeer();
    try {
      await _peerReady;
    } catch (_) {
      return hangup(message: 'Could not start audio');
    }
    await _drain();
  }

  Future<void> decline() async {
    if (state.phase != CallPhase.incoming) return;
    await _finish('Call declined', post: 'decline', quick: true);
  }

  /// Cancel (caller, ringing), end (live) or decline (callee, ringing).
  Future<void> hangup({String? message}) async {
    final call = state.call;
    if (call == null || state.phase == CallPhase.idle || state.phase == CallPhase.ended) return;
    final isCaller = call.callerId == _me;
    final action = state.phase == CallPhase.incoming ? 'decline' : (state.phase == CallPhase.calling && isCaller ? 'cancel' : 'end');
    await _finish(message ?? 'Call ended', post: action);
  }

  void toggleMute() {
    final m = !state.muted;
    _peer?.setMuted(m);
    state = state.copyWith(muted: m);
  }

  Future<void> toggleSpeaker() async {
    final s = !state.speaker;
    state = state.copyWith(speaker: s);
    await _peer?.setSpeaker(s);
  }

  // ---- events ------------------------------------------------------------

  void onEvent(String event, Map<String, dynamic> d) {
    switch (event) {
      case 'call.incoming':
        final call = CallInfo.from(d);
        final ready = blockedReady;
        if (ready == null) {
          _onIncoming(call);
        } else {
          // The blocked list must be loaded before anything rings.
          ready().then((_) => mounted ? _onIncoming(call) : null, onError: (_) => mounted ? _onIncoming(call) : null);
        }
      case 'call.accepted':
        if (_mine(d)) _enqueue(() => _onAccepted(CallInfo.from(d)));
      case 'call.ended':
        if (_mine(d)) _onEnded(d);
      case 'call.signal':
        if (_mine(d)) _enqueue(() => _onSignal(d));
    }
  }

  /// FCM data message hook (`type=call` rings via recover, `call_ended` closes).
  void handlePush(Map<String, dynamic> data) {
    final type = asStr(data['type']);
    if (type == 'call') recover();
    if (type == 'call_ended' && asInt(data['call_id']) == state.call?.id) _finish('Call ended');
  }

  bool _mine(Map<String, dynamic> d) {
    final id = asInt(d['call_id']);
    return id != 0 && state.call?.id == id;
  }

  void _onIncoming(CallInfo call) {
    if (call.calleeId != _me || call.status != 'ringing') return;
    if (state.active) return; // one call at a time; server answers busy itself
    if (isBlocked?.call(call.callerId) == true) {
      // A blocked person never rings or shows: turn the call away quietly.
      unawaited(_post('$_base/${call.id}/decline'));
      return;
    }
    _reset();
    state = CallState(phase: CallPhase.incoming, call: call, peerName: call.callerName);
    _armRing(call);
    _startRinging();
  }

  Future<void> _onAccepted(CallInfo call) async {
    if (state.phase != CallPhase.calling || call.callerId != _me) return;
    _ringTimer?.cancel();
    unawaited(CallSounds.I.stop()); // picked up: ringback off
    state = state.copyWith(phase: CallPhase.connecting);
    _armConnectTimeout();
    try {
      final peer = _peer;
      if (peer == null) throw StateError('no peer');
      await _signal('offer', await peer.createOffer());
    } catch (_) {
      await hangup(message: 'Could not connect');
    }
  }

  Future<void> _onSignal(Map<String, dynamic> d) async {
    if (asInt(d['from_user_id']) == _me) return;
    if (_peer == null) {
      _pendingSignals.add(d); // peer not created yet (offer right after accept)
      return;
    }
    await _handleSignal(d);
  }

  Future<void> _handleSignal(Map<String, dynamic> d) async {
    final type = asStr(d['type']);
    final data = asMap(d['data']);
    try {
      switch (type) {
        case 'offer':
          await _peer!.setRemote(asStr(data['sdp']), 'offer');
          await _flushCandidates();
          await _signal('answer', await _peer!.createAnswer());
        case 'answer':
          await _peer!.setRemote(asStr(data['sdp']), 'answer');
          await _flushCandidates();
        case 'candidate':
          if (_remoteSet) {
            await _peer!.addCandidate(data);
          } else {
            _pendingCandidates.add(data);
          }
      }
    } catch (e) {
      if (kDebugMode) debugPrint('call signal $type failed: $e');
      // A failed offer/answer can never recover; don't sit on "Connecting…".
      if (type == 'offer' || type == 'answer') unawaited(hangup(message: 'Could not connect'));
    }
  }

  Future<void> _flushCandidates() async {
    _remoteSet = true;
    final list = List.of(_pendingCandidates);
    _pendingCandidates.clear();
    for (final c in list) {
      try {
        await _peer!.addCandidate(c);
      } catch (_) {}
    }
  }

  Future<void> _drain() => _enqueue(() async {
        final list = List.of(_pendingSignals);
        _pendingSignals.clear();
        for (final d in list) {
          await _handleSignal(d);
        }
      });

  /// Serialises signal handling; waits for the peer to exist first.
  Future<void> _enqueue(Future<void> Function() fn) {
    return _queue = _queue.then((_) async {
      final ready = _peerReady;
      if (ready != null) {
        try {
          await ready;
        } catch (_) {}
      }
      await fn();
    }).catchError((_) {});
  }

  void _onEnded(Map<String, dynamic> d) {
    final status = asStr(d['status']);
    final reason = asStr(d['end_reason']);
    final iAmCaller = state.call?.callerId == _me;
    var msg = switch (status) {
      'declined' => 'Call declined',
      'busy' => '${state.peerName} is busy',
      'missed' => iAmCaller ? 'No answer' : 'Missed call',
      'cancelled' => 'Call cancelled',
      _ => 'Call ended',
    };
    if (reason == 'connection_lost' || reason == 'failed') msg = 'Connection lost';
    _finish(msg);
  }

  // ---- peer / signalling ---------------------------------------------------

  Future<void> _setupPeer() async {
    final res = asMap(unwrap(await _api.get('$_base/ice')));
    final servers = <Map<String, dynamic>>[];
    _hasRelay = res['turn_configured'] == true;
    for (final s in asList(res['ice_servers'])) {
      final m = asMap(s);
      servers.add({
        'urls': m['urls'],
        if (m['username'] != null) 'username': m['username'],
        if (m['credential'] != null) 'credential': m['credential'],
      });
    }
    final peer = _factory();
    peer.onCandidate = (c) {
      if (state.call != null) _signal('candidate', c);
    };
    peer.onConnection = _onConnection;
    await peer.start(servers);
    // The call may have been torn down while we were starting.
    if (!state.active || state.phase == CallPhase.ended) {
      await peer.close();
      return;
    }
    _peer = peer;
    if (state.muted) peer.setMuted(true);
    // Always set the route: the ringtone player may have left the loudspeaker on.
    await peer.setSpeaker(state.speaker);
  }

  /// ICE can sit in "checking" forever when no route exists (e.g. two phones
  /// on different mobile carriers and no TURN relay); never hang on "Connecting…".
  void _armConnectTimeout() {
    _lostTimer?.cancel();
    _lostTimer = Timer(const Duration(seconds: 25), () {
      if (mounted && state.phase == CallPhase.connecting) {
        hangup(message: _hasRelay ? 'Could not connect' : 'Could not connect: network blocks direct calls');
      }
    });
  }

  // Server has a TURN relay configured (false in tests / old servers).
  bool _hasRelay = false;

  void _onConnection(String s) {
    if (!mounted) return;
    if (kDebugMode) debugPrint('call ice: $s');
    switch (s) {
      case 'connected':
        _lostTimer?.cancel();
        _lostTimer = null;
        if (state.phase == CallPhase.connecting || state.phase == CallPhase.calling) {
          _ringTimer?.cancel();
          unawaited(CallSounds.I.playConnected());
          state = state.copyWith(phase: CallPhase.live, seconds: 0, clearMessage: true);
          _tick?.cancel();
          _tick = Timer.periodic(const Duration(seconds: 1), (_) {
            if (mounted && state.phase == CallPhase.live) state = state.copyWith(seconds: state.seconds + 1);
          });
        } else if (state.phase == CallPhase.live) {
          state = state.copyWith(clearMessage: true);
        }
      case 'disconnected':
      case 'failed':
        if (state.phase != CallPhase.live && state.phase != CallPhase.connecting) return;
        if (state.phase == CallPhase.live) state = state.copyWith(message: 'Reconnecting…');
        _lostTimer ??= Timer(const Duration(seconds: 10), () => hangup(message: 'Connection lost'));
    }
  }

  Future<void> _signal(String type, Map<String, dynamic> data) async {
    final call = state.call;
    if (call == null) return;
    try {
      await _api.post('$_base/${call.id}/signal', body: {'type': type, 'data': data});
    } catch (_) {
      if (type != 'candidate') rethrow;
    }
  }

  // ---- lifecycle -----------------------------------------------------------

  /// Picks up a ringing call after app start / resume.
  Future<void> recover() async {
    if (state.active) return;
    try {
      await blockedReady?.call();
      final res = unwrap(await _api.get('$_base/active'));
      if (res is! Map || state.active) return;
      final call = CallInfo.from(asMap(res));
      final iAmCaller = call.callerId == _me;
      if (call.status == 'ringing' && !iAmCaller) {
        final exp = call.ringExpiresAt;
        if (exp != null && DateTime.now().isAfter(exp.toLocal())) return;
        _onIncoming(call);
      } else if (call.status == 'ringing' || call.status == 'accepted') {
        // Media cannot be resumed after a restart: close the orphan call.
        await _post('$_base/${call.id}/${call.status == 'ringing' ? 'cancel' : 'end'}');
      }
    } catch (_) {}
  }

  /// A 409 means the call already changed; the real state decides what we show.
  Future<void> _syncAfterConflict(int id) async {
    try {
      final res = unwrap(await _api.get('$_base/active'));
      if (res is Map && asInt(res['call_id']) == id && asStr(res['status']) == 'accepted') {
        // Accepted elsewhere (e.g. double tap): carry on with setup.
        _peerReady = _setupPeer();
        await _peerReady;
        await _drain();
        return;
      }
    } catch (_) {}
    await _finish('Call already ended');
  }

  Future<void> _post(String path) async {
    try {
      await _api.post(path);
    } catch (_) {}
  }

  Future<bool> _hasMic() async {
    if (micCheck != null) return micCheck!();
    try {
      final r = AudioRecorder();
      final ok = await r.hasPermission();
      await r.dispose();
      return ok;
    } catch (_) {
      return false;
    }
  }

  void _armRing(CallInfo call) {
    _ringTimer?.cancel();
    final exp = call.ringExpiresAt?.toLocal();
    var wait = exp == null ? const Duration(seconds: 45) : exp.difference(DateTime.now());
    if (wait.isNegative || wait.inSeconds > 120) wait = const Duration(seconds: 45);
    _ringTimer = Timer(wait + const Duration(seconds: 2), () {
      if (state.phase == CallPhase.calling) {
        _finish('No answer', post: 'cancel');
      } else if (state.phase == CallPhase.incoming) {
        _finish('Missed call');
      }
    });
  }

  /// Incoming: melodic ringtone plus a vibration pattern, until answered,
  /// declined or timed out.
  void _startRinging() {
    _ringtone?.cancel();
    unawaited(CallSounds.I.startRingtone());
    HapticFeedback.vibrate();
    _ringtone = Timer.periodic(const Duration(milliseconds: 2600), (_) => HapticFeedback.vibrate());
  }

  void _stopRinging() {
    _ringtone?.cancel();
    _ringtone = null;
    unawaited(CallSounds.I.stop());
    // Also dismiss the push-driven ringing notification (app was closed).
    final id = state.call?.id;
    if (id != null) unawaited(cancelCallNotification(id));
  }

  /// Closes the call locally (optionally telling the server) and shows [message] briefly.
  Future<void> _finish(String message, {String? post, bool quick = false}) async {
    final call = state.call;
    if (call == null || state.phase == CallPhase.idle || state.phase == CallPhase.ended) return;
    final wasIncomingRinging = state.phase == CallPhase.incoming;
    state = state.copyWith(phase: CallPhase.ended, message: message);
    await _teardown();
    // Tone: normal hang-up beep after a live call; the failed/busy beeps when
    // an outgoing call didn't go through. Silent for a missed or declined
    // incoming call (the user is already looking at the phone).
    if (!wasIncomingRinging) {
      unawaited(_isFailure(message) ? CallSounds.I.playFailed() : CallSounds.I.playEnded());
    }
    if (post != null) unawaited(_post('$_base/${call.id}/$post'));
    _scheduleClear(quick ? Duration.zero : const Duration(milliseconds: 1500));
  }

  static bool _isFailure(String m) => RegExp('busy|declined|No answer|Connection lost|Could not|Microphone|already', caseSensitive: false).hasMatch(m);

  void _scheduleClear([Duration d = const Duration(milliseconds: 1500)]) {
    _clearTimer?.cancel();
    _clearTimer = Timer(d, () {
      if (mounted && state.phase == CallPhase.ended) state = const CallState();
    });
  }

  void _cancelTimers() {
    _stopRinging();
    _ringTimer?.cancel();
    _tick?.cancel();
    _lostTimer?.cancel();
    _lostTimer = null;
  }

  void _clearSignalling() {
    _peerReady = null;
    _remoteSet = false;
    _pendingSignals.clear();
    _pendingCandidates.clear();
  }

  Future<void> _teardown() async {
    _cancelTimers();
    final p = _peer;
    _peer = null;
    _clearSignalling();
    await p?.close();
  }

  void _reset() {
    _clearTimer?.cancel();
    _cancelTimers();
    _peer = null;
    _clearSignalling();
    state = const CallState();
  }

  @override
  void dispose() {
    _unsub?.call();
    _cancelTimers();
    _clearTimer?.cancel();
    _peer?.close();
    super.dispose();
  }
}

final callProvider = StateNotifierProvider<CallController, CallState>((ref) => CallController(
      ref,
      isBlocked: (id) => ref.read(blockedProvider).has(id),
      blockedReady: () => ref.read(blockedProvider.notifier).ready,
    ));
