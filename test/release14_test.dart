import 'dart:convert';
import 'dart:io';
import 'package:filament/alerts.dart';
import 'package:filament/gcode.dart';
import 'package:filament/inventory.dart';
import 'package:filament/lan.dart';
import 'package:filament/main.dart' show LocalLink;
import 'package:filament/model.dart';
import 'package:filament/monitor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

// Emulate the adapter list during Windows login before the VPN connects.
class _DelayedNetwork extends LocalLink {
  _DelayedNetwork(super.stock);
  final available = <String>['192.168.10.2'];
  final opened = <String>[];
  @override
  Future<void> adapters() async {
    interfaces = [...available];
  }

  @override
  Future<void> start(String ip) async {
    opened.add(ip);
  }
}

void main() {
  final catalog = Variant.catalog(File('assets/bambu.json').readAsStringSync());
  const serial = 'demo';
  final now = DateTime(2026, 3, 10, 12);
  late Inventory pc, phone;
  late PrinterState printer;
  Future<ColorTimeline> parse(String text) => GCodeAnalyzer.parse(
    Stream.fromIterable(const LineSplitter().convert(text)),
  );
  Job task(int id, {bool failed = false, DateTime? end}) => Job({
    'id': id,
    'deviceId': serial,
    'status': failed ? 3 : 2,
    'title': 'T$id',
    'startTime': (end ?? now)
        .subtract(const Duration(hours: 1))
        .toIso8601String(),
    'endTime': (end ?? now).toIso8601String(),
  });
  setUp(() {
    pc = Inventory(sqlite3.openInMemory(), catalog);
    phone = Inventory(sqlite3.openInMemory(), catalog);
    printer = PrinterState()
      ..update({
        'task_id': 1,
        'gcode_state': 'RUNNING',
        'mc_percent': 45,
        'layer_num': 120,
        'total_layer_num': 250,
        'mc_remaining_time': 20,
        'ams_mapping': [0, 1],
        'ams': {
          'tray_now': 0,
          'ams': [
            {
              'id': 0,
              'tray': [
                {'id': 0, 'tray_color': '000000FF', 'tray_type': 'PLA'},
                {'id': 1, 'tray_color': 'FFFFFFFF', 'tray_type': 'PLA'},
              ],
            },
          ],
        },
      });
    for (final i in [0, 1]) {
      pc.saveSpool(
        i == 0 ? '10101' : '10100',
        capacity: 1000,
        grams: 700,
        location: 'A',
        minimum: 80,
        priceGrosz: 8000,
      );
      pc.assign(serial, printer.slot(i), pc.spools[i + 1]);
    }
    pc.powerRate(200, 100);
  });
  tearDown(() {
    pc.close();
    phone.close();
  });
  const code =
      '; filament used [g] = 50,40\nM83\nT0\nG1 E50\nT1\n; FLUSH_START\nG1 E8\nG1 E-2\nG1 E2\n; FLUSH_END\nG1 E32';
  test(
    'Change purge excludes retraction and is part of total after restart',
    () async {
      final plan = ColorTimeline.read((await parse(code)).save());
      expect(plan.flushGrams, 8);
      pc.observe(serial, printer, task(1), plan);
      pc.finish(serial, task(1));
      expect(pc.spools[1]!.grams, 650);
      expect(pc.spools[2]!.grams, 660);
      final r = pc.report(now, UsagePeriod.month);
      expect(r.grams[9], 90);
      expect(r.purged, 8);
      expect(r.ranking().length, 2);
      expect(r.ranking().first.grams, 50);
      final key = pc.bills.keys.single;
      expect(
        () =>
            pc.correct(key, {pc.spools[1]!.uid: 4}, flush: 5, editFlush: true),
        throwsArgumentError,
      );
      expect(pc.spools[1]!.grams, 650);
      pc.correct(key, {});
      expect(pc.report(now, UsagePeriod.month).total, 0);
      expect(pc.report(now, UsagePeriod.month).purged, 0);
    },
  );
  test(
    'Purge from density and comments. Ignore startup and incomplete blocks',
    () async {
      final physical = await parse(
        '; filament_diameter = 1.75;1.75\n; filament_density = 1.24;1.24\nM83\nT0\n; FLUSH_START\nG1 E20\n; FLUSH_END\nT1\n; FLUSH_START\nG1 E100\n; FLUSH_END',
      );
      expect(physical.flushGrams, closeTo(.29825, .0001));
      expect((await parse('T0\nT1')).flushGrams, isNull);
      expect((await parse('T0\nT1\n; FLUSH_START\nG1 E20')).flushGrams, isNull);
      expect(
        (await parse(
          'T0\nT1\n; filament used for flushing [g] = 3.2,0.8',
        )).flushGrams,
        4,
      );
      expect(
        (await parse(
          'T0\nT1\n; filament used [g] = 1,2\n; flush weight [g] = 4',
        )).flushGrams,
        isNull,
      );
    },
  );
  test(
    'Failed print losses use actual approved grams, not full plate',
    () async {
      final job = task(1, failed: true);
      pc.observe(serial, printer, job, await parse(code));
      pc.finish(serial, job);
      final pending = pc.report(now, UsagePeriod.year);
      expect(pending.failures, 1);
      expect(pending.pending, 1);
      expect(pending.cost, 0);
      expect(pc.bills.values.single['estimate'], isEmpty);
      pc.correct(
        pc.bills.keys.single,
        {pc.spools[1]!.uid: 25},
        flush: 1,
        editFlush: true,
      );
      final year = pc.report(now, UsagePeriod.year);
      expect(year.grams[2], 25);
      expect(year.purged, 1);
      expect(year.cost, 220);
      expect(year.priced, 1);
      expect(year.pending, 0);
      expect(pc.report(DateTime(2026, 2), UsagePeriod.month).total, 0);
      expect(pc.report(now, UsagePeriod.day).grams[12], 25);
      expect(pc.report(DateTime(2024, 2), UsagePeriod.month).grams.length, 29);
    },
  );
  test(
    'Wi-Fi and Tailscale policy, certificate checkpoint survives route change',
    () {
      expect(syncAdapter('Ethernet', '192.168.10.1'), isTrue);
      expect(syncAdapter('Tailscale', '100.64.0.1'), isTrue);
      expect(syncAdapter('Mobile data', '100.64.0.1'), isFalse);
      expect(syncAdapter('Tailscale', '100.128.0.1'), isFalse);
      expect(acceptsPeer('100.127.20.1', '100.64.0.1'), isTrue);
      expect(acceptsPeer('192.168.1.1', '100.64.0.1'), isFalse);
      expect(acceptsPeer('100.127.20.1', '8.8.8.8'), isFalse);
      final old = LanPeer(
        phone,
        '192.168.0.2',
        syncPort,
        'a' * 64,
        token: 'example',
      );
      final moved = old.atAddress('100.64.10.1');
      expect(moved.pin, old.pin);
      expect(moved.token, old.token);
      expect(moved.checkpoint, old.checkpoint);
      expect(() => old.atAddress('8.8.8.8'), throwsFormatException);
    },
  );
  test(
    'PC off then reconnected: charge, drying, humidity, pricing and purchases over TLS',
    () async {
      final identity = makeIdentity();
      final server = LanHost(
        pc,
        identity,
        approve: (c) async => c == '123456',
        saveToken: (_) async {},
      );
      await server.open('127.0.0.1', port: 0);
      addTearDown(server.close);
      final invite = jsonDecode(server.invite());
      final peer = LanPeer(
        phone,
        '127.0.0.1',
        invite['port'],
        invite['pin'],
        loopbackTest: true,
      );
      await peer.pair(invite['ticket'], '123456');
      await peer.commit((await peer.inspect())!);
      expect(phone.spools.length, 2);
      await server.close();
      await expectLater(peer.inspect(), throwsA(isA<SocketException>()));
      final plan = await parse(code);
      phone.observe(serial, printer, task(1), plan);
      phone.finish(serial, task(1));
      phone.setQuantity('10101', 2);
      expect(pc.spools[1]!.grams, 700);
      // Both clients saw the same print before reconnecting.
      pc.observe(serial, printer, task(1), plan);
      pc.finish(serial, task(1));
      pc.dry(
        1,
        start: now,
        temperature: 45,
        minutes: 120,
        note: '',
        humidity: 65,
        afterHumidity: 25,
        saveProfile: true,
        reminderDays: 3,
      );
      await server.open('127.0.0.1', port: invite['port']);
      await peer.commit((await peer.inspect())!);
      expect(await peer.inspect(), isNull);
      expect(stateHash(pc.snapshot()), stateHash(phone.snapshot()));
      for (final db in [pc, phone]) {
        expect(db.bills.length, 1);
        expect(db.byUid[pc.spools[1]!.uid]!.grams, 650);
        expect(db.balances['10101']!.quantity, 2);
        expect(db.report(now, UsagePeriod.month).purged, 8);
        expect(db.report(now, UsagePeriod.month).total, 90);
        expect(db.climates.values.single['after'], 25);
        expect(db.profiles.values.single['minutes'], 120);
        expect(db.billCost(db.bills.values.single), (material: 720, power: 20));
      }
    },
  );
  test(
    'Windows waits for the selected VPN even if Wi-Fi is already available',
    () async {
      final link = _DelayedNetwork(pc)..preferred = '100.70.10.3';
      addTearDown(link.dispose);
      await link.wake();
      expect(link.opened, isEmpty);
      expect(link.offline, isTrue);
      link.available.add('100.70.10.3');
      await link.wake();
      expect(link.opened, ['100.70.10.3']);
      expect(link.offline, isFalse);
    },
  );
  test(
    'Cold restart with edits on disk, lost reply and a later conflict',
    () async {
      final path = Directory.systemTemp.createTempSync('filament-restart');
      final identity = makeIdentity();
      const token = 'test-only';
      Inventory open(String name) =>
          Inventory(sqlite3.open('${path.path}/$name.db'), catalog);
      var desktop = open('pc')..replaceShared(pc.snapshot());
      var mobile = open('phone');
      var interrupt = false;
      LanHost host() => LanHost(
        desktop,
        identity,
        token: token,
        approve: (_) async => false,
        saveToken: (_) async {},
        received: () {
          if (interrupt) {
            interrupt = false;
            // User changes the phone after the PC has saved the operation
            // but before the phone can apply the acknowledgement.
            mobile.setQuantity('10100', 3);
          }
        },
      );
      var server = host();
      await server.open('127.0.0.1', port: 0);
      final port = server.server!.port;
      LanPeer client() => LanPeer(
        mobile,
        '127.0.0.1',
        port,
        identity['pin'],
        token: token,
        loopbackTest: true,
      );
      var peer = client();
      addTearDown(() async {
        await server.close();
        desktop.close();
        mobile.close();
        path.deleteSync(recursive: true);
      });
      expect(peer.waiting, isNull);
      await peer.commit((await peer.inspect())!);
      expect(peer.waiting, 0);
      await server.close();
      desktop.close();
      mobile.setQuantity('10101', 2);
      mobile.observe(serial, printer, task(1), await parse(code));
      mobile.finish(serial, task(1));
      mobile.close();
      mobile = open('phone');
      peer = client();
      expect(peer.lastSync, isNotNull);
      expect(peer.waiting, 2);
      await expectLater(peer.inspect(), throwsA(isA<SocketException>()));
      desktop = open('pc');
      desktop.dry(1, start: now, temperature: 55, minutes: 120, note: 'PC');
      server = host();
      await server.open('127.0.0.1', port: port);
      interrupt = true;
      await expectLater(
        peer.commit((await peer.inspect())!),
        throwsA(isA<LanFailure>()),
      );
      expect(desktop.bills.length, 1);
      expect(mobile.history, isEmpty);
      await server.close();
      desktop.close();
      mobile.close();
      desktop = open('pc');
      mobile = open('phone');
      server = host();
      await server.open('127.0.0.1', port: port);
      peer = client();
      final link = LocalLink(mobile)..peer = peer;
      addTearDown(link.dispose);
      await link.wake();
      expect(link.preview, isNull);
      expect(peer.waiting, 0);
      expect(mobile.history.single.note, 'PC');
      expect(desktop.balances['10101']!.quantity, 2);
      expect(desktop.balances['10100']!.quantity, 3);
      expect(desktop.spools[1]!.grams, 650);
      expect(desktop.bills.length, 1);
      expect(stateHash(mobile.snapshot()), stateHash(desktop.snapshot()));
      void weigh(Inventory db, int grams) => db.saveSpool(
        '10101',
        id: 1,
        capacity: 1000,
        grams: grams,
        location: 'A',
        minimum: 80,
      );
      await link.pause(true);
      weigh(mobile, 580);
      weigh(desktop, 603);
      await link.wake();
      expect(link.preview, isNull);
      expect(peer.waiting, 1);
      await link.pause(false);
      final conflict = link.preview!.conflicts.single;
      expect(conflict.phone!['grams'], 580);
      expect(conflict.pc!['grams'], 603);
      await link.wake();
      expect(desktop.spools[1]!.grams, 603);
      link.preview!.choose(conflict.key, Resolution.phone);
      await link.accept();
      expect(peer.waiting, 0);
      expect(desktop.spools[1]!.grams, 580);
      expect(stateHash(mobile.snapshot()), stateHash(desktop.snapshot()));
      expect(await peer.inspect(), isNull);
    },
  );
  test(
    'Widget colour pixels and expandable notification use fresh data only',
    () {
      final m = Monitor()
        ..online = true
        ..last = now
        ..selected = Printer(serial, 'mini', 'A1', true)
        ..live = printer;
      addTearDown(m.dispose);
      m.last = DateTime.now();
      m.timeline = ColorTimeline(
        [Segment(0, 1, 0, ''), Segment(1, 190, .75, '')],
        true,
        250,
        1,
        {0: 50, 1: 40},
      );
      final tracker = AlertTracker();
      final snapshot = tracker.snapshot(m, pc);
      expect(snapshot['strip'], '000000' * 300 + 'FFFFFF' * 100);
      expect(snapshot['position'], '450');
      expect(snapshot['layer'], '120 / 250');
      expect(snapshot['next'], contains('A2'));
      expect(snapshot['mass'], contains('Teraz'));
      expect(snapshot['after'], contains('650,0 g'));
      expect(snapshot['finish'], isNotEmpty);
      printer.update({'gcode_state': 'PAUSE'});
      expect(tracker.snapshot(m, pc)['finish'], isNull);
      m.online = false;
      expect(tracker.snapshot(m, pc)['strip'], isNull);
      expect(tracker.snapshot(m, pc)['progress'], isEmpty);
      m.selected = null;
      expect(tracker.snapshot(m, pc), isEmpty);
    },
  );
}
