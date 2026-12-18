import 'dart:io';
import 'dart:ui' as ui;
import 'package:filament/main.dart';
import 'package:filament/monitor.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final fonts = FontLoader('Open Sans');
    for (final style in ['Regular', 'Semibold', 'Bold']) {
      fonts.addFont(rootBundle.load('fonts/OpenSans-$style.ttf'));
    }
    await fonts.load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });
  for (final size in [
    const Size(360, 780),
    const Size(412, 900),
    const Size(1280, 860),
  ]) {
    testWidgets('Panel i nawigacja ${size.width}', (tester) async {
      // Cached Futures cannot be shared across the tests' fake clocks.
      rootBundle.evict('assets/bambu.json');
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final monitor = Monitor()..initializing = false;
      final boundary = GlobalKey();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [monitorProvider.overrideWith((ref) => monitor)],
          child: RepaintBoundary(key: boundary, child: const Filament()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Zaloguj się'), findsOneWidget);
      await tester.tap(find.text('Zobacz wersję demo'));
      await tester.pumpAndSettle();
      expect(find.text('62%'), findsOneWidget);
      expect(find.text('Zmiany kolorów'), findsOneWidget);
      expect(tester.takeException(), isNull);
      Future<void> capture(String name) async {
        if (!Platform.environment.containsKey('CAPTURE')) return;
        await tester.runAsync(() async {
          final image =
              await (boundary.currentContext!.findRenderObject()
                      as RenderRepaintBoundary)
                  .toImage(pixelRatio: 1.5);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File(
            'build/$name-${size.width.toInt()}.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }

      final live = find.byType(ActiveSpoolPanel);
      expect(live, findsOneWidget);
      expect(
        tester.getTopLeft(live).dy,
        greaterThan(
          tester.getBottomLeft(find.byType(LinearProgressIndicator).first).dy,
        ),
      );
      expect(find.textContaining('Szpula #6  •  Bambu Green'), findsOneWidget);
      expect(find.text('Na starcie'), findsOneWidget);
      expect(find.text('Po wydruku'), findsOneWidget);
      expect(find.text('≈ 635 g'), findsOneWidget);
      expect(find.text('Zmiana koloru za ok. 9 min'), findsOneWidget);
      await capture('panel');
      final more = find.text('Pokaż wszystkie zmiany');
      await tester.ensureVisible(more);
      await tester.pumpAndSettle();
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(find.text('Kolejność filamentów'), findsOneWidget);
      await tester.tapAt(const Offset(20, 25));
      await tester.pumpAndSettle();
      final forecast = find.text('Zapas na wydruk');
      await tester.ensureVisible(forecast);
      await tester.pumpAndSettle();
      expect(find.text('Brakuje 25 g'), findsNWidgets(2));
      await capture('forecast');
      for (int i = 1; i < menu.length; i++) {
        await tester.tap(find.byIcon(icons[i]).last);
        await tester.pumpAndSettle();
        expect(find.text(menu[i]), findsWidgets);
        if (menu[i] == 'AMS Lite') {
          final entry = find.text('Przypisania szpul');
          await tester.ensureVisible(entry);
          await tester.pumpAndSettle();
          await capture('slots');
          final spool = find.text('#6  Bambu Green');
          await tester.ensureVisible(spool);
          await tester.pumpAndSettle();
          await tester.tap(spool);
          await tester.pumpAndSettle();
          expect(find.text('Szpula • A1'), findsOneWidget);
          await tester.tapAt(const Offset(10, 10));
          await tester.pumpAndSettle();
        }
        if (menu[i] == 'Statystyki') {
          final chart = find.text('Zużycie filamentu');
          await tester.ensureVisible(chart);
          await tester.pumpAndSettle();
          expect(find.text('W tym płukanie'), findsOneWidget);
          expect(find.text('Nieudane wydruki'), findsOneWidget);
          await capture('usage');
          await tester.ensureVisible(find.text('Rok'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Rok'));
          await tester.pumpAndSettle();
          await tester.ensureVisible(chart);
          await tester.pumpAndSettle();
          await capture('annual');
          await tester.ensureVisible(find.text('Ranking kolorów'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Masa'));
          await tester.pumpAndSettle();
          await capture('ranking');
        }
        if (menu[i] == 'Magazyn') {
          expect(find.text('Dodaj szpulę'), findsOneWidget);
          await capture('stock');
          for (final entry in {
            'Katalog': 'catalog',
            'Suszenie': 'drying',
            'Zakupy': 'shopping',
          }.entries) {
            await tester.tap(find.text(entry.key).first);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            await capture(entry.value);
          }
        }
        expect(tester.takeException(), isNull);
      }
      await tester.tap(find.text('Zakończ demo').last);
      await tester.pumpAndSettle();
      expect(find.text('Zaloguj się'), findsOneWidget);
    });
  }
}
