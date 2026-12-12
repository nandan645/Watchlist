import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class DnsPreset {
  final String id;
  final String name;
  final String subtitle;
  final String endpoint; // Empty for system, https://... for DoH, or IPv4 for UDP DNS

  const DnsPreset({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.endpoint,
  });
}

class _CachedDnsEntry {
  final InternetAddress address;
  final DateTime expiresAt;

  _CachedDnsEntry(this.address, this.expiresAt);
}

class DnsService {
  static final DnsService _instance = DnsService._internal();
  factory DnsService() => _instance;
  DnsService._internal();

  static const String _presetPrefKey = 'tmdb_dns_preset';
  static const String _customEndpointPrefKey = 'tmdb_dns_custom_endpoint';

  static const List<DnsPreset> presets = [
    DnsPreset(
      id: 'system',
      name: 'System Default',
      subtitle: 'Use phone\'s default DNS',
      endpoint: '',
    ),
    DnsPreset(
      id: 'cloudflare',
      name: 'Cloudflare',
      subtitle: '1.1.1.1 (DoH)',
      endpoint: 'https://cloudflare-dns.com/dns-query',
    ),
    DnsPreset(
      id: 'google',
      name: 'Google',
      subtitle: '8.8.8.8 (DoH)',
      endpoint: 'https://dns.google/resolve',
    ),
    DnsPreset(
      id: 'quad9',
      name: 'Quad9',
      subtitle: '9.9.9.9 (DNS)',
      endpoint: '9.9.9.9',
    ),
    DnsPreset(
      id: 'adguard',
      name: 'AdGuard',
      subtitle: '94.140.14.14 (DNS)',
      endpoint: '94.140.14.14',
    ),
    DnsPreset(
      id: 'custom',
      name: 'Custom',
      subtitle: 'Custom DNS IP or DoH URL',
      endpoint: '',
    ),
  ];

  String _activePresetId = 'system';
  String _customEndpoint = '';
  final Map<String, _CachedDnsEntry> _cache = {};
  final Map<String, Future<InternetAddress?>> _inFlight = {};

  String get activePresetId => _activePresetId;
  String get customEndpoint => _customEndpoint;

  DnsPreset get activePreset => presets.firstWhere(
        (p) => p.id == _activePresetId,
        orElse: () => presets.first,
      );

  String get activeEndpoint {
    if (_activePresetId == 'custom') return _customEndpoint.trim();
    return activePreset.endpoint;
  }

