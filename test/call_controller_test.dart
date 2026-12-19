import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nidustime_nexa_msg_app/core/api/api_client.dart';
import 'package:nidustime_nexa_msg_app/features/calls/call_controller.dart';
import 'package:nidustime_nexa_msg_app/features/calls/call_peer.dart';
import 'package:nidustime_nexa_msg_app/features/calls/call_sounds.dart';
import 'package:nidustime_nexa_msg_app/core/auth/auth_state.dart';

class FakeApi extends ApiClient {
  FakeApi() : super(baseUrl: 'http://x', tenant: 't');
  final posts = <String>[];
  final bodies = <Object?>[];
  Map<String, dynamic>? startResponse;

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async {
    if (path.endsWith('/ice')) {
      return {'data': {'ice_servers': [{'urls': ['stun:x']}]}};
    }
    return {'data': null};
  }

  @override
  Future<dynamic> post(String path, {Object? body}) async {
    posts.add(path);
    bodies.add(body);
    if (path.endsWith('/calls') && startResponse != null) return {'data': startResponse};
    return {'data': {}};
  }
}

class FakePeer extends CallPeer {
  final log = <String>[];
  @override
  Future<void> start(List<Map<String, dynamic>> iceServers) async {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    log.add('start');
  }

  @override
  Future<Map<String, dynamic>> createOffer() async {
    log.add('offer');
    return {'sdp': 'o', 'type': 'offer'};
  }

  @override
  Future<Map<String, dynamic>> createAnswer() async {
    log.add('answer');
    return {'sdp': 'a', 'type': 'answer'};
  }

  @override
  Future<void> setRemote(String sdp, String type) async => log.add('remote:$type');
  @override
  Future<void> addCandidate(Map<String, dynamic> c) async => log.add('cand:${c['candidate']}');
  @override
  void setMuted(bool muted) => log.add('mute:$muted');
  @override
  Future<void> setSpeaker(bool on) async {}
  @override
  Future<void> close() async => log.add('close');
}

Map<String, dynamic> callJson({String status = 'ringing', int caller = 1, int callee = 2}) => {
      'call_id': 7,
      'conversation_id': 3,
      'caller': {'id': caller, 'name': 'Alice'},
      'callee_id': callee,
      'status': status,
    };

Map<String, dynamic> sig(String type, Map<String, dynamic> data, {int from = 1}) => {'call_id': 7, 'from_user_id': from, 'type': type, 'data': data};

void main() {
  CallSounds.enabled = false; // no audio plugin in unit tests

  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeApi api;
  late FakePeer peer;
  late ProviderContainer container;
  late CallController ctl;

  CallController make(int me) {
    api = FakeApi();
    peer = FakePeer();
    container = ProviderContainer(overrides: [apiProvider.overrideWithValue(api)]);
    addTearDown(container.dispose);
    return CallController(container.read(Provider((r) => r)), peerFactory: () => peer, listen: false, micCheck: () async => true, me: me);
  }

  test('callee buffers offer + candidates that arrive before accept, then answers', () async {
    ctl = make(2);
    ctl.onEvent('call.incoming', callJson());
    expect(ctl.state.phase, CallPhase.incoming);

    // Offer + candidate arrive before the peer exists.
    ctl.onEvent('call.signal', sig('candidate', {'candidate': 'c1'}));
    ctl.onEvent('call.signal', sig('offer', {'sdp': 'o', 'type': 'offer'}));
    ctl.onEvent('call.signal', sig('candidate', {'candidate': 'c2'}));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(peer.log, isEmpty);

    await ctl.accept();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(api.posts, contains('chat/calls/7/accept'));
    expect(peer.log, ['start', 'remote:offer', 'cand:c1', 'answer', 'cand:c2']);
    expect(api.posts.last, 'chat/calls/7/signal');
    expect(ctl.state.phase, CallPhase.connecting);
  });

  test('candidates arriving after offer but before remote set are queued, late ones added directly', () async {
    ctl = make(2);
    ctl.onEvent('call.incoming', callJson());
    await ctl.accept();
    ctl.onEvent('call.signal', sig('candidate', {'candidate': 'early'}));
    ctl.onEvent('call.signal', sig('offer', {'sdp': 'o', 'type': 'offer'}));
    ctl.onEvent('call.signal', sig('candidate', {'candidate': 'late'}));
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(peer.log, ['start', 'remote:offer', 'cand:early', 'answer', 'cand:late']);
  });

  test('caller sends offer only after call.accepted, even if it arrives during peer setup', () async {
    ctl = make(1);
    api.startResponse = callJson();
    final f = ctl.startCall(3, 'Bob');
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(ctl.state.phase, CallPhase.calling);
    ctl.onEvent('call.accepted', callJson(status: 'accepted'));
    await f;
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(peer.log, ['start', 'offer']);
    final i = api.posts.indexOf('chat/calls/7/signal');
    expect((api.bodies[i] as Map)['type'], 'offer');
    ctl.onEvent('call.signal', sig('answer', {'sdp': 'a', 'type': 'answer'}, from: 2));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(peer.log.last, 'remote:answer');
  });

  test('call.ended cleans up; events for other calls ignored; busy shows message', () async {
    ctl = make(2);
    ctl.onEvent('call.incoming', callJson());
    ctl.onEvent('call.ended', {...callJson(status: 'ended'), 'call_id': 99});
    expect(ctl.state.phase, CallPhase.incoming);
    ctl.onEvent('call.ended', callJson(status: 'missed'));
    expect(ctl.state.phase, CallPhase.ended);
    expect(ctl.state.message, 'Missed call');
    await Future<void>.delayed(const Duration(milliseconds: 1600));
    expect(ctl.state.phase, CallPhase.idle);

    ctl = make(1);
    api.startResponse = callJson(status: 'busy');
    await ctl.startCall(3, 'Bob');
    expect(ctl.state.message, 'Bob is busy');
    expect(peer.log, isEmpty);
  });

  test('incoming for another user or while in a call is ignored; decline posts decline', () async {
    ctl = make(5);
    ctl.onEvent('call.incoming', callJson());
    expect(ctl.state.phase, CallPhase.idle);
    ctl = make(2);
    ctl.onEvent('call.incoming', callJson());
    await ctl.decline();
    expect(api.posts, ['chat/calls/7/decline']);
  });
}
