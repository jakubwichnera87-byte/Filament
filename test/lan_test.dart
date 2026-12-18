import 'dart:convert';
import 'dart:io';
import 'package:filament/inventory.dart';
import 'package:filament/lan.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final catalog = Variant.catalog(File('assets/bambu.json').readAsStringSync());
  late Inventory phone, pc;
  setUp(() {
    phone = Inventory(sqlite3.openInMemory(), catalog);
    pc = Inventory(sqlite3.openInMemory(), catalog);
  });
  tearDown(() {
    phone.close();
    pc.close();
  });
  void add(Inventory db, int grams) => db.saveSpool(
    '10101',
    capacity: 1000,
    grams: grams,
    location: 'A',
    minimum: 150,
  );
  test('LAN TLS, one use pairing, pin verification, merge and retry', () async {
    final identity = makeIdentity();
    final host = LanHost(
      pc,
      identity,
      approve: (code) async => code == '123456',
      saveToken: (_) async {},
    );
    await host.open('127.0.0.1', port: 0);
    addTearDown(host.close);
    final json = jsonDecode(host.invite());
    final peer = LanPeer(
      phone,
      json['host'],
      json['port'],
      json['pin'],
      loopbackTest: true,
    );
    final fake = LanPeer(
      phone,
      json['host'],
      json['port'],
      '0' * 64,
      loopbackTest: true,
    );
    await expectLater(
      fake.pair(json['ticket'], '123456'),
      throwsA(isA<HandshakeException>()),
    );
    await peer.pair(json['ticket'], '123456');
    await expectLater(
      peer.pair(json['ticket'], '123456'),
      throwsA(isA<LanFailure>()),
    );
    add(pc, 500);
    add(phone, 501);
    final p = (await peer.inspect())!;
    expect(p.ready, isFalse);
    p.choose(p.conflicts.single.key, Resolution.phone);
    await peer.commit(p);
    expect(pc.spools.values.single.grams, 501);
    expect(pc.backups.length, 1);
    expect(phone.backups.length, 1);
    expect(await peer.inspect(), isNull);
    phone.setQuantity('10100', 2);
    pc.dry(
      pc.spools.keys.first,
      start: DateTime.now(),
      temperature: 45,
      minutes: 120,
      note: 'Test',
    );
    final preview = (await peer.inspect())!;
    pc.setQuantity('10900', 3);
    await expectLater(peer.commit(preview), throwsA(isA<LanFailure>()));
    await peer.commit((await peer.inspect())!);
    expect(phone.shopping.length, 2);
    expect(phone.history.single.minutes, 120);
    expect(stateHash(phone.snapshot()), stateHash(pc.snapshot()));
    expect(await peer.inspect(), isNull);
  });
  test('Dwie fizyczne szpule w tym samym kolorze i powiązania suszenia', () {
    add(phone, 500);
    add(pc, 500);
    phone.dry(
      1,
      start: DateTime.now(),
      temperature: 50,
      minutes: 60,
      note: 'A',
    );
    final p = MergePreview({}, phone.snapshot(), pc.snapshot(), first: true);
    p.choose(p.conflicts.first.key, Resolution.both);
    pc.replaceShared(p.result);
    expect(pc.spools.length, 2);
    expect(
      pc.spools[pc.history.single.spool]!.uid,
      phone.spools.values.single.uid,
    );
  });
}
