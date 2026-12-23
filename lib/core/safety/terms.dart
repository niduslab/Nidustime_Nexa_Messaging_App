import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../auth/auth_state.dart';
import '../theme/app_colors.dart';
import 'blocked_users.dart' show accountKeyProvider;

const kPrivacyPolicyUrl = 'https://nidustime.com/privacy-policy';

/// Bump when the rules change; everyone then accepts again.
const kCommunityRulesVersion = 1;

class TermsState {
  const TermsState({this.accepted = false, this.loaded = false});
  final bool accepted;
  final bool loaded;
}

/// Whether this account accepted the community rules (kept on this device,
/// per account). Asked once, right after the first sign-in.
class TermsNotifier extends StateNotifier<TermsState> {
  TermsNotifier(this.scope) : super(const TermsState()) {
    ready = _load();
  }

  final String? scope;
  late final Future<void> ready;

  String get _key => 'safety.terms.$scope';

  Future<void> _load() async {
    var accepted = false;
    try {
      if (scope != null) {
        accepted = ((await SharedPreferences.getInstance()).getInt(_key) ?? 0) >= kCommunityRulesVersion;
      }
    } catch (_) {
      // Cannot read the store: treat as not accepted and ask again.
    }
    if (mounted) state = TermsState(accepted: accepted, loaded: true);
  }

  Future<void> accept() async {
    await ready;
    if (scope == null) return;
    await (await SharedPreferences.getInstance()).setInt(_key, kCommunityRulesVersion);
    state = const TermsState(accepted: true, loaded: true);
  }
}

final termsProvider = StateNotifierProvider<TermsNotifier, TermsState>((ref) => TermsNotifier(ref.watch(accountKeyProvider)));

/// Full-screen gate: the router sends a signed-in account here until it
/// accepts, whichever link or notification opened the app.
class TermsScreen extends ConsumerWidget {
  const TermsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.c;
    Widget rule(IconData icon, String text) => Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, size: 22, color: c.primary),
            const SizedBox(width: 12),
            Expanded(child: Text(text, style: TextStyle(fontSize: 15, height: 1.35, color: c.text))),
          ]),
        );

    return PopScope(
      canPop: false,
      child: Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 28, 24, 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Community rules', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: c.text)),
              const SizedBox(height: 6),
              Text('Before you start, please agree to these rules.', style: TextStyle(fontSize: 14.5, color: c.text2)),
              const SizedBox(height: 24),
              rule(Icons.block_rounded, 'No abusive, harassing or objectionable content.'),
              rule(Icons.flag_outlined, 'You can report messages and people, and block anyone you do not want to hear from.'),
              rule(Icons.admin_panel_settings_outlined, 'Violations can be reported, and the administrator can remove access.'),
              const SizedBox(height: 4),
              GestureDetector(
                onTap: () => launchUrl(Uri.parse(kPrivacyPolicyUrl), mode: LaunchMode.externalApplication),
                child: Text('Read the privacy policy', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: c.primary, decoration: TextDecoration.underline)),
              ),
              const Spacer(),
              SizedBox(
                width: double.infinity,
                child: FilledButton(onPressed: () => ref.read(termsProvider.notifier).accept(), child: const Text('I agree')),
              ),
              const SizedBox(height: 6),
              SizedBox(
                width: double.infinity,
                child: TextButton(onPressed: () => ref.read(authProvider.notifier).signOut(), child: const Text('Sign out')),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
