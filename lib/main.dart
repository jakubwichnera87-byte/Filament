import 'dart:math' as math;
import 'dart:isolate';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:qr/qr.dart';
import 'lan.dart';
import 'alerts.dart';
import 'backup_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'inventory.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'cloud.dart';
import 'model.dart';
import 'monitor.dart';
import 'gcode.dart';
import 'updates.dart';
import 'version.dart';

part 'dashboard.dart';
part 'history.dart';
part 'stock_page.dart';
part 'stock_forms.dart';
part 'import_page.dart';
part 'print_archive.dart';
part 'link_page.dart';
part 'usage_page.dart';
part 'planning_ui.dart';
part 'update_ui.dart';

const bg = Color(0xff0c1012),
    surface = Color(0xff151b1e),
    raised = Color(0xff1e272b),
    edge = Color(0xff293338);
const ink = Color(0xfff0f6f5),
    muted = Color(0xffa0afb4),
    lime = Color(0xff63e9a1),
    amber = Color(0xffffb578);
TextStyle font(
  double size, [
  Color color = ink,
  FontWeight weight = FontWeight.w500,
]) => TextStyle(
  fontFamily: 'Open Sans',
  fontSize: size,
  color: color,
  fontWeight: weight,
  letterSpacing: size >= 24 ? -0.8 : 0,
);
Text txt(
  String s, [
  double size = 14,
  Color color = ink,
  FontWeight weight = FontWeight.w500,
]) => Text(s, style: font(size, color, weight));
Widget gap([double n = 14]) => SizedBox(height: n, width: n);
Widget dim(String s) => txt(s, 13, muted, FontWeight.w400);
Widget heading(String s) => txt(s, 18, ink, FontWeight.w700);
Color pigment(String color) => hex(color).isEmpty
    ? const Color(0xff516065)
    : Color(0xff000000 | int.parse(hex(color), radix: 16));
Widget panel(Widget child, {double padding = 20, Color fill = surface}) =>
    Container(
      width: double.infinity,
      padding: EdgeInsets.all(padding),
      decoration: BoxDecoration(
        color: fill,
        border: Border.all(color: edge),
        borderRadius: BorderRadius.circular(20),
      ),
      child: child,
    );
Widget badge(String text, [Color color = lime]) => Container(
  decoration: BoxDecoration(
    color: color.withValues(alpha: .095),
    borderRadius: BorderRadius.circular(20),
  ),
  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
  child: Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(Icons.circle, size: 7, color: color),
      gap(7),
      Flexible(child: txt(text, 12, color, FontWeight.w600)),
    ],
  ),
);
Widget notice(String text) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 10),
  child: Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Icon(Icons.info_outline, color: amber, size: 19),
      gap(10),
      Expanded(child: txt(text, 13, amber)),
    ],
  ),
);
Widget stack(List<Widget> children, {double distance = 16}) => Column(
  crossAxisAlignment: CrossAxisAlignment.start,
  mainAxisSize: MainAxisSize.min,
  spacing: distance,
  children: children,
);

void main() {
  runApp(const ProviderScope(child: Filament()));
}

class Filament extends StatelessWidget {
  const Filament({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Filament',
    debugShowCheckedModeBanner: false,
    locale: const Locale('pl'),
    supportedLocales: const [Locale('pl')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: ThemeData(
      fontFamily: "Open Sans",
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: bg,
      colorScheme: const ColorScheme.dark(
        primary: lime,
        onPrimary: bg,
        surface: surface,
        onSurface: ink,
        outline: edge,
      ),
      dividerColor: edge,
      dividerTheme: const DividerThemeData(color: edge),
      splashFactory: InkRipple.splashFactory,
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 51),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(13),
          ),
          textStyle: font(15, bg, FontWeight.bold),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: bg,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(13),
          borderSide: const BorderSide(color: edge),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(13),
          borderSide: const BorderSide(color: edge),
        ),
        labelStyle: font(14, muted),
      ),
    ),
    home: const Root(),
  );
}