  String get displayLabel {
    if (_activePresetId == 'custom') {
      return _customEndpoint.trim().isEmpty
          ? 'Custom (Not set)'
          : 'Custom (${_customEndpoint.trim()})';
    }
    final preset = activePreset;
    return preset.id == 'system' ? preset.name : '${preset.name} (${preset.subtitle})';
  }

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _activePresetId = prefs.getString(_presetPrefKey) ?? 'system';
    _customEndpoint = prefs.getString(_customEndpointPrefKey) ?? '';
  }

  Future<void> setPreset(String presetId, {String? customEndpoint}) async {
    final prefs = await SharedPreferences.getInstance();
    _activePresetId = presetId;
    await prefs.setString(_presetPrefKey, presetId);
    if (customEndpoint != null) {
      _customEndpoint = customEndpoint.trim();
      await prefs.setString(_customEndpointPrefKey, _customEndpoint);
    }
    _cache.clear();
  }

  bool shouldOverrideHost(String host) {
    if (activeEndpoint.isEmpty) return false;
    return host == 'api.themoviedb.org' ||
        host.endsWith('.themoviedb.org') ||
        host == 'image.tmdb.org' ||
        host.endsWith('.tmdb.org');
  }

  Future<InternetAddress?> resolveHost(String host) async {
    final cached = _cache[host];
    if (cached != null && DateTime.now().isBefore(cached.expiresAt)) {
      return cached.address;
    }

    final existing = _inFlight[host];
    if (existing != null) return existing;

    final endpoint = activeEndpoint;
    if (endpoint.isEmpty) return null;

    final future = () async {
      InternetAddress? resolved;
      if (endpoint.startsWith('https://') || endpoint.startsWith('http://')) {
        resolved = await _resolveViaDoH(host, endpoint);
        // Fallback to UDP DNS if DoH fails
        if (resolved == null) {
          final fallbackIp = _activePresetId == 'cloudflare'
              ? '1.1.1.1'
              : (_activePresetId == 'google' ? '8.8.8.8' : Uri.tryParse(endpoint)?.host);
          if (fallbackIp != null && InternetAddress.tryParse(fallbackIp) != null) {
            resolved = await _resolveViaUdpDns(host, fallbackIp);
          }
        }
      } else {
        resolved = await _resolveViaUdpDns(host, endpoint);
      }

      if (resolved != null) {
        _cache[host] = _CachedDnsEntry(
          resolved,
          DateTime.now().add(const Duration(minutes: 5)),
        );
      }
      return resolved;
    }();

    _inFlight[host] = future;
    try {
      return await future;
    } finally {
      _inFlight.remove(host);
    }
  }

  Future<bool> canReachTmdb() async {
    try {
      if (activeEndpoint.isNotEmpty) {
        final ip = await resolveHost('api.themoviedb.org')
            .timeout(const Duration(seconds: 3));
        if (ip != null) return true;
      }
      final result = await InternetAddress.lookup('api.themoviedb.org')
          .timeout(const Duration(seconds: 2));
      return result.isNotEmpty && result.first.rawAddress.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<InternetAddress?> _resolveViaDoH(String host, String dohUrl) async {
    try {
      final base = Uri.parse(dohUrl);
      final queryParams = Map<String, String>.from(base.queryParameters);
      queryParams['name'] = host;
      queryParams['type'] = 'A';
      final uri = base.replace(queryParameters: queryParams);

      final res = await http
          .get(uri, headers: {'Accept': 'application/dns-json'})
          .timeout(const Duration(seconds: 4));

      if (res.statusCode != 200) {
        debugPrint('[DnsService] DoH HTTP ${res.statusCode} from $uri');
        return null;
      }

      final data = jsonDecode(res.body);
      final List<dynamic> answers = data['Answer'] ?? [];
      for (final ans in answers) {
        if (ans is Map && ans['type'] == 1 && ans['data'] != null) {
          final ip = InternetAddress.tryParse(ans['data'].toString());
          if (ip != null) {
            debugPrint('[DnsService] Resolved $host -> ${ip.address} via $dohUrl');
            return ip;
          }
        }
      }
      return null;
    } catch (e) {
      debugPrint('[DnsService] DoH error for $host ($dohUrl): $e');
      return null;
    }
  }

  Future<InternetAddress?> _resolveViaUdpDns(String host, String dnsServerIp) async {
    final serverAddr = InternetAddress.tryParse(dnsServerIp);
    if (serverAddr == null) return null;

    RawDatagramSocket? socket;
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0)
          .timeout(const Duration(seconds: 3));

      final txId = Random().nextInt(0xFFFF);
      final query = _buildDnsQueryPacket(txId, host);
      socket.send(query, serverAddr, 53);

      final completer = Completer<InternetAddress?>();
      late final StreamSubscription sub;
      sub = socket.listen((event) {
        if (event == RawSocketEvent.read) {
          final datagram = socket?.receive();
          if (datagram != null) {
            final ip = _parseDnsResponsePacket(datagram.data, txId);
            if (!completer.isCompleted) {
              completer.complete(ip);
            }
          }
        }
      });

      final result = await completer.future.timeout(
        const Duration(seconds: 3),
        onTimeout: () => null,
      );
      await sub.cancel();
      return result;
    } catch (_) {
      return null;
    } finally {
      socket?.close();
    }
  }

  Uint8List _buildDnsQueryPacket(int txId, String host) {
    final builder = BytesBuilder();
    // Header: ID, Flags (RD=1 -> 0x0100), QDCOUNT=1, ANCOUNT=0, NSCOUNT=0, ARCOUNT=0
    builder.add([(txId >> 8) & 0xFF, txId & 0xFF]);
    builder.add([0x01, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
    for (final label in host.split('.')) {
      final bytes = utf8.encode(label);
      builder.addByte(bytes.length);
      builder.add(bytes);
    }
    builder.addByte(0x00); // root
    builder.add([0x00, 0x01]); // QTYPE = A (1)
    builder.add([0x00, 0x01]); // QCLASS = IN (1)
    return builder.toBytes();
  }

  InternetAddress? _parseDnsResponsePacket(Uint8List data, int expectedTxId) {
    if (data.length < 12) return null;
    final txId = (data[0] << 8) | data[1];
    if (txId != expectedTxId) return null;

    final qdCount = (data[4] << 8) | data[5];
    final anCount = (data[6] << 8) | data[7];
    if (anCount == 0) return null;

    int offset = 12;
    for (int i = 0; i < qdCount; i++) {
      offset = _skipDnsName(data, offset);
      offset += 4; // QTYPE + QCLASS
      if (offset > data.length) return null;
    }

    for (int i = 0; i < anCount; i++) {
      offset = _skipDnsName(data, offset);
      if (offset + 10 > data.length) return null;
      final type = (data[offset] << 8) | data[offset + 1];
      final rdLength = (data[offset + 8] << 8) | data[offset + 9];
      offset += 10;
      if (offset + rdLength > data.length) return null;
      if (type == 1 && rdLength == 4) {
        return InternetAddress.fromRawAddress(data.sublist(offset, offset + 4));
      }
      offset += rdLength;
    }
    return null;
  }

  int _skipDnsName(Uint8List data, int offset) {
    while (offset < data.length) {
      final len = data[offset];
      if (len == 0) return offset + 1;
      if ((len & 0xC0) == 0xC0) return offset + 2; // pointer
      offset += 1 + len;
    }
    return offset;
  }
}

class DnsHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    final dns = DnsService();

    client.connectionFactory = (Uri uri, String? proxyHost, int? proxyPort) async {
      final targetPort = proxyPort ?? (uri.hasPort ? uri.port : (uri.scheme == 'https' ? 443 : 80));

      dynamic connectTarget = proxyHost ?? uri.host;
      if (proxyHost == null && dns.shouldOverrideHost(uri.host)) {
        final resolved = await dns.resolveHost(uri.host);
        if (resolved != null) {
          connectTarget = resolved;
        }
      }

      if (uri.scheme == 'https' && proxyHost == null) {
        final tcpTask = await Socket.startConnect(connectTarget, targetPort);
        final secureFuture = tcpTask.socket.then((socket) {
          return SecureSocket.secure(socket, host: uri.host, context: context);
        });
        return ConnectionTask.fromSocket(secureFuture, tcpTask.cancel);
      }

      return Socket.startConnect(connectTarget, targetPort);
    };

    return client;
  }
}
