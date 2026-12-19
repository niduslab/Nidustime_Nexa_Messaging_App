import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

/// Thin wrapper over RTCPeerConnection so the call state machine can be tested
/// with a fake. All SDP / candidate maps use the wire shape the backend relays.
abstract class CallPeer {
  /// Local ICE candidate ready to be signalled.
  void Function(Map<String, dynamic> candidate)? onCandidate;

  /// 'connected' | 'disconnected' | 'failed' | 'closed' | 'connecting'.
  void Function(String state)? onConnection;

  Future<void> start(List<Map<String, dynamic>> iceServers);
  Future<Map<String, dynamic>> createOffer();
  Future<Map<String, dynamic>> createAnswer();
  Future<void> setRemote(String sdp, String type);
  Future<void> addCandidate(Map<String, dynamic> c);
  void setMuted(bool muted);
  Future<void> setSpeaker(bool on);
  Future<void> close();
}

typedef CallPeerFactory = CallPeer Function();

class WebRtcPeer extends CallPeer {
  RTCPeerConnection? _pc;
  MediaStream? _local;
  // Remote audio plays through the native audio track; web needs a renderer.
  RTCVideoRenderer? _renderer;

  @override
  Future<void> start(List<Map<String, dynamic>> iceServers) async {
    // Throws if the microphone is denied / unavailable.
    _local = await navigator.mediaDevices.getUserMedia({'audio': true, 'video': false});
    final pc = await createPeerConnection({'iceServers': iceServers, 'sdpSemantics': 'unified-plan'});
    _pc = pc;
    for (final t in _local!.getAudioTracks()) {
      await pc.addTrack(t, _local!);
    }
    pc.onIceCandidate = (c) {
      if (c.candidate == null) return;
      onCandidate?.call({'candidate': c.candidate, 'sdpMid': c.sdpMid, 'sdpMLineIndex': c.sdpMLineIndex});
    };
    pc.onIceConnectionState = (s) {
      switch (s) {
        case RTCIceConnectionState.RTCIceConnectionStateConnected:
        case RTCIceConnectionState.RTCIceConnectionStateCompleted:
          onConnection?.call('connected');
        case RTCIceConnectionState.RTCIceConnectionStateDisconnected:
          onConnection?.call('disconnected');
        case RTCIceConnectionState.RTCIceConnectionStateFailed:
          onConnection?.call('failed');
        case RTCIceConnectionState.RTCIceConnectionStateClosed:
          onConnection?.call('closed');
        default:
          onConnection?.call('connecting');
      }
    };
    // Some platform builds only report the aggregate state; treat it as a second source of truth.
    pc.onConnectionState = (s) {
      switch (s) {
        case RTCPeerConnectionState.RTCPeerConnectionStateConnected:
          onConnection?.call('connected');
        case RTCPeerConnectionState.RTCPeerConnectionStateFailed:
          onConnection?.call('failed');
        default:
          break;
      }
    };
    if (kIsWeb) {
      _renderer =RTCVideoRenderer();
      await _renderer!.initialize();
      pc.onTrack = (e) {
        if (e.streams.isNotEmpty) _renderer!.srcObject = e.streams.first;
      };
    }
  }

  Map<String, dynamic> _sdp(RTCSessionDescription d) => {'sdp': d.sdp, 'type': d.type};

  @override
  Future<Map<String, dynamic>> createOffer() async {
    final d = await _pc!.createOffer({'offerToReceiveAudio': true});
    await _pc!.setLocalDescription(d);
    return _sdp(d);
  }

  @override
  Future<Map<String, dynamic>> createAnswer() async {
    final d = await _pc!.createAnswer();
    await _pc!.setLocalDescription(d);
    return _sdp(d);
  }

  @override
  Future<void> setRemote(String sdp, String type) => _pc!.setRemoteDescription(RTCSessionDescription(sdp, type));

  @override
  Future<void> addCandidate(Map<String, dynamic> c) =>
      _pc!.addCandidate(RTCIceCandidate(c['candidate'] as String?, c['sdpMid'] as String?, (c['sdpMLineIndex'] as num?)?.toInt()));

  @override
  void setMuted(bool muted) {
    for (final t in _local?.getAudioTracks() ?? <MediaStreamTrack>[]) {
      t.enabled = !muted;
    }
  }

  @override
  Future<void> setSpeaker(bool on) async {
    if (kIsWeb) return;
    try {
      await Helper.setSpeakerphoneOn(on);
    } catch (_) {}
  }

  @override
  Future<void> close() async {
    try {
      for (final t in _local?.getTracks() ?? <MediaStreamTrack>[]) {
        await t.stop();
      }
      await _local?.dispose();
      await _pc?.close();
      await _renderer?.dispose();
    } catch (_) {}
    _pc = null;
    _local = null;
    _renderer = null;
  }
}
