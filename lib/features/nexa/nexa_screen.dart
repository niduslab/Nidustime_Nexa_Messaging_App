import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/api/json.dart';
import '../../core/auth/auth_state.dart';
import '../../core/ui/kit.dart';
import '../chat/chat_screen.dart';
import '../chat/models.dart';

/// The user's private Nexa DM (created on first open).
final nexaConversationProvider = FutureProvider<ConvRef>((ref) async {
  final data = asMap(unwrap(await ref.watch(apiProvider).post('chat/nexa')));
  return ConvRef(ConvKind.dm, asInt(data['id']));
});

class NexaScreen extends ConsumerWidget {
  const NexaScreen({super.key, this.prefill, this.embedded = true});
  final String? prefill;
  final bool embedded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ref.watch(nexaConversationProvider).when(
          loading: () => const Scaffold(body: Center(child: CircularProgressIndicator(strokeWidth: 2))),
          error: (e, _) => Scaffold(
            body: EmptyState(
              icon: Icons.auto_awesome_rounded,
              title: 'Timo is not available',
              message: e is ApiException && e.statusCode == 404
                  ? 'This server does not have Timo chat yet. Use the "Local dev" server on the sign-in screen until it is deployed.'
                  : '$e',
              action: 'Try again',
              onAction: () => ref.invalidate(nexaConversationProvider),
            ),
          ),
          data: (conv) => ChatScreen(conv: conv, prefill: prefill, embedded: embedded),
        );
  }
}
