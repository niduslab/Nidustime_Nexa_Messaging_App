import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/auth/auth_state.dart';
import '../core/safety/block_actions.dart';
import '../core/safety/terms.dart';
import '../core/theme/app_colors.dart';
import '../core/ui/timu_mascot.dart';
import '../features/auth/login_screen.dart';
import '../features/channels/channels_screen.dart';
import '../features/chat/chat_screen.dart';
import '../features/chat/models.dart';
import '../features/chat/presence.dart';
import '../features/inbox/inbox_controller.dart';
import '../features/inbox/inbox_screen.dart';
import '../features/inbox/new_chat_screen.dart';
import '../features/inbox/starred_screen.dart';
import '../features/nexa/nexa_extras.dart';
import '../features/nexa/nexa_screen.dart';
import '../features/settings/chat_theme_screen.dart';
import '../features/settings/me_screen.dart';
import '../features/search/search_screen.dart';

/// Re-runs redirects when the auth state changes.
class _AuthRefresh extends ChangeNotifier {
  _AuthRefresh(Ref ref) {
    ref.listen(authProvider, (_, _) => notifyListeners());
    ref.listen(termsProvider, (_, _) => notifyListeners());
  }
}

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = _AuthRefresh(ref);
  ref.onDispose(refresh.dispose);

  // A deep link (e.g. from a notification) that arrived before sign-in was
  // known; opened once the session is ready instead of the chat list.
  String? pending;

  return GoRouter(
    initialLocation: '/chats',
    refreshListenable: refresh,
    redirect: (context, state) {
      final auth = ref.read(authProvider);
      final at = state.matchedLocation;
      // nexa://sso lands here as '/'; SsoLinkHost handles it, never keep its code as a pending route.
      if (at == '/' || state.uri.host == 'sso') return '/chats';
      final gate = at == '/splash' || at == '/login';
      if (!gate && at != '/chats' && at != '/terms') pending ??= state.uri.toString();
      if (auth.loading) return at == '/splash' ? null : '/splash';
      if (auth.session == null) return at == '/login' ? null : '/login';
      // Community rules come before anything else, whichever link opened the app.
      final terms = ref.read(termsProvider);
      if (!terms.loaded) return at == '/splash' ? null : '/splash';
      if (!terms.accepted) return at == '/terms' ? null : '/terms';
      if (gate || at == '/terms') {
        final next = pending ?? '/chats';
        pending = null;
        return next;
      }
      if (pending == state.uri.toString()) pending = null;
      return null;
    },
    routes: [
      GoRoute(path: '/splash', builder: (_, _) => const _Splash()),
      GoRoute(path: '/login', builder: (_, _) => const LoginScreen()),
      GoRoute(path: '/terms', builder: (_, _) => const TermsScreen()),
      GoRoute(path: '/blocked', builder: (_, _) => const BlockedUsersScreen()),
      StatefulShellRoute.indexedStack(
        builder: (_, _, shell) => _Shell(shell: shell),
        branches: [
          StatefulShellBranch(routes: [GoRoute(path: '/chats', builder: (_, _) => const InboxScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/channels', builder: (_, _) => const ChannelsScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/assistant', builder: (_, _) => const NexaScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/me', builder: (_, _) => const MeScreen())]),
        ],
      ),
      GoRoute(
        path: '/chat/:kind/:id',
        builder: (_, s) => ChatScreen(
          conv: ConvRef(s.pathParameters['kind'] == 'channel' ? ConvKind.channel : ConvKind.dm, int.parse(s.pathParameters['id']!)),
          unreadAtOpen: int.tryParse(s.uri.queryParameters['unread'] ?? '') ?? 0,
          jumpTo: int.tryParse(s.uri.queryParameters['msg'] ?? ''),
          openThread: int.tryParse(s.uri.queryParameters['thread'] ?? ''),
        ),
      ),
      GoRoute(path: '/nexa', builder: (_, s) => NexaScreen(prefill: s.uri.queryParameters['q'], embedded: false)),
      GoRoute(path: '/new-chat', builder: (_, st) => NewChatScreen(startGroup: st.uri.queryParameters['group'] == '1')),
      GoRoute(path: '/archived', builder: (_, _) => const InboxScreen(archived: true)),
      GoRoute(path: '/starred', builder: (_, _) => const StarredScreen()),
      GoRoute(path: '/search', builder: (_, _) => const SearchScreen()),
      GoRoute(path: '/theme', builder: (_, s) => ChatThemeScreen(chatKey: s.uri.queryParameters['chat'])),
      GoRoute(path: '/channels/discover', builder: (_, _) => const DiscoverChannelsScreen()),
    ],
  );
});

class _Splash extends StatelessWidget {
  const _Splash();

  @override
  Widget build(BuildContext context) => const Scaffold(body: Center(child: CircularProgressIndicator(strokeWidth: 2)));
}

class _Shell extends ConsumerWidget {
  const _Shell({required this.shell});
  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.c;
    final unread = ref.watch(inboxProvider.select((s) => s.totalUnread));
    // Keep presence (online dot + heartbeat) alive for the whole session.
    ref.watch(presenceProvider);
    // Nexa alerts stay live too (badge on the Nexa tab).
    final alerts = ref.watch(nexaAlertsProvider.select((s) => s.unread));

    // Back on Channels/Nexa/Me goes to Chats first; back on Chats exits.
    return PopScope(
      canPop: shell.currentIndex == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) shell.goBranch(0);
      },
      child: Scaffold(
      // Branch navigators report "cannot pop" up to the app, which overrides the
      // PopScope above and lets Android close the app on back/swipe from Channels,
      // Nexa or Me. Swallow that and report "framework handles back" instead.
      body: NotificationListener<NavigationNotification>(
        onNotification: (n) {
          if (!n.canHandlePop) const NavigationNotification(canHandlePop: true).dispatch(context);
          return !n.canHandlePop;
        },
        child: shell,
      ),
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(border: Border(top: BorderSide(color: c.divider))),
        child: NavigationBar(
          selectedIndex: shell.currentIndex,
          onDestinationSelected: (i) => shell.goBranch(i, initialLocation: i == shell.currentIndex),
          destinations: [
            NavigationDestination(
              icon: Badge(isLabelVisible: unread > 0, label: Text(unread > 99 ? '99+' : '$unread'), child: const Icon(Icons.chat_bubble_outline_rounded)),
              selectedIcon: Badge(isLabelVisible: unread > 0, label: Text(unread > 99 ? '99+' : '$unread'), child: const Icon(Icons.chat_bubble_rounded)),
              label: 'Chats',
            ),
            const NavigationDestination(icon: Icon(Icons.tag_rounded), label: 'Channels'),
            NavigationDestination(
              icon: Badge(isLabelVisible: alerts > 0, label: Text('$alerts'), child: SizedBox(width: 30, height: 30, child: TimuMascot(emotion: alerts > 0 ? TimuEmotion.happy : TimuEmotion.neutral))),
              selectedIcon: Badge(isLabelVisible: alerts > 0, label: Text('$alerts'), child: SizedBox(width: 30, height: 30, child: TimuMascot(emotion: alerts > 0 ? TimuEmotion.happy : TimuEmotion.neutral))),
              label: 'Timo',
            ),
            const NavigationDestination(icon: Icon(Icons.person_outline_rounded), selectedIcon: Icon(Icons.person_rounded), label: 'Me'),
          ],
        ),
      ),
      ),
    );
  }
}
