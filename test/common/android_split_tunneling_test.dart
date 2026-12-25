import 'dart:io';

import 'package:fl_clash/common/android_split_tunneling.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('requests missing permission only for an active scan', () async {
    var requests = 0;
    Future<bool> check(bool needs, bool granted, bool current) =>
        ensureAndroidPackageAccess(
          needsPackages: needs,
          granted: () async => granted,
          requestAccess: () async {
            requests++;
            return false;
          },
          current: () => current,
        );
    expect(await check(false, false, true), isTrue);
    expect(await check(true, true, true), isTrue);
    expect(await check(true, false, false), isFalse);
    expect(requests, 0);
    expect(await check(true, false, true), isFalse);
    expect(requests, 1);
  });

  test('uses the cached package list without a network request', () async {
    final dir = await Directory.systemTemp.createTemp('flclash-cache-');
    addTearDown(() => dir.delete(recursive: true));
    await File('${dir.path}/apps.txt').writeAsString('com.example.*');
    final normalized = await normalizeAndroidProfileAccessControlConfig(
      {
        'tun': {
          'exclude-package-url': {
            'url': 'https://example.invalid/apps',
            'path': 'apps.txt',
          },
        },
      },
      isAndroid: true,
      profilesPath: dir.path,
      installedPackageNames: ['com.example.browser'],
    );
    expect(normalized['tun']['exclude-package'], ['com.example.browser']);
  });

  test('expands include-package-file relative to profiles path', () async {
    final profilesDir = await Directory.systemTemp.createTemp(
      'flclash-include-file-',
    );
    addTearDown(() async {
      await profilesDir.delete(recursive: true);
    });
    final packagesDir = Directory('${profilesDir.path}/lists');
    await packagesDir.create(recursive: true);
    final packagesFile = File('${packagesDir.path}/include.txt');
    await packagesFile.writeAsString('''
# comment
org.telegram.messenger
- com.android.chrome
org.telegram.messenger
''');

    final normalized = await normalizeAndroidProfileAccessControlConfig(
      {
        'tun': {
          'include-package': ['com.termux'],
          'include-package-file': 'lists/include.txt',
        },
      },
      isAndroid: true,
      profilesPath: profilesDir.path,
      installedPackageNames: const [
        'com.termux',
        'org.telegram.messenger',
        'com.android.chrome',
      ],
    );

    final override = resolveAndroidProfileAccessControlOverride(
      normalized,
      isAndroid: true,
      installedPackageNames: const [
        'com.termux',
        'org.telegram.messenger',
        'com.android.chrome',
      ],
    );

    expect(override, isNotNull);
    expect(override!.enable, isTrue);
    expect(override.mode, AccessControlMode.acceptSelected);
    expect(override.acceptList, [
      'com.termux',
      'org.telegram.messenger',
      'com.android.chrome',
    ]);
    expect((normalized['tun'] as Map)['include-package-file'], isNull);
  });

  test('supports glob, regex, and negation selectors', () {
    final raw = {
      'tun': {
        'exclude-package': [
          'ru.*',
          're:^com\\.bank\\..+\$',
          '!ru.yandex.searchplugin',
        ],
      },
    };

    expect(
      shouldRequestInstalledPackageAccessForAndroidProfile(
        raw,
        isAndroid: true,
      ),
      isTrue,
    );

    final override = resolveAndroidProfileAccessControlOverride(
      raw,
      isAndroid: true,
      installedPackageNames: const [
        'ru.sberbankmobile',
        'ru.yandex.searchplugin',
        'com.bank.app',
        'org.telegram.messenger',
      ],
    );

    expect(override, isNotNull);
    expect(override!.enable, isTrue);
    expect(override.mode, AccessControlMode.rejectSelected);
    expect(override.rejectList, ['ru.sberbankmobile', 'com.bank.app']);
  });

  test('rejects ambiguous include and exclude lists', () {
    expect(
      () => resolveAndroidProfileAccessControlOverride(
        {
          'tun': {
            'include-package': ['org.telegram.messenger'],
            'exclude-package': ['com.android.chrome'],
          },
        },
        isAndroid: true,
        installedPackageNames: const [
          'org.telegram.messenger',
          'com.android.chrome',
        ],
      ),
      throwsFormatException,
    );
  });

  test('rejects package list paths outside profiles directory', () async {
    final profilesDir = await Directory.systemTemp.createTemp(
      'flclash-profiles-',
    );
    addTearDown(() async {
      await profilesDir.delete(recursive: true);
    });

    expect(
      () => normalizeAndroidProfileAccessControlConfig(
        {
          'tun': {'include-package-file': '../outside.txt'},
        },
        isAndroid: true,
        profilesPath: profilesDir.path,
      ),
      throwsFormatException,
    );
  });

  test('loads raw split tunneling fields from YAML profile file', () async {
    final tempDir = await Directory.systemTemp.createTemp('flclash-profile-');
    addTearDown(() async {
      await tempDir.delete(recursive: true);
    });
    final profileFile = File('${tempDir.path}/1.yaml');
    await profileFile.writeAsString('''
tun:
  enable: true
  exclude-package:
    - ru.sberbankmobile
    - com.google.*
  exclude-package-file: lists/exclude.txt
proxies: []
''');

    final loaded = await loadAndroidProfileSplitTunnelingConfig(
      profileFile.path,
      isAndroid: true,
    );

    final tun = loaded['tun'] as Map<String, dynamic>;
    expect(tun['exclude-package'], ['ru.sberbankmobile', 'com.google.*']);
    expect(tun['exclude-package-file'], 'lists/exclude.txt');
    expect(tun.containsKey('enable'), isFalse);
  });

  test('preserves exact inline selectors without installed packages', () {
    final override = resolveAndroidProfileAccessControlOverride(
      {
        'tun': {
          'include-package': ['org.telegram.messenger', 'com.google.*'],
        },
      },
      isAndroid: true,
      installedPackageNames: const [],
    );

    expect(override, isNotNull);
    expect(override!.mode, AccessControlMode.acceptSelected);
    expect(override.acceptList, ['org.telegram.messenger']);
  });

  test('does nothing on non-Android platforms', () async {
    final raw = {
      'tun': {
        'include-package': ['com.google.*'],
      },
    };
    expect(
      shouldRequestInstalledPackageAccessForAndroidProfile(
        raw,
        isAndroid: false,
      ),
      isFalse,
    );
    expect(
      await normalizeAndroidProfileAccessControlConfig(raw, isAndroid: false),
      same(raw),
    );
    expect(
      resolveAndroidProfileAccessControlOverride(raw, isAndroid: false),
      isNull,
    );
  });
}
