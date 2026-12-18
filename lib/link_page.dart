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
  String? qr, code, address;
  List<String> interfaces = [];
  bool busy = false, closed = false;
  String status = 'Synchronizacja wyłączona';
  Timer? timer, expiry;
  Completer<bool>? decision;
  void refresh() {
    if (!closed) notifyListeners();
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy || closed) return;
    busy = true;
    refresh();
    try {
      await action();
    } on LanFailure catch (e) {
      status = e.message;
    } on FormatException {
      status = 'Nieprawidłowy kod lub niezgodne dane.';
    } on SocketException {
      status = 'Brak połączenia. Sprawdź domowe Wi-Fi i zaporę Windows.';
    } on HandshakeException {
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
      await adapters();
      final ip = await storage.read(key: 'lan.ip');
      if (ip != null && !closed) await start(ip);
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
        polling();
        await pull();
      }
    }
  });
  Future<void> adapters() async {
    interfaces = [
      for (final n in await NetworkInterface.list(
        type: InternetAddressType.IPv4,
      ))
        for (final ip in n.addresses)
          if (privateIp(ip.address)) ip.address,
    ];
    if (!interfaces.contains(address)) address = interfaces.firstOrNull;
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
    await storage.write(key: 'lan.ip', value: ip);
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
    timer = Timer.periodic(const Duration(seconds: 25), (_) {
      if (peer != null && preview == null && !busy) unawaited(run(pull));
    });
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
    polling();
    await pull();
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
    peer = null;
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
    if (row.containsKey('temperature')) {
      return '${DateFormat('dd.MM.yyyy HH:mm').format(DateTime.fromMillisecondsSinceEpoch(row['start']))} • ${row['temperature']} °C • ${row['minutes']} min ${row['note']}';
    }
    if (row.containsKey('used')) {
      return '${row['title']} • ${debits(row).values.join(" g, ")} g';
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
    final p = c.preview;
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
                    badge(c.status, p == null ? lime : amber),
                    if (c.busy) const LinearProgressIndicator(),
                    dim(
                      'Połącz telefon i komputer z tą samą prywatną siecią. Obie aplikacje muszą być uruchomione. Dane logowania Bambu pozostają na urządzeniu.',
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
                      if (c.host == null) ...[
                        if (c.interfaces.isEmpty)
                          TextButton(
                            onPressed: c.busy ? null : () => c.run(c.adapters),
                            child: const Text('Wyszukaj sieć Wi-Fi'),
                          )
                        else ...[
                          DropdownButtonFormField<String>(
                            initialValue: c.address,
                            items: [
                              for (final ip in c.interfaces)
                                DropdownMenuItem(value: ip, child: Text(ip)),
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
                            child: const Text('Włącz połączenie Wi-Fi'),
                          ),
                        ],
                      ] else ...[
                        dim('${c.address}  •  TCP $syncPort  •  TLS'),
                        if (c.qr != null) ...[
                          Center(
                            child: CustomPaint(
                              size: const Size.square(250),
                              painter: _QrPainter(c.qr!),
                            ),
                          ),
                          dim(
                            'Kod jest jednorazowy i ważny przez 3 minuty. Otwórz Magazyn → Wi-Fi na telefonie. Nie udostępniaj kodu.',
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
                        dim('Komputer ${c.peer!.host}  •  TLS'),
                        OutlinedButton(
                          onPressed: c.busy ? null : () => c.run(c.pull),
                          child: const Text('Odśwież synchronizację'),
                        ),
                      ],
                    ],
                    if (c.peer != null || c.host?.token != null)
                      TextButton(
                        onPressed: c.busy ? null : () => c.stop(forget: true),
                        child: const Text('Usuń parowanie na tym urządzeniu'),
                      ),
                  ]),
                ),
                if (p != null) ...[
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
