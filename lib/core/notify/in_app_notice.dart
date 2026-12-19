import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../features/chat/models.dart';
import '../theme/app_colors.dart';
import '../ui/kit.dart';

/// Notification preferences kept on this device.
class NotifySettings {
  const NotifySettings({this.enabled = true, this.inAppBanner = true, this.preview = true});

  /// Master switch (also controls push once it is set up).
  final bool enabled;

  /// Banner at the top while the app is open, for chats not on screen.
  final bool inAppBanner;

  /// Show message text; off shows only "New message".
  final bool preview;

  NotifySettings copyWith({bool? enabled, bool? inAppBanner, bool? preview}) => NotifySettings(
        enabled: enabled ?? this.enabled,
        inAppBanner: inAppBanner ?? this.inAppBanner,
        preview: preview ?? this.preview,
      );
}

class NotifySettingsNotifier extends StateNotifier<NotifySettings> {
  NotifySettingsNotifier() : super(const NotifySettings()) {
    SharedPreferences.getInstance().then((p) {
      if (!mounted) return;
      state = NotifySettings(
        enabled: p.getBool('notify.enabled') ?? true,
        inAppBanner: p.getBool('notify.banner') ?? true,
        preview: p.getBool('notify.preview') ?? true,
      );
    });
  }

  Future<void> update(NotifySettings s) async {
    state = s;
    final p = await SharedPreferences.getInstance();
    await p.setBool('notify.enabled', s.enabled);
    await p.setBool('notify.banner', s.inAppBanner);
    await p.setBool('notify.preview', s.preview);
  }
}

final notifySettingsProvider = StateNotifierProvider<NotifySettingsNotifier, NotifySettings>((ref) => NotifySettingsNotifier());

/// A new message for a chat that is not on screen.
class InAppNotice {
  const InAppNotice({required this.ref, required this.title, required this.body, this.isNexa = false, this.isChannel = false});
  final ConvRef ref;
  final String title;
  final String body;
  final bool isNexa;
  final bool isChannel;
}

final inAppNoticeProvider = StateProvider<InAppNotice?>((ref) => null);

/// Wraps the app; slides a banner in from the top for [inAppNoticeProvider].
/// Tap opens the chat, swipe up or wait 4s to dismiss.
class InAppNoticeHost extends ConsumerStatefulWidget {
  const InAppNoticeHost({super.key, required this.child, required this.onOpen});
  final Widget child;
  final void Function(ConvRef ref) onOpen;

  @override
  ConsumerState<InAppNoticeHost> createState() => _InAppNoticeHostState();
}

class _InAppNoticeHostState extends ConsumerState<InAppNoticeHost> {
  Timer? _hide;

  void _dismiss() {
    _hide?.cancel();
    ref.read(inAppNoticeProvider.notifier).state = null;
  }

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final notice = ref.watch(inAppNoticeProvider);
    ref.listen(inAppNoticeProvider, (_, next) {
      _hide?.cancel();
      if (next != null) _hide = Timer(const Duration(seconds: 4), _dismiss);
    });
    final c = context.c;
    final top = MediaQuery.paddingOf(context).top;

    return Stack(children: [
      widget.child,
      AnimatedPositioned(
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
        left: 8,
        right: 8,
        top: notice == null ? -140 : top + 6,
        child: notice == null
            ? const SizedBox.shrink()
            : Material(
                color: Colors.transparent,
                child: GestureDetector(
                  onVerticalDragEnd: (d) => (d.primaryVelocity ?? 0) < 0 ? _dismiss() : null,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () {
                      _dismiss();
                      widget.onOpen(notice.ref);
                    },
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                      decoration: BoxDecoration(
                        color: c.surface,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: c.divider),
                        boxShadow: [BoxShadow(color: c.shadow, blurRadius: 14, offset: const Offset(0, 4))],
                      ),
                      child: Row(children: [
                        notice.isNexa
                            ? const Avatar(name: 'Timo', kind: AvatarKind.nexa, size: 38)
                            : Avatar(name: notice.title, kind: notice.isChannel ? AvatarKind.channel : AvatarKind.person, size: 38),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                            Text(notice.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, color: c.text)),
                            Text(notice.body, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, color: c.text2)),
                          ]),
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
      ),
    ]);
  }
}
