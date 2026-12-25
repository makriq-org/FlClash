part of 'android_split_tunneling.dart';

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
  Future<String> refresh() async {
    final cancel = CancelToken();
    final response = await request.dio
        .get<String>(
          rawUrl,
          cancelToken: cancel,
          options: Options(responseType: ResponseType.plain),
        )
        .timeout(
          const Duration(seconds: 4),
          onTimeout: () {
            cancel.cancel();
            throw TimeoutException('Package list download timed out');
          },
        );
    final content = response.data ?? '';
    final selectors = _parsePackageListFileContent(
      content,
      fieldName: fieldName,
      sourceLabel: fieldName,
    );
    if (selectors.isEmpty || content.trimLeft().startsWith('<')) {
      throw const FormatException('Invalid package list');
    }
    for (final selector in selectors) {
      _CompiledPackageSelector.parse(selector, fieldName: fieldName);
    }
    await cacheFile.parent.create(recursive: true);
    final temp = File(
      '$cachePath.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    try {
      await temp.writeAsString(content);
      await temp.rename(cachePath);
    } finally {
      if (await temp.exists()) await temp.delete();
    }
    return content;
  }

  if (await cacheFile.exists()) {
    final cached = await cacheFile.readAsString();
    if (cached.trim().isNotEmpty) {
      if (DateTime.now().difference(await cacheFile.lastModified()) >
          const Duration(hours: 6)) {
        unawaited(
          refresh().then<void>(
            (_) {},
            onError: (Object _) {
              commonPrint.log(
                'Could not refresh $fieldName, keeping cached list',
                logLevel: LogLevel.warning,
              );
            },
          ),
        );
      }
      return cached;
    }
  }
  try {
    return await refresh();
  } catch (_) {
    throw FormatException(
      'Cannot download $fieldName and no cache is available.',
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
