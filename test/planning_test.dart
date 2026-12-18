import 'dart:convert';
import 'dart:io';
import 'package:filament/alerts.dart';
import 'package:filament/gcode.dart';
import 'package:filament/inventory.dart';
import 'package:filament/main.dart';
import 'package:filament/model.dart';
import 'package:filament/monitor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  final catalog = Variant.catalog(File('assets/bambu.json').readAsStringSync());
  const printer = 'device';
  late Inventory stock;
  late Monitor m;
  late PrinterState p;
  final now = DateTime(2026, 12, 18, 14);
  Future<ColorTimeline> parse(String text) => GCodeAnalyzer.parse(
    Stream.fromIterable(const LineSplitter().convert(text)),
  );
  void add(Inventory db, int grams, {int? id, int price = 8000}) =>
      db.saveSpool(
        '10101',
        id: id,
        grams: grams,
        capacity: 1000,
        location: 'A',
        minimum: 100,
        priceGrosz: price,
      );
  setUp(() {
    stock = Inventory(sqlite3.openInMemory(), catalog);
    m = Monitor()
      ..online = true
      ..last = DateTime.now()
      ..selected = Printer(printer, 'mini', 'A1', true)
      ..stock = stock;
    p = m.live;
    p.update({
      'task_id': 33,
      'gcode_state': 'RUNNING',
      'mc_percent': 50,
      'mc_remaining_time': 20,
      'ams_mapping': [0, 1],
      'ams': {
        'tray_now': '0',
        'ams': [
          {
            'id': '0',
            'tray': [
              for (int i = 0; i < 2; i++)
                {'id': i, 'tray_color': '000000FF', 'tray_type': 'PLA'},
            ],
          },
        ],
      },
    });
    add(stock, 200);
    add(stock, 100);
    for (int i = 0; i < 2; i++) {
      stock.assign(printer, p.slot(i), stock.spools[i + 1]);
    }
  });
  tearDown(() {
    m.dispose();
    stock.close();
  });
  test(
    'Proportional extrusion at M73, repeated tool, recovery and cache',
    () async {
      final t = await parse(
        '; filament used [g] = 100,10\nM83\nT0\nG1 E30\nG1 E-3\nG1 E3\nM73 P50\nG1 E20\nT1\nG1 E10\nM73 P75\nT0\nG1 E50',
      );
      for (final plan in [t, ColorTimeline.read(t.save())]) {
        final r = stock.activeSpool(printer, p, null, plan)!;
        expect(r.now, 170);
        expect(r.after, 100);
        expect(plan.parts.first.feed, 50);
        expect(plan.eta(p, 1), isPositive);
        expect(stock.spools[1]!.grams, 200);
      }
      p.update({
        'ams': {'tray_now': 1},
        'mc_percent': 70,
      });
      expect(stock.activeSpool(printer, p, null, t)!.spool.id, 2);
      p.update({
        'ams': {'tray_now': 255},
      });
      expect(stock.activeSpool(printer, p, null, t), isNull);
    },
  );
  test(
    'Absolute moves, G92, no fake ETA during pause, no duplicate debit',
    () async {
      final t = await parse(
        '; total filament weight [g] : 250\nT0\nM82\nG92 E0\nG1 X1 E20\nG1 E18\nG1 E20\nM73 P50\nG92 E0\nG1 E80',
      );
      expect(t.parts.single.feed, 100);
      expect(stock.activeSpool(printer, p, null, t)!.now, 150);
      expect(stock.activeSpool(printer, p, null, t)!.after, -50);
      expect(t.nextSwitch(p, Mapping(p, null)), isNull);
      p.update({'gcode_state': 'PAUSE'});
      expect(t.eta(p, 0), isNull);
      p.update({'task_id': 34});
      expect(p.active, isNull);
    },
  );
  test(
    'External spool, missing mapping, progress fallback and changing stock',
    () async {
      final t = await parse('; filament used [g] = 40\nT0');
      p.update({
        'ams': {'tray_now': 254},
        'ams_mapping': [],
      });
      stock.assign(printer, p.external, stock.spools[1]);
      expect(stock.activeSpool(printer, p, null, t)!.now, 180);
      final task = Job({'id': 33, 'deviceId': printer});
      stock.observe(printer, p, task, t);
      add(stock, 190, id: 1);
      expect(stock.activeSpool(printer, p, task, t)!.now, isNull);
      expect(stock.activeSpool(printer, p, null, null)!.after, isNull);
    },
  );
  test(
    'Alerts use device preferences, deduplicate and widgets exclude credentials',
    () async {
      m.timeline = ColorTimeline(
        [Segment(0, 1, 0, ''), Segment(1, 2, .6, '')],
        true,
        3,
        1,
        {0: 220, 1: 10},
      );
      final alerts = AlertTracker();
      stock.remember('alerts', {'color': true, 'low': true, 'done': true});
      final list = alerts.collect(m, stock, now);
      expect(
        list.map((v) => v.title),
        containsAll(['Zmiana koloru', 'Brak filamentu na wydruk']),
      );
      expect(alerts.collect(m, stock, now), isEmpty);
      final snapshot = alerts.snapshot(m, stock);
      expect(snapshot['next'], contains('A2'));
      expect(snapshot['spool'], contains('#1'));
      expect(snapshot['after'], contains('Zabraknie'));
      expect(snapshot.toString(), isNot(contains(printer)));
      p.update({
        'ams': {'tray_now': 1},
        'layer_num': 2,
        'mc_percent': 68,
      });
      expect(alerts.collect(m, stock, now).single.body, contains('A2'));
      p.update({'gcode_state': 'FINISH'});
      expect(alerts.collect(m, stock, now).single.title, 'Zakończenie wydruku');
      expect(alerts.collect(m, stock, now), isEmpty);
      m.selected = null;
      expect(alerts.snapshot(m, stock), isEmpty);
    },
  );
  test('Humidity, per-variant profile, reminder and wireless sync', () {
    stock.dry(
      1,
      start: now.subtract(const Duration(days: 5)),
      temperature: 45,
      minutes: 120,
      humidity: 60,
      afterHumidity: 25,
      reminderDays: 3,
      note: '',
      saveProfile: true,
    );
    stock.remember('alerts', {'dry': true});
    final alerts = AlertTracker();
    expect(
      alerts.collect(m, stock, now).single.title,
      'Przypomnienia o suszeniu',
    );
    expect(alerts.collect(m, stock, now), isEmpty);
    final peer = Inventory(sqlite3.openInMemory(), catalog);
    addTearDown(peer.close);
    peer.replaceShared(stock.snapshot());
    expect(peer.profiles['10101']!['minutes'], 120);
    expect(peer.climates[peer.history.single.uid]!['after'], 25);
    expect(
      peer.reminder(peer.history.single),
      now.subtract(const Duration(days: 2, hours: -2)),
    );
    expect(peer.local('alerts'), isNull);
    peer.removeDrying(peer.history.single.id);
    expect(peer.climates, isEmpty);
    expect(peer.profiles, isNotEmpty);
  });
  test(
    'Costs keep the booking price and monthly demand excludes reversed usage',
    () async {
      expect(parsePrice('79,99'), 7999);
      expect(parsePrice('-1'), isNull);
      stock.powerRate(150, 120);
      final start = now.subtract(const Duration(hours: 2));
      final job = Job({
        'id': 33,
        'deviceId': printer,
        'status': 2,
        'startTime': start.toIso8601String(),
        'endTime': now.toIso8601String(),
      });
      final t = await parse('; filament used [g] = 180\nT0');
      stock.observe(printer, p, job, t);
      stock.finish(printer, job);
      expect(stock.billCost(stock.bills.values.single), (
        material: 1440,
        power: 36,
      ));
      add(stock, 20, id: 1, price: 9000);
      expect(stock.billCost(stock.bills.values.single).material, 1440);
      expect(stock.shoppingForecast(now).single.projected, 180);
      expect(stock.shoppingForecast(now).single.extra, 1);
      stock.setQuantity('10101', 1);
      expect(stock.shoppingForecast(now).single.extra, 0);
      expect(
        stock.shoppingForecast(now.add(const Duration(days: 31))),
        isEmpty,
      );
      stock.correct(stock.bills.keys.single, {});
      expect(stock.shoppingForecast(now), isEmpty);
    },
  );
}
