import 'dart:io';

import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';

import '../helpers/app_paths.dart';
import '../helpers/core_mocks.dart';
import '../helpers/test_profiles.dart';

class _PortRepairSetupAction extends SetupAction {
  int repairs = 0;

  @override
  Future<void> updateConfigDebounce() async => repairs++;
}

void main() {
  test('Android VPN keeps the saved LAN and port without repairing zero', () {
    final setup = _PortRepairSetupAction();
    final vpn = ProviderContainer(
      overrides: [
        setupActionProvider.overrideWith(() => setup),
        androidVpnModeProvider.overrideWithValue(true),
      ],
    );
    addTearDown(vpn.dispose);
    vpn
        .read(patchClashConfigProvider.notifier)
        .update((state) => state.copyWith(mixedPort: 7899, allowLan: true));
    vpn
        .read(coreGeneralActionProvider.notifier)
        .adopt(generalSettings(mixedPort: 0, allowLan: false));
    final config = vpn.read(patchClashConfigProvider);
    expect(config.mixedPort, 7899);
    expect(config.allowLan, isTrue);
    expect(setup.repairs, 0);
  });

  test('Android VPN rereads app rules when the same profile changes', () async {
    final temp = await Directory.systemTemp.createTemp('profile-apps-');
    addTearDown(() => temp.delete(recursive: true));
    await useAppPaths(temp);
    final profile = Profile.normal(label: 'apps').copyWith(id: 67890);
    final file = File(await appPath.getProfilePath('${profile.id}'));
    await file.parent.create(recursive: true);
    await file.writeAsString('tun: {exclude-package: [org.first]}');
    final scoped = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        androidVpnModeProvider.overrideWithValue(true),
      ],
    );
    addTearDown(scoped.dispose);
    scoped.listen(profileAccessProvider, (_, _) {});
    expect((await scoped.read(profileAccessProvider.future))?.rejectList, [
      'org.first',
    ]);
    await file.writeAsString('tun: {include-package: [org.second]}');
    scoped
        .read(profilesProvider.notifier)
        .put(profile.copyWith(lastUpdateDate: DateTime.utc(2026, 12, 25)));
    expect((await scoped.read(profileAccessProvider.future))?.acceptList, [
      'org.second',
    ]);
  });
}
