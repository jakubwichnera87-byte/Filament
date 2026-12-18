// Check a release with the same public key, parser and file checks as Filament.
// After publishing, pass the releases/latest response or --live as argument 3.
import 'dart:convert';
import 'dart:io';

import 'package:filament/updates.dart';
import 'package:path/path.dart' as path;

class LocalRelease implements UpdateTransport {
  final Directory folder;
  final String version;
  final File? metadata;
  LocalRelease(this.folder, this.version, this.metadata);

  @override
  Stream<List<int>> read(Uri url) async* {
    if (url.host != 'api.github.com') {
      yield* File(path.join(folder.path, url.pathSegments.last)).openRead();
      return;
    }
    if (metadata != null) {
      yield* metadata!.openRead();
      return;
    }
    final files = [
      for (final platform in UpdatePlatform.values) platform.fileName(version),
      'SHA256SUMS.txt',
      'SHA256SUMS.txt.sig',
    ];
    yield utf8.encode(
      jsonEncode({
        'tag_name': 'v$version',
        'draft': false,
        'prerelease': false,
        'assets': [
          for (final name in files)
            {
              'name': name,
              'size': File(path.join(folder.path, name)).lengthSync(),
              'state': 'uploaded',
              'browser_download_url':
                  'https://github.com/jakubwichnera87-byte/Filament/releases/download/v$version/$name',
            },
        ],
      }),
    );
  }

  @override
  void close() {}
}

Future<void> main(List<String> args) async {
  if (args.length < 2 ||
      args.length > 3 ||
      !newerVersion(args.first, '0.0.0')) {
    stderr.writeln(
      'dart run tool/verify_update.dart VERSION DIRECTORY [latest.json | --live]',
    );
    exitCode = 64;
    return;
  }
  final folder = Directory(args[1]);
  final mode = args.length == 3 ? args.last : null;
  final UpdateTransport source = mode == '--live'
      ? GithubTransport()
      : LocalRelease(folder, args.first, mode == null ? null : File(mode));
  try {
    for (final target in UpdatePlatform.values) {
      final release = await UpdateFeed(
        target,
        installed: '0.0.0',
      ).latest(source);
      if (release == null || release.version != args.first) {
        throw StateError('Expected v${args.first}, found ${release?.version}');
      }
      await verifyPackage(File(path.join(folder.path, release.name)), release);
      stdout.writeln('${release.name} OK  ${release.hash}');
    }
  } finally {
    source.close();
  }
}
