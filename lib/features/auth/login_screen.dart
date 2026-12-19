import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_state.dart';
import '../../core/env.dart';
import '../../core/theme/app_colors.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _tenant = TextEditingController();
  final _id = TextEditingController();
  final _password = TextEditingController();
  late ServerProfile _server;
  bool _busy = false;
  bool _obscure = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    final a = ref.read(authProvider);
    _server = ServerProfile.byId(a.serverId);
    _tenant.text = a.tenant;
    _id.text = a.identifier;
  }

  @override
  void dispose() {
    _tenant.dispose();
    _id.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_tenant.text.trim().isEmpty || _id.text.trim().isEmpty || _password.text.isEmpty) {
      setState(() => _error = 'Fill in company, email or employee code, and password.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(authProvider.notifier).signIn(
            server: _server,
            tenant: _tenant.text.trim().toLowerCase(),
            identifier: _id.text.trim(),
            password: _password.text,
          );
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [_loginTop, Color(0xFFC9C2FF), Color(0xFFF4F5FC)], stops: [0, 0.38, 0.75]),
      ),
      child: Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: AutofillGroup(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Center(
                    child: Container(
                      width: 128,
                      height: 128,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(32),
                        boxShadow: [BoxShadow(color: const Color(0xFF3B2F9E).withValues(alpha: 0.30), blurRadius: 30, offset: const Offset(0, 12))],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(32),
                        child: Image.asset('assets/images/nexa-logo.png', fit: BoxFit.cover, filterQuality: FilterQuality.high),
                      ),
                    ),
                  ),
                  const SizedBox(height: 22),
                  const Text('Sign in to Nexa', textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w800, height: 1.15)),
                  const SizedBox(height: 4),
                  const Text('Chat with your team and Timo, your HR assistant', textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 22),
                  Container(
                    padding: const EdgeInsets.all(22),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.82),
                      borderRadius: BorderRadius.circular(26),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.9)),
                      boxShadow: [BoxShadow(color: const Color(0xFF3B2F9E).withValues(alpha: 0.14), blurRadius: 28, offset: const Offset(0, 10))],
                    ),
                    child: Theme(
                      data: Theme.of(context).copyWith(brightness: Brightness.light),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  TextField(
                    controller: _tenant,
                    textInputAction: TextInputAction.next,
                    autocorrect: false,
                    decoration: InputDecoration(labelText: 'Company', hintText: 'e.g. niduslab', prefixIcon: Icon(Icons.apartment_rounded, color: c.text2)),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _id,
                    textInputAction: TextInputAction.next,
                    autocorrect: false,
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.username, AutofillHints.email],
                    decoration: InputDecoration(labelText: 'Email or employee code', prefixIcon: Icon(Icons.person_outline_rounded, color: c.text2)),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _password,
                    obscureText: _obscure,
                    autofillHints: const [AutofillHints.password],
                    onSubmitted: (_) => _submit(),
                    decoration: InputDecoration(
                      labelText: 'Password',
                      prefixIcon: Icon(Icons.lock_outline_rounded, color: c.text2),
                      suffixIcon: IconButton(
                        icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined, color: c.text2),
                        onPressed: () => setState(() => _obscure = !_obscure),
                      ),
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: c.danger.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(12)),
                      child: Text(_error!, style: TextStyle(color: c.danger, fontSize: 13.5)),
                    ),
                  ],
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: _busy ? null : _submit,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(56),
                      backgroundColor: _loginTop,
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: _loginTop.withValues(alpha: 0.6),
                      disabledForegroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
                      textStyle: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, letterSpacing: 0.3),
                    ),
                    child: _busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white)) : const Text('Sign in'),
                  ),
                      ]),
                    ),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
      ),
    );
  }
}

/// Same top colour as the NidusTime login; the Sign in button matches it.
const _loginTop = Color(0xFF9A8BFF);
