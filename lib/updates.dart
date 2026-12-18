import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:basic_utils/basic_utils.dart' show CryptoUtils;
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;
import 'version.dart';

const _repository = 'jakubwichnera87-byte/Filament';
const _sums = 'SHA256SUMS.txt';
const _maxPackage = 256 * 1024 * 1024;
const _timeout = Duration(seconds: 25);

// SubjectPublicKeyInfo from the original Filament release certificate.
// Trust comes from the installed application, never from a downloaded key.
const releaseKey = '''-----BEGIN PUBLIC KEY-----
MIIBojANBgkqhkiG9w0BAQEFAAOCAY8AMIIBigKCAYEAuh84uC2k9WgQwW8i8vdr
e4ZEiOfyHfiQeMZBPzkkCEqgRdHCcO9V5+Y4R7gudeeRKMvuM8AQaoXyVv5cgfiF
ewUts9uSqHDra4HaQNT4iR62ZubiJWpqmqCyK+25/QK0wnepk+8RBs9m2hzoHCdn
udB/bu6ouKSIUmkOQVjDDi0jfDeD38IEEPiwkjTrvrvV/cJQThi0LBEHgyJCFLB7
h8Uh/2sGmNIwa1Z/7+0AFW/gGUOY4u0M/c8HLVJMyaDMiw7B67vzIkdYSugHKP0V
SlrUUFkO237zFAyM4zyh7nzcycrH7w0ZS2NoaRN4RzUoMN4B7Xr2X33NjyNqZnkv
1IwKMnADYjweWumQ969zjm1bTshvzbxiyt1aIJl4aARF5wGsyUEpBDsA3agkanyg
92M1cBdqYqEeIBsmWJXnV+QqOM4cn2PTV+Yy5BDFPNvoDBiLxg5SvxcJprQ2HR1n
q4orTmu0yBjSPPiWer5c4GQ0cswL3IlH+0EQ3J////HlAgMBAAE=
-----END PUBLIC KEY-----''';

class UpdateError implements Exception {
  final String message;
  const UpdateError(this.message);
  @override
  String toString() => message;
}

const _invalid = UpdateError(
  'Nie udało się potwierdzić autentyczności wydania. Instalacja zablokowana.',
);
const _damaged = UpdateError(
  'Pobrany pakiet jest niepełny lub zmieniony. Spróbuj pobrać go ponownie.',
);
final _version = RegExp(
  r'^(0|[1-9]\d{0,6})\.(0|[1-9]\d{0,6})\.(0|[1-9]\d{0,6})$',
);

bool newerVersion(String candidate, String installed) {
  if (!_version.hasMatch(candidate) || !_version.hasMatch(installed)) {
    return false;
  }
  final a = candidate.split('.').map(int.parse).toList();
  final b = installed.split('.').map(int.parse).toList();
  for (int i = 0; i < 3; i++) {
    if (a[i] != b[i]) return a[i] > b[i];
  }
  return false;
}

enum UpdatePlatform {
  android,
  windows;

  String fileName(String version) => this == android
      ? 'Filament-$version.apk'
      : 'Filament-Setup-$version-x64.exe';
}

class AppUpdate {
  final String version, hash;
  final UpdatePlatform platform;
  final int size;
  String get name => platform.fileName(version);
  Uri get uri => _url(version, name);
  const AppUpdate._(this.version, this.hash, this.size, this.platform);
}

Uri _url(String version, String name) =>
    Uri.https('github.com', '/$_repository/releases/download/v$version/$name');

bool trustedReleaseRedirect(Uri uri) =>
    uri.scheme == 'https' &&
    uri.port == 443 &&
    uri.userInfo.isEmpty &&
    !uri.hasFragment &&
    const {
      'release-assets.githubusercontent.com',
      'objects.githubusercontent.com',
      'github-releases.githubusercontent.com',
    }.contains(uri.host);

abstract interface class UpdateTransport {
  Stream<List<int>> read(Uri url);
  void close();
}

class GithubTransport implements UpdateTransport {
  // Isolated client: never reuse Bambu authentication headers or cookies.
  final _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 12)
    ..userAgent = 'Filament/$filamentVersion';
  @override
  Stream<List<int>> read(Uri url) async* {
    var target = url;
    for (var hop = 0; hop <= 3; hop++) {
      final req = await _client.getUrl(target).timeout(_timeout);
      req.followRedirects = false;
      final response = await req.close().timeout(_timeout);
      if (response.isRedirect) {
        final next = response.headers.value(HttpHeaders.locationHeader);
        if (next == null ||
            url.host != 'github.com' ||
            !trustedReleaseRedirect(target.resolve(next))) {
          throw _invalid;
        }
        target = target.resolve(next);
        await response.take(1).drain<void>().timeout(_timeout);
        continue;
      }
      if (response.statusCode != 200) {
        throw UpdateError(
          [403, 429].contains(response.statusCode)
              ? 'GitHub ograniczył liczbę zapytań. Spróbuj później.'
              : 'Wydanie jest chwilowo niedostępne. Ponów próbę później.',
        );
      }
      yield* response;
      return;
    }
    throw _invalid;
  }

  @override
  void close() => _client.close(force: true);
}

Future<Uint8List> _bytes(UpdateTransport source, Uri url, int limit) async {
  final out = BytesBuilder(copy: false);
  await for (final part in source.read(url).timeout(_timeout)) {
    if (out.length + part.length > limit) throw _invalid;
    out.add(part);
  }
  return out.takeBytes();
}

