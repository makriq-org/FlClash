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

const androidSplitTunnelingTunKeys = <String>[
  'include-package',
  'exclude-package',
  'include-package-file',
  'exclude-package-file',
  'include-package-url',
  'exclude-package-url',
];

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
  final inlineIncludeSelectors = _asPackageSelectorList(
    tun['include-package'],
    fieldName: 'tun.include-package',
  );
  final inlineExcludeSelectors = _asPackageSelectorList(
    tun['exclude-package'],
    fieldName: 'tun.exclude-package',
  );
  final includePackageSources = _asPackageListSources(
    tun['include-package-file'],
    fieldName: 'tun.include-package-file',
  );
  final excludePackageSources = _asPackageListSources(
    tun['exclude-package-file'],
    fieldName: 'tun.exclude-package-file',
  );
  final includePackageUrlSources = _asPackageListSources(
    tun['include-package-url'],
    fieldName: 'tun.include-package-url',
    preferUrl: true,
  );
  final excludePackageUrlSources = _asPackageListSources(
    tun['exclude-package-url'],
    fieldName: 'tun.exclude-package-url',
    preferUrl: true,
  );

  final normalizedTun = Map<String, dynamic>.from(tun);
  final hasIncludeSource =
      includePackageSources.isNotEmpty || includePackageUrlSources.isNotEmpty;
  final hasExcludeSource =
      excludePackageSources.isNotEmpty || excludePackageUrlSources.isNotEmpty;

  if (inlineIncludeSelectors.isEmpty &&
      inlineExcludeSelectors.isEmpty &&
      !hasIncludeSource &&
      !hasExcludeSource) {
    return rawConfig;
  }

  final resolvedProfilesPath = profilesPath?.trim();
  if ((hasIncludeSource || hasExcludeSource) &&
      (resolvedProfilesPath == null || resolvedProfilesPath.isEmpty)) {
    throw const FormatException(
      'Profile package lists require a valid profiles directory path.',
    );
  }

  final externalIncludeSelectors = <String>[
    if (includePackageSources.isNotEmpty)
      ...await _readPackageLists(
        includePackageSources,
        profilesPath: resolvedProfilesPath!,
        profileId: profileId,
        fieldName: 'tun.include-package-file',
      ),
    if (includePackageUrlSources.isNotEmpty)
      ...await _readPackageLists(
        includePackageUrlSources,
        profilesPath: resolvedProfilesPath!,
        profileId: profileId,
        fieldName: 'tun.include-package-url',
      ),
  ];
  final externalExcludeSelectors = <String>[
    if (excludePackageSources.isNotEmpty)
      ...await _readPackageLists(
        excludePackageSources,
        profilesPath: resolvedProfilesPath!,
        profileId: profileId,
        fieldName: 'tun.exclude-package-file',
      ),
    if (excludePackageUrlSources.isNotEmpty)
      ...await _readPackageLists(
        excludePackageUrlSources,
        profilesPath: resolvedProfilesPath!,
        profileId: profileId,
        fieldName: 'tun.exclude-package-url',
      ),
  ];

  final includeSelectorEntries = <_PackageSelectorEntry>[
    ...inlineIncludeSelectors.map(
      (selector) => _PackageSelectorEntry(
        value: selector,
        preserveExactSelectorWithoutInstalledPackages: true,
      ),
    ),
    ...externalIncludeSelectors.map(
      (selector) => _PackageSelectorEntry(
        value: selector,
        preserveExactSelectorWithoutInstalledPackages: false,
      ),
    ),
  ];
  final excludeSelectorEntries = <_PackageSelectorEntry>[
    ...inlineExcludeSelectors.map(
      (selector) => _PackageSelectorEntry(
        value: selector,
        preserveExactSelectorWithoutInstalledPackages: true,
      ),
    ),
    ...externalExcludeSelectors.map(
      (selector) => _PackageSelectorEntry(
        value: selector,
        preserveExactSelectorWithoutInstalledPackages: false,
      ),
    ),
  ];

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

