part of 'main.dart';

final linkProvider = ChangeNotifierProvider.family<LocalLink, Inventory>(
  (ref, stock) => LocalLink(stock),
);
final stockEvents = StreamProvider.family<int, Inventory>(
  (ref, stock) => stock.updates.stream,
);

class LocalLink extends ChangeNotifier {
  final Inventory stock;
  final storage = const FlutterSecureStorage();
  LocalLink(this.stock) {
    if (Platform.isWindows || Platform.isAndroid) Future.microtask(restore);
  }
  LanHost? host;
  LanPeer? peer;
  MergePreview? preview;
  String? qr, code, address, preferred;
  List<String> interfaces = [];
  bool busy = false, closed = false, paused = false, offline = false;
  String status = 'Synchronizacja wyłączona';
  Timer? timer, expiry;
  Completer<bool>? decision;
  void refresh() {
    if (!closed) notifyListeners();
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy || closed) return;
    busy = true;
    offline = false;
    refresh();
    try {
      await action();
    } on LanFailure catch (e) {
      offline = true;
      status = e.message;
    } on FormatException {
      status = 'Nieprawidłowy kod lub niezgodne dane.';
    } on SocketException {
      offline = true;
      status = Platform.isWindows
          ? 'Nie udało się uruchomić nasłuchu. Sprawdź adres i port $syncPort.'
          : 'Praca lokalna • komputer niedostępny. Zmiany czekają na synchronizację.';
    } on TimeoutException {
      offline = true;
      status = 'Praca lokalna • upłynął czas połączenia z PC.';
    } on HandshakeException {
      offline = true;
      status = 'Nie potwierdzono tożsamości komputera. Sprawdź parowanie.';
    } catch (_) {
      status =
          'Nie udało się połączyć magazynów. Sprawdź uprawnienia i ponów próbę.';
    } finally {
      busy = false;
      refresh();
    }
  }

  Future<void> restore() => run(() async {
    if (Platform.isWindows) {
      preferred = await storage.read(key: 'lan.ip');
      if (closed) return;
      if (preferred != null) polling();
      await checkNetwork();
    } else {
      final raw = await storage.read(key: 'lan.peer');
      if (raw != null && !closed) {
        final v = obj(jsonDecode(raw));
        peer = LanPeer(
          stock,
          v['host'],
          v['port'],
          v['pin'],
          token: v['token'],
        );
        paused = stock.local('syncSettings')?['paused'] == true;
        polling();
        if (paused) {
          status = 'Praca lokalna • synchronizacja wstrzymana';
        } else {
          await pull();
        }
      }
    }
  });
  Future<void> adapters() async {
    interfaces = [
      for (final n in await NetworkInterface.list(
        type: InternetAddressType.IPv4,
      ))
        for (final ip in n.addresses)
          if (syncAdapter(n.name, ip.address)) ip.address,
    ];
    if (!interfaces.contains(address)) address = interfaces.firstOrNull;
  }

  // Windows can log in before Wi-Fi or the selected VPN is available.
  // Never pick a new adapter automatically, especially when the VPN is down.
  Future<void> checkNetwork() async {
    await adapters();
    final ip = preferred;
    if (closed || ip == null) return;
    if (interfaces.contains(ip)) {
      if (host == null) await start(ip);
      return;
    }
    await host?.close();
    host = null;
    expiry?.cancel();
    qr = null;
    offline = true;
    status =
        'Czekam na $ip • ponawiam co 25 s. Jeśli adres się zmienił, wybierz nowy.';
  }

  Future<void> start(String ip) async {
    if (!interfaces.contains(ip)) {
      status = 'Zmienił się adres komputera. Wybierz bieżący adres.';
      return;
    }
    address = ip;
    final raw = await storage.read(key: 'lan.identity');
    final identity = raw == null
        ? await Isolate.run(makeIdentity)
        : obj(jsonDecode(raw));
    if (raw == null) {
      await storage.write(key: 'lan.identity', value: jsonEncode(identity));
    }
    final saved = await storage.read(key: 'lan.key');
    if (closed) return;
    final server = LanHost(
      stock,
      identity,
      token: saved,
      approve: (digits) async {
        qr = null;
        code = digits;
        decision = Completer<bool>();
        refresh();
        final allowed = await decision!.future.timeout(
          const Duration(seconds: 75),
          onTimeout: () => false,
        );
        code = null;
        decision = null;
        refresh();
        return allowed;
      },
      saveToken: (t) async {
        await storage.write(key: 'lan.key', value: t);
        status = 'Sparowano. Sprawdź podgląd na telefonie.';
        refresh();
      },
      contacted: () {
        status =
            'Kontakt z telefonem • ${DateFormat('HH:mm').format(DateTime.now())}';
        refresh();
      },
      received: () {
        status =
            'Zsynchronizowano o ${DateFormat('HH:mm').format(DateTime.now())}';
        refresh();
      },
    );
    await server.open(ip);
    if (closed) {
      await server.close();
      return;
    }
    host = server;
    if (preferred != ip) await storage.write(key: 'lan.ip', value: ip);
    preferred = ip;
    polling();
    status = saved == null ? 'Gotowy do parowania' : 'Oczekiwanie na telefon';
    if (saved == null) invite();
  }

  void invite() {
    qr = host!.invite();
    expiry?.cancel();
    expiry = Timer(const Duration(minutes: 3), () {
      qr = null;
      refresh();
    });
    refresh();
  }

  void polling() {
    timer?.cancel();
    timer = Timer.periodic(
      const Duration(seconds: 25),
      (_) => unawaited(wake()),
    );
  }

  Future<void> wake() async {
    if (closed || busy || paused || preview != null || decision != null) return;
    if (peer != null) {
      await run(pull);
    } else if (preferred != null) {
      await run(checkNetwork);
    }
  }

  Future<void> scan() => run(() async {
    final raw = await const MethodChannel(
      'filament/backup',
    ).invokeMethod<String>('scan');
    if (raw == null) return;
    final j = obj(jsonDecode(raw));
    if (j['app'] != 'filament-1' || j['port'] != syncPort) {
      throw const FormatException();
    }
    final device = LanPeer(stock, j['host'], j['port'], j['pin']);
    code = math.Random.secure().nextInt(1000000).toString().padLeft(6, '0');
    status = 'Porównaj numer i zatwierdź parowanie na komputerze.';
    refresh();
    try {
      await device.pair(j['ticket'], code!);
    } finally {
      code = null;
    }
    await storage.write(key: 'lan.peer', value: jsonEncode(device.credentials));
    peer = device;
    paused = false;
    stock.remember('syncSettings', null);
    polling();
    await pull();
  });
  Future<void> pause(bool value) => run(() async {
    paused = value;
    stock.remember('syncSettings', {'paused': value});
    if (value) {
      status = 'Praca lokalna • synchronizacja wstrzymana';
    } else if (preview == null) {
      await pull();
    } else {
      status = 'Sprawdź dane przed połączeniem';
    }
  });

  Future<void> moveTo(String ip) => run(() async {
    final other = peer!.atAddress(ip.trim());
    // Require a successful TLS read using the original pin and token.
    final plan = await other.inspect();
    await storage.write(key: 'lan.peer', value: jsonEncode(other.credentials));
    peer = other;
    preview = plan;
    if (plan != null && (plan.first || !plan.ready)) {
      status = 'Sprawdź dane przed połączeniem';
      return;
    }
    if (plan != null) await peer!.commit(plan);
    preview = null;
    status = 'Połączono • ${routeName(other.host)}';
  });

  Future<void> pull() async {
    preview = null;
    final p = await peer!.inspect();
    if (p != null && (p.first || !p.ready)) {
      preview = p;
      status = 'Sprawdź dane przed połączeniem';
      return;
    }
    if (p != null) await peer!.commit(p);
    status = 'Zsynchronizowano o ${DateFormat('HH:mm').format(DateTime.now())}';
  }

  Future<void> accept() => run(() async {
    final p = preview!;
    await peer!.commit(p);
    preview = null;
    status = 'Połączono magazyny';
  });
  Future<void> stop({bool forget = false}) => run(() async {
    expiry?.cancel();
    timer?.cancel();
    if (decision != null && !decision!.isCompleted) decision?.complete(false);
    qr = null;
    code = null;
    preview = null;
    await host?.close();
    host = null;
    preferred = null;
    peer = null;
    paused = false;
    await storage.delete(key: 'lan.ip');
    if (forget) {
      await storage.delete(key: 'lan.key');
      await storage.delete(key: 'lan.peer');
    }
    status = 'Synchronizacja wyłączona';
  });
  @override
  void dispose() {
    closed = true;
    timer?.cancel();
    expiry?.cancel();
    if (decision != null && !decision!.isCompleted) decision?.complete(false);
    host?.close();
    super.dispose();
  }
}

