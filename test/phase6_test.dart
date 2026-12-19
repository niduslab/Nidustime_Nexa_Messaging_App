import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nidustime_nexa_msg_app/core/notify/in_app_notice.dart';
import 'package:nidustime_nexa_msg_app/core/theme/app_theme.dart';
import 'package:nidustime_nexa_msg_app/features/chat/models.dart';

void main() {
  testWidgets('in-app banner shows, opens the chat on tap and hides itself', (t) async {
    ConvRef? opened;
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await t.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: buildTheme(Brightness.light),
        home: InAppNoticeHost(onOpen: (r) => opened = r, child: const Scaffold(body: Text('chat list'))),
      ),
    ));

    container.read(inAppNoticeProvider.notifier).state =
        const InAppNotice(ref: ConvRef(ConvKind.dm, 7), title: 'Rahim', body: 'Lunch?');
    await t.pumpAndSettle();
    expect(find.text('Lunch?'), findsOneWidget);

    await t.tap(find.text('Lunch?'));
    await t.pumpAndSettle();
    expect(opened, const ConvRef(ConvKind.dm, 7));
    expect(container.read(inAppNoticeProvider), isNull);

    container.read(inAppNoticeProvider.notifier).state =
        const InAppNotice(ref: ConvRef(ConvKind.channel, 2), title: '# general', body: 'Deploy at 5');
    await t.pump();
    await t.pump(const Duration(seconds: 5));
    expect(container.read(inAppNoticeProvider), isNull);
  });

  test('notify settings copy', () {
    const s = NotifySettings();
    expect(s.enabled && s.inAppBanner && s.preview, isTrue);
    final off = s.copyWith(preview: false);
    expect(off.preview, isFalse);
    expect(off.enabled, isTrue);
  });
}