class Root extends ConsumerStatefulWidget {
  const Root({super.key});
  @override
  ConsumerState<Root> createState() => _RootState();
}

class _RootState extends ConsumerState<Root> with WidgetsBindingObserver {
  final tracker = AlertTracker();
  late final Monitor source;
  Timer? alertTimer, updateTimer;
  void checkUpdates() {
    final db = source.stock;
    if (mounted && _canUpdate && db != null && !source.demo) {
      unawaited(ref.read(updaterProvider(db)).wake());
    }
  }

  Future<void> cleanCache() async {
    try {
      await cleanUpdates(await _updateDirectory());
    } catch (_) {
      /* A temporary cache failure should never block startup. */
    }
  }

  void publish() {
    final db = source.stock;
    if (!mounted ||
        db == null ||
        source.initializing ||
        source.demo ||
        (!Platform.isAndroid && !Platform.isWindows)) {
      return;
    }
    unawaited(tracker.update(source, db));
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    source = ref.read(monitorProvider);
    if (Platform.isAndroid || Platform.isWindows) {
      source.addListener(publish);
      unawaited(cleanCache());
      updateTimer = Timer.periodic(
        const Duration(hours: 1),
        (_) => checkUpdates(),
      );
      alertTimer = Timer.periodic(const Duration(minutes: 1), (_) => publish());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    updateTimer?.cancel();
    alertTimer?.cancel();
    source.removeListener(publish);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final m = ref.read(monitorProvider);
    if (state != AppLifecycleState.resumed || m.demo) return;
    checkUpdates();
    final db = m.stock;
    if (db != null) unawaited(ref.read(linkProvider(db)).wake());
    if (m.selected != null) {
      if (!m.fresh) m.reconnect();
      m.sync();
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = ref.watch(monitorProvider);
    final inventory = ref.watch(inventoryProvider(m.demo)).asData?.value;
    if (inventory != null) {
      if (!m.demo) {
        ref.watch(linkProvider(inventory).select((c) => c.preview != null));
      }
      ref.watch(stockEvents(inventory));
      ref.listen(stockEvents(inventory), (_, _) => Future.microtask(publish));
      if (m.stock != inventory) {
        m.stock = inventory;
        Future.microtask(checkUpdates);
        Future.microtask(m.account);
        Future.microtask(publish);
      }
    } else {
      m.stock = null;
    }
    if (m.initializing) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (!m.logged || m.selected == null) return Access(m);
    return Home(m, key: ValueKey(m.selected!.serial));
  }
}

class Brand extends StatelessWidget {
  const Brand({super.key});
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: lime,
          borderRadius: BorderRadius.circular(12),
        ),
        child: const Icon(Icons.layers_rounded, size: 29, color: bg),
      ),
      gap(11),
      txt('Filament', 23, ink, FontWeight.w800),
    ],
  );
}

class Access extends StatefulWidget {
  final Monitor m;
  const Access(this.m, {super.key});
  @override
  State<Access> createState() => _AccessState();
}

class _AccessState extends State<Access> {
  final email = TextEditingController(), secret = TextEditingController();
  bool show = false;
  String validation = '';
  @override
  void dispose() {
    email.dispose();
    secret.dispose();
    super.dispose();
  }

