import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:filament/gcode.dart';
import 'package:filament/inventory.dart';
import 'package:filament/model.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final catalog = Variant.catalog(File('assets/bambu.json').readAsStringSync());
  const serial = 'demo-device';
  const slot = Slot(0, '000000', 'PLA', 100, 'test-tag');
  late Inventory stock;
  late PrinterState printer;
  Job task({int status = 1, int id = 123}) => Job({
    'id': '$id',
    'deviceId': serial,
    'status': status,
    'plateIndex': 2,
    'title': 'T$id',
  });
  Future<ColorTimeline> parse(String text) => GCodeAnalyzer.parse(
    Stream.fromIterable(const LineSplitter().convert(text)),
  );
  void add(Inventory db) {
    db.saveSpool(
      '10101',
      capacity: 1000,
      grams: 200,
      location: 'A',
      minimum: 150,
    );
    db.saveSpool(
      '10100',
      capacity: 1000,
      grams: 600,
      location: 'B',
      minimum: 150,
    );
    db.assign(serial, slot, db.spools[1]);
    db.assign(serial, printer.slots[2], db.spools[2]);
  }

  setUp(() {
    stock = Inventory(sqlite3.openInMemory(), catalog);
    printer = PrinterState()
      ..update({
        'gcode_state': 'RUNNING',
        'task_id': '123',
        'plate_idx': 2,
        'ams_mapping': [0, 1, 2],
        'ams': {
          'ams': [
            {
              'id': 0,
              'tray': [
                {
                  'id': 0,
                  'tray_color': '000000FF',
                  'tray_type': 'PLA',
                  'tag_uid': 'test-tag',
                },
                {'id': 2, 'tray_color': 'FFFFFFFF', 'tray_type': 'PLA'},
              ],
            },
          ],
        },
      });
    add(stock);
  });
  tearDown(() => stock.close());
  test('Compact weights, gaps in tool IDs and cache round trip', () async {
    final p = await parse(
      '; total filament weight [g] : 51.1,7.99\nT2\nT0\nT2\n',
    );
    expect(ColorTimeline.read(p.save()).weights, {0: 51.1, 2: 7.99});
    expect(
      (await parse('; filament used [g] = 51.1,0,7.99\nT0\nT2')).weights,
      p.weights,
    );
    expect((await parse('; filament used [g] = 48\nT0\nT2')).weights, isEmpty);
    expect((await parse('; filament used [g] = -1\nT0')).weights, isEmpty);
  });
  test('3MF matches the correct plate with one-based tool IDs', () async {
    final dir = Directory.systemTemp.createTempSync('plate-test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final zip = Archive()
      ..addFile(ArchiveFile.string('Metadata/plate_1.gcode', 'T0'))
      ..addFile(ArchiveFile.string('Metadata/plate_2.gcode', 'T2\nT0'))
      ..addFile(
        ArchiveFile.string(
          'Metadata/slice_info.config',
          '<config><plate><metadata key="index" value="1"/><filament id="1" used_g="400"/></plate><plate><metadata key="index" value="2"/><filament id="3" used_g="62.4"/><filament id="1" used_g="17"/></plate></config>',
        ),
      );
    final f = File('${dir.path}/test.3mf')
      ..writeAsBytesSync(ZipEncoder().encode(zip));
    expect((await GCodeAnalyzer.file(f.path, 2)).weights, {0: 17, 2: 62.4});
  });
  test(
    'Multi-material charge exactly once, correction, undo and shopping',
    () async {
      final p = await parse(
        '; total filament weight [g] : 51.1,7.99\nT2\nT0\nT2\n',
      );
      stock.observe(serial, printer, task(), p);
      stock.finish(serial, task(status: 2));
      stock.finish(serial, task(status: 2));
      expect(stock.spools[1]!.grams, 148.9);
      expect(stock.spools[2]!.grams, 592.01);
      expect(stock.suggestions.single.item.code, '10101');
      final key = stock.bills.keys.single;
      stock.correct(key, {stock.spools[1]!.uid: 3.5});
      expect(stock.spools[1]!.grams, 196.5);
      expect(stock.spools[2]!.grams, 600);
      stock.correct(key, {});
      expect(stock.suggestions, isEmpty);
      expect(stock.spools[1]!.grams, 200);
      stock.observe(serial, printer, task(), p);
      stock.finish(serial, task(status: 2));
      expect(stock.spools[1]!.grams, 200);
    },
  );
  for (final risk in [
    'swapped',
    'missing',
    'failed',
    'low',
    'remapped',
    'rfid',
    'conflict',
  ]) {
    test('Review required • $risk', () async {
      final p = await parse(
        '; total filament weight [g] : ${risk == 'low' ? 400 : 15}\nT0',
      );
      stock.observe(serial, printer, task(), risk == 'missing' ? null : p);
      if (risk == 'swapped') stock.assign(serial, slot, stock.spools[2]);
      if (risk == 'remapped') {
        printer.update({
          'ams_mapping': [2],
        });
      }
      if (risk == 'rfid') {
        printer.slots[0] = const Slot(0, '000000', 'PLA', 99, 'new-id');
      }
      if (risk == 'conflict') {
        stock.saveSpool(
          '10101',
          id: 1,
          grams: 190,
          capacity: 1000,
          location: 'A',
          minimum: 150,
        );
      }
      stock.observe(serial, printer, task(), risk == 'missing' ? null : p);
      stock.finish(serial, task(status: risk == 'failed' ? 3 : 2));
      expect(stock.bills.values.single['status'], 'pending');
      expect(stock.spools[1]!.grams, risk == 'conflict' ? 190 : 200);
    });
  }
  test(
    'An observed task survives restart and later cloud completion',
    () async {
      final dir = Directory.systemTemp.createTempSync('restart');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/stock.db';
      final a = Inventory(sqlite3.open(path), catalog);
      add(a);
      a.observe(
        serial,
        printer,
        task(),
        await parse('; total filament weight [g] : 15\nT0'),
      );
      a.close();
      final b = Inventory(sqlite3.open(path), catalog);
      b.finish(serial, task(status: 2));
      expect(b.spools[1]!.grams, 185);
      b.close();
    },
  );
  test('Offline replicas, same task once, different task additive', () async {
    final phone = Inventory(sqlite3.openInMemory(), catalog);
    addTearDown(phone.close);
    final base = stock.snapshot();
    phone.replaceShared(base);
    final p = await parse('; total filament weight [g] : 30\nT0');
    for (final db in [stock, phone]) {
      db.observe(serial, printer, task(), p);
      db.finish(serial, task(status: 2));
    }
    printer.update({
      'task_id': 124,
      'gcode_state': 'RUNNING',
      'ams_mapping': [0],
    });
    phone.observe(serial, printer, task(id: 124), p);
    phone.finish(serial, task(id: 124, status: 2));
    final m = MergePreview(base, phone.snapshot(), stock.snapshot());
    expect(m.ready, isTrue);
    stock.replaceShared(m.result);
    phone.replaceShared(m.result);
    expect(stock.bills.length, 2);
    expect(stock.spools[1]!.grams, 140);
    expect(phone.spools[1]!.grams, 140);
  });
  test('A different manual weighing on both devices requires a decision', () {
    final phone = Inventory(sqlite3.openInMemory(), catalog);
    addTearDown(phone.close);
    final base = stock.snapshot();
    phone.replaceShared(base);
    void weigh(Inventory db, num grams) => db.saveSpool(
      '10101',
      id: 1,
      capacity: 1000,
      grams: grams,
      location: 'A',
      minimum: 150,
    );
    weigh(phone, 100);
    weigh(stock, 180);
    final m = MergePreview(base, phone.snapshot(), stock.snapshot());
    expect(m.ready, isFalse);
    m.choose(m.conflicts.single.key, Resolution.phone);
    stock.replaceShared(m.result);
    expect(stock.spools[1]!.grams, 100);
  });

  test('Conflict preview shows remaining grams after debits', () async {
    stock.observe(
      serial,
      printer,
      task(),
      await parse('; filament used [g] = 15\nT0'),
    );
    stock.finish(serial, task(status: 2));
    final phone = Inventory(sqlite3.openInMemory(), catalog);
    addTearDown(phone.close);
    final base = stock.snapshot();
    phone.replaceShared(base);
    for (final db in [phone, stock]) {
      db.saveSpool(
        '10101',
        id: 1,
        capacity: 1000,
        grams: db == phone ? 140 : 178,
        location: 'A',
        minimum: 150,
      );
    }
    final plan = MergePreview(base, phone.snapshot(), stock.snapshot());
    final conflict = plan.conflicts.single;
    expect(conflict.phone!['grams'], 140);
    expect(conflict.pc!['grams'], 178);
    plan.choose(conflict.key, Resolution.pc);
    phone.replaceShared(plan.result);
    expect(phone.spools[1]!.grams, 178);
  });
  test('Concurrent spool removal and usage require review', () async {
    final phone = Inventory(sqlite3.openInMemory(), catalog);
    addTearDown(phone.close);
    final base = stock.snapshot();
    phone.replaceShared(base);
    phone.removeSpool(1);
    stock.observe(
      serial,
      printer,
      task(),
      await parse('; filament used [g] = 15\nT0'),
    );
    stock.finish(serial, task(status: 2));
    final plan = MergePreview(base, phone.snapshot(), stock.snapshot());
    expect(plan.ready, isFalse);
    expect(plan.conflicts.single.pc!['grams'], 185);
    plan.choose(plan.conflicts.single.key, Resolution.pc);
    phone.replaceShared(plan.result);
    expect(phone.byUid[stock.spools[1]!.uid]!.grams, 185);
  });
  test('Choosing phone keeps the correct slot regardless of merge order', () {
    final phone = Inventory(sqlite3.openInMemory(), catalog);
    addTearDown(phone.close);
    final base = stock.snapshot();
    phone.replaceShared(base);
    phone.assign(
      serial,
      const Slot(1, '000000', 'PLA', 100, 'test-tag'),
      phone.spools[1],
    );
    stock.assign(
      serial,
      const Slot(3, '000000', 'PLA', 100, 'test-tag'),
      stock.spools[1],
    );
    final plan = MergePreview(base, phone.snapshot(), stock.snapshot());
    final c = plan.conflicts.single;
    expect(c.phone!['slot'], '1');
    expect(c.pc!['slot'], '3');
    plan.choose(c.key, Resolution.phone);
    stock.replaceShared(plan.result);
    expect(stock.assigned(serial, 1)!.uid, phone.spools[1]!.uid);
    expect(stock.assigned(serial, 3), isNull);
  });
}
