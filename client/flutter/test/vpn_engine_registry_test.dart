import 'package:flutter_test/flutter_test.dart';
import 'package:plusvpn_client/vpn_engine/vpn_engine_registry.dart';

void main() {
  const registry = VpnEngineRegistry();

  test('sing-box formats resolve to the integrated sing-box engine', () {
    final profile = registry.detect('{"outbounds": []}', 'json');
    expect(profile.protocol, VpnProtocol.singBox);
    expect(profile.engineId, 'sing-box');
    expect(profile.canConnect, isTrue);
  });

  test('WireGuard conf is identified but requires its engine adapter', () {
    final profile = registry.detect('[Interface]\nPrivateKey = hidden\n[Peer]\nPublicKey = key', 'conf');
    expect(profile.protocol, VpnProtocol.wireGuard);
    expect(profile.availability, EngineAvailability.adapterRequired);
    expect(profile.canConnect, isFalse);
  });

  test('SSTP, SoftEther, and L2TP/IPsec are not falsely reported connectable', () {
    final sstp = registry.detect('sstp://vpn.example:443', 'links');
    final softEther = registry.detect('SoftEther VPN server settings', 'txt');
    final l2tp = registry.detect('l2tp://vpn.example', 'txt');
    expect(sstp.protocol, VpnProtocol.sstp);
    expect(softEther.protocol, VpnProtocol.softEther);
    expect(l2tp.protocol, VpnProtocol.l2tpIpsec);
    expect([sstp, softEther, l2tp].every((p) => !p.canConnect), isTrue);
  });

  test('unknown format does not silently route to sing-box', () {
    final profile = registry.detect('random text', 'txt');
    expect(profile.protocol, VpnProtocol.unknown);
    expect(profile.canConnect, isFalse);
  });
}
