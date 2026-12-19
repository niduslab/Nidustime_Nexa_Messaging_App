import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'auth_state.dart';

/// `nexa://sso?tenant=<slug>&code=<handoff code>` from the NidusTime app.
class SsoLink {
  const SsoLink(this.tenant, this.code);
  final String tenant;
  final String code;

  static final _tenantRe = RegExp(r'^[a-z0-9-]+$');
  static final _codeRe = RegExp(r'^[A-Za-z0-9]{32,64}$');

  /// Null unless [uri] is a well-formed sso link.
  static SsoLink? parse(Uri uri) {
    if (uri.scheme != 'nexa' || uri.host != 'sso') return null;
    final tenant = uri.queryParameters['tenant'] ?? '';
    final code = uri.queryParameters['code'] ?? '';
    if (!_tenantRe.hasMatch(tenant) || !_codeRe.hasMatch(code)) return null;
    return SsoLink(tenant, code);
  }
}

/// Listens for sso links (cold start + warm) and signs in when signed out.
class SsoLinkHost extends ConsumerStatefulWidget {
  const SsoLinkHost({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<SsoLinkHost> createState() => _SsoLinkHostState();
}

class _SsoLinkHostState extends ConsumerState<SsoLinkHost> {
  StreamSubscription<Uri>? _sub;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final links = AppLinks();
    _sub = links.uriLinkStream.listen(_onUri, onError: (_) {});
    links.getInitialLink().then((u) {
      if (u != null) _onUri(u);
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _onUri(Uri uri) async {
    if (uri.scheme != 'nexa' || uri.host != 'sso') return;
    final link = SsoLink.parse(uri);
    if (link == null) return _toast('That sign-in link is not valid.');
    if (_busy) return;
    // Wait for stored-session restore; never switch an existing account.
    final notifier = ref.read(authProvider.notifier);
    for (var i = 0; i < 50 && ref.read(authProvider).loading; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (!mounted || ref.read(authProvider).session != null) return;
    setState(() => _busy = true);
    try {
      await notifier.signInWithHandoff(tenant: link.tenant, code: link.code);
    } catch (e) {
      _toast('$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    return Stack(children: [
      widget.child,
      if (_busy)
        const Positioned.fill(
          child: ColoredBox(
            color: Color(0xCC000000),
            child: Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                CircularProgressIndicator(),
                SizedBox(height: 16),
                Text('Signing you in…', style: TextStyle(color: Colors.white, fontSize: 16, decoration: TextDecoration.none)),
              ]),
            ),
          ),
        ),
    ]);
  }
}
