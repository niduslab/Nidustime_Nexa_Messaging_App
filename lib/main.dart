import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/router.dart';
import 'core/auth/auth_state.dart';
import 'core/auth/sso_link.dart';
import 'core/env.dart';
import 'core/update/update_gate.dart';
import 'core/notify/in_app_notice.dart';
import 'core/notify/push_background.dart';
import 'core/notify/push_service.dart';
import 'core/theme/app_theme.dart';
import 'features/calls/call_screen.dart';
import 'features/chat/models.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    try {
      await Firebase.initializeApp();
      FirebaseMessaging.onBackgroundMessage(nexaBackgroundHandler);
      await initNotificationChannels();
    } catch (e) {
      debugPrint('Push setup skipped: $e');
    }
  }
  runApp(const ProviderScope(child: NexaApp()));
}

class NexaApp extends ConsumerWidget {
  const NexaApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Push follows the session and the notifications switch.
    final push = ref.read(pushServiceProvider);
    ref.read(authProvider.notifier).beforeSignOut = push.stop;
    ref.listen(authProvider.select((a) => a.session != null), (_, signedIn) => signedIn ? push.start() : null);
    // A session restored before this first build never fires the listener.
    if (ref.read(authProvider).session != null) Future.microtask(push.start);
    ref.listen(notifySettingsProvider.select((s) => s.enabled), (_, on) {
      if (ref.read(authProvider).session == null) return;
      on ? push.start() : push.stop();
    });

    return MaterialApp.router(
      title: 'Nexa',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      themeMode: ref.watch(themeModeProvider),
      routerConfig: ref.watch(routerProvider),
      builder: (context, child) => UpdateGate(
        appKey: 'nexa',
        baseUrl: ServerProfile.fallback.baseUrl,
        child: SsoLinkHost(child: InAppNoticeHost(
          onOpen: (r) => ref.read(routerProvider).push('/chat/${r.kind == ConvKind.channel ? 'channel' : 'dm'}/${r.id}'),
          child: CallHost(child: child ?? const SizedBox.shrink()),
        )),
      ),
    );
  }
}
