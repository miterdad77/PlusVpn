/// Protocol/engine boundary for PlusVPN's multi-engine migration.
///
/// This registry intentionally does not claim SSTP, SoftEther, or L2TP/IPsec
/// are connected today. A protocol can be recognized/imported before a tested
/// Android engine adapter is available; UI must show that distinction.
enum VpnProtocol {
  singBox,
  vless,
  vmess,
  trojan,
  shadowsocks,
  shadowsocksR,
  hysteria,
  hysteria2,
  tuic,
  wireGuard,
  sstp,
  softEther,
  l2tpIpsec,
  unknown,
}

/// External VPN products are integrations, not sing-box protocol engines.
enum VpnServiceIntegration { firefoxVpn, mozillaVpn, cloudflareWarp }

enum EngineAvailability {
  integrated,
  adapterRequired,
}

class VpnProfileDescriptor {
  const VpnProfileDescriptor({
    required this.protocol,
    required this.engineId,
    required this.availability,
    required this.displayName,
    required this.sourceFormat,
  });

  final VpnProtocol protocol;
  final String engineId;
  final EngineAvailability availability;
  final String displayName;
  final String sourceFormat;

  bool get canConnect => availability == EngineAvailability.integrated;
}

/// Common lifecycle contract. Engine-specific configuration remains in each
/// adapter; the app owns profiles, user consent, UI, and single-tunnel policy.
abstract interface class VpnEngineAdapter {
  String get engineId;
  Set<VpnProtocol> get supportedProtocols;

  Future<void> connect(VpnProfileDescriptor profile, String source);
  Future<void> disconnect();
  Future<bool> get isConnected;
}

class VpnEngineRegistry {
  VpnEngineRegistry({Iterable<VpnEngineAdapter> adapters = const []}) {
    for (final adapter in adapters) {
      register(adapter);
    }
  }

  final Map<String, VpnEngineAdapter> _adapters = {};

  void register(VpnEngineAdapter adapter) {
    _adapters[adapter.engineId] = adapter;
  }

  VpnEngineAdapter? adapterFor(VpnProfileDescriptor profile) {
    if (!profile.canConnect) return null;
    final adapter = _adapters[profile.engineId];
    if (adapter == null || !adapter.supportedProtocols.contains(profile.protocol)) {
      return null;
    }
    return adapter;
  }

  /// Conservative protocol detection for profile-import UX and engine routing.
  /// It never converts credentials or starts a tunnel.
  VpnProfileDescriptor detect(String content, String format) {
    final text = content.trim();
    final lower = text.toLowerCase();

    if (format == 'conf' || lower.contains('[interface]') && lower.contains('[peer]')) {
      return _descriptor(VpnProtocol.wireGuard, 'wireguard-native',
          EngineAvailability.adapterRequired, 'WireGuard', format);
    }
    if (lower.startsWith('sstp://') ||
        lower.contains('protocol: sstp') ||
        lower.contains('vpnprotocol=sstp')) {
      return _descriptor(VpnProtocol.sstp, 'sstp-native',
          EngineAvailability.adapterRequired, 'SSTP', format);
    }
    if (lower.startsWith('softether://') ||
        lower.contains('softether vpn') ||
        lower.contains('vpn_server_hostname') ||
        lower.contains('vpn_server_port')) {
      return _descriptor(VpnProtocol.softEther, 'softether-native',
          EngineAvailability.adapterRequired, 'SoftEther', format);
    }
    if (lower.startsWith('l2tp://') ||
        lower.contains('l2tp/ipsec') ||
        lower.contains('l2tp-ipsec') ||
        lower.contains('vpn_type=l2tp')) {
      return _descriptor(VpnProtocol.l2tpIpsec, 'l2tp-ipsec-native',
          EngineAvailability.adapterRequired, 'L2TP/IPsec', format);
    }
    // URI schemes classify imports only; they are not connectable without
    // conversion to a supported sing-box config or a dedicated adapter.
    final scheme = RegExp(r'^([a-z0-9+.-]+)://').firstMatch(lower)?.group(1);
    final linkProtocol = switch (scheme) {
      'vless' => VpnProtocol.vless,
      'vmess' => VpnProtocol.vmess,
      'trojan' => VpnProtocol.trojan,
      'ss' => VpnProtocol.shadowsocks,
      'ssr' => VpnProtocol.shadowsocksR,
      'hysteria' => VpnProtocol.hysteria,
      'hysteria2' || 'hy2' => VpnProtocol.hysteria2,
      'tuic' => VpnProtocol.tuic,
      _ => null,
    };
    if (linkProtocol != null) {
      return _descriptor(linkProtocol, 'sing-box-import',
          EngineAvailability.adapterRequired, linkProtocol.name, format);
    }
    if (format == 'json' || format == 'yaml') {
      return _descriptor(VpnProtocol.singBox, 'sing-box',
          EngineAvailability.integrated, 'sing-box proxy profile', format);
    }
    return _descriptor(VpnProtocol.unknown, 'unassigned',
        EngineAvailability.adapterRequired, 'Unknown VPN profile', format);
  }

  VpnProfileDescriptor _descriptor(
    VpnProtocol protocol,
    String engineId,
    EngineAvailability availability,
    String displayName,
    String sourceFormat,
  ) => VpnProfileDescriptor(
    protocol: protocol,
    engineId: engineId,
    availability: availability,
    displayName: displayName,
    sourceFormat: sourceFormat,
  );
}
