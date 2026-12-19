import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Small JSON cache so the chat list and recent messages show instantly
/// (and offline) before the network answers. Scoped per account.
class CacheStore {
  CacheStore(this.scope);

  /// e.g. "niduslab:42"
  final String scope;

  String _k(String key) => 'cache.$scope.$key';

  Future<dynamic> read(String key) async {
    final raw = (await SharedPreferences.getInstance()).getString(_k(key));
    if (raw == null) return null;
    try {
      return jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }

  Future<void> write(String key, Object value) async {
    (await SharedPreferences.getInstance()).setString(_k(key), jsonEncode(value));
  }

  Future<void> clearScope() async {
    final p = await SharedPreferences.getInstance();
    for (final k in p.getKeys().where((k) => k.startsWith('cache.$scope.')).toList()) {
      await p.remove(k);
    }
  }
}
