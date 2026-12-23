import 'dart:typed_data';
import 'dart:ui';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../safety/blocked_users.dart' show kBlockedNamesPrefKey;

/// Android notification channels. `chat_messages` must match the channel id
/// the backend sends (FCM_ANDROID_CHANNEL_ID); without it Android drops the
/// push into a silent "Miscellaneous" channel.
const _chatChannel = AndroidNotificationChannel(
  'chat_messages',
  'Messages',
  description: 'New chat messages',
  importance: Importance.high,
);
// New id (v2): Android keeps a channel's sound settings forever, so the
// ringtone-usage channel needs a fresh id on devices that had 'calls'.
const _callChannel = AndroidNotificationChannel(
  'calls_v2',
  'Calls',
  description: 'Incoming voice calls',
  importance: Importance.max,
  playSound: true,
  enableVibration: true,
  audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
);

final _plugin = FlutterLocalNotificationsPlugin();

Future<void> initNotificationChannels() async {
  await _plugin.initialize(settings: const InitializationSettings(
    android: AndroidInitializationSettings('@mipmap/ic_launcher'),
  ));
  final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
  await android?.createNotificationChannel(_chatChannel);
  await android?.createNotificationChannel(_callChannel);
  await android?.deleteNotificationChannel(channelId: 'calls');
}

/// Removes the ringing / missed-call notification of [callId] (answered,
/// declined or ended while the app was open).
Future<void> cancelCallNotification(int callId) async {
  try {
    await _plugin.cancel(id: callId);
  } catch (_) {}
}

/// True when a call push comes from someone blocked on this device. Push data
/// carries the caller's name only (no id), so this is a best-effort match.
Future<bool> _fromBlockedCaller(Map<String, dynamic> d) async {
  final p = await SharedPreferences.getInstance();
  await p.reload();
  final names = p.getStringList(kBlockedNamesPrefKey) ?? const [];
  if (names.isEmpty) return false;
  final caller = '${d['caller_name'] ?? ''}'.trim().toLowerCase();
  if (caller.isEmpty) return false;
  return names.any((n) => n.trim().toLowerCase() == caller);
}

/// Runs in its own isolate while the app is closed / in the background.
/// Chat pushes carry a `notification` block and the OS shows them itself.
/// Call pushes are data-only, so ring here with a high-priority notification.
@pragma('vm:entry-point')
Future<void> nexaBackgroundHandler(RemoteMessage m) async {
  DartPluginRegistrant.ensureInitialized();
  if (Firebase.apps.isEmpty) await Firebase.initializeApp();
  final d = m.data;
  final type = d['type'];
  if (type != 'call' && type != 'call_ended') return;
  try {
    if (await _fromBlockedCaller(d)) return;
  } catch (_) {
    // Cannot tell: better to ring than to miss a real call.
  }
  await initNotificationChannels();
  final id = int.tryParse('${d['call_id'] ?? 0}') ?? 0;
  if (type == 'call_ended') {
    await _plugin.cancel(id: id);
    // The only call_ended push the server sends is the missed-call one.
    {
      await _plugin.show(
        id: id,
        title: d['title'] ?? 'Missed voice call',
        body: d['body'],
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(_chatChannel.id, _chatChannel.name, importance: Importance.high, priority: Priority.high),
        ),
      );
    }
    return;
  }
  await _plugin.show(
    id: id,
    title: d['title'] ?? 'Incoming call',
    body: 'Incoming voice call',
    notificationDetails: NotificationDetails(
      android: AndroidNotificationDetails(
        _callChannel.id,
        _callChannel.name,
        importance: Importance.max,
        priority: Priority.max,
        category: AndroidNotificationCategory.call,
        audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
        // FLAG_INSISTENT: keep ringing until cancelled or timed out.
        additionalFlags: Int32List.fromList([4]),
        fullScreenIntent: true,
        ongoing: true,
        autoCancel: true,
        timeoutAfter: 45000,
        visibility: NotificationVisibility.public,
      ),
    ),
  );
}