class LinkPage extends ConsumerWidget {
  final Inventory stock;
  const LinkPage(this.stock, {super.key});
  String showValue(Json? row) {
    if (row == null) return 'Usunięto';
    final v = stock.catalog[row['code']];
    if (row['grams'] != null) {
      return '${v?.name ?? row['code']} • ${row['grams']} g • ${row['location']}';
    }
    if (row.containsKey('minimum')) {
      return '${v?.name ?? row['code']} • ${row['manual']} szt. • próg ${row['minimum']} g • ${row['pack']} g';
    }
    if (row.containsKey('grosz')) {
      final watts = number(row['watts']);
      return '${pln(row['grosz'])}${watts == null ? '/kg' : '/kWh • $watts W'}';
    }
    if (row.containsKey('temperature') && row['start'] == null) {
      return "${row['temperature']} °C • ${duration(number(row['minutes']))} • ${row['days'] ?? 0} dni";
    }
    if (row.containsKey('temperature')) {
      return '${DateFormat('dd.MM.yyyy HH:mm').format(DateTime.fromMillisecondsSinceEpoch(row['start']))} • ${row['temperature']} °C • ${row['minutes']} min ${row['note']}';
    }
    if (row.containsKey('used') && row.containsKey('origin')) {
      return [
        str(row['title']),
        for (final e in debits(row).entries)
          '${stock.spoolLabel(e.key)} • ${e.value} g',
      ].join(' • ');
    }
    if (row.containsKey('used')) {
      return '${row['title']} • ${debits(row).values.join(" g, ")} g • płukanie ${row['flush'] ?? '—'} g';
    }
    if (row['uid'] != null && row['code'] == null && row['spool'] == null) {
      return 'Szpula #${stock.byUid[row['uid']]?.id ?? str(row['uid']).split('-').first}';
    }
    return [
      if (v != null) v.name,
      for (final e in row.entries)
        if (!['tag', 'uid', 'edits'].contains(e.key)) '${e.key} ${e.value}',
    ].join(' • ');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(linkProvider(stock));
    ref.watch(stockEvents(stock));
    final p = c.preview;
    final waiting = c.peer?.waiting;
    final lastSync = c.peer?.lastSync;
    return Scaffold(
      appBar: AppBar(title: const Text('Wspólny magazyn')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                panel(
                  stack([
                    badge(
                      c.status,
                      p == null && !c.offline && !c.paused ? lime : amber,
                    ),
                    if (c.busy) const LinearProgressIndicator(),
                    dim(
                      'Drukarka łączy się z Bambu Cloud. Telefon działa przez Wi-Fi i LTE także bez PC. Wymiana danych magazynu wymaga obu aplikacji uruchomionych jednocześnie.',
                    ),
                    dim(
                      'W domu wybierz adres sieci lokalnej. Poza domem włącz Tailscale na obu urządzeniach w tej samej sieci i wybierz adres Tailscale komputera. Działa też przez domowe Wi-Fi.',
                    ),
                    if (c.code != null) ...[
                      heading('Porównaj numer na obu urządzeniach'),
                      Center(child: txt(c.code!, 34, lime, FontWeight.bold)),
                      if (c.decision != null)
                        Wrap(
                          spacing: 8,
                          children: [
                            FilledButton(
                              onPressed: () {
                                if (!c.decision!.isCompleted) {
                                  c.decision!.complete(true);
                                }
                              },
                              child: const Text('Zezwól'),
                            ),
                            TextButton(
                              onPressed: () {
                                if (!c.decision!.isCompleted) {
                                  c.decision!.complete(false);
                                }
                              },
                              child: const Text('Odrzuć'),
                            ),
                          ],
                        ),
                    ],
                    if (Platform.isWindows) ...[
                      dim(
                        'Po zalogowaniu do Windows uruchom Filament lub zaznacz autostart w instalatorze. Poczekamy na wybraną sieć.',
                      ),
                      if (c.host == null) ...[
                        TextButton(
                          onPressed: c.busy
                              ? null
                              : () => c.run(c.checkNetwork),
                          child: const Text('Odśwież adresy sieciowe'),
                        ),
                        if (c.interfaces.isNotEmpty) ...[
                          DropdownButtonFormField<String>(
                            key: ValueKey(c.address),
                            isExpanded: true,
                            initialValue: c.address,
                            items: [
                              for (final ip in c.interfaces)
                                DropdownMenuItem(
                                  value: ip,
                                  child: Text(
                                    '${routeName(ip)} • $ip',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: (v) {
                              c.address = v;
                              c.refresh();
                            },
                            decoration: const InputDecoration(
                              labelText: 'Adres komputera',
                            ),
                          ),
                          FilledButton(
                            onPressed: c.busy
                                ? null
                                : () => c.run(() => c.start(c.address!)),
                            child: const Text('Włącz synchronizację'),
                          ),
                        ],
                        if (c.preferred != null)
                          TextButton(
                            onPressed: c.busy ? null : () => c.stop(),
                            child: const Text('Wyłącz połączenie'),
                          ),
                      ] else ...[
                        dim(
                          '${routeName(c.address!)} • ${c.address}  •  TCP $syncPort  •  TLS',
                        ),
                        if (c.qr != null) ...[
                          Center(
                            child: CustomPaint(
                              size: const Size.square(250),
                              painter: _QrPainter(c.qr!),
                            ),
                          ),
                          dim(
                            'Kod jest jednorazowy i ważny przez 3 minuty. Otwórz Magazyn → Wspólny magazyn na telefonie. Nie udostępniaj kodu.',
                          ),
                        ] else if (c.code == null && c.host?.token == null)
                          FilledButton(
                            onPressed: c.invite,
                            child: const Text('Nowy kod QR'),
                          ),
                        TextButton(
                          onPressed: c.busy ? null : () => c.stop(),
                          child: const Text('Wyłącz połączenie'),
                        ),
                      ],
                    ] else if (Platform.isAndroid) ...[
                      if (c.peer == null)
                        FilledButton.icon(
                          onPressed: c.busy ? null : c.scan,
                          icon: const Icon(Icons.qr_code_scanner),
                          label: const Text('Skanuj kod z Windows'),
                        )
                      else ...[
                        dim(
                          '${routeName(c.peer!.host)} • ${c.peer!.host}  •  TLS',
                        ),
                        if (lastSync != null)
                          dim(
                            'Ostatnia synchronizacja • ${DateFormat('dd.MM.yyyy HH:mm').format(lastSync)}',
                          ),
                        if (waiting != null)
                          txt(
                            'Lokalne zapisy do synchronizacji • $waiting',
                            14,
                            waiting > 0 ? amber : lime,
                          ),
                        dim(
                          'Gdy PC jest wyłączony, zmiany pozostają w telefonie. Po uruchomieniu Filament na PC połączymy je automatycznie. Sprzeczne zmiany sprawdzisz tutaj.',
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Synchronizuj z komputerem'),
                          subtitle: const Text(
                            'Co 25 s, gdy oba urządzenia są dostępne.',
                          ),
                          value: !c.paused,
                          onChanged: c.busy ? null : (v) => c.pause(!v),
                        ),
                        if (!c.paused) ...[
                          if (p == null)
                            TextButton(
                              onPressed: c.busy
                                  ? null
                                  : () async {
                                      var address = c.peer!.host;
                                      final next = await showDialog<String>(
                                        context: context,
                                        builder: (ctx) => AlertDialog(
                                          title: const Text(
                                            'Zmień adres tego samego PC',
                                          ),
                                          scrollable: true,
                                          content: stack([
                                            dim(
                                              'Na PC najpierw zmień adres nasłuchu. Wpisz jego lokalny adres IPv4 albo adres Tailscale. Sprawdzimy zapisany certyfikat.',
                                            ),
                                            TextFormField(
                                              initialValue: address,
                                              keyboardType:
                                                  TextInputType.numberWithOptions(
                                                    decimal: true,
                                                  ),
                                              onChanged: (v) => address = v,
                                            ),
                                          ]),
                                          actions: [
                                            TextButton(
                                              onPressed: () =>
                                                  Navigator.pop(ctx),
                                              child: const Text('Anuluj'),
                                            ),
                                            FilledButton(
                                              onPressed: () =>
                                                  Navigator.pop(ctx, address),
                                              child: const Text('Połącz'),
                                            ),
                                          ],
                                        ),
                                      );
                                      if (next != null && !c.closed) {
                                        await c.moveTo(next);
                                      }
                                    },
                              child: const Text(
                                'Zmień adres PC • Wi-Fi / Tailscale',
                              ),
                            ),
                          OutlinedButton(
                            onPressed: c.busy ? null : () => c.run(c.pull),
                            child: const Text('Odśwież synchronizację'),
                          ),
                        ],
                      ],
                    ],
                    if (c.peer != null ||
                        c.host?.token != null ||
                        c.preferred != null && c.host == null)
                      TextButton(
                        onPressed: c.busy ? null : () => c.stop(forget: true),
                        child: const Text('Usuń parowanie na tym urządzeniu'),
                      ),
                  ]),
                ),
                if (p != null && !c.paused) ...[
                  gap(),
                  heading('Podgląd scalania'),
                  dim(
                    'Szpule na telefonie ${p.phone.keys.where((s) => s.startsWith("spool:")).length} • na PC ${p.pc.keys.where((s) => s.startsWith("spool:")).length} • po połączeniu ${p.result.keys.where((s) => s.startsWith("spool:")).length}',
                  ),
                  dim(
                    'Różnice do sprawdzenia • ${p.conflicts.length}. Przed pierwszym scaleniem oba urządzenia zapiszą lokalną kopię.',
                  ),
                  if (p.duplicates > 0)
                    dim(
                      'Rozpoznane duplikaty z kopii SpoolPilot • ${p.duplicates}',
                    ),
                  dim(
                    'Po scaleniu • ${p.result.keys.where((k) => k.startsWith("drying:")).length} wpisów suszenia • ${p.result.keys.where((k) => k.startsWith("bill:")).length} rozliczeń',
                  ),
                  for (final conflict in p.conflicts) ...[
                    gap(),
                    panel(
                      stack([
                        heading(conflict.description),
                        dim('Telefon • ${showValue(conflict.phone)}'),
                        dim('PC • ${showValue(conflict.pc)}'),
                        Wrap(
                          spacing: 6,
                          children: [
                            for (final r in Resolution.values)
                              if (conflict.allowBoth || r != Resolution.both)
                                ChoiceChip(
                                  label: Text(
                                    ['Telefon', 'PC', 'Zachowaj oba'][r.index],
                                  ),
                                  selected: p.choices[conflict.key] == r,
                                  onSelected: c.busy
                                      ? null
                                      : (_) {
                                          p.choose(conflict.key, r);
                                          c.refresh();
                                        },
                                ),
                          ],
                        ),
                      ]),
                    ),
                  ],
                  gap(),
                  FilledButton(
                    onPressed: c.busy || !p.ready ? null : c.accept,
                    child: const Text('Zatwierdź scalenie'),
                  ),
                ],
                if (stock.backups.isNotEmpty) ...[
                  gap(),
                  heading('Kopie sprzed połączenia'),
                  for (final name in stock.backups)
                    ListTile(
                      title: Text(
                        DateFormat('dd.MM.yyyy  HH:mm').format(
                          DateTime.fromMillisecondsSinceEpoch(
                            stock.local(name)!['time'],
                          ),
                        ),
                      ),
                      subtitle: const Text(
                        'Przywrócenie wymaga odłączenia urządzeń',
                      ),
                      trailing: IconButton(
                        icon: const Icon(Icons.restore),
                        tooltip: 'Przywróć',
                        onPressed: c.busy || c.peer != null || c.host != null
                            ? null
                            : () async {
                                final ok = await showDialog<bool>(
                                  context: context,
                                  builder: (ctx) => AlertDialog(
                                    title: const Text('Przywrócić kopię?'),
                                    content: const Text(
                                      'Bieżący magazyn zostanie zastąpiony stanem z kopii.',
                                    ),
                                    actions: [
                                      TextButton(
                                        onPressed: () => Navigator.pop(ctx),
                                        child: const Text('Anuluj'),
                                      ),
                                      FilledButton(
                                        onPressed: () =>
                                            Navigator.pop(ctx, true),
                                        child: const Text('Przywróć'),
                                      ),
                                    ],
                                  ),
                                );
                                if (ok == true) {
                                  await c.run(() async {
                                    stock.replaceShared(
                                      obj(stock.local(name)!['state']),
                                    );
                                    c.status = 'Przywrócono kopię';
                                  });
                                }
                              },
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  final String value;
  _QrPainter(this.value);
  @override
  void paint(Canvas canvas, Size size) {
    final image = QrImage(
      QrCode.fromData(data: value, errorCorrectLevel: QrErrorCorrectLevel.M),
    );
    final side = size.shortestSide / (image.moduleCount + 8);
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    final dark = Paint()
      ..color = Colors.black
      ..isAntiAlias = false;
    for (int y = 0; y < image.moduleCount; y++) {
      for (int x = 0; x < image.moduleCount; x++) {
        if (image.isDark(y, x)) {
          canvas.drawRect(
            Rect.fromLTWH((x + 4) * side, (y + 4) * side, side, side),
            dark,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => value != old.value;
}
