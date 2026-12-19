import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

/// Thrown for any non-2xx or transport failure. [unauthenticated] means the
/// session must end.
class ApiException implements Exception {
  ApiException(this.message, {this.statusCode, this.unauthenticated = false, this.errors});
  final String message;
  final int? statusCode;
  final bool unauthenticated;
  final Map<String, dynamic>? errors;
  @override
  String toString() => message;
}

/// Tenant-aware API client. All paths are relative to
/// `{baseUrl}/{tenant}/api/v1/`. Responses use `{status, message, data}`.
class ApiClient {
  ApiClient({
    required String baseUrl,
    required String tenant,
    String? token,
    String? deviceId,
    void Function()? onUnauthenticated,
  })  : _token = token,
        _onUnauthenticated = onUnauthenticated,
        dio = Dio(BaseOptions(
          baseUrl: '${baseUrl.replaceAll(RegExp(r'/+$'), '')}/$tenant/api/v1/',
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 30),
          headers: {'Accept': 'application/json', 'X-Client-Type': 'mobile', 'X-Device-Id': ?deviceId},
        )) {
    dio.interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
      if (_token != null) o.headers['Authorization'] = 'Bearer $_token';
      h.next(o);
    }));
  }

  final Dio dio;
  final String? _token;
  final void Function()? _onUnauthenticated;

  Future<dynamic> get(String path, {Map<String, dynamic>? query}) =>
      _send(() => dio.get(path, queryParameters: query));
  Future<dynamic> post(String path, {Object? body}) => _send(() => dio.post(path, data: body));
  Future<dynamic> put(String path, {Object? body}) => _send(() => dio.put(path, data: body));
  Future<dynamic> delete(String path) => _send(() => dio.delete(path));
  Future<dynamic> request(String method, String path, {Object? body}) =>
      _send(() => dio.request(path, data: body, options: Options(method: method)));

  /// Multipart upload of one file from memory (works the same on web, where
  /// picked files have no path). [onProgress] gets 0..1.
  Future<dynamic> upload(
    String path, {
    required List<int> bytes,
    required String filename,
    String? mime,
    String field = 'file',
    Map<String, Object?> fields = const {},
    void Function(double progress)? onProgress,
    CancelToken? cancel,
  }) {
    final form = FormData.fromMap({
      for (final e in fields.entries)
        if (e.value != null) e.key: '${e.value}',
      field: MultipartFile.fromBytes(bytes, filename: filename, contentType: mime == null ? null : DioMediaType.parse(mime)),
    });
    return _send(() => dio.post(
          path,
          data: form,
          cancelToken: cancel,
          // Uploads can be slow on mobile data; the 30s default is for JSON.
          options: Options(sendTimeout: const Duration(minutes: 5), receiveTimeout: const Duration(minutes: 2)),
          onSendProgress: onProgress == null ? null : (sent, total) => total > 0 ? onProgress(sent / total) : null,
        ));
  }

  /// Authenticated binary fetch (screenshots, documents).
  Future<List<int>> bytes(String path) async {
    try {
      final r = await dio.get<List<int>>(path, options: Options(responseType: ResponseType.bytes));
      return r.data ?? const [];
    } on DioException catch (e) {
      throw _map(e);
    }
  }

  Future<dynamic> _send(Future<Response<dynamic>> Function() call) async {
    try {
      return (await call()).data;
    } on DioException catch (e) {
      throw _map(e);
    }
  }

  ApiException _map(DioException e) {
    final code = e.response?.statusCode;
    final data = e.response?.data;
    // Debug builds only; error bodies carry no tokens. Release builds stay silent.
    if (kDebugMode) {
      debugPrint('API ERROR ${e.requestOptions.method} ${e.requestOptions.uri} -> $code ${e.type.name}: ${data ?? e.message}');
    }
    final msg = data is Map && data['message'] is String ? data['message'] as String : null;
    if (code == 401) {
      _onUnauthenticated?.call();
      return ApiException(msg ?? 'Session expired', statusCode: code, unauthenticated: true);
    }
    if (code == null) {
      return ApiException('Cannot reach server. Check connection.');
    }
    // The IP-whitelist middleware answers a bare "Access denied".
    if (code == 403 && (msg == null || msg.toLowerCase().trim() == 'access denied')) {
      return ApiException('Access denied. Your current network is not allowed to do this. '
          'Connect to your office network or contact your administrator.', statusCode: code);
    }
    return ApiException(
      msg ?? 'Request failed ($code)',
      statusCode: code,
      errors: data is Map && data['errors'] is Map ? Map<String, dynamic>.from(data['errors'] as Map) : null,
    );
  }
}
