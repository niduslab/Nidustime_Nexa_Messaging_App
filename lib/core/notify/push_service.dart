import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/router.dart';
import '../api/json.dart';
import '../../features/calls/call_controller.dart';
import '../auth/auth_state.dart';
import 'in_app_notice.dart';

/// Push notifications while the app is closed or in the background.
/// The realtime socket (Reverb) only works while the app is open, so the
/// server also sends each message through FCM (`chat/devices`).
///
/// Needs the Firebase files (android/app/google-services.json,
/// ios/Runner/GoogleService-Info.plist). Without them Firebase fails to
/// start and push stays off; everything else works as before.
class PushService {
  PushService(this.ref);
  final Ref ref;

  String? _token;
  final List<StreamSubscription<dynamic>> _subs = [];
  bool _started = false;
  Timer? _retry;

  Future<void> start() async {
    // Web push needs a VAPID key and service worker; not set up.
    if (_started || kIsWeb || !ref.read(notifySettingsProvider).enabled) return;
    try {
      if (Firebase.apps.isEmpty) await Firebase.initializeApp();
    } catch (e) {
      debugPrint('Push off: Firebase is not configured ($e)');
      return;
    }
    _started = true;
    final fm = FirebaseMessaging.instance;
    String? token;
    try {
      final perm = await fm.requestPermission();
      if (perm.authorizationStatus == AuthorizationStatus.denied) {
        _started = false;
        return;
      }
      // getToken / onTokenRefresh give the FCM registration token that the
      // backend's HTTP v1 sender (FcmClient, message.token) expects; the newer
      // register() API yields an installation id instead.
      // ignore: deprecated_member_use
      token = await fm.getToken();
    } catch (e) {
      // Play services not ready / no network yet: try again shortly.
      debugPrint('Push: token fetch failed ($e)');
    }
    if (token == null) {
      _started = false;
      _retry?.cancel();
      _retry = Timer(const Duration(seconds: 30), () {
        if (ref.read(authProvider).session != null) start();
      });
      return;
    }
    await _register(token);
    _subs
      // ignore: deprecated_member_use
      ..add(fm.onTokenRefresh.listen(_register))
      // Tapping a notification opens that chat.
      ..add(FirebaseMessaging.onMessageOpenedApp.listen(_open))
      // App open: call pushes ring / close the call screen right away.
      ..add(FirebaseMessaging.onMessage.listen((m) => ref.read(callProvider.notifier).handlePush(m.data)));
    final initial = await fm.getInitialMessage();
    if (initial != null) _open(initial);
  }

  /// Before sign-out (the token still works) or when notifications are
  /// switched off: the server stops pushing to this device.
  Future<void> stop() async {
    _retry?.cancel();
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    final token = _token;
    _token = null;
    _started = false;
    if (token == null) return;
    try {
      await ref.read(authProvider.notifier).client.request('DELETE', 'chat/devices', body: {'token': token});
    } catch (_) {}
  }

  Future<void> _register(String token) async {
    _token = token;
    try {
      await ref.read(authProvider.notifier).client.post('chat/devices', body: {
        'token': token,
        'platform': defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android',
        'app': 'nexa',
      });
    } catch (e) {
      debugPrint('Push: device registration failed ($e)');
      // Without a retry a transient failure leaves this device unregistered until restart.
      _retry?.cancel();
      _retry = Timer(const Duration(seconds: 30), () {
        if (_token == token && ref.read(authProvider).session != null) _register(token);
      });
    }
  }

  /// Payload from ChatNotifier: kind, conversation_id / channel_id, message_id.
  void _open(RemoteMessage m) {
    final d = m.data;
    final kind = asStr(d['kind']);
    final id = kind == 'dm' ? asInt(d['conversation_id']) : asInt(d['channel_id']);
    if (id == 0) return;
    final msg = asInt(d['message_id']);
    ref.read(routerProvider).push('/chat/${kind == 'dm' ? 'dm' : 'channel'}/$id${msg > 0 ? '?msg=$msg' : ''}');
  }
}

final pushServiceProvider = Provider<PushService>((ref) => PushService(ref));
