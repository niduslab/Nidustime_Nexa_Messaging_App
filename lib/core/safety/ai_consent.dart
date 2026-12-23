import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../theme/app_colors.dart';
import 'blocked_users.dart' show accountKeyProvider;

/// Whether this account allowed its messages to go to the Timo assistant,
/// which runs on Groq (a third-party AI provider). Per account, on this
/// device. Until it is true nothing is sent to the assistant.
class AiConsentState {
  const AiConsentState({this.allowed = false, this.loaded = false});
  final bool allowed;
  final bool loaded;
}

class AiConsentNotifier extends StateNotifier<AiConsentState> {
  AiConsentNotifier(this.scope) : super(const AiConsentState()) {
    ready = _load();
  }

  final String? scope;
  late final Future<void> ready;

  String get _key => 'safety.ai.$scope';

  Future<void> _load() async {
    var allowed = false;
    try {
      allowed = scope != null && ((await SharedPreferences.getInstance()).getBool(_key) ?? false);
    } catch (_) {
      // Cannot read the store: treat as not allowed.
    }
    if (mounted) state = AiConsentState(allowed: allowed, loaded: true);
  }

  Future<void> set(bool allowed) async {
    await ready;
    if (scope == null) return;
    state = AiConsentState(allowed: allowed, loaded: true);
    await (await SharedPreferences.getInstance()).setBool(_key, allowed);
  }

  /// Settled answer for the send layer (waits for the stored choice).
  Future<bool> isAllowed() async {
    await ready;
    return state.allowed;
  }
}

final aiConsentProvider = StateNotifierProvider<AiConsentNotifier, AiConsentState>((ref) => AiConsentNotifier(ref.watch(accountKeyProvider)));

/// "@nexa" / "@timo" in a group or channel message wakes the assistant.
final _assistantMention = RegExp(r'(^|[^\w])@(nexa|timo)\b', caseSensitive: false);

bool mentionsAssistant(String text) => _assistantMention.hasMatch(text);

/// True when the person already allowed it, else asks once with the dialog.
/// "Not now" returns false and is not remembered, so it is asked again.
Future<bool> ensureAiConsent(BuildContext context, WidgetRef ref) async {
  final notifier = ref.read(aiConsentProvider.notifier);
  if (await notifier.isAllowed()) return true;
  if (!context.mounted) return false;
  final c = context.c;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Use the Timo assistant?'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('What is sent', style: TextStyle(fontWeight: FontWeight.w700, color: c.text)),
        const SizedBox(height: 2),
        const Text('The messages you write to Timo, and the HR data (for example leave, attendance or policies) needed to answer them.'),
        const SizedBox(height: 12),
        Text('Who receives it', style: TextStyle(fontWeight: FontWeight.w700, color: c.text)),
        const SizedBox(height: 2),
        const Text('Groq, a third-party AI provider, processes them to write the answer.'),
        const SizedBox(height: 12),
        Text('You can withdraw this any time in Me, Timo assistant.', style: TextStyle(fontSize: 13, color: c.text2)),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Not now')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Allow')),
      ],
    ),
  );
  if (ok != true) return false;
  await notifier.set(true);
  return true;
}