List<_PackageListSource> _asPackageListSources(
  dynamic value, {
  required String fieldName,
  bool preferUrl = false,
}) {
  if (value == null) {
    return const [];
  }
  if (value is String) {
    final normalized = value.trim();
    if (normalized.isEmpty) {
      return const [];
    }
    if (preferUrl && !_isHttpUrl(normalized)) {
      throw FormatException(
        'Profile field `$fieldName` must contain a valid HTTP(S) URL: '
        '$normalized',
      );
    }
    return [
      _PackageListSource(
        url: _isHttpUrl(normalized) || preferUrl ? normalized : null,
        path: _isHttpUrl(normalized) || preferUrl ? null : normalized,
      ),
    ];
  }
  if (value is Map || value is YamlMap) {
    final source = _asPackageListSourceDescriptor(
      value,
      fieldName: fieldName,
      preferUrl: preferUrl,
    );
    return source == null ? const [] : [source];
  }
  if (value is! List) {
    throw FormatException(
      'Profile field `$fieldName` must be a path, a URL, a source map, or '
      'a YAML list of those values.',
    );
  }
  final sources = <_PackageListSource>{};
  for (final item in value) {
    if (item is String) {
      final normalized = item.trim();
      if (normalized.isEmpty) {
        continue;
      }
      if (preferUrl && !_isHttpUrl(normalized)) {
        throw FormatException(
          'Profile field `$fieldName` must contain valid HTTP(S) URLs: '
          '$normalized',
        );
      }
      sources.add(
        _PackageListSource(
          url: _isHttpUrl(normalized) || preferUrl ? normalized : null,
          path: _isHttpUrl(normalized) || preferUrl ? null : normalized,
        ),
      );
      continue;
    }
    final source = _asPackageListSourceDescriptor(
      item,
      fieldName: fieldName,
      preferUrl: preferUrl,
    );
    if (source != null) {
      sources.add(source);
    }
  }
  return sources.toList();
}

_PackageListSource? _asPackageListSourceDescriptor(
  dynamic value, {
  required String fieldName,
  required bool preferUrl,
}) {
  if (value is! Map && value is! YamlMap) {
    throw FormatException(
      'Profile field `$fieldName` accepts only strings or source maps.',
    );
  }
  final normalized = _asStringKeyedMap(value);
  final rawPath = normalized['path']?.toString().trim();
  final rawUrl = normalized['url']?.toString().trim();
  final pathValue = rawPath == null || rawPath.isEmpty ? null : rawPath;
  final urlValue = rawUrl == null || rawUrl.isEmpty ? null : rawUrl;
  if (pathValue == null && urlValue == null) {
    return null;
  }
  if (urlValue != null && !_isHttpUrl(urlValue)) {
    throw FormatException(
      'Profile field `$fieldName` contains an invalid URL source: $urlValue',
    );
  }
  if (preferUrl && urlValue == null) {
    if (pathValue == null || !_isHttpUrl(pathValue)) {
      throw FormatException(
        'Profile field `$fieldName` must contain valid HTTP(S) URLs.',
      );
    }
  }
  if (preferUrl &&
      urlValue == null &&
      pathValue != null &&
      _isHttpUrl(pathValue)) {
    return _PackageListSource(url: pathValue);
  }
  return _PackageListSource(path: pathValue, url: urlValue);
}

Future<List<String>> _readPackageLists(
  List<_PackageListSource> sources, {
  required String profilesPath,
  int? profileId,
  required String fieldName,
}) async {
  final packages = <String>[];
  for (final source in sources) {
    final sourceFieldName = source.url != null
        ? fieldName.replaceAll('-file', '-url')
        : fieldName;
    final content = source.url != null
        ? await _readPackageListFromRemoteSource(
            source,
            profilesPath: profilesPath,
            profileId: profileId,
            fieldName: sourceFieldName,
          )
        : await _readPackageListFromLocalSource(
            source,
            profilesPath: profilesPath,
            fieldName: sourceFieldName,
          );
    packages.addAll(
      _parsePackageListFileContent(
        content,
        fieldName: sourceFieldName,
        sourceLabel: source.url ?? source.path ?? sourceFieldName,
      ),
    );
  }
  return packages;
}

Future<String> _readPackageListFromLocalSource(
  _PackageListSource source, {
  required String profilesPath,
  required String fieldName,
}) async {
  final rawPath = source.path;
  if (rawPath == null || rawPath.isEmpty) {
    throw FormatException(
      'Package list file for `$fieldName` is missing a valid local path.',
    );
  }
  final resolvedPath = _resolvePackageListPath(
    rawPath,
    profilesPath,
    fieldName: fieldName,
  );
  final file = File(resolvedPath);
  if (!await file.exists()) {
    throw FormatException(
      'Package list file for `$fieldName` was not found: $resolvedPath',
    );
  }
  return file.readAsString();
}

Future<String> _readPackageListFromRemoteSource(
  _PackageListSource source, {
  required String profilesPath,
  required int? profileId,
  required String fieldName,
}) async {
  final rawUrl = source.url;
  if (rawUrl == null || rawUrl.isEmpty) {
    throw FormatException(
      'Package list URL for `$fieldName` is missing a valid remote source.',
    );
  }
  final cachePath = _resolvePackageListCachePath(
    source,
    profilesPath: profilesPath,
    profileId: profileId,
    fieldName: fieldName,
  );
  final cacheFile = File(cachePath);
  await cacheFile.parent.create(recursive: true);
  try {
    final response = await request.dio.get<String>(
      rawUrl,
      options: Options(
        responseType: ResponseType.plain,
        sendTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 20),
      ),
    );
    final content = response.data ?? '';
    await cacheFile.writeAsString(content);
    return content;
  } catch (_) {
    if (await cacheFile.exists()) {
      return cacheFile.readAsString();
    }
    throw FormatException(
      'Package list URL for `$fieldName` could not be fetched and no cache '
      'is available: $rawUrl',
    );
  }
}

