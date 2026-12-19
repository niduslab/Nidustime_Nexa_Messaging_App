import 'dart:io' show Platform;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

/// Checks `/api/v1/app-update/check` once on launch. Optional update shows a
/// dismissible banner; forced update blocks the whole app until updated.
/// Fails open: any network/parse error never blocks the user.
class UpdateGate extends StatefulWidget {
  const UpdateGate({super.key, required this.child, required this.baseUrl, required this.appKey});

  final Widget child;
  final String baseUrl;
  final String appKey; // 'employee' | 'nexa'

  @override
  State<UpdateGate> createState() => _UpdateGateState();
}

class _UpdateGateState extends State<UpdateGate> {
  Map<String, dynamic>? _info;
  bool _dismissed = false;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    try {
      if (!(Platform.isAndroid || Platform.isIOS)) return;
      final pkg = await PackageInfo.fromPlatform();
      final res = await Dio().get(
        '${widget.baseUrl.replaceAll(RegExp(r'/+$'), '')}/api/v1/app-update/check',
        queryParameters: {
          'app': widget.appKey,
          'platform': Platform.isAndroid ? 'android' : 'ios',
          'version': pkg.version,
        },
        options: Options(receiveTimeout: const Duration(seconds: 8), sendTimeout: const Duration(seconds: 8)),
      );
      final data = res.data;
      if (data is Map<String, dynamic> && data['update_available'] == true && mounted) {
        setState(() => _info = data);
      }
    } catch (_) {}
  }

  Future<void> _open() async {
    final url = (_info?['store_url'] as String?)?.isNotEmpty == true
        ? _info!['store_url'] as String
        : _info?['download_url'] as String?;
    if (url == null) return;
    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    if (info == null) return widget.child;
    final force = info['force_update'] == true;
    final msg = (info['message'] as String?)?.trim();
    final text = (msg != null && msg.isNotEmpty)
        ? msg
        : 'Version ${info['latest_version']} is available.';

    if (force) {
      return Material(
        color: Colors.white,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.system_update, size: 72, color: Color(0xFF2563EB)),
                const SizedBox(height: 20),
                const Text('Update required',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: Colors.black87)),
                const SizedBox(height: 10),
                Text(text, textAlign: TextAlign.center, style: const TextStyle(color: Colors.black54)),
                const SizedBox(height: 24),
                FilledButton(onPressed: _open, child: const Text('Update now')),
              ],
            ),
          ),
        ),
      );
    }

    return Stack(children: [
      widget.child,
      if (!_dismissed)
        Positioned(
          left: 12,
          right: 12,
          bottom: 12,
          child: SafeArea(
            child: Material(
              elevation: 6,
              borderRadius: BorderRadius.circular(14),
              color: Colors.white,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
                child: Row(children: [
                  const Icon(Icons.system_update, color: Color(0xFF2563EB)),
                  const SizedBox(width: 10),
                  Expanded(child: Text(text, style: const TextStyle(color: Colors.black87, fontSize: 13))),
                  TextButton(onPressed: () => setState(() => _dismissed = true), child: const Text('Later')),
                  FilledButton(onPressed: _open, child: const Text('Update')),
                ]),
              ),
            ),
          ),
        ),
    ]);
  }
}
