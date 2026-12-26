import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:fl_clash/common/print.dart';
import 'package:fl_clash/common/request.dart';
import 'package:fl_clash/common/string.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:path/path.dart' as path;
import 'package:yaml/yaml.dart';

part 'android_package_lists.dart';

const androidSplitTunnelingTunKeys = <String>[
  'include-package',
  'exclude-package',
  'include-package-file',
  'exclude-package-file',
  'include-package-url',
  'exclude-package-url',
];

Future<bool> ensureAndroidPackageAccess({
  required bool needsPackages,
  required Future<bool> Function() granted,
  required Future<bool> Function() requestAccess,
  required bool Function() current,
}) async {
  if (!needsPackages || await granted()) return true;
  return current() && await requestAccess();
}

bool shouldRequestInstalledPackageAccessForAndroidProfile(
  Map<String, dynamic> rawConfig, {
  required bool isAndroid,
}) {
  if (!isAndroid) {
    return false;
  }

  final tun = _asStringKeyedMap(rawConfig['tun']);
  final inlineSelectors = [
    ..._asPackageSelectorList(
      tun['include-package'],
      fieldName: 'tun.include-package',
    ),
    ..._asPackageSelectorList(
      tun['exclude-package'],
      fieldName: 'tun.exclude-package',
    ),
  ];
  if (inlineSelectors.any(_selectorNeedsInstalledPackageAccess)) {
    return true;
  }

  return tun['include-package-file'] != null ||
      tun['exclude-package-file'] != null ||
      tun['include-package-url'] != null ||
      tun['exclude-package-url'] != null;
}

Future<Map<String, dynamic>> restoreRawAndroidProfileAccessControlConfig(
  Map<String, dynamic> parsedConfig, {
  required bool isAndroid,
  String? profilePath,
}) async {
  if (!isAndroid) {
    return parsedConfig;
  }

  final resolvedProfilePath = profilePath?.trim();
  if (resolvedProfilePath == null || resolvedProfilePath.isEmpty) {
    return parsedConfig;
  }

  final profileFile = File(resolvedProfilePath);
  if (!await profileFile.exists()) {
    return parsedConfig;
  }

  try {
    final yamlContent = loadYaml(await profileFile.readAsString());
    if (yamlContent is! Map && yamlContent is! YamlMap) {
      return parsedConfig;
    }

    final rawTun = _asStringKeyedMap((yamlContent as dynamic)['tun']);
    if (rawTun.isEmpty) {
      return parsedConfig;
    }

    final mergedTun = Map<String, dynamic>.from(
      _asStringKeyedMap(parsedConfig['tun']),
    );
    var changed = false;
    for (final key in androidSplitTunnelingTunKeys) {
      if (!rawTun.containsKey(key)) {
        continue;
      }
      mergedTun[key] = _materializeYamlValue(rawTun[key]);
      changed = true;
    }
    if (!changed) {
      return parsedConfig;
    }

    final mergedConfig = Map<String, dynamic>.from(parsedConfig);
    mergedConfig['tun'] = mergedTun;
    return mergedConfig;
  } catch (error) {
    commonPrint.log(
      'Failed to restore raw Android split tunneling fields from '
      '`$resolvedProfilePath`: $error',
      logLevel: LogLevel.warning,
    );
    return parsedConfig;
  }
}

Future<Map<String, dynamic>> loadAndroidProfileSplitTunnelingConfig(
  String? profilePath, {
  required bool isAndroid,
}) async {
  if (!isAndroid) {
    return const <String, dynamic>{};
  }
  return restoreRawAndroidProfileAccessControlConfig(
    const <String, dynamic>{},
    isAndroid: true,
    profilePath: profilePath,
  );
}

