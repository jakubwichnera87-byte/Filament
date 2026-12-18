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
      if (Platform.environment.containsKey('CAPTURE')) {
        await tester.runAsync(() async {
          final image =
              await (boundary.currentContext!.findRenderObject()
                      as RenderRepaintBoundary)
                  .toImage(pixelRatio: 1.5);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File(
            'build/panel-${size.width.toInt()}.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
      final more = find.text('Pokaż wszystkie zmiany');
      await tester.ensureVisible(more);
      await tester.pumpAndSettle();
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(find.text('Kolejność filamentów'), findsOneWidget);
      await tester.tapAt(const Offset(20, 25));
      await tester.pumpAndSettle();
      for (int i = 1; i < menu.length; i++) {
        await tester.tap(find.byIcon(icons[i]).last);
        await tester.pumpAndSettle();
        expect(find.text(menu[i]), findsWidgets);
        expect(tester.takeException(), isNull);
      }
      await tester.tap(find.text('Zakończ demo').last);
      await tester.pumpAndSettle();
      expect(find.text('Zaloguj się'), findsOneWidget);
    });
  }
}
