import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../api/api_client.dart';
import '../api/json.dart';
import '../env.dart';

class Session {
  const Session({
    required this.server,
    required this.tenant,
    required this.token,
    required this.userId,
    required this.userName,
    required this.tenantId,
    this.email = '',
    this.imagePath = '',
  });

  final ServerProfile server;

  /// URL slug used in API paths (`/{tenant}/api/v1`).
  final String tenant;
  final String token;
  final int userId;
  final String userName;
  final String email;

  /// Own profile photo path (employee image_name); empty when none.
  final String imagePath;

  /// Tenant primary key; broadcast channel names use this, not the slug.
  final String tenantId;
}

class AuthState {
  const AuthState({this.session, this.loading = true, this.serverId = '', this.tenant = '', this.identifier = ''});
  final Session? session;
  final bool loading;
  final String serverId;
  final String tenant;

  /// Last email / employee code, so the next sign-in only asks for the password.
  final String identifier;
}

const _store = FlutterSecureStorage();

class AuthNotifier extends StateNotifier<AuthState> {
  AuthNotifier() : super(const AuthState()) {
    _restore();
  }

  ApiClient? _client;
  String? _deviceId;

  ApiClient get client {
    final c = _client;
    if (c == null) throw ApiException('Not signed in', unauthenticated: true);
    return c;
  }

  /// Random per-install id. The backend keys this app's token on it, so a
  /// browser login does not end the mobile session.
  Future<String> _installId() async {
    var id = _deviceId ?? await _store.read(key: 'deviceId');
    if (id == null || id.isEmpty) {
      final r = Random.secure();
      id = List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
      await _store.write(key: 'deviceId', value: id);
    }
    return _deviceId = id;
  }

  Future<void> _restore() async {
    final serverId = await _store.read(key: 'serverId') ?? ServerProfile.fallback.id;
    final tenant = await _store.read(key: 'tenant') ?? '';
    final identifier = await _store.read(key: 'identifier') ?? '';
    final token = await _store.read(key: 'token');
    final userId = int.tryParse(await _store.read(key: 'userId') ?? '');
    final name = await _store.read(key: 'userName');
    final tenantId = await _store.read(key: 'tenantId');
    final email = await _store.read(key: 'email') ?? '';
    final imagePath = await _store.read(key: 'image') ?? '';

    if (token != null && tenant.isNotEmpty && userId != null && name != null) {
      final s = Session(
        server: ServerProfile.byId(serverId),
        tenant: tenant,
        token: token,
        userId: userId,
        userName: name,
        tenantId: (tenantId ?? '').isEmpty ? tenant : tenantId!,
        email: email,
        imagePath: imagePath,
      );
      await _bind(s);
      state = AuthState(session: s, loading: false, serverId: serverId, tenant: tenant, identifier: identifier);
    } else {
      state = AuthState(loading: false, serverId: serverId, tenant: tenant, identifier: identifier);
    }
  }

  static String _photoOf(Map<String, dynamic> user) {
    for (final k in ['employeeInfo', 'employee_info', 'profile']) {
      final v = asStr(asMap(user[k])['image_name']);
      if (v.isNotEmpty) return v;
    }
    return asStr(asMap(asMap(user['employee'])['profile'])['image_name']);
  }

  Future<void> _bind(Session s) async {
    _client = ApiClient(
      baseUrl: s.server.baseUrl,
      tenant: s.tenant,
      token: s.token,
      deviceId: await _installId(),
      onUnauthenticated: () => signOut(remote: false),
    );
  }

  Future<void> signIn({
    required ServerProfile server,
    required String tenant,
    required String identifier,
    required String password,
  }) async {
    final anon = ApiClient(baseUrl: server.baseUrl, tenant: tenant, deviceId: await _installId());
    final res = await anon.post('login', body: {
      identifier.contains('@') ? 'email' : 'employee_code': identifier,
      'password': password,
    });

    await _completeLogin(res, server, tenant, identifier);
  }

  /// One-tap sign-in from the NidusTime app: swaps its single-use code for a normal session.
  Future<void> signInWithHandoff({required String tenant, required String code}) async {
    final server = ServerProfile.byId(state.serverId);
    final anon = ApiClient(baseUrl: server.baseUrl, tenant: tenant, deviceId: await _installId());
    final res = await anon.post("auth/nexa-handoff/exchange", body: {"code": code});
    final user = res is Map ? asMap(res["user"]) : const <String, dynamic>{};
    final ident = asStr(user["email"]);
    await _completeLogin(res, server, tenant, ident.isEmpty ? state.identifier : ident);
  }

  Future<void> _completeLogin(dynamic res, ServerProfile server, String tenant, String identifier) async {
    final token = res is Map ? res['token'] as String? : null;
    final user = res is Map ? asMap(res['user']) : const <String, dynamic>{};
    if (token == null || user.isEmpty) {
      throw ApiException('Server did not return a mobile token. Backend update required.');
    }

    final tenantId = asStr(asMap(user['tenant'])['id']);
    final s = Session(
      server: server,
      tenant: tenant,
      token: token,
      userId: asInt(user['id']),
      userName: asStr(user['name']),
      tenantId: tenantId.isEmpty ? tenant : tenantId,
      email: asStr(user['email']),
      imagePath: _photoOf(user),
    );

    await _store.write(key: 'serverId', value: server.id);
    await _store.write(key: 'tenant', value: tenant);
    await _store.write(key: 'identifier', value: identifier);
    await _store.write(key: 'token', value: token);
    await _store.write(key: 'userId', value: '${s.userId}');
    await _store.write(key: 'userName', value: s.userName);
    await _store.write(key: 'tenantId', value: s.tenantId);
    await _store.write(key: 'email', value: s.email);
    await _store.write(key: 'image', value: s.imagePath);
    await _bind(s);
    state = AuthState(session: s, loading: false, serverId: server.id, tenant: tenant, identifier: identifier);
  }

  /// Runs while the token still works (push unregister).
  Future<void> Function()? beforeSignOut;

  Future<void> signOut({bool remote = true}) async {
    if (remote && _client != null) {
      try {
        await beforeSignOut?.call();
      } catch (_) {}
      try {
        await _client!.get('logout');
      } catch (_) {}
    }
    for (final k in ['token', 'userId', 'userName', 'tenantId', 'email', 'image']) {
      await _store.delete(key: k);
    }
    _client = null;
    state = AuthState(loading: false, serverId: state.serverId, tenant: state.tenant, identifier: state.identifier);
  }
}

final authProvider = StateNotifierProvider<AuthNotifier, AuthState>((ref) => AuthNotifier());

/// The signed-in session. Only read below the auth gate.
final sessionProvider = Provider<Session>((ref) {
  final s = ref.watch(authProvider).session;
  if (s == null) throw StateError('No session');
  return s;
});

final apiProvider = Provider<ApiClient>((ref) {
  ref.watch(authProvider.select((a) => a.session?.token));
  return ref.read(authProvider.notifier).client;
});
