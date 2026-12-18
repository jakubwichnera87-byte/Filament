import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:basic_utils/basic_utils.dart'
    show CryptoUtils, RSAPrivateKey, RSAPublicKey;
import 'package:crypto/crypto.dart';
import 'package:filament/inventory.dart';
import 'package:filament/main.dart';
import 'package:filament/updates.dart';
import 'package:filament/version.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

const version = '2.10.1';
const apk = 'Filament-$version.apk',
    exe = 'Filament-Setup-$version-x64.exe',
    sums = 'SHA256SUMS.txt',
    sig = '$sums.sig';
const base =
    'https://github.com/jakubwichnera87-byte/Filament/releases/download/v$version/';

class MemorySource implements UpdateTransport {
  final calls = <Uri>[];
  final files = <String, List<int>>{
    apk: [1, 2, 3],
    exe: [4, 5, 6, 7],
  };
  late final Map<String, dynamic> release;
  late final List<Map<String, dynamic>> assets;
  MemorySource(RSAPrivateKey signer) {
    final payload = Uint8List.fromList(
      ascii.encode(
        [apk, exe].map((n) => '${sha256.convert(files[n]!)}  $n\n').join(),
      ),
    );
    files[sums] = payload;
    files[sig] = CryptoUtils.rsaSign(signer, payload);
    assets = [
      for (final entry in files.entries)
        <String, dynamic>{
          'name': entry.key,
          'size': entry.value.length,
          'digest': 'sha256:${sha256.convert(entry.value)}',
          'state': 'uploaded',
          'browser_download_url': '$base${entry.key}',
        },
    ];
    release = {
      'tag_name': 'v$version',
      'draft': false,
      'prerelease': false,
      'assets': assets,
    };
  }
  @override
  Stream<List<int>> read(Uri url) async* {
    calls.add(url);
    if (url.host == 'api.github.com') {
      expect(
        url.toString(),
        'https://api.github.com/repos/jakubwichnera87-byte/Filament/releases/latest',
      );
      yield utf8.encode(jsonEncode(release));
    } else {
      final name = url.pathSegments.last;
      expect(url.toString(), '$base$name');
      final bytes = files[name]!;
      yield bytes.sublist(0, 1);
      yield bytes.sublist(1);
    }
  }

  @override
  void close() {}
}