Future<Map<String, dynamic>> normalizeAndroidProfileAccessControlConfig(
  Map<String, dynamic> rawConfig, {
  required bool isAndroid,
  String? profilesPath,
  int? profileId,
  List<String> installedPackageNames = const [],
}) async {
  if (!isAndroid) {
    return rawConfig;
  }

  final tun = _asStringKeyedMap(rawConfig['tun']);
  final normalizedTun = Map<String, dynamic>.from(tun);
  Future<List<_PackageSelectorEntry>> entries(String key) async {
    final inline = _asPackageSelectorList(tun[key], fieldName: 'tun.$key');
    final external = <String>[];
    for (final suffix in ['file', 'url']) {
      final field = '$key-$suffix';
      final sources = _asPackageListSources(
        tun[field],
        fieldName: 'tun.$field',
        preferUrl: suffix == 'url',
      );
      if (sources.isEmpty) continue;
      final root = profilesPath?.trim();
      if (root == null || root.isEmpty) {
        throw const FormatException(
          'Profile package lists require a valid profiles directory path.',
        );
      }
      external.addAll(
        await _readPackageLists(
          sources,
          profilesPath: root,
          profileId: profileId,
          fieldName: 'tun.$field',
        ),
      );
    }
    return [
      for (final selector in inline)
        _PackageSelectorEntry(
          value: selector,
          preserveExactSelectorWithoutInstalledPackages: true,
        ),
      for (final selector in external)
        _PackageSelectorEntry(
          value: selector,
          preserveExactSelectorWithoutInstalledPackages: false,
        ),
    ];
  }

  final includeSelectorEntries = await entries('include-package');
  final excludeSelectorEntries = await entries('exclude-package');
  if (includeSelectorEntries.isEmpty && excludeSelectorEntries.isEmpty) {
    return rawConfig;
  }

  if (includeSelectorEntries.isNotEmpty && excludeSelectorEntries.isNotEmpty) {
    throw const FormatException(
      'Android profile split tunneling is ambiguous: use either '
      '`tun.include-package` or `tun.exclude-package`, not both.',
    );
  }

  final includePackages = _resolvePackageSelectors(
    includeSelectorEntries,
    fieldName: 'tun.include-package',
    installedPackageNames: installedPackageNames,
  );
  final excludePackages = _resolvePackageSelectors(
    excludeSelectorEntries,
    fieldName: 'tun.exclude-package',
    installedPackageNames: installedPackageNames,
  );

  if (includePackages.isNotEmpty) {
    normalizedTun['include-package'] = includePackages;
  } else {
    normalizedTun.remove('include-package');
  }
  if (excludePackages.isNotEmpty) {
    normalizedTun['exclude-package'] = excludePackages;
  } else {
    normalizedTun.remove('exclude-package');
  }
  normalizedTun.remove('include-package-file');
  normalizedTun.remove('exclude-package-file');
  normalizedTun.remove('include-package-url');
  normalizedTun.remove('exclude-package-url');

  final patched = Map<String, dynamic>.from(rawConfig);
  patched['tun'] = normalizedTun;
  return patched;
}

AccessControlProps? resolveAndroidProfileAccessControlOverride(
  Map<String, dynamic> rawConfig, {
  required bool isAndroid,
  List<String> installedPackageNames = const [],
}) {
  if (!isAndroid) {
    return null;
  }

  final tun = _asStringKeyedMap(rawConfig['tun']);
  final includeSelectors = _asPackageSelectorList(
    tun['include-package'],
    fieldName: 'tun.include-package',
  );
  final excludeSelectors = _asPackageSelectorList(
    tun['exclude-package'],
    fieldName: 'tun.exclude-package',
  );

  if (includeSelectors.isNotEmpty && excludeSelectors.isNotEmpty) {
    throw const FormatException(
      'Android profile split tunneling is ambiguous: use either '
      '`tun.include-package` or `tun.exclude-package`, not both.',
    );
  }

  final includePackages = _resolvePackageSelectors(
    includeSelectors
        .map(
          (selector) => _PackageSelectorEntry(
            value: selector,
            preserveExactSelectorWithoutInstalledPackages: true,
          ),
        )
        .toList(),
    fieldName: 'tun.include-package',
    installedPackageNames: installedPackageNames,
  );
  final excludePackages = _resolvePackageSelectors(
    excludeSelectors
        .map(
          (selector) => _PackageSelectorEntry(
            value: selector,
            preserveExactSelectorWithoutInstalledPackages: true,
          ),
        )
        .toList(),
    fieldName: 'tun.exclude-package',
    installedPackageNames: installedPackageNames,
  );

  if (includePackages.isNotEmpty) {
    return AccessControlProps(
      enable: true,
      mode: AccessControlMode.acceptSelected,
      acceptList: includePackages,
    );
  }

  if (excludePackages.isNotEmpty) {
    return AccessControlProps(
      enable: true,
      mode: AccessControlMode.rejectSelected,
      rejectList: excludePackages,
    );
  }

  return null;
}

Map<String, dynamic> _asStringKeyedMap(dynamic value) {
  if (value is! Map) {
    return <String, dynamic>{};
  }
  return value.map((key, mapValue) => MapEntry(key.toString(), mapValue));
}

dynamic _materializeYamlValue(dynamic value) {
  if (value is Map || value is YamlMap) {
    return value.map(
      (key, mapValue) =>
          MapEntry(key.toString(), _materializeYamlValue(mapValue)),
    );
  }
  if (value is List || value is YamlList) {
    return value.map(_materializeYamlValue).toList();
  }
  return value;
}

List<String> _asPackageSelectorList(
  dynamic value, {
  required String fieldName,
}) {
  if (value == null) {
    return const [];
  }
  if (value is String) {
    final normalized = value.trim();
    return normalized.isEmpty ? const [] : [normalized];
  }
  if (value is! List) {
    throw FormatException(
      'Profile field `$fieldName` must be a YAML list of Android package '
      'selectors.',
    );
  }
  final selectors = <String>[];
  for (final item in value) {
    final normalized = item.toString().trim();
    if (normalized.isEmpty) {
      continue;
    }
    selectors.add(normalized);
  }
  return selectors;
}