  void submit() {
    final m = widget.m;
    if (m.busy) return;
    final code = m.challenge != null;
    final value = secret.text;
    if (value.isEmpty || !code && !email.text.contains('@')) {
      setState(
        () => validation = code ? 'Wpisz kod.' : 'Podaj adres e-mail i hasło.',
      );
      return;
    }
    setState(() {
      validation = '';
      show = false;
    });
    secret.clear();
    m.authenticate(email.text.trim(), value);
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.m;
    final code = m.challenge != null;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(18),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: stack([
                const Center(child: Brand()),
                gap(6),
                panel(
                  stack([
                    txt(
                      m.logged
                          ? 'Wybierz drukarkę'
                          : code
                          ? 'Potwierdź logowanie'
                          : 'Połącz z Bambu Cloud',
                      24,
                      ink,
                      FontWeight.bold,
                    ),
                    if (m.logged) ...[
                      dim(m.cloud.email),
                      if (m.printers.isEmpty && !m.busy)
                        dim(
                          'Brak dostępnych drukarek. Sprawdź, czy A1 mini jest przypisana do konta w Bambu Handy.',
                        ),
                      for (final p in m.printers)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(
                            Icons.print_outlined,
                            color: lime,
                          ),
                          title: Text(p.name),
                          subtitle: Text(
                            '${p.model}  •  ${p.online ? 'Online' : 'Offline'}',
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => m.guard(() => m.select(p)),
                        ),
                      TextButton.icon(
                        onPressed: m.busy
                            ? null
                            : () => m.guard(m.fetchPrinters),
                        icon: const Icon(Icons.refresh),
                        label: const Text('Odśwież listę'),
                      ),
                      TextButton(
                        onPressed: m.logout,
                        child: const Text('Wyloguj się'),
                      ),
                    ] else ...[
                      dim(
                        code
                            ? m.challenge == Challenge.email
                                  ? 'Wpisz kod przesłany na ${m.cloud.email}.'
                                  : 'Wpisz kod z aplikacji uwierzytelniającej.'
                            : 'Zaloguj się na konto używane w Bambu Handy. Połączenie działa przy wyłączonym LAN Only.',
                      ),
                      if (!code)
                        TextField(
                          controller: email,
                          enabled: !m.busy,
                          keyboardType: TextInputType.emailAddress,
                          autocorrect: false,
                          textInputAction: TextInputAction.next,
                          decoration: const InputDecoration(
                            labelText: 'E-mail',
                            prefixIcon: Icon(Icons.alternate_email),
                          ),
                        ),
                      TextField(
                        key: ValueKey(code),
                        controller: secret,
                        enabled: !m.busy,
                        obscureText: !code && !show,
                        enableSuggestions: false,
                        autocorrect: false,
                        keyboardType: code
                            ? TextInputType.number
                            : TextInputType.visiblePassword,
                        onSubmitted: (_) => submit(),
                        decoration: InputDecoration(
                          labelText: code ? 'Kod weryfikacyjny' : 'Hasło',
                          prefixIcon: const Icon(Icons.lock_outline),
                          suffixIcon: code
                              ? null
                              : IconButton(
                                  tooltip: show ? 'Ukryj hasło' : 'Pokaż hasło',
                                  onPressed: () => setState(() => show = !show),
                                  icon: Icon(
                                    show
                                        ? Icons.visibility_off_outlined
                                        : Icons.visibility_outlined,
                                  ),
                                ),
                        ),
                      ),
                      if (validation.isNotEmpty) notice(validation),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: m.busy ? null : submit,
                          child: txt(
                            code ? 'Potwierdź kod' : 'Zaloguj się',
                            15,
                            bg,
                            FontWeight.bold,
                          ),
                        ),
                      ),
                      if (code)
                        Wrap(
                          children: [
                            TextButton(
                              onPressed: m.busy
                                  ? null
                                  : () {
                                      secret.clear();
                                      m.cancelChallenge();
                                    },
                              child: const Text('Wróć'),
                            ),
                            if (m.challenge == Challenge.email)
                              TextButton(
                                onPressed: m.busy
                                    ? null
                                    : () => m.guard(m.cloud.resend),
                                child: const Text('Wyślij kod ponownie'),
                              ),
                          ],
                        ),
                      if (!code)
                        Center(
                          child: TextButton.icon(
                            onPressed: m.busy ? null : m.showcase,
                            icon: const Icon(Icons.play_circle_outline),
                            label: const Text('Zobacz wersję demo'),
                          ),
                        ),
                    ],
                    if (m.warning.isNotEmpty) notice(m.warning),
                    if (m.busy) const LinearProgressIndicator(),
                  ]),
                  padding: 24,
                ),
                Center(
                  child: OutlinedButton.icon(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) => const Scaffold(
                          body: StockPage(demo: false, standalone: true),
                        ),
                      ),
                    ),
                    icon: const Icon(Icons.inventory_2_outlined),
                    label: const Text('Otwórz magazyn bez logowania'),
                  ),
                ),
                if (_canUpdate && m.stock != null)
                  UpdatePanel(m.stock!, compact: true),
                Center(
                  child: Text(
                    'Niezależna aplikacja do podglądu wydruków.\nHasło nie jest zapisywane.',
                    textAlign: TextAlign.center,
                    style: font(12, muted),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

const menu = [
  'Pulpit',
  'AMS Lite',
  'Magazyn',
  'Historia',
  'Statystyki',
  'Ustawienia',
];
const icons = [
  Icons.dashboard_outlined,
  Icons.album_outlined,
  Icons.inventory_2_outlined,
  Icons.history,
  Icons.bar_chart_rounded,
  Icons.settings_outlined,
];

class Home extends StatefulWidget {
  final Monitor m;
  const Home(this.m, {super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  int index = 0;
  @override
  Widget build(BuildContext context) {
    final m = widget.m;
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 860;
    final col = width >= 1150;
    final current = switch (index) {
      1 => AmsPanel(m, details: true),
      3 => History(m),
      4 => Statistics(m),
      5 => Settings(m),
      _ => Dashboard(m, columns: col, openAms: () => setState(() => index = 1)),
    };
    void go(int i) => setState(() => index = i);
    final content = index == 2
        ? StockPage(demo: m.demo)
        : SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1290),
                child: ListView(
                  key: PageStorageKey(index),
                  padding: EdgeInsets.fromLTRB(
                    wide ? 32 : 16,
                    wide ? 32 : 18,
                    wide ? 32 : 16,
                    30,
                  ),
                  children: [
                    if (!wide) ...[
                      Row(
                        children: [
                          const Brand(),
                          const Spacer(),
                          if (m.demo)
                            TextButton(
                              onPressed: m.logout,
                              child: const Text('Zakończ demo'),
                            ),
                        ],
                      ),
                      gap(20),
                    ],
                    Row(
                      children: [
                        Expanded(
                          child: stack([
                            txt(
                              menu[index],
                              wide ? 30 : 26,
                              ink,
                              FontWeight.w700,
                            ),
                            dim(m.selected!.name),
                          ], distance: 3),
                        ),
                        Flexible(
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: badge(
                              m.demo
                                  ? 'Demo'
                                  : m.fresh
                                  ? 'Na żywo'
                                  : m.online
                                  ? 'Brak nowych danych'
                                  : 'Offline',
                              m.fresh ? lime : amber,
                            ),
                          ),
                        ),
                        if (index != 5 && !m.demo)
                          IconButton(
                            tooltip: 'Odśwież',
                            onPressed: m.syncing
                                ? null
                                : () {
                                    if (!m.fresh) m.reconnect();
                                    m.sync();
                                  },
                            icon: const Icon(Icons.refresh_rounded, size: 21),
                          ),
                      ],
                    ),
                    if (_canUpdate && !m.demo && index == 0 && m.stock != null)
                      UpdatePanel(m.stock!, compact: true, hideIfCurrent: true),
                    if (m.warning.isNotEmpty) notice(m.warning),
                    if (!m.fresh && !m.demo && index == 0)
                      notice(
                        m.online
                            ? 'Czekam na raport drukarki. Dane mogą być nieaktualne.'
                            : m.connection,
                      ),
                    gap(22),
                    current,
                  ],
                ),
              ),
            ),
          );
    return Scaffold(
      body: Row(
        children: [
          if (wide)
            Container(
              width: 215,
              color: surface,
              padding: const EdgeInsets.fromLTRB(15, 35, 15, 22),
              child: SafeArea(
                child: LayoutBuilder(
                  builder: (_, bounds) => SingleChildScrollView(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: bounds.maxHeight),
                      child: IntrinsicHeight(
                        child: Column(
                          children: [
                            const Brand(),
                            gap(34),
                            for (int i = 0; i < menu.length; i++)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 7),
                                child: ListTile(
                                  selected: i == index,
                                  selectedTileColor: lime.withValues(
                                    alpha: .10,
                                  ),
                                  selectedColor: lime,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(13),
                                  ),
                                  leading: Icon(icons[i], size: 21),
                                  title: Text(menu[i]),
                                  onTap: () => go(i),
                                ),
                              ),
                            const Spacer(),
                            if (m.demo)
                              TextButton.icon(
                                onPressed: m.logout,
                                icon: const Icon(Icons.exit_to_app),
                                label: const Text('Zakończ demo'),
                              ),
                            const Divider(),
                            gap(10),
                            dim('Filament  •  $filamentVersion'),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          Expanded(child: content),
        ],
      ),
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              height: 72,
              selectedIndex: index,
              onDestinationSelected: go,
              backgroundColor: surface,
              indicatorColor: lime.withValues(alpha: .16),
              labelBehavior: width < 570
                  ? NavigationDestinationLabelBehavior.onlyShowSelected
                  : NavigationDestinationLabelBehavior.alwaysShow,
              destinations: [
                for (var i = 0; i < menu.length; i++)
                  NavigationDestination(
                    icon: Icon(icons[i], color: i == index ? lime : muted),
                    label: menu[i],
                  ),
              ],
            ),
    );
  }
}

class Settings extends StatelessWidget {
  final Monitor m;
  const Settings(this.m, {super.key});
  @override
  Widget build(BuildContext context) => stack([
    panel(
      stack([
        heading('Konto i drukarka'),
        txt(m.demo ? 'Tryb demonstracyjny' : m.cloud.email, 16),
        dim(m.selected!.model),
        if (!m.demo)
          dim(
            'Magazyn jest wspólny dla kont na tym urządzeniu i pozostanie po wylogowaniu.',
          ),
        if (!m.demo)
          OutlinedButton.icon(
            onPressed: () async {
              await m.unselect();
              await m.fetchPrinters();
            },
            icon: const Icon(Icons.swap_horiz),
            label: const Text('Zmień drukarkę'),
          ),
        TextButton.icon(
          onPressed: m.logout,
          icon: const Icon(Icons.logout),
          label: Text(
            m.demo ? 'Zakończ demo' : 'Wyloguj i usuń historię wydruków',
          ),
        ),
      ]),
    ),
    if (_canUpdate && m.stock != null && !m.demo) UpdatePanel(m.stock!),
    if (m.stock != null) PreferencesPanel(m.stock!, demo: m.demo),
    panel(
      stack([
        heading('Diagnostyka połączenia'),
        badge(m.connection, m.online ? lime : amber),
        dim(
          m.demo
              ? 'Przykładowe dane, bez połączenia z chmurą.'
              : 'MQTT • ${MqttService.broker} • TLS 8883\nOstatni raport  ${m.last == null ? '—' : DateFormat('HH:mm:ss').format(m.last!)}',
        ),
        if (!m.demo)
          TextButton.icon(
            onPressed: m.reconnect,
            icon: const Icon(Icons.sync),
            label: const Text('Połącz ponownie'),
          ),
        const Divider(),
        dim(
          'Filament $filamentVersion  •  Podgląd i magazyn\nKonto globalne Bambu Lab. Bez trybu LAN Only.',
        ),
      ]),
    ),
  ]);
}
