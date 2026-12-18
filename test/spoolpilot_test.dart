import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:filament/inventory.dart';
import 'package:filament/main.dart';
import 'package:filament/monitor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

Map<String, dynamic> example({num grams = 97.3}) {
  final roll = {
    'id': 5,
    'brand': 'Bambu Lab',
    'material': 'PLA',
    'subtype': 'Basic',
    'color_name': '#FEC600',
    'hex': '#FEC600',
    'label_weight': 1000,
    'remaining_g': grams,
    'assigned_slots': [
      {'label': 'AMS A2'},
    ],
  };
  final other = {
    'brand': 'Test',
    'material': 'Test PLA',
    'color_name': 'Róża',
    'hex': '#F012CD',
  };
  return {
    'app_name': 'SpoolPilot',
    'version': '8.4.8',
    'backup_version': '8.3.0',
    'settings': {'low_spool_threshold_g': 100, 'secret': 'do-not-import'},
    'printer': {'access_code': 'do-not-import'},
    'cloud': {'token': 'do-not-import'},
    'spools': [
      roll,
      {'id': 9, ...other, 'label_weight': 750, 'weight_used': 123.75},
    ],
    'archived_spools': [
      {...roll, 'id': 7, 'remaining_g': 800, 'archived': true},
    ],
    'drying_logs': [
      {
        'id': 2,
        'spool_id': 7,
        'temp_c': 50,
        'duration_hours': 3.5,
        'dried_at': '2025-03-05 13:15:00',
        'notes': 'Archiwum',
      },
      {
        'id': 4,
        'spool_id': 5,
        'temp_c': 48,
        'duration_hours': 2,
        'dried_at': '2025-04-04 12:00:00',
      },
    ],
    'shopping_items': [
      {
        ...other,
        'id': 2,
        'qty': 2,
        'refill_qty': 1,
        'spool_qty': 1,
        'label_weight': 750,
        'bought': false,
      },
      {...roll, 'id': 3, 'bought': true},
    ],
    'shopping_suggestions': [roll],
    'catalog_colors': [
      {
        'manufacturer': 'Test',
        'material': 'Test PLA',
        'color_name': 'Róża',
        'hex_color': '#F012CD',
      },
    ],
    '_catalogColors': [{}],
    'prints': [
      {
        'id': 2,
        'title': 'Wydruk próbny',
        'status': 'completed',
        'thumbnail_url': 'do-not-import',
        'filament_grams': 900,
      },
    ],
    'spool_usage_logs': [
      {'id': 2, 'spool_id': 5, 'print_title': 'Test', 'grams_used': 35},
    ],
    'library': [
      {'id': 2, 'title': 'Model', 'file_path': 'do-not-import'},
    ],
    'maintenance_items': [
      {'id': 2, 'name': 'Smarowanie', 'interval_hours': 50},
    ],
  };
}

