import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../api/api_client.dart';
import '../auth/auth_state.dart';

typedef RealtimeHandler = void Function(String event, Map<String, dynamic> data);

/// One Reverb (Pusher protocol) socket shared by the whole app, carrying any
/// number of private channels. Channels are authorised through the tenant
/// `broadcasting/auth` route and re-subscribed after every reconnect.
class ReverbClient with WidgetsBindingObserver {
  ReverbClient({required this.url, required this.appKey, required this.api}) {
    WidgetsBinding.instance.addObserver(this);
  }

  /// Mobile OSes silently kill sockets while the app is suspended and Dart
  /// never sees a close, so on resume drop whatever we have and dial again.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || _closed) return;
    _retry?.cancel();
    _attempt = 0;
    _teardown();
    _open();
  }

  DateTime _lastRx = DateTime.now();

  final String url;
  final String appKey;
  final ApiClient api;

  WebSocketChannel? _ws;
  StreamSubscription? _sub;
  Timer? _ping;
  Timer? _retry;
  int _attempt = 0;
  bool _closed = false;
  String? _socketId;

  final Map<String, Set<RealtimeHandler>> _handlers = {};
  final _status = StreamController<bool>.broadcast();
  bool _connected = false;

  /// true while the socket is up (drives the "Connecting…" banner).
  Stream<bool> get connection => _status.stream;
  bool get isConnected => _connected;

  void connect() {
    _closed = false;
    if (_ws == null) _open();
  }

  /// Listen to `private-{channel}`. Returns a function that removes this
  /// handler (and unsubscribes when it was the last one).
  VoidCallback subscribe(String channel, RealtimeHandler handler) {
    final isNew = !_handlers.containsKey(channel);
    _handlers.putIfAbsent(channel, () => {}).add(handler);
    if (isNew && _socketId != null) _authorise(channel);

    return () {
      final set = _handlers[channel];
      if (set == null) return;
      set.remove(handler);
      if (set.isEmpty) {
        _handlers.remove(channel);
        _send('pusher:unsubscribe', {'channel': 'private-$channel'});
      }
    };
  }

  void _open() {
    if (_closed) return;
    final uri = Uri.parse(url).replace(
      path: '/app/$appKey',
      queryParameters: {'protocol': '7', 'client': 'nexa-msg-flutter', 'version': '1.0', 'flash': 'false'},
    );
    try {
      final ws = WebSocketChannel.connect(uri);
      _ws = ws;
      _sub = ws.stream.listen(_onMessage, onDone: _onDown, onError: (_) => _onDown(), cancelOnError: true);
    } catch (_) {
      _onDown();
    }
  }

  void _onMessage(dynamic raw) {
    _lastRx = DateTime.now();
    final msg = _decode(raw);
    final event = '${msg['event'] ?? ''}';

    switch (event) {
      case 'pusher:connection_established':
        final data = _decode(msg['data']);
        _socketId = '${data['socket_id']}';
        _attempt = 0;
        final timeout = int.tryParse('${data['activity_timeout'] ?? ''}') ?? 30;
        _ping?.cancel();
        _lastRx = DateTime.now();
        _ping = Timer.periodic(Duration(seconds: timeout), (_) {
          // Nothing (not even a pong) for two intervals: half-open socket.
          if (DateTime.now().difference(_lastRx) > Duration(seconds: timeout * 2 + 5)) {
            _onDown();
            return;
          }
          _send('pusher:ping', {});
        });
        _setConnected(true);
        for (final channel in _handlers.keys.toList()) {
          _authorise(channel);
        }
      case 'pusher:ping':
        _send('pusher:pong', {});
      case 'pusher:error':
      case 'pusher:subscription_error':
        if (kDebugMode) debugPrint('REVERB $event ${msg['data']}');
      default:
        final channel = '${msg['channel'] ?? ''}';
        if (event.isEmpty || event.startsWith('pusher') || !channel.startsWith('private-')) return;
        final handlers = _handlers[channel.substring(8)];
        if (handlers == null) return;
        // Laravel broadcastAs names arrive without the leading dot.
        final name = event.startsWith('.') ? event.substring(1) : event;
        final data = _decode(msg['data']);
        for (final h in handlers.toList()) {
          h(name, data);
        }
    }
  }

  Future<void> _authorise(String channel, [int tries = 0]) async {
    final socketId = _socketId;
    if (socketId == null) return;
    try {
      final res = await api.post('broadcasting/auth', body: {'socket_id': socketId, 'channel_name': 'private-$channel'});
      final auth = res is Map ? res['auth'] : null;
      if (auth == null) throw StateError('no auth signature');
      _send('pusher:subscribe', {'channel': 'private-$channel', 'auth': auth});
    } catch (e) {
      if (kDebugMode) debugPrint('REVERB auth failed for $channel: $e');
      // Transient failure (network blip, 429, token refresh): without a retry
      // the channel would stay unsubscribed until the next reconnect.
      if (tries < 6) {
        Future.delayed(Duration(seconds: 2 * (tries + 1)), () {
          if (!_closed && _socketId == socketId && _handlers.containsKey(channel)) _authorise(channel, tries + 1);
        });
      }
    }
  }

  void _send(String event, Map<String, dynamic> data) {
    try {
      _ws?.sink.add(jsonEncode({'event': event, 'data': data}));
    } catch (_) {}
  }

  void _teardown() {
    _ping?.cancel();
    _sub?.cancel();
    try {
      _ws?.sink.close();
    } catch (_) {}
    _ws = null;
    _socketId = null;
    _setConnected(false);
  }

  void _onDown() {
    _teardown();
    if (_closed) return;
    // 1s, 2s, 4s ... capped at 30s.
    final delay = Duration(seconds: (1 << _attempt.clamp(0, 5)).clamp(1, 30));
    _attempt++;
    _retry?.cancel();
    _retry = Timer(delay, _open);
  }

  void _setConnected(bool v) {
    if (_connected == v) return;
    _connected = v;
    _status.add(v);
  }

  void close() {
    WidgetsBinding.instance.removeObserver(this);
    _closed = true;
    _retry?.cancel();
    _ping?.cancel();
    _sub?.cancel();
    _ws?.sink.close();
    _ws = null;
    _socketId = null;
    _setConnected(false);
  }

  static Map<String, dynamic> _decode(dynamic v) {
    if (v is Map) return Map<String, dynamic>.from(v);
    if (v is String && v.isNotEmpty) {
      try {
        final d = jsonDecode(v);
        if (d is Map) return Map<String, dynamic>.from(d);
      } catch (_) {}
    }
    return {};
  }
}

final realtimeProvider = Provider<ReverbClient>((ref) {
  final session = ref.watch(sessionProvider);
  final client = ReverbClient(
    url: session.server.reverbUrl,
    appKey: session.server.reverbKey,
    api: ref.watch(apiProvider),
  )..connect();
  ref.onDispose(client.close);
  return client;
});

final connectionProvider = StreamProvider<bool>((ref) {
  final rt = ref.watch(realtimeProvider);
  return rt.connection;
});

/// Channel names (tenant primary key, not slug).
class Channels {
  static String inbox(Session s) => 'chat.${s.tenantId}.user.${s.userId}';
  static String dm(Session s, int id) => 'chat.${s.tenantId}.dm.$id';
  static String channel(Session s, int id) => 'chat.${s.tenantId}.channel.$id';
  static String status(Session s) => 'tenant.${s.tenantId}.user-status';
}
