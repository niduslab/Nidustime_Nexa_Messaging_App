import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../chat/models.dart';
import '../../core/auth/auth_state.dart';
import '../../core/notify/in_app_notice.dart';
import '../../core/safety/ai_consent.dart';
import '../../core/safety/blocked_users.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_theme.dart';
import '../../core/ui/kit.dart';

class MeScreen extends ConsumerStatefulWidget {
  const MeScreen({super.key});

  @override
  ConsumerState<MeScreen> createState() => _MeScreenState();
}

class _MeScreenState extends ConsumerState<MeScreen> {
  String _status = 'online';

  Future<void> _setStatus(String s) async {
    setState(() => _status = s);
    try {
      await ref.read(apiProvider).put('chat/status', body: {'status': s});
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final s = ref.watch(sessionProvider);
    final mode = ref.watch(themeModeProvider);
    final notify = ref.watch(notifySettingsProvider);

    Widget section(String title) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 6),
          child: Text(title, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.text2)),
        );

    final statusColor = {'online': c.online, 'away': c.away, 'busy': c.busy, 'offline': c.text3};

    return Scaffold(
      appBar: AppBar(toolbarHeight: 60, title: Text('Me', style: Theme.of(context).textTheme.titleLarge)),
      body: ListView(padding: const EdgeInsets.only(bottom: 96), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
          child: Row(children: [
            Avatar(name: s.userName, imageUrl: ChatUser(id: s.userId, name: s.userName, image: s.imagePath.isEmpty ? null : s.imagePath).imageUrl(s.server.baseUrl), size: 64, online: _status == 'online'),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(s.userName, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(s.email.isEmpty ? s.tenant : '${s.email} · ${s.tenant}', style: TextStyle(color: c.text2, fontSize: 13)),
              ]),
            ),
          ]),
        ),
        section('STATUS'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(spacing: 8, children: [
            for (final st in ['online', 'away', 'busy', 'offline'])
              ChoiceChip(
                selected: _status == st,
                showCheckmark: false,
                avatar: CircleAvatar(radius: 5, backgroundColor: statusColor[st]),
                label: Text(st[0].toUpperCase() + st.substring(1)),
                onSelected: (_) => _setStatus(st),
              ),
          ]),
        ),
        section('APPEARANCE'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: SegmentedButton<ThemeMode>(
            segments: const [
              ButtonSegment(value: ThemeMode.system, label: Text('System'), icon: Icon(Icons.brightness_auto_outlined)),
              ButtonSegment(value: ThemeMode.light, label: Text('Light'), icon: Icon(Icons.light_mode_outlined)),
              ButtonSegment(value: ThemeMode.dark, label: Text('Dark'), icon: Icon(Icons.dark_mode_outlined)),
            ],
            selected: {mode},
            onSelectionChanged: (v) => ref.read(themeModeProvider.notifier).set(v.first),
          ),
        ),
        const SizedBox(height: 6),
        ListTile(
          leading: Icon(Icons.palette_outlined, color: c.text),
          title: const Text('Chat theme & wallpaper'),
          subtitle: const Text('Bubble colour, wallpaper, your own photo'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => context.push('/theme'),
        ),
        section('NOTIFICATIONS'),
        SwitchListTile(
          secondary: Icon(Icons.notifications_outlined, color: c.text),
          title: const Text('Notifications'),
          subtitle: const Text('New messages from all chats'),
          value: notify.enabled,
          onChanged: (v) => ref.read(notifySettingsProvider.notifier).update(notify.copyWith(enabled: v)),
        ),
        SwitchListTile(
          secondary: Icon(Icons.web_asset_rounded, color: c.text),
          title: const Text('In-app banner'),
          subtitle: const Text('Show new messages at the top while the app is open'),
          value: notify.inAppBanner,
          onChanged: notify.enabled ? (v) => ref.read(notifySettingsProvider.notifier).update(notify.copyWith(inAppBanner: v)) : null,
        ),
        SwitchListTile(
          secondary: Icon(Icons.visibility_outlined, color: c.text),
          title: const Text('Show message preview'),
          value: notify.preview,
          onChanged: notify.enabled ? (v) => ref.read(notifySettingsProvider.notifier).update(notify.copyWith(preview: v)) : null,
        ),
        section('MESSAGES'),
        ListTile(
          leading: Icon(Icons.star_outline_rounded, color: c.text),
          title: const Text('Starred messages'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => context.push('/starred'),
        ),
        ListTile(
          leading: Icon(Icons.archive_outlined, color: c.text),
          title: const Text('Archived chats'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => context.push('/archived'),
        ),
        section('PRIVACY & SAFETY'),
        ListTile(
          leading: Icon(Icons.block_rounded, color: c.text),
          title: const Text('Blocked users'),
          subtitle: Text(ref.watch(blockedProvider).users.isEmpty ? 'No one blocked' : '${ref.watch(blockedProvider).users.length} blocked'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => context.push('/blocked'),
        ),
        SwitchListTile(
          secondary: Icon(Icons.auto_awesome_outlined, color: c.text),
          title: const Text('Timo assistant'),
          subtitle: const Text('Share your messages to Timo with Groq, a third-party AI provider'),
          value: ref.watch(aiConsentProvider).allowed,
          onChanged: (v) async {
            if (v) {
              await ensureAiConsent(context, ref);
            } else {
              await ref.read(aiConsentProvider.notifier).set(false);
            }
          },
        ),
        const Divider(height: 32),
        ListTile(
          leading: Icon(Icons.logout_rounded, color: c.danger),
          title: Text('Sign out', style: TextStyle(color: c.danger, fontWeight: FontWeight.w600)),
          onTap: () async {
            final ok = await showDialog<bool>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('Sign out?'),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                  TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sign out')),
                ],
              ),
            );
            if (ok == true) await ref.read(authProvider.notifier).signOut();
          },
        ),
        Center(child: Text('Nexa · ${s.server.label}', style: TextStyle(color: c.text3, fontSize: 12))),
        const SizedBox(height: Sp.l),
      ]),
    );
  }
}
