import 'dart:io';
import 'package:filament/inventory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  final catalog = Variant.catalog(File('assets/bambu.json').readAsStringSync());
  late Inventory stock;

  setUp(() => stock = Inventory(sqlite3.openInMemory(), catalog));
  tearDown(() => stock.close());
  void spool(
    String code,
    int grams, {
    int minimum = 150,
    int capacity = 1000,
    int? id,
  }) => stock.saveSpool(
    code,
    id: id,
    capacity: capacity,
    grams: grams,
    location: 'A',
    minimum: minimum,
  );

  test('Katalog ma wszystkie serie, warianty i próbki RGBA', () {
    expect(catalog.length, 342);
    expect(catalog.values.map((v) => v.series).toSet().length, 48);
    expect(catalog.values.where((v) => v.colors.length > 1).length, 20);
    expect(catalog['32101']!.colors.single, '#00000000');
    expect(catalog['10101']!.matches('czarny PLA'), isTrue);
    expect(catalog['10100']!.matches('biały 10100 GFA00'), isTrue);
    expect(catalog['10900']!.matches('wielokolorowy'), isTrue);
    expect(catalog['33102']!.matches('czarny PLA'), isFalse);
  });

  test('Braki tylko dla śledzonych kodów, także gdy jest 0 g', () {
    expect(stock.suggestions, isEmpty);
    spool('10101', 0, minimum: 0);
    spool('33102', 950); // Inny materiał o tej samej nazwie koloru
    spool('10100', 600); // Ten sam materiał, inny kolor
    expect(stock.suggestions.single.item.code, '10101');
    stock.removeSpool(1);
    expect(stock.suggestions, isEmpty);
    expect(stock.spools.length, 2);
  });

  test('Próg uwzględnia wszystkie szpule. Zakup znika po uzupełnieniu.', () {
    spool('10101', 75);
    spool('10101', 75);
    expect(stock.suggestions.single.grams, 150);
    final list = stock.suggestions;
    stock.addSuggestions(list);
    stock.addSuggestions(list);
    expect(stock.shopping.single.quantity, 1);
    expect(stock.suggestions, isEmpty);
    spool('10101', 76, id: 2);
    expect(stock.shopping, isEmpty);
    expect(stock.suggestions, isEmpty);
    spool('10101', 0, id: 1);
    expect(stock.shopping, isEmpty);
    expect(stock.suggestions.single.grams, 76);
  });

  test('Wielkość zamówienia i ręczne minimum pozostają spójne', () {
    spool('10501', 100, minimum: 1100, capacity: 500);
    expect(stock.suggestions.single.needed, 3);
    stock.setQuantity('10501', 1);
    stock.addSuggestions(stock.suggestions);
    expect(stock.shopping.single.quantity, 3);
    spool('10501', 500, minimum: 1100, capacity: 500);
    expect(stock.shopping.single.quantity, 2);
    spool('10501', 1000, minimum: 1100);
    expect(stock.shopping.single.quantity, 1);
    expect(stock.shopping.single.automatic, isFalse);
    stock.setQuantity('10501', 0);
    expect(stock.shopping, isEmpty);
  });

  test('Kupione tworzy odrębne pełne szpule i usuwa tylko tę pozycję', () {
    stock.setQuantity('10101', 2, pack: 750);
    stock.setQuantity('10900', 1);
    expect(stock.shoppingText, contains('2 × 750 g • PLA Basic Black (10101)'));
    expect(
      () => stock.receive('10101', capacity: 0, location: 'B'),
      throwsA(isA<SqliteException>()),
    );
    expect(stock.shopping.length, 2);
    expect(stock.spools, isEmpty);
    stock.receive('10101', capacity: 750, location: ' B ');
    expect(stock.spools.length, 2);
    expect(
      stock.spools.values.every((s) => s.grams == 750 && s.location == 'B'),
      isTrue,
    );
    expect(stock.balances['10101']!.grams, 1500);
    expect(stock.shopping.single.item.code, '10900');
    expect(
      () => stock.receive('10101', capacity: 750, location: 'B'),
      throwsStateError,
    );
    expect(stock.spools.length, 2);
  });

  test('Walidacja masy i nieznanego kodu bez częściowego zapisu', () {
    spool('10101', 70);
    expect(() => spool('10101', 1001, id: 1), throwsA(isA<SqliteException>()));
    expect(() => spool('10101', -1, id: 1), throwsA(isA<SqliteException>()));
    expect(() => spool('XXXXX', 700), throwsArgumentError);
    expect(stock.spools.values.single.grams, 70);
  });

  test('Suszenie przypisane do fizycznej szpuli, edycja i usuwanie', () {
    spool('10101', 50);
    spool('10101', 75);
    void dry(int spool, int day, {int? id}) => stock.dry(
      spool,
      id: id,
      start: DateTime(2025, 5, day, 14, 30),
      temperature: 48,
      minutes: 270,
      note: 'Test $day',
    );
    dry(1, 2);
    dry(2, 3);
    dry(1, 1);
    expect(stock.latest[1]!.note, 'Test 2');
    dry(1, 4, id: 3);
    expect(stock.latest[1]!.note, 'Test 4');
    expect(stock.history.length, 3);
    stock.removeDrying(3);
    expect(stock.latest[1]!.note, 'Test 2');
    stock.removeSpool(1);
    expect(stock.history.single.spool, 2);
    expect(stock.history.single.minutes, 270);
    expect(stock.latest.containsKey(1), isFalse);
    expect(() => dry(1, 3), throwsA(isA<SqliteException>()));
  });

  test('Po ponownym otwarciu pliku wracają masa, historia i zakupy', () {
    final dir = Directory.systemTemp.createTempSync('stock-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final filename = '${dir.path}/magazyn.db';
    final first = Inventory(sqlite3.open(filename), catalog);
    first.saveSpool(
      '10101',
      capacity: 500,
      grams: 172,
      minimum: 200,
      location: 'Półka',
    );
    first.dry(
      1,
      start: DateTime(2025, 8, 2, 11),
      temperature: 50,
      minutes: 240,
      note: 'test',
    );
    first.addSuggestions(first.suggestions);
    first.setQuantity('10900', 2);
    first.close();
    final second = Inventory(sqlite3.open(filename), catalog);
    addTearDown(second.close);
    expect(second.spools[1]!.grams, 172);
    expect(second.history.single.start, DateTime(2025, 8, 2, 11));
    expect(second.balances['10101']!.minimum, 200);
    expect(second.balances['10101']!.automatic, isTrue);
    expect(second.balances['10900']!.quantity, 2);
    expect(second.shopping.length, 2);
    expect(second.suggestions, isEmpty);
  });
}
