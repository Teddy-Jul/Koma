import 'dart:io';
import 'package:cronet_http/cronet_http.dart';
import 'package:http/http.dart' as http;

/// Shared HTTP client that uses Android's native Cronet (Chromium) network
/// stack on Android so system CA certificates and modern TLS are used,
/// falling back to standard `http.Client` in tests and other platforms.
class AppHttpClient {
  AppHttpClient._();
  static final AppHttpClient instance = AppHttpClient._();

  http.Client? _client;

  http.Client get client {
    if (_client != null) return _client!;
    if (Platform.isAndroid &&
        !Platform.environment.containsKey('FLUTTER_TEST')) {
      try {
        _client = CronetClient.defaultCronetEngine();
        return _client!;
      } catch (_) {
        // Fall back to Dart's default HttpClient if Cronet fails to init
      }
    }
    _client = http.Client();
    return _client!;
  }
}