void main() {
  final catalog = Variant.catalog(File('assets/bambu.json').readAsStringSync());
  late Inventory stock;
  late Database database;
  setUp(() {
    database = sqlite3.openInMemory();
    stock = Inventory(database, catalog);
  });
  tearDown(() => stock.close());
  ImportPlan parse(Object value) => ImportPlan(
    stock,
    SpoolBackup.parse(
      Uint8List.fromList(utf8.encode('\ufeff${jsonEncode(value)}')),
      stock.catalog,
    ),
  );

  test(
    'Zakupy liczą tylko datowane zużycie spoza okresu rozliczeń Filament',
    () {
      final data = example();
      data['spool_usage_logs'] = [
        for (final day in [1, 13, 16, 19])
          {
            'id': day,
            'spool_id': 5,
            'grams_used': 61,
            'event_time': DateTime(2026, 12, day).toIso8601String(),
          },
        {'id': 55, 'spool_id': 5, 'grams_used': 1000},
      ];
      stock.importData(parse(data));
      final now = DateTime(2026, 12, 18);
      expect(stock.shoppingForecast(now).single.projected, 183);
      final state = stock.snapshot();
      state['bill:demo'] = {
        'start': DateTime(2026, 12, 15).millisecondsSinceEpoch,
        'time': DateTime(2026, 12, 16).millisecondsSinceEpoch,
        'status': 'manual',
        'materials': {'10402': 61},
        'used': <String, num>{},
      };
      stock.replaceShared(state);
      expect(stock.shoppingForecast(now).single.projected, 183);
      expect(stock.shoppingForecast(now).single.extra, 1);
    },
  );

  test('Podgląd jest bez zapisu, archiwalne szpule nie zmieniają zapasu', () {
    final p = parse(example());
    expect(stock.spools, isEmpty);
    expect(p.skipped, 0);
    expect(p.backup.bought, 1);
    expect(p.backup.extras.length, 1);
    expect(p.backup.matchedColors, 1);
    stock.importData(p);
    expect(stock.spools.length, 2);
    expect(stock.archived.length, 1);
    expect(stock.balances['10402']!.grams, 97.3);
    expect(stock.suggestions.single.minimum, 100);
    expect(
      stock.spools.values.firstWhere((s) => s.source == 5).location,
      'AMS A2',
    );
    expect(stock.spools.values.firstWhere((s) => s.source == 9).grams, 626.25);
    expect(stock.history.length, 2);
    expect(stock.history.last.spool, stock.archived.values.single.id);
    expect(stock.history.last.minutes, 210);
    expect(stock.shopping.single.quantity, 2);
    expect(stock.shopping.single.refills, 1);
    expect(stock.catalog.length, 343);
    expect(stock.archiveIndex.keys.toSet(), archiveLabels.keys.toSet());
    expect(stock.records('prints').single.title, 'Wydruk próbny');
    for (final table in [
      'product',
      'spool',
      'drying',
      'archive',
      'extra',
      'imported_order',
    ]) {
      expect(
        jsonEncode(
          database
              .select('SELECT * FROM $table')
              .map((r) => Map.of(r))
              .toList(),
        ),
        isNot(contains('do-not-import')),
      );
    }
    stock.setQuantity(stock.shopping.single.item.code, 0);
    expect(parse(example()).total, 0);
    expect(stock.shopping, isEmpty);
  });

  test(
    'Powtórne wczytanie i opcjonalna aktualizacja nie ruszają lokalnych szpul',
    () {
      stock.saveSpool(
        '10402',
        capacity: 1000,
        grams: 205,
        location: 'A',
        minimum: 200,
      );
      stock.importData(parse(example()));
      final same = parse(example());
      expect(same.total, 0);
      expect(same.updates, isEmpty);
      final changed = parse(example(grams: 51.5));
      expect(changed.updates.length, 1);
      stock.importData(changed);
      expect(stock.balances['10402']!.grams, 302.3);
      stock.importData(changed, updateSpools: true);
      expect(stock.balances['10402']!.grams, 256.5);
      expect(stock.balances['10402']!.minimum, 200);
      expect(stock.spools[1]!.grams, 205);
      expect(stock.shopping.single.quantity, 2);
      expect(stock.history.length, 2);
    },
  );

  test('Wadliwy plik, błędna masa i osierocony wpis suszenia', () {
    expect(
      () => parse({'app_name': 'Inny', 'spools': []}),
      throwsFormatException,
    );
    expect(() => parse({}), throwsFormatException);
    expect(
      () => SpoolBackup.parse(Uint8List(3), catalog),
      throwsFormatException,
    );
    final p = parse(example(grams: -15));
    expect(p.skipped, 2);
    expect(p.logs.length, 1);
    stock.importData(p);
    expect(stock.spools.length, 1);
    expect(stock.history.length, 1);
  });

  test('Błąd zapisu wycofuje całą transakcję', () {
    final p = parse(example());
    database.execute(
      "CREATE TRIGGER broken BEFORE INSERT ON archive BEGIN SELECT RAISE(ABORT,'Test'); END",
    );
    expect(() => stock.importData(p), throwsA(isA<SqliteException>()));
    for (final table in [
      'product',
      'spool',
      'drying',
      'archive',
      'extra',
      'imported_order',
    ]) {
      expect(database.select('SELECT * FROM $table'), isEmpty);
    }
    expect(stock.catalog.length, 342);
  });

  test('Dodatkowe kolory i identyfikatory są odtwarzane z pliku SQLite', () {
    final dir = Directory.systemTemp.createTempSync('backup-test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/test.db';
    final a = Inventory(sqlite3.open(path), catalog);
    a.importData(parse(example()));
    a.close();
    final b = Inventory(sqlite3.open(path), catalog);
    addTearDown(b.close);
    expect(b.catalog.length, 343);
    expect(b.shopping.single.item.brand, 'Test');
    expect(b.history.length, 2);
    expect(b.archived.length, 1);
    expect(b.importedOrders, {2});
    expect(b.importedDryings, {2, 4});
    expect(b.records('library').length, 1);
  });

  testWidgets('Import z podglądem, anulowaniem i archiwum', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          monitorProvider.overrideWith(
            (ref) => Monitor()..initializing = false,
          ),
          inventoryProvider(false).overrideWith((_) async => stock),
          backupReaderProvider.overrideWithValue(
            (_) async => parse(example()).backup,
          ),
        ],
        child: const Filament(),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(String name) async {
      final f = find.text(name).first;
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    await tap('Otwórz magazyn bez logowania');
    await tap('Import');
    await tap('Wybierz plik JSON');
    expect(find.text('Podgląd importu'), findsOneWidget);
    expect(stock.spools, isEmpty);
    await tap('Anuluj');
    expect(stock.spools, isEmpty);
    await tap('Wybierz plik JSON');
    await tap('Importuj');
    expect(stock.spools.length, 2);
    await tap('Import');
    await tap('Wydruki');
    expect(find.text('Wydruk próbny'), findsOneWidget);
  });
}
