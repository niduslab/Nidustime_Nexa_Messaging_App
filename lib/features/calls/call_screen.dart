import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_state.dart';
import '../../core/theme/app_colors.dart';
import '../../core/ui/kit.dart';
import 'call_controller.dart';

/// Wraps the app so a call (incoming / outgoing / live) shows above every route.
class CallHost extends ConsumerStatefulWidget {
  const CallHost({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<CallHost> createState() => _CallHostState();
}

class _CallHostState extends ConsumerState<CallHost> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed && ref.read(authProvider).session != null) {
      ref.read(callProvider.notifier).recover();
    }
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = ref.watch(authProvider.select((a) => a.session != null));
    if (!signedIn) return widget.child;
    final active = ref.watch(callProvider.select((s) => s.active));
    return Stack(children: [
      widget.child,
      if (active) const Positioned.fill(child: CallScreen()),
    ]);
  }
}

String _clock(int s) => '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';

class CallScreen extends ConsumerWidget {
  const CallScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.c;
    final s = ref.watch(callProvider);
    final ctl = ref.read(callProvider.notifier);

    final status = s.message != null && (s.phase == CallPhase.ended || s.phase == CallPhase.live)
        ? s.message!
        : switch (s.phase) {
            CallPhase.calling => 'Calling…',
            CallPhase.incoming => 'Incoming voice call',
            CallPhase.connecting => 'Connecting…',
            CallPhase.live => _clock(s.seconds),
            _ => s.message ?? '',
          };

    final incoming = s.phase == CallPhase.incoming;
    final ended = s.phase == CallPhase.ended;

    return Material(
      color: c.bg,
      child: SafeArea(
        child: PopScope(
          canPop: false,
          child: Column(children: [
            const Spacer(flex: 2),
            Avatar(name: s.peerName, imageUrl: (s.peerImage?.isEmpty ?? true) ? null : s.peerImage, size: 120),
            const SizedBox(height: 22),
            Text(s.peerName, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: c.text)),
            const SizedBox(height: 8),
            Text(status, style: TextStyle(fontSize: 16, color: ended ? c.danger : c.text2, fontFeatures: const [FontFeature.tabularFigures()])),
            const Spacer(flex: 3),
            if (incoming)
              Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                _Round(icon: Icons.call_end_rounded, color: c.danger, label: 'Decline', onTap: ctl.decline),
                _Round(icon: Icons.call_rounded, color: const Color(0xFF22A559), label: 'Accept', onTap: ctl.accept),
              ])
            else
              Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                _Round(
                  icon: s.muted ? Icons.mic_off_rounded : Icons.mic_rounded,
                  color: s.muted ? c.text : c.surface2,
                  fg: s.muted ? c.bg : c.text,
                  label: s.muted ? 'Unmute' : 'Mute',
                  onTap: ended ? null : ctl.toggleMute,
                ),
                _Round(icon: Icons.call_end_rounded, color: c.danger, label: 'End', onTap: ended ? null : ctl.hangup),
                _Round(
                  icon: s.speaker ? Icons.volume_up_rounded : Icons.volume_down_rounded,
                  color: s.speaker ? c.text : c.surface2,
                  fg: s.speaker ? c.bg : c.text,
                  label: 'Speaker',
                  onTap: ended ? null : ctl.toggleSpeaker,
                ),
              ]),
            const SizedBox(height: 48),
          ]),
        ),
      ),
    );
  }
}

class _Round extends StatelessWidget {
  const _Round({required this.icon, required this.color, required this.label, required this.onTap, this.fg = Colors.white});
  final IconData icon;
  final Color color;
  final Color fg;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Material(
        color: onTap == null ? color.withValues(alpha: 0.4) : color,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(width: 66, height: 66, child: Icon(icon, color: fg, size: 30)),
        ),
      ),
      const SizedBox(height: 8),
      Text(label, style: TextStyle(fontSize: 12.5, color: c.text2)),
    ]);
  }
}