void main() {
  final pair = CryptoUtils.generateRSAKeyPair();
  final key = CryptoUtils.encodeRSAPublicKeyToPem(
    pair.publicKey as RSAPublicKey,
  );
  final catalog = Variant.catalog(File('assets/bambu.json').readAsStringSync());
  final feed = UpdateFeed(UpdatePlatform.android, publicKey: key);
  late MemorySource source;
  late Inventory db;
  setUp(() {
    db = Inventory(sqlite3.openInMemory(), catalog);
    source = MemorySource(pair.privateKey as RSAPrivateKey);
  });
  tearDown(() => db.close());
  Directory temp() {
    final dir = Directory.systemTemp.createTempSync('update-test');
    addTearDown(() => dir.deleteSync(recursive: true));
    return dir;
  }

  test('Release version, package and stable semantic ordering', () {
    expect(
      File('pubspec.yaml').readAsStringSync(),
      contains('version: $filamentVersion+'),
    );
    expect(
      File('packaging/filament.nsi').readAsStringSync(),
      contains('"DisplayVersion" "$filamentVersion"'),
    );
    expect(
      File('packaging/filament.iss').readAsStringSync(),
      contains('AppVersion=$filamentVersion'),
    );
    expect(
      File('windows/runner/Runner.rc').readAsStringSync(),
      contains('"$filamentVersion"'),
    );
    expect(newerVersion('1.10.0', '1.9.9'), isTrue);
    expect(newerVersion('2.0.0', '1.13.4'), isTrue);
    for (final value in [
      '1.5.0',
      '1.4.99',
      '1.6.0-beta',
      '../2.0.0',
      '1.06.0',
      '2.1',
    ]) {
      expect(newerVersion(value, '1.5.0'), isFalse);
    }
  });
  test(
    'No automatic downloads for equivalent, older, draft or preview releases',
    () async {
      for (final v in ['v$filamentVersion', 'v1.0.0']) {
        source.release['tag_name'] = v;
        expect(await feed.latest(source), isNull);
      }
      source.release['tag_name'] = 'v$version';
      for (final k in ['draft', 'prerelease']) {
        source.release[k] = true;
        await expectLater(feed.latest(source), throwsA(isA<UpdateError>()));
        source.release[k] = false;
      }
      expect(source.calls.every((u) => u.host == 'api.github.com'), isTrue);
    },
  );
  test(
    'Only HTTPS GitHub asset hosts and exact release filenames are accepted',
    () async {
      expect(
        trustedReleaseRedirect(
          Uri.parse('https://release-assets.githubusercontent.com/p?sig=test'),
        ),
        isTrue,
      );
      for (final url in [
        'http://release-assets.githubusercontent.com/p',
        'https://objects.githubusercontent.com:8443/p',
        'https://objects.githubusercontent.com.example.org/p',
        'https://user@objects.githubusercontent.com/p',
        'https://127.0.0.1/p',
      ]) {
        expect(trustedReleaseRedirect(Uri.parse(url)), isFalse);
      }
      source.assets.first['browser_download_url'] = 'https://example.org/$apk';
      await expectLater(feed.latest(source), throwsA(isA<UpdateError>()));
      expect(source.calls.length, 1);
    },
  );
  test(
    'Authenticity is independent of the digest supplied by GitHub',
    () async {
      await expectLater(
        const UpdateFeed(UpdatePlatform.android).latest(source),
        throwsA(isA<UpdateError>()),
      );
      source.files[sums]![1] ^= 1;
      await expectLater(feed.latest(source), throwsA(isA<UpdateError>()));
      source.files[sums]![1] ^= 1;
      source.files[sig]![3] ^= 1;
      await expectLater(feed.latest(source), throwsA(isA<UpdateError>()));
      source.files[sig]![3] ^= 1;
      source.assets.first['digest'] = 'sha256:${'0' * 64}';
      await expectLater(feed.latest(source), throwsA(isA<UpdateError>()));
      source.assets.first.remove('digest');
      source.assets.removeLast();
      await expectLater(feed.latest(source), throwsA(isA<UpdateError>()));
    },
  );
  for (final platform in UpdatePlatform.values) {
    test(
      '$platform stages the right package, reuses only a verified file and detects tampering',
      () async {
        final dir = temp();
        final release = (await UpdateFeed(
          platform,
          publicKey: key,
        ).latest(source))!;
        final name = platform == UpdatePlatform.android ? apk : exe;
        expect(release.name, name);
        expect(source.calls.length, 3);
        final received = <int>[];
        Future<File> load() =>
            stageUpdate(release, dir, source, received.add, () => false);
        final package = await load();
        expect(received, [1, source.files[name]!.length]);
        expect(package.readAsBytesSync(), source.files[name]);
        expect((await load()).path, package.path);
        expect(source.calls.length, 4);
        package.writeAsBytesSync(List.filled(release.size, 0));
        await expectLater(
          verifyPackage(package, release),
          throwsA(isA<UpdateError>()),
        );
        expect((await load()).readAsBytesSync(), source.files[name]);
        expect(source.calls.length, 5);
      },
    );
  }
  test(
    'Interrupted, truncated, too large or damaged package never reaches the installer',
    () async {
      final dir = temp();
      final release = (await feed.latest(source))!;
      for (final data in [
        [1, 2],
        [1, 2, 3, 4],
        [1, 3, 2],
        [1, 2, 3],
      ]) {
        source.files[apk] = data;
        var stop = false;
        await expectLater(
          stageUpdate(release, dir, source, (_) {
            if (data.last == 3) stop = true;
          }, () => stop),
          throwsA(isA<UpdateError>()),
        );
        expect(dir.listSync(), isEmpty);
      }
    },
  );
  test(
    'Automatic check once per day, persistent opt out, manual check and no inventory changes',
    () async {
      source.release['tag_name'] = 'v$filamentVersion';
      UpdateController create() {
        final c = UpdateController(db, feed, transport: () => source);
        addTearDown(c.dispose);
        return c;
      }

      final before = stateHash(db.snapshot());
      final c = create();
      await c.wake();
      await c.wake();
      await create().wake();
      expect(source.calls.length, 1);
      c.setAutomatic(false);
      final after = create();
      expect(after.automatic, isFalse);
      await after.wake();
      expect(source.calls.length, 1);
      await after.check();
      expect(source.calls.length, 2);
      expect(stateHash(db.snapshot()), before);
    },
  );
  test(
    'Android permission flow, retry without download and changed cache before install',
    () async {
      final dir = temp();
      var launches = 0;
      final c = UpdateController(
        db,
        feed,
        transport: () => source,
        directory: () async => dir,
        launch: (file, release) async =>
            ++launches == 1 ? 'permission' : 'opened',
      );
      addTearDown(c.dispose);
      await c.check();
      await c.download();
      expect(c.ready, isNotNull);
      expect(launches, 0);
      await c.install();
      expect(c.message, contains('Zezwól'));
      await c.install();
      expect(launches, 2);
      expect(source.calls.length, 4);
      c.ready!.writeAsBytesSync([5, 2, 1]);
      await c.install();
      expect(c.ready, isNull);
      expect(c.warning, isNotEmpty);
      expect(launches, 2);
    },
  );
  test('Cleanup is limited to stale release files', () async {
    final dir = temp();
    for (final name in [
      'magazyn.db',
      apk,
      'Filament-1.0.0.apk',
      'Filament-Setup-1.0.0-x64.exe',
      '$exe.part',
    ]) {
      File('${dir.path}/$name').writeAsStringSync('data');
    }
    await cleanUpdates(dir);
    expect(
      dir.listSync().map((e) => e.uri.pathSegments.last),
      unorderedEquals([apk, 'magazyn.db']),
    );
  });
  testWidgets('Update controls fit on a small screen and require user action', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = UpdateController(db, feed, transport: () => source);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [updaterProvider(db).overrideWith((_) => c)],
        child: MaterialApp(
          home: Scaffold(body: ListView(children: [UpdatePanel(db)])),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(source.calls, isEmpty);
    final button = tester.widget<OutlinedButton>(
      find.ancestor(
        of: find.text('Sprawdź aktualizacje'),
        matching: find.byWidgetPredicate((w) => w is OutlinedButton),
      ),
    );
    await tester.runAsync(() async {
      await (button.onPressed! as Future<void> Function())();
    });
    await tester.pumpAndSettle();
    expect(find.text('Przygotuj aktualizację'), findsOneWidget);
    expect(source.calls.length, 3);
    expect(tester.takeException(), isNull);
  });
}
