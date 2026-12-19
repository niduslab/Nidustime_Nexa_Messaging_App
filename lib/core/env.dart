/// Backend + Reverb endpoints the app can talk to. Picked on the login screen
/// (production by default; "local" points at the docker dev stack).
class ServerProfile {
  const ServerProfile({
    required this.id,
    required this.label,
    required this.baseUrl,
    required this.reverbUrl,
    required this.reverbKey,
  });

  final String id;
  final String label;
  final String baseUrl;

  /// `ws(s)://host:port` of Laravel Reverb.
  final String reverbUrl;

  /// Public Reverb app key (same value the web bundle ships; not a secret).
  final String reverbKey;

  static const production = ServerProfile(
    id: 'production',
    label: 'NidusTime',
    baseUrl: 'https://backend.nidustime.com',
    reverbUrl: 'wss://backend.nidustime.com',
    reverbKey: 'tyh085wigtpk8xnwxgwc',
  );

  static const local = ServerProfile(
    id: 'local',
    label: 'Local dev',
    baseUrl: 'http://$_devHost:8100',
    reverbUrl: 'ws://$_devHost:8180',
    reverbKey: 'zasexnzev8t5upnzx05u',
  );

  /// Phone test builds pass --dart-define=DEV_HOST=(PC LAN IP).
  static const _devHost = String.fromEnvironment('DEV_HOST', defaultValue: 'localhost');

  static const all = [production, local];

  /// Debug builds talk to the local docker backend (the chat/mobile API is
  /// not deployed live yet); release builds talk to production.
  static const fallback = production;

  /// Always the live server, whatever was stored earlier.
  static ServerProfile byId(String? id) => production;
}
