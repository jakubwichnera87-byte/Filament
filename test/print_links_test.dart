import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:filament/inventory.dart';
import 'package:filament/main.dart';
import 'package:filament/model.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  final catalog = Variant.catalog(File('assets/bambu.json').readAsStringSync());
  Inventory open() => Inventory(sqlite3.openInMemory(), catalog);
  late Inventory db;
  const stamp = '2025-03-08 09:10:11';
  final date = DateTime.parse(stamp);
  final cloudJob = Job({
    'id': 101,
    'deviceId': 'test-device',
    'status': 2,
    'title': 'Same',
    'startTime': stamp,
  });
  final roll = {
    'brand': 'Bambu Lab',
    'material': 'PLA',
    'subtype': 'Basic',
    'color_name': 'Black',
    'hex': '#000000',
    'label_weight': 1000,
    'remaining_g': 400,
  };
  Json log(int id, int? job, int roll, num g) => {
    'id': id,
    'print_id': job,
    'spool_id': roll,
    'grams_used': g,
    'print_title': 'Other',
    'event_time': stamp,
  };
  Json sample() => {
    'printer': {'serial_number': 'test-device', 'access_code': 'secret'},
    'spools': [
      {'id': 12, ...roll},
      {'id': 30, ...roll},
    ],
    'archived_spools': [
      {'id': 4, ...roll, 'remaining_g': 0},
    ],
    'prints': [
      {
        'id': 7,
        'title': 'Same',
        'status': 'completed',
        'started_at': stamp,
        'cloud_task_id': '101',
        'filament_grams': 20,
      },
      {
        'id': 9,
        'title': 'Same',
        'status': 'completed',
        'started_at': stamp,
        'cloud_task_id': '102',
        'filament_grams': 30,
        'slot_breakdown': [
          {'spool_id': null, 'slot_id': 0, 'grams': 30, 'color': '#000000'},
        ],
      },
      {
        'id': 11,
        'title': 'Other',
        'started_at': stamp,
        'filament_grams': 15.03,
        'slot_breakdown': [
          {'spool_id': 4, 'grams': 15.03},
        ],
      },
      {
        'id': 21,
        'title': 'Slots',
        'started_at': stamp,
        'filament_grams': 6,
        'slot_breakdown': [
          {'spool_id': 12, 'grams': 4},
          {'spool_id': 4, 'grams': 2},
        ],
      },
    ],
    'spool_usage_logs': [
      log(1, 7, 30, 3),
      log(2, 7, 30, 5),
      log(3, 7, 4, 12),
      log(4, 11, 4, 15),
      log(5, 11, 4, 15.03),
      log(6, null, 30, 2),
    ],
  };
  ImportPlan parse(Inventory stock, [Json? data]) => ImportPlan(
    stock,
    SpoolBackup.parse(
      Uint8List.fromList(utf8.encode(jsonEncode(data ?? sample()))),
      stock.catalog,
    ),
  );
  Spool spool(int id) => db.allSpools.values.singleWhere((r) => r.source == id);
  setUp(() => db = open());
  tearDown(() => db.close());
  test(
    'Joins by print ID, task and spool source, without charging stock or counting duplicate lines',
    () {
      final p = parse(db);
      expect(p.withSpools, 3);
      expect(p.multi, 2);
      expect(p.unassigned, 1);
      db.importData(p);
      expect(db.past[db.pastKey(cloudJob)], db.pastFor(7));
      expect(db.past[printKey('other', '101')], isNull);
      expect(debits(db.pastFor(7)), {spool(30).uid: 8, spool(4).uid: 12});
      expect(debits(db.pastFor(9)), isEmpty);
      expect(debits(db.pastFor(11)), {spool(4).uid: 15.03});
      expect(debits(db.pastFor(21)), {spool(12).uid: 4, spool(4).uid: 2});
      expect(spool(4).grams, 0);
      expect(spool(30).grams, 400);
      expect(db.report(date, UsagePeriod.month).total, 43.03);
      expect(db.report(date, UsagePeriod.month).ranking().single.uses, 4);
      expect(db.bills, isEmpty);
      expect(parse(db).total, 0);
      expect(jsonEncode(db.snapshot()), isNot(contains('test-device')));
      expect(jsonEncode(db.snapshot()), isNot(contains('secret')));
    },
  );
  test(
    'Old database repair changes only historical allocations, preserves edits and rejects stale preview',
    () {
      db.importData(parse(db));
      final legacy = db.snapshot()
        ..removeWhere((k, _) => k.startsWith('past:'));
      db.replaceShared(legacy);
      final stale = parse(db);
      final active = spool(12);
      db.saveSpool(
        active.code,
        id: active.id,
        grams: 337,
        location: 'local',
        minimum: 10,
        capacity: 1000,
      );
      expect(() => db.importData(stale, historyOnly: true), throwsStateError);
      final before = db.snapshot();
      final p = parse(db);
      expect(p.repairs, 4);
      db.importData(p, historyOnly: true);
      expect(
        delta(before, db.snapshot()).keys,
        everyElement(startsWith('past:')),
      );
      final key = db.archiveKeys[7]!;
      db.correctPast(key, {active.uid: 10}, expected: db.sequence);
      expect(db.report(date, UsagePeriod.month).total, 33.03);
      db.importData(parse(db));
      expect(debits(db.pastFor(7)), {active.uid: 10});
      expect(spool(12).grams, 337);
      expect(spool(12).location, 'local');
      expect(parse(db).repairs, 0);
    },
  );
  test(
    'Conflicting spool IDs and ambiguous task IDs never fall back to position or current AMS',
    () {
      final data = sample();
      data['prints'][1]['cloud_task_id'] = '101';
      data['spool_usage_logs'][0]['spool_id'] = 999;
      db.importData(parse(db, data));
      expect(db.past[db.pastKey(cloudJob)], isNull);
      expect(debits(db.pastFor(7)), isEmpty);
      expect(db.pastFor(7)!['warning'], isNotNull);
      expect(debits(db.pastFor(9)), isEmpty);
    },
  );
  test(
    'First sync remaps historical UUIDs and detects competing corrections',
    () {
      final second = open();
      addTearDown(second.close);
      for (final d in [db, second]) {
        d.importData(parse(d));
      }
      final plan = MergePreview(
        {},
        db.snapshot(),
        second.snapshot(),
        first: true,
      );
      expect(plan.ready, isTrue);
      second.replaceShared(plan.result);
      db.replaceShared(plan.result);
      expect(debits(db.pastFor(7))[spool(4).uid], 12);
      final key = db.archiveKeys[7]!;
      db.correctPast(key, {spool(4).uid: 5}, expected: db.sequence);
      second.correctPast(key, {spool(12).uid: 15}, expected: second.sequence);
      final conflict = MergePreview(
        plan.result,
        db.snapshot(),
        second.snapshot(),
      );
      expect(conflict.ready, isFalse);
      conflict.choose(conflict.conflicts.single.key, Resolution.phone);
      second.replaceShared(conflict.result);
      expect(debits(second.pastFor(7)), {spool(4).uid: 5});
      expect(second.byUid[spool(12).uid]!.grams, 400);
    },
  );
  test('A linked live bill takes precedence over historical usage', () {
    db.importData(parse(db));
    final key = db.pastKey(cloudJob)!;
    final state = db.snapshot();
    state['bill:$key'] = {
      'status': 'manual',
      'time': date.millisecondsSinceEpoch,
      'used': {spool(12).uid: 7},
    };
    db.replaceShared(state);
    expect(db.report(date, UsagePeriod.month).total, 7);
    expect(
      () => db.correctPast(key, {}, expected: db.sequence),
      throwsStateError,
    );
  });
  test(
    'Later logs do not double a slot-based allocation or replace user edits',
    () {
      db.importData(parse(db));
      final key = db.archiveKeys[21]!;
      db.correctPast(key, {spool(12).uid: 3}, expected: db.sequence);
      final data = sample();
      (data['spool_usage_logs'] as List<Json>).addAll([
        log(55, 21, 12, 4),
        log(56, 21, 4, 2),
      ]);
      db.importData(parse(db, data));
      expect(debits(db.pastFor(21)), {spool(12).uid: 3});
      expect(db.report(date, UsagePeriod.month).total, 40.03);
      expect(parse(db, data).total, 0);
    },
  );

  test(
    'Bambu history accepts explicit allocations without debiting a spool',
    () {
      db.importData(parse(db));
      final job = Job({
        'id': 202,
        'deviceId': 'test-device',
        'status': 2,
        'title': 'Same',
        'startTime': stamp,
      });
      final key = db.pastKey(job)!;
      expect(db.past[key], isNull);
      db.correctPast(key, {spool(30).uid: 17}, job: job, expected: db.sequence);
      expect(debits(db.past[key]), {spool(30).uid: 17});
      expect(spool(30).grams, 400);
      expect(db.bills, isEmpty);
      expect(db.report(date, UsagePeriod.month).total, 60.03);
      db.correctPast(key, {}, expected: db.sequence);
      expect(db.report(date, UsagePeriod.month).total, 43.03);
    },
  );

  testWidgets(
    'Edit one historical allocation without changing the balance on a small phone',
    (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      db.importData(parse(db));
      await tester.pumpWidget(
        ProviderScope(child: MaterialApp(home: PrintArchive(db))),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'Wydruk SP #11');
      await tester.pumpAndSettle();
      expect(find.text('15,03 g'), findsOneWidget);
      await tester.tap(find.text('Popraw przypisanie'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, '12,5');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Zapisz w historii'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('12,5 g'), findsOneWidget);
      expect(spool(4).grams, 0);
    },
  );
}