String _resolvePackageListPath(
  String rawPath,
  String profilesPath, {
  required String fieldName,
}) {
  final normalizedProfilesPath = path.normalize(path.absolute(profilesPath));
  final normalizedRawPath = rawPath.trim();
  final resolvedPath = path.normalize(
    path.isAbsolute(normalizedRawPath)
        ? normalizedRawPath
        : path.join(normalizedProfilesPath, normalizedRawPath),
  );
  if (!_isPathWithinDirectory(resolvedPath, normalizedProfilesPath)) {
    throw FormatException(
      'Package list path for `$fieldName` must stay within the profiles '
      'directory: $rawPath',
    );
  }
  final canonicalProfilesPath =
      _tryResolveCanonicalPath(normalizedProfilesPath) ??
      normalizedProfilesPath;
  final canonicalResolvedPath = _resolvePathAgainstExistingAncestor(
    resolvedPath,
  );
  if (!_isPathWithinDirectory(canonicalResolvedPath, canonicalProfilesPath)) {
    throw FormatException(
      'Package list path for `$fieldName` must stay within the profiles '
      'directory: $rawPath',
    );
  }
  return resolvedPath;
}

bool _isPathWithinDirectory(String pathValue, String directoryPath) {
  return pathValue == directoryPath || path.isWithin(directoryPath, pathValue);
}

String _resolvePathAgainstExistingAncestor(String resolvedPath) {
  final existingAncestor = _findExistingAncestor(resolvedPath);
  if (existingAncestor == null) {
    return resolvedPath;
  }
  final canonicalAncestor =
      _tryResolveCanonicalPath(existingAncestor) ?? existingAncestor;
  final relativeSuffix = path.relative(resolvedPath, from: existingAncestor);
  return path.normalize(path.join(canonicalAncestor, relativeSuffix));
}

String? _findExistingAncestor(String pathValue) {
  var current = path.normalize(pathValue);
  while (true) {
    if (FileSystemEntity.typeSync(current) != FileSystemEntityType.notFound) {
      return current;
    }
    final parent = path.dirname(current);
    if (parent == current) {
      return null;
    }
    current = parent;
  }
}

String? _tryResolveCanonicalPath(String pathValue) {
  try {
    return File(pathValue).resolveSymbolicLinksSync();
  } catch (_) {
    try {
      return Directory(pathValue).resolveSymbolicLinksSync();
    } catch (_) {
      return null;
    }
  }
}

String _resolvePackageListCachePath(
  _PackageListSource source, {
  required String profilesPath,
  required int? profileId,
  required String fieldName,
}) {
  final rawUrl = source.url;
  if (rawUrl == null || rawUrl.isEmpty) {
    throw FormatException(
      'Package list URL for `$fieldName` is missing a cacheable source.',
    );
  }
  final rawPath = source.path?.trim();
  if (rawPath != null && rawPath.isNotEmpty) {
    return _resolvePackageListPath(rawPath, profilesPath, fieldName: fieldName);
  }
  if (profileId == null) {
    throw FormatException(
      'Package list URL for `$fieldName` requires a profile id to cache data.',
    );
  }
  return path.join(
    profilesPath,
    'providers',
    profileId.toString(),
    'packages',
    rawUrl.toMd5(),
  );
}

bool _isHttpUrl(String value) {
  final uri = Uri.tryParse(value);
  return uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.hasAuthority;
}

List<String> _parsePackageListFileContent(
  String content, {
  required String fieldName,
  required String sourceLabel,
}) {
  final trimmed = content.trim();
  if (trimmed.isEmpty) {
    return const [];
  }

  try {
    final yamlContent = loadYaml(trimmed);
    if (yamlContent is List || yamlContent is YamlList) {
      return _asPackageSelectorList(
        yamlContent,
        fieldName: '$fieldName ($sourceLabel)',
      );
    }
  } catch (_) {}

  final selectors = <String>[];
  for (final line in const LineSplitter().convert(content)) {
    var normalized = line.trim();
    if (normalized.isEmpty || normalized.startsWith('#')) {
      continue;
    }
    if (normalized.startsWith('-')) {
      normalized = normalized.substring(1).trim();
    }
    final inlineCommentIndex = normalized.indexOf(' #');
    if (inlineCommentIndex != -1) {
      normalized = normalized.substring(0, inlineCommentIndex).trim();
    }
    if (normalized.isEmpty || normalized.startsWith('#')) {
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

class _PackageListSource {
  final String? path;
  final String? url;

  const _PackageListSource({this.path, this.url});

  @override
  bool operator ==(Object other) {
    return other is _PackageListSource &&
        other.path == path &&
        other.url == url;
  }

  @override
  int get hashCode => Object.hash(path, url);
}
