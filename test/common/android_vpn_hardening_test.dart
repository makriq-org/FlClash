import 'package:fl_clash/common/recipe.dart';
import 'package:fl_clash/common/android_vpn_hardening.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'Android VPN suppresses trusted listeners without changing the source',
    () {
      const recipe = Recipe(source: 'local.yaml');
      final applied = recipe.withPatch(
        [],
        hostEffects: true,
        allowInbounds: false,
      );
      expect(applied.toJson()['source'], {
        'path': 'local.yaml',
        'inbounds': false,
      });
      expect(recipe.inbounds, isTrue);
      expect(applied.withPatch([], hostEffects: true).inbounds, isFalse);
    },
  );

  group('hardenAndroidClashConfig', () {
    test('closes local proxy listeners and controller on Android VPN', () {
      const config = PatchClashConfig(
        port: 7891,
        socksPort: 7892,
        mixedPort: 7890,
        redirPort: 7893,
        tproxyPort: 7894,
        allowLan: true,
        externalController: ExternalControllerStatus.open,
        secret: 'secret',
      );

      final hardened = hardenAndroidClashConfig(
        config,
        isAndroid: true,
        vpnEnabled: true,
      );

      expect(hardened.port, 0);
      expect(hardened.socksPort, 0);
      expect(hardened.mixedPort, 0);
      expect(hardened.redirPort, 0);
      expect(hardened.tproxyPort, 0);
      expect(hardened.allowLan, isFalse);
      expect(hardened.externalController, ExternalControllerStatus.close);
      expect(hardened.secret, isEmpty);
    });

    test('leaves config unchanged outside Android VPN mode', () {
      const config = PatchClashConfig(
        mixedPort: 7890,
        allowLan: true,
        externalController: ExternalControllerStatus.open,
        secret: 'secret',
      );

      expect(
        hardenAndroidClashConfig(config, isAndroid: false, vpnEnabled: true),
        config,
      );
      expect(
        hardenAndroidClashConfig(config, isAndroid: true, vpnEnabled: false),
        config,
      );
    });
  });

  group('hardenAndroidProfileOverrides', () {
    test('clears dns.listen and listen-routing-mark on Android VPN', () {
      const overrides = ProfileOverrides(
        dns: Dns(
          listen: '0.0.0.0:1053',
          listenRoutingMark: 42,
          ipv6: true,
          nameserver: ['1.1.1.1'],
        ),
        dnsOverrideKeys: {DnsOverrideKey.ipv6},
      );

      final hardened = hardenAndroidProfileOverrides(overrides, enabled: true);

      expect(hardened.dns.listen, isEmpty);
      expect(hardened.dns.listenRoutingMark, 0);
      expect(hardened.dns.ipv6, isTrue);
      expect(hardened.dnsOverrideKeys, {
        DnsOverrideKey.ipv6,
        DnsOverrideKey.listen,
        DnsOverrideKey.listenRoutingMark,
      });

      final patch = recipePatchOf(
        PatchInputs(
          patchConfig: const PatchClashConfig(),
          overrides: hardened,
          appendSystemDns: false,
          defaultUA: 'FlClash-Test',
        ),
      );
      expect(
        patch.map((entry) => entry.toJson()),
        containsAll([
          {'op': 'replace', 'path': '/dns/listen', 'value': ''},
          {'op': 'replace', 'path': '/dns/listen-routing-mark', 'value': 0},
        ]),
      );
    });

    test('leaves overrides unchanged outside Android VPN mode', () {
      const overrides = ProfileOverrides(
        dns: Dns(listen: '0.0.0.0:1053', listenRoutingMark: 42),
        dnsOverrideKeys: {DnsOverrideKey.listen},
      );

      expect(
        hardenAndroidProfileOverrides(overrides, enabled: false),
        overrides,
      );
    });
  });

  group('hardenAndroidVpnOptions', () {
    test('disables bypass, system proxy, and local port on Android VPN', () {
      const options = VpnOptions(
        enable: true,
        port: 7890,
        ipv6: true,
        dnsHijacking: false,
        accessControlProps: AccessControlProps(),
        allowBypass: true,
        systemProxy: true,
        bypassDomain: ['localhost', '*.local'],
      );

      final hardened = hardenAndroidVpnOptions(options, isAndroid: true);

      expect(hardened.allowBypass, isFalse);
      expect(hardened.systemProxy, isFalse);
      expect(hardened.bypassDomain, isEmpty);
      expect(hardened.port, 0);
      expect(hardened.ipv6, isTrue);
    });

    test('leaves options unchanged when VPN is disabled or non-Android', () {
      const options = VpnOptions(
        enable: true,
        port: 7890,
        ipv6: false,
        dnsHijacking: false,
        accessControlProps: AccessControlProps(),
        allowBypass: true,
        systemProxy: true,
        bypassDomain: ['localhost'],
      );

      expect(hardenAndroidVpnOptions(options, isAndroid: false), options);
      expect(
        hardenAndroidVpnOptions(
          options.copyWith(enable: false),
          isAndroid: true,
        ),
        options.copyWith(enable: false),
      );
    });
  });

  group('shouldUseLocalProxyForRequests', () {
    test('disables local proxy routing during Android VPN mode', () {
      expect(
        shouldUseLocalProxyForRequests(
          isAndroid: true,
          vpnEnabled: true,
          isStart: true,
          port: 7890,
        ),
        isFalse,
      );
      expect(
        shouldUseLocalProxyForRequests(
          isAndroid: true,
          vpnEnabled: false,
          isStart: true,
          port: 7890,
        ),
        isTrue,
      );
      expect(
        shouldUseLocalProxyForRequests(
          isAndroid: false,
          vpnEnabled: true,
          isStart: true,
          port: 7890,
        ),
        isTrue,
      );
      expect(
        shouldUseLocalProxyForRequests(
          isAndroid: false,
          vpnEnabled: false,
          isStart: true,
          port: 0,
        ),
        isFalse,
      );
      expect(
        shouldUseLocalProxyForRequests(
          isAndroid: false,
          vpnEnabled: false,
          isStart: false,
          port: 7890,
        ),
        isFalse,
      );
    });
  });
}