List<String> _resolvePackageSelectors(
  List<_PackageSelectorEntry> selectors, {
  required String fieldName,
  required List<String> installedPackageNames,
}) {
  if (selectors.isEmpty) {
    return const [];
  }

  final compiledSelectors = selectors
      .map(
        (selector) => _CompiledPackageSelector.parse(
          selector.value,
          fieldName: fieldName,
        ),
      )
      .toList();
  final normalizedInstalledPackages = LinkedHashSet<String>.from(
    installedPackageNames
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty),
  ).toList();

  if (normalizedInstalledPackages.isEmpty) {
    final resolvedPackages = <String>{};
    for (var index = 0; index < compiledSelectors.length; index++) {
      final selector = compiledSelectors[index];
      final selectorEntry = selectors[index];
      if (selector.requiresInstalledPackageScan) {
        commonPrint.log(
          'Android package selector `${selector.raw}` in `$fieldName` was '
          'ignored because no installed applications list is available.',
          logLevel: LogLevel.warning,
        );
        continue;
      }
      if (!selectorEntry.preserveExactSelectorWithoutInstalledPackages) {
        commonPrint.log(
          'Android package selector `${selector.raw}` in `$fieldName` was '
          'ignored because it came from an external package list and no '
          'installed applications list is available.',
          logLevel: LogLevel.warning,
        );
        continue;
      }
      if (selector.include) {
        resolvedPackages.add(selector.pattern);
      } else {
        resolvedPackages.remove(selector.pattern);
      }
    }
    return resolvedPackages.toList();
  }

  final matchCounters = List<int>.filled(compiledSelectors.length, 0);
  final resolvedPackages = <String>{};
  for (var index = 0; index < compiledSelectors.length; index++) {
    final selector = compiledSelectors[index];
    final matches = normalizedInstalledPackages
        .where(selector.matches)
        .toList();
    matchCounters[index] = matches.length;
    if (matches.isEmpty) {
      continue;
    }
    if (selector.include) {
      resolvedPackages.addAll(matches);
    } else {
      resolvedPackages.removeAll(matches);
    }
  }

  for (var index = 0; index < compiledSelectors.length; index++) {
    if (matchCounters[index] != 0) {
      continue;
    }
    commonPrint.log(
      'Android package selector `${compiledSelectors[index].raw}` in '
      '`$fieldName` matched no installed applications.',
      logLevel: LogLevel.warning,
    );
  }

  return resolvedPackages.toList();
}

final class _CompiledPackageSelector {
  const _CompiledPackageSelector({
    required this.raw,
    required this.pattern,
    required this.include,
    required this.matcher,
    required this.requiresInstalledPackageScan,
  });

  final String raw;
  final String pattern;
  final bool include;
  final bool requiresInstalledPackageScan;
  final bool Function(String packageName) matcher;

  bool matches(String packageName) => matcher(packageName);

  static _CompiledPackageSelector parse(
    String rawValue, {
    required String fieldName,
  }) {
    final normalized = rawValue.trim();
    final isNegated = normalized.startsWith('!');
    final selectorBody = isNegated
        ? normalized.substring(1).trim()
        : normalized;
    if (selectorBody.isEmpty) {
      throw FormatException(
        'Profile field `$fieldName` contains an empty Android package selector: '
        '$rawValue',
      );
    }

    final regexBody = _extractRegexBody(selectorBody);
    if (regexBody != null) {
      try {
        final regex = RegExp(regexBody);
        return _CompiledPackageSelector(
          raw: normalized,
          pattern: selectorBody,
          include: !isNegated,
          requiresInstalledPackageScan: true,
          matcher: regex.hasMatch,
        );
      } catch (error) {
        throw FormatException(
          'Profile field `$fieldName` contains an invalid package regular '
          'expression `$selectorBody`: $error',
        );
      }
    }

    if (selectorBody.contains('*')) {
      final glob = RegExp(
        '^${RegExp.escape(selectorBody).replaceAll(r'\*', '.*')}\$',
      );
      return _CompiledPackageSelector(
        raw: normalized,
        pattern: selectorBody,
        include: !isNegated,
        requiresInstalledPackageScan: true,
        matcher: glob.hasMatch,
      );
    }

    return _CompiledPackageSelector(
      raw: normalized,
      pattern: selectorBody,
      include: !isNegated,
      requiresInstalledPackageScan: false,
      matcher: (packageName) => packageName == selectorBody,
    );
  }
}

String? _extractRegexBody(String selector) {
  for (final prefix in const ['re:', 'regex:', 'regexp:']) {
    if (selector.startsWith(prefix)) {
      return selector.substring(prefix.length);
    }
  }
  return null;
}

bool _selectorNeedsInstalledPackageAccess(String rawSelector) {
  final normalized = rawSelector.trim();
  if (normalized.isEmpty) {
    return false;
  }
  final selectorBody = normalized.startsWith('!')
      ? normalized.substring(1).trim()
      : normalized;
  return selectorBody.contains('*') || _extractRegexBody(selectorBody) != null;
}

class _PackageSelectorEntry {
  final String value;
  final bool preserveExactSelectorWithoutInstalledPackages;

  const _PackageSelectorEntry({
    required this.value,
    required this.preserveExactSelectorWithoutInstalledPackages,
  });
}
