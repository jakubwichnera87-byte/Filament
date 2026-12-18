import 'dart:io';
import 'package:filament/main.dart';
import 'package:filament/inventory.dart';
import 'package:filament/monitor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  testWidgets('Bez logowania od pustego magazynu do suszenia i dostawy', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final stock = Inventory(
      sqlite3.openInMemory(),
      Variant.catalog(File('assets/bambu.json').readAsStringSync()),
    );
    addTearDown(stock.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          monitorProvider.overrideWith(
            (ref) => Monitor()..initializing = false,
          ),
          inventoryProvider(false).overrideWith((_) async => stock),
        ],
        child: const Filament(),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(String name, {bool last = false}) async {
      final button = last ? find.text(name).last : find.text(name).first;
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    Future<void> fill(String name, String value) async {
      final f = find.byKey(ValueKey(name));
      await tester.ensureVisible(f);
      await tester.enterText(f, value);
      await tester.pumpAndSettle();
    }

    await tap('Otwórz magazyn bez logowania');
    await tap('Dodaj szpulę');
    await tester.enterText(find.byType(TextField), '10900');
    await tester.pumpAndSettle();
    expect(find.text('Arctic Whisper'), findsOneWidget);
    await tap('Szpula');
    await fill('grams', '1001');
    await tap('Zapisz');
    expect(stock.spools, isEmpty);
    expect(find.text('Masa przekracza pojemność szpuli'), findsOneWidget);
    await fill('grams', '100');
    await fill('price', '71,90');
    await tap('Zapisz');
    expect(stock.spools.values.single.grams, 100);
    await tap('Szpule');
    await tap('Suszenie', last: true);
    await fill('temperature', '50');
    await fill('hours', '3');
    await fill('minutes', '15');
    await fill('before', '65');
    await fill('after', '22');
    await fill('days', '5');
    await tap('Zapisz');
    expect(stock.history.single.minutes, 195);
    expect(stock.price('10900'), 7190);
    expect(stock.climates.values.single['before'], 65);
    await tap('Suszenie');
    expect(find.text('3 h 15 min'), findsOneWidget);
    await tap('Zakupy');
    await tap('Dodaj 1 × 1000 g');
    expect(stock.shopping.single.quantity, 1);
    await tap('Kupione');
    await tap('Przyjmij');
    expect(stock.shopping, isEmpty);
    expect(stock.spools.length, 2);
    expect(stock.balances['10900']!.grams, 1100);
    expect(stock.suggestions, isEmpty);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('Zaloguj się'), findsOneWidget);
  });
}