bool verifyRelease(
  Uint8List checksums,
  Uint8List signature, {
  String key = releaseKey,
}) {
  try {
    final rsa = CryptoUtils.rsaPublicKeyFromPem(key);
    if (signature.length != (rsa.modulus!.bitLength + 7) ~/ 8) return false;
    return CryptoUtils.rsaVerify(rsa, checksums, signature);
  } catch (_) {
    return false;
  }
}

class UpdateFeed {
  final UpdatePlatform platform;
  final String installed;
  final String publicKey;
  const UpdateFeed(
    this.platform, {
    this.installed = filamentVersion,
    this.publicKey = releaseKey,
  });

  Future<AppUpdate?> latest(UpdateTransport source) async {
    final metadata = await _bytes(
      source,
      Uri.https('api.github.com', '/repos/$_repository/releases/latest'),
      1024 * 1024,
    );
    final data = jsonDecode(utf8.decode(metadata));
    if (data is! Map ||
        data['draft'] != false ||
        data['prerelease'] != false ||
        data['tag_name'] is! String) {
      throw _invalid;
    }
    final tag = data['tag_name'] as String;
    if (!tag.startsWith('v') || !_version.hasMatch(tag.substring(1))) {
      throw _invalid;
    }
    final version = tag.substring(1);
    if (!newerVersion(version, installed)) return null;
    final assets = data['assets'];
    if (assets is! List) throw _invalid;
    Map asset(String name) {
      final matches = assets
          .whereType<Map>()
          .where((e) => e['name'] == name)
          .toList();
      if (matches.length != 1 ||
          matches.single['state'] != 'uploaded' ||
          matches.single['browser_download_url'] !=
              _url(version, name).toString()) {
        throw const UpdateError(
          'Brakuje kompletnego, podpisanego wydania. Spróbuj ponownie później.',
        );
      }
      return matches.single;
    }

    final name = platform.fileName(version);
    final package = asset(name);
    final size = package['size'];
    if (size is! int || size < 1 || size > _maxPackage) throw _invalid;
    asset(_sums);
    asset('$_sums.sig');
    final sums = await _bytes(source, _url(version, _sums), 2048);
    final signature = await _bytes(source, _url(version, '$_sums.sig'), 1024);
    if (!verifyRelease(sums, signature, key: publicKey)) throw _invalid;
    final lines = const LineSplitter().convert(ascii.decode(sums));
    if (lines.length != 2) throw _invalid;
    final hashes = <String, String>{};
    for (final line in lines) {
      final match = RegExp(
        r'^([0-9a-f]{64})  ([a-zA-Z0-9.-]+)$',
      ).firstMatch(line);
      if (match == null) throw _invalid;
      hashes[match[2]!] = match[1]!;
    }
    for (final target in UpdatePlatform.values) {
      if (!hashes.containsKey(target.fileName(version))) throw _invalid;
    }
    final hash = hashes[name]!;
    if (package['digest'] != null && package['digest'] != 'sha256:$hash') {
      throw _invalid;
    }
    return AppUpdate._(version, hash, size, platform);
  }
}

Future<void> verifyPackage(File file, AppUpdate update) async {
  if (path.basename(file.path) != update.name) throw _damaged;
  await _verifyContents(file, update);
}

Future<void> _verifyContents(File file, AppUpdate update) async {
  if (await FileSystemEntity.type(file.path, followLinks: false) !=
          FileSystemEntityType.file ||
      await file.length() != update.size ||
      (await sha256.bind(file.openRead()).first).toString() != update.hash) {
    throw _damaged;
  }
}

// Keep successful downloads across a restart or an Android permission prompt.
// Partial files are never handed to the OS.
Future<File> stageUpdate(
  AppUpdate update,
  Directory directory,
  UpdateTransport source,
  void Function(int) progress,
  bool Function() cancelled,
) async {
  await directory.create(recursive: true);
  final target = File(path.join(directory.path, update.name));
  if (await target.exists()) {
    try {
      await verifyPackage(target, update);
      return target;
    } on UpdateError {
      await target.delete();
    }
  }
  final temp = File('${target.path}.part');
  if (await temp.exists()) await temp.delete();
  await temp.create(exclusive: true);
  try {
    final out = await temp.open(mode: FileMode.writeOnly);
    int received = 0;
    try {
      await for (final bytes in source.read(update.uri).timeout(_timeout)) {
        if (cancelled()) throw const UpdateError('Anulowano pobieranie.');
        received += bytes.length;
        if (received > update.size) throw _damaged;
        await out.writeFrom(bytes);
        progress(received);
      }
    } finally {
      await out.close();
    }
    if (cancelled() || received != update.size) throw _damaged;
    await _verifyContents(temp, update);
    if (cancelled()) throw const UpdateError('Anulowano pobieranie.');
    return await temp.rename(target.path);
  } finally {
    if (await temp.exists()) await temp.delete();
  }
}

Future<void> cleanUpdates(Directory folder) async {
  if (!await folder.exists()) return;
  await for (final entry in folder.list(followLinks: false)) {
    if (entry is! File) continue;
    final name = path.basename(entry.path);
    final match = RegExp(
      r'^Filament-(?:Setup-)?(\d+\.\d+\.\d+)(?:-x64)?\.(?:apk|exe)(\.part)?$',
    ).firstMatch(name);
    if (match != null &&
        (match[2] != null || !newerVersion(match[1]!, filamentVersion))) {
      try {
        await entry.delete();
      } on FileSystemException {
        // A Windows updater can still hold its own file open during restart.
      }
    }
  }
}
