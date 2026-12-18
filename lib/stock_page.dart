part of 'main.dart';

final inventoryProvider = FutureProvider.family<Inventory, bool>((
  ref,
  demo,
) async {
  final catalog = Variant.catalog(
    await rootBundle.loadString('assets/bambu.json'),
  );
  final db = demo
      ? sqlite3.openInMemory()
      : sqlite3.open(
          path.join(
            (await getApplicationSupportDirectory()).path,
            'magazyn.db',
          ),
        );
  try {
    final stock = Inventory(db, catalog);
    if (demo) {
      stock.seedDemo();
      for (final entry in [6, 5, 2, 3].asMap().entries) {
        stock.assign('DEMO', Slot(entry.key), stock.spools[entry.value]);
      }
    }
    ref.onDispose(stock.close);
    return stock;
  } catch (_) {
    db.dispose();
    rethrow;
  }
});

class StockPage extends ConsumerStatefulWidget {
  final bool demo, standalone;
  const StockPage({super.key, required this.demo, this.standalone = false});
  @override
  ConsumerState<StockPage> createState() => _StockPageState();
}

enum _Section {
  spools('Szpule', Icons.album_outlined),
  catalog('Katalog', Icons.grid_view_rounded),
  drying('Suszenie', Icons.air),
  shopping('Zakupy', Icons.shopping_cart_outlined);

  final String label;
  final IconData icon;
  const _Section(this.label, this.icon);
}

class _StockPageState extends ConsumerState<StockPage> {
  final scroll = ScrollController();
  final search = TextEditingController();
  _Section section = _Section.spools;
  String? series;
  bool lowOnly = false;
  int availability = 0;
  late Inventory stock;

  @override
  void dispose() {
    search.dispose();
    scroll.dispose();
    super.dispose();
  }

  Future<void> openImport() async {
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => _ImportPage(stock)),
    );
    if (mounted && changed == true) go(_Section.spools);
  }

  void go(_Section next) {
    FocusScope.of(context).unfocus();
    if (scroll.hasClients) scroll.jumpTo(0);
    setState(() {
      section = next;
      search.clear();
      lowOnly = false;
      series = null;
      availability = 0;
    });
  }

  void message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(text), duration: const Duration(seconds: 2)),
      );
  }

  bool change(void Function() operation, String success) {
    if (!mounted) return false;
    try {
      operation();
      setState(() {});
      message(success);
      return true;
    } catch (_) {
      message('Nie udało się zapisać zmiany w magazynie.');
      return false;
    }
  }

  Future<void> confirm(
    String title,
    String description,
    void Function() operation,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(description),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Anuluj'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Usuń'),
          ),
        ],
      ),
    );
    if (ok == true) change(operation, 'Usunięto');
  }

  Future<void> form(
    _Action action,
    Balance b, {
    Spool? spool,
    Drying? entry,
  }) async {
    final result = await showDialog<void Function()>(
      context: context,
      builder: (_) => _StockForm(
        action: action,
        stock: stock,
        balance: b,
        spool: spool,
        entry: entry,
      ),
    );
    if (result == null) return;
    final saved = change(result, switch (action) {
      _Action.spool =>
        spool == null ? 'Dodano szpulę do magazynu' : 'Zaktualizowano szpulę',
      _Action.drying => 'Zapisano suszenie',
      _Action.order => 'Zapisano na liście zakupów',
      _Action.receive => 'Dodano pełne szpule do magazynu',
    });
    if (saved &&
        action == _Action.spool &&
        spool == null &&
        section == _Section.spools) {
      go(_Section.spools);
    }
  }

  Future<void> chooseSpool() async {
    final s = await showDialog<Spool>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Wybierz szpulę'),
        children: [
          for (final s in stock.spools.values)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, s),
              child: _variantTitle(
                stock.catalog[s.code]!,
                extra: '#${s.id}  •  ${s.grams} g  ${s.location}',
              ),
            ),
        ],
      ),
    );
    if (mounted && s != null) {
      form(_Action.drying, stock.balances[s.code]!, spool: s);
    }
  }

  Future<void> copyList() async {
    try {
      await Clipboard.setData(ClipboardData(text: stock.shoppingText));
      message('Skopiowano listę zakupów');
    } on PlatformException {
      message('Schowek jest niedostępny');
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(inventoryProvider(widget.demo));
    final activeStock = data.asData?.value;
    if (activeStock != null) ref.watch(stockEvents(activeStock));
    final waiting =
        activeStock != null &&
        !widget.demo &&
        ref.watch(linkProvider(activeStock).select((c) => c.preview != null));
    return SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120),
          child: LayoutBuilder(
            builder: (_, box) {
              final wide = box.maxWidth >= 680;
              final pad = wide ? 28.0 : 14.0;
              return Column(
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(pad, wide ? 26 : 12, pad, 12),
                    child: Row(
                      children: [
                        if (widget.standalone) const BackButton(),
                        Expanded(
                          child: txt(
                            'Magazyn',
                            wide ? 30 : 24,
                            ink,
                            FontWeight.w700,
                          ),
                        ),
                        if (widget.demo)
                          badge('Demo', amber)
                        else if (data.hasValue) ...[
                          if (wide) ...[badge('Na urządzeniu'), gap()],
                          IconButton(
                            tooltip: 'Powiadomienia i energia',
                            icon: const Icon(Icons.notifications_outlined),
                            onPressed: () => Navigator.push(
                              context,
                              MaterialPageRoute<void>(
                                builder: (_) => Scaffold(
                                  appBar: AppBar(
                                    title: const Text('Opcje magazynu'),
                                  ),
                                  body: ListView(
                                    padding: const EdgeInsets.all(14),
                                    children: [
                                      if (_canUpdate) ...[
                                        UpdatePanel(stock),
                                        gap(),
                                      ],
                                      PreferencesPanel(stock),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Wspólny magazyn • Wi-Fi / Tailscale',
                            color: waiting ? amber : lime,
                            onPressed: () => Navigator.push(
                              context,
                              MaterialPageRoute<void>(
                                builder: (_) => LinkPage(stock),
                              ),
                            ),
                            icon: const Icon(Icons.sync_alt),
                          ),
                          _action(
                            Icons.file_upload_outlined,
                            'Import',
                            openImport,
                          ),
                        ],
                      ],
                    ),
                  ),
                  Expanded(
                    child: data.when(
                      loading: () =>
                          const Center(child: CircularProgressIndicator()),
                      error: (_, _) => Center(
                        child: stack([
                          const Text('Nie udało się otworzyć magazynu.'),
                          TextButton(
                            onPressed: () =>
                                ref.invalidate(inventoryProvider(widget.demo)),
                            child: const Text('Spróbuj ponownie'),
                          ),
                        ]),
                      ),
                      data: (value) {
                        stock = value;
                        final List<Widget Function()> rows = [];
                        switch (section) {
                          case _Section.spools:
                            _spools(rows);
                          case _Section.catalog:
                            _catalog(rows, wide);
                          case _Section.drying:
                            _drying(rows);
                          case _Section.shopping:
                            _shopping(rows);
                        }
                        return Column(
                          children: [
                            Padding(
                              padding: EdgeInsets.symmetric(horizontal: pad),
                              child: Material(
                                color: raised,
                                borderRadius: BorderRadius.circular(14),
                                child: Padding(
                                  padding: const EdgeInsets.all(4),
                                  child: Row(
                                    children: [
                                      for (final t in _Section.values)
                                        Expanded(
                                          child: Semantics(
                                            selected: section == t,
                                            button: true,
                                            child: InkWell(
                                              onTap: () => go(t),
                                              borderRadius:
                                                  BorderRadius.circular(11),
                                              child: Ink(
                                                height: 44,
                                                decoration: BoxDecoration(
                                                  color: section == t
                                                      ? lime
                                                      : Colors.transparent,
                                                  borderRadius:
                                                      BorderRadius.circular(11),
                                                ),
                                                child: Center(
                                                  child: Row(
                                                    mainAxisAlignment:
                                                        MainAxisAlignment
                                                            .center,
                                                    children: [
                                                      if (wide) ...[
                                                        Icon(
                                                          t.icon,
                                                          size: 18,
                                                          color: t == section
                                                              ? bg
                                                              : muted,
                                                        ),
                                                        gap(8),
                                                      ],
                                                      Flexible(
                                                        child: FittedBox(
                                                          fit: BoxFit.scaleDown,
                                                          child: txt(
                                                            t.label,
                                                            wide ? 15 : 13,
                                                            section == t
                                                                ? bg
                                                                : ink,
                                                            FontWeight.w700,
                                                          ),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            Expanded(
                              child: ListView.separated(
                                key: ValueKey(section),
                                controller: scroll,
                                keyboardDismissBehavior:
                                    ScrollViewKeyboardDismissBehavior.onDrag,
                                padding: EdgeInsets.fromLTRB(pad, 16, pad, 32),
                                itemCount: rows.length,
                                itemBuilder: (_, index) => rows[index](),
                                separatorBuilder: (_, _) => gap(12),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _search(String hint) => TextField(
    controller: search,
    onChanged: (_) => setState(() {}),
    decoration: InputDecoration(
      hintText: hint,
      hintStyle: font(14, muted),
      filled: true,
      fillColor: surface,
      prefixIcon: const Icon(Icons.search),
      suffixIcon: search.text.isEmpty
          ? null
          : IconButton(
              tooltip: 'Wyczyść',
              icon: const Icon(Icons.close),
              onPressed: () => setState(search.clear),
            ),
    ),
  );

  Widget _empty(String title, String details) =>
      panel(stack([heading(title), dim(details)], distance: 6));
  Widget _action(IconData icon, String name, VoidCallback onTap) =>
      TextButton.icon(
        onPressed: onTap,
        icon: Icon(icon, size: 18),
        label: Text(name),
      );

  Widget _metric(String value, String label, [Color color = ink]) => Expanded(
    child: stack([
      FittedBox(
        fit: BoxFit.scaleDown,
        child: txt(value, 23, color, FontWeight.bold),
      ),
      txt(label, 12, muted),
    ], distance: 2),
  );

  void _spools(List<Widget Function()> rows) {
    final all = stock.spools.values;
    final sum = all.fold<num>(0, (total, s) => total + s.grams);
    bool low(Spool s) => s.grams <= stock.balances[s.code]!.minimum;
    final lowCount = all.where(low).length;
    rows.add(
      () => panel(
        Row(
          children: [
            _metric('${all.length}', 'Szpule'),
            gap(14),
            _metric(
              '${NumberFormat('#,##0.###', 'pl').format(sum / 1000)} kg',
              'Filament',
              lime,
            ),
            gap(14),
            _metric('$lowCount', 'Kończą się', lowCount > 0 ? amber : ink),
          ],
        ),
        padding: 16,
      ),
    );
    rows.add(
      () => Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 6,
        children: [
          FilledButton.icon(
            onPressed: () => go(_Section.catalog),
            icon: const Icon(Icons.add, size: 20),
            label: const Text('Dodaj szpulę'),
          ),
          if (all.isNotEmpty)
            FilterChip(
              selectedColor: lime.withValues(alpha: .15),
              checkmarkColor: lime,
              labelStyle: font(14, lowOnly ? lime : ink),
              side: BorderSide(color: lowOnly ? lime : edge),
              label: const Text('Kończą się'),
              selected: lowOnly,
              onSelected: (on) => setState(() => lowOnly = on),
            ),
        ],
      ),
    );
    if (stock.bills.isNotEmpty) rows.add(() => usageButton(context, stock));
    if (!widget.demo && all.isEmpty) {
      rows.add(
        () => OutlinedButton.icon(
          onPressed: openImport,
          icon: const Icon(Icons.file_upload_outlined),
          label: const Text('Importuj kopię SpoolPilot'),
        ),
      );
    }
    if (all.isEmpty) {
      rows.add(
        () => _empty(
          'Zacznij od pierwszej szpuli',
          'Wybierz materiał i kolor z katalogu Bambu Lab. Podaj masę netto bez szpuli oraz miejsce przechowywania. Dane zostają na tym urządzeniu, także po wylogowaniu.',
        ),
      );
      return;
    }
    rows.add(() => _search('Kolor, kod, numer lub miejsce'));
    final visible = all.where(
      (s) =>
          (!lowOnly || low(s)) &&
          stock.catalog[s.code]!.matches(search.text, '#${s.id} ${s.location}'),
    );
    if (visible.isEmpty) rows.add(() => dim('Brak pasujących szpul.'));
    for (final s in visible) {
      rows.add(() {
        final b = stock.balances[s.code]!;
        final last = stock.latest[s.id];
        return panel(
          stack([
            _variantTitle(
              b.item,
              extra:
                  '#${s.id}${s.source == null ? '' : '  •  SP #${s.source}'}${s.location.isEmpty ? '' : '  •  ${s.location}'}',
              trailing: PopupMenuButton<String>(
                tooltip: 'Opcje szpuli',
                onSelected: (key) {
                  switch (key) {
                    case 'prints':
                      Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => PrintArchive(stock, uid: s.uid),
                        ),
                      );
                    case 'edit':
                      form(_Action.spool, b, spool: s);
                    case 'more':
                      form(_Action.spool, b);
                    case 'order':
                      form(_Action.order, b);
                    case 'delete':
                      confirm(
                        'Usunąć szpulę #${s.id}?',
                        'Usuniesz też jej historię suszenia. Aby zachować historię i propozycje zakupów, zmień pozostałą masę na 0 g.',
                        () => stock.removeSpool(s.id),
                      );
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'prints',
                    child: Text('Wydruki tej szpuli'),
                  ),
                  PopupMenuItem(value: 'edit', child: Text('Edytuj szpulę')),
                  PopupMenuItem(value: 'more', child: Text('Dodaj taką samą')),
                  PopupMenuItem(
                    value: 'order',
                    child: Text('Na listę zakupów'),
                  ),
                  PopupMenuItem(value: 'delete', child: Text('Usuń szpulę')),
                ],
              ),
            ),
            Row(
              children: [
                Expanded(
                  child: txt(
                    '${s.grams} / ${s.capacity} g',
                    15,
                    low(s) ? amber : ink,
                    FontWeight.w700,
                  ),
                ),
                if (low(s)) badge(s.grams == 0 ? 'Pusta' : 'Kończy się', amber),
              ],
            ),
            LinearProgressIndicator(
              value: s.grams / s.capacity,
              minHeight: 7,
              color: low(s) ? amber : lime,
              backgroundColor: edge,
              borderRadius: BorderRadius.circular(6),
            ),
            dim(
              'Razem ${b.grams} g  •  Próg ${b.minimum} g${last == null ? '' : '  •  Suszenie ${DateFormat('dd.MM.yyyy').format(last.start)}'}',
            ),
            if (stock.price(s.code) case final int price)
              dim(
                '${pln(price)} / kg  •  Pozostało ${pln((price * s.grams / 1000).round())}',
              ),
            Wrap(
              spacing: 8,
              children: [
                _action(
                  Icons.scale_outlined,
                  'Zmień masę',
                  () => form(_Action.spool, b, spool: s),
                ),
                _action(
                  Icons.air,
                  'Suszenie',
                  () => form(_Action.drying, b, spool: s),
                ),
              ],
            ),
          ], distance: 9),
          padding: 16,
        );
      });
    }
  }

  void _catalog(List<Widget Function()> rows, bool wide) {
    final extended = stock.catalog.values.any((v) => v.imported);
    final names = stock.catalog.values.map((v) => v.series).toSet().toList()
      ..sort();
    final list = stock.balances.values
        .where(
          (b) =>
              (series == null || series == b.item.series) &&
              b.item.matches(search.text) &&
              (availability == 0 || (availability == 1) == (b.grams > 0)),
        )
        .toList();
    rows.add(
      () => stack([
        Row(
          children: [
            Expanded(child: heading(extended ? 'Filamenty' : 'Bambu Lab')),
            dim(
              '${list.length} z ${stock.catalog.length}  •  ${names.length} serii',
            ),
          ],
        ),
        _search('Marka, seria, kolor lub kod'),
        DropdownButtonFormField<String>(
          initialValue: series ?? '',
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Seria',
            fillColor: surface,
          ),
          items: [
            const DropdownMenuItem(value: '', child: Text('Wszystkie serie')),
            for (final name in names)
              DropdownMenuItem(value: name, child: Text(name)),
          ],
          onChanged: (v) => setState(() => series = v == '' ? null : v),
        ),
        Wrap(
          spacing: 6,
          runSpacing: 2,
          children: [
            for (final e in ['Wszystkie', 'Mam', 'Brak'].asMap().entries)
              ChoiceChip(
                selectedColor: lime.withValues(alpha: .15),
                side: BorderSide(color: availability == e.key ? lime : edge),
                labelStyle: font(14, availability == e.key ? lime : ink),
                label: Text(e.value),
                selected: availability == e.key,
                showCheckmark: false,
                onSelected: (_) => setState(() => availability = e.key),
              ),
          ],
        ),
        dim(
          extended
              ? 'Bambu Studio i kolory z kopii. Przed zakupem sprawdź zgodność z drukarką i AMS Lite.'
              : 'Pełny katalog Bambu Studio. Przed zakupem sprawdź zgodność z drukarką i AMS Lite.',
        ),
      ], distance: 10),
    );
    if (list.isEmpty) rows.add(() => dim('Brak pasujących wariantów.'));
    final n = wide ? 2 : 1;
    for (var i = 0; i < list.length; i += n) {
      rows.add(
        () => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: _catalogCard(list[i])),
            if (wide) ...[
              gap(12),
              Expanded(
                child: i + 1 < list.length
                    ? _catalogCard(list[i + 1])
                    : const SizedBox(),
              ),
            ],
          ],
        ),
      );
    }
  }

  Widget _catalogCard(Balance b) => panel(
    stack([
      _variantTitle(b.item),
      if (b.item.series.contains('2.85mm'))
        txt('2,85 mm • Niezgodny z A1 mini', 13, amber)
      else
        dim(
          b.grams == 0
              ? 'Brak zapasu'
              : 'W magazynie  ${b.grams} g  •  ${b.count} szt.',
        ),
      Wrap(
        spacing: 4,
        children: [
          _action(
            Icons.add_circle_outline,
            'Szpula',
            () => form(_Action.spool, b),
          ),
          _action(
            Icons.shopping_cart_outlined,
            b.quantity == 0 ? 'Na listę' : 'Na liście (${b.quantity})',
            () => form(_Action.order, b),
          ),
        ],
      ),
    ], distance: 8),
    padding: 14,
  );

  void _drying(List<Widget Function()> rows) {
    if (stock.allSpools.isEmpty) {
      rows.add(
        () => _empty(
          'Suszenie filamentu',
          'Najpierw dodaj szpulę. Każda szpula ma własną historię suszenia.',
        ),
      );
      rows.add(
        () => _action(Icons.add, 'Dodaj szpulę', () => go(_Section.catalog)),
      );
      return;
    }
    if (stock.spools.isNotEmpty) {
      rows.add(
        () => FilledButton.icon(
          onPressed: chooseSpool,
          icon: const Icon(Icons.air),
          label: const Text('Zapisz suszenie'),
        ),
      );
    }
    if (stock.history.isEmpty) {
      rows.add(
        () => _empty(
          'Brak zapisów',
          'Zapisz datę, temperaturę i czas suszenia swojej szpuli.',
        ),
      );
      return;
    }
    rows.add(() => _search('Szukaj szpuli lub notatki'));
    final entries = stock.history.where((d) {
      final s = stock.allSpools[d.spool]!;
      return stock.catalog[s.code]!.matches(
        search.text,
        '#${s.id} ${s.location} ${d.note}',
      );
    });
    if (entries.isEmpty) rows.add(() => dim('Brak pasujących wpisów.'));
    for (final d in entries) {
      final s = stock.allSpools[d.spool]!;
      final b = stock.balances[s.code]!;
      rows.add(
        () => panel(
          stack([
            _variantTitle(
              b.item,
              extra:
                  '#${s.id}  •  ${s.archived
                      ? 'Archiwum SP #${s.source}'
                      : s.location.isEmpty
                      ? s.code
                      : s.location}',
            ),
            Wrap(
              spacing: 10,
              runSpacing: 6,
              children: [
                badge('${d.temperature} °C', amber),
                badge(duration(d.minutes)),
                if (stock.climates[d.uid]?['before'] case final int rh)
                  badge('Przed $rh% RH'),
                if (stock.climates[d.uid]?['after'] case final int rh)
                  badge('Po $rh% RH'),
              ],
            ),
            txt(
              'Początek  ${DateFormat('dd.MM.yyyy   HH:mm').format(d.start)}',
            ),
            if (stock.reminder(d) case final DateTime due)
              txt(
                '${due.isAfter(DateTime.now()) ? 'Przypomnienie' : 'Sprawdź suszenie'} • ${DateFormat('dd.MM.yyyy HH:mm').format(due)}',
                13,
                due.isAfter(DateTime.now()) ? muted : amber,
              ),
            if (d.note.isNotEmpty) dim(d.note),
            Wrap(
              children: [
                _action(
                  Icons.edit_outlined,
                  'Edytuj',
                  () => form(_Action.drying, b, spool: s, entry: d),
                ),
                _action(
                  Icons.delete_outline,
                  'Usuń',
                  () => confirm(
                    'Usunąć wpis?',
                    'Szpula pozostanie w magazynie.',
                    () => stock.removeDrying(d.id),
                  ),
                ),
              ],
            ),
          ], distance: 10),
          padding: 16,
        ),
      );
    }
  }

  void _shopping(List<Widget Function()> rows) {
    final orders = stock.shopping;
    final suggestions = stock.suggestions;
    rows.add(
      () => stack([
        heading('Lista zakupów'),
        Wrap(
          spacing: 8,
          children: [
            _action(Icons.add, 'Z katalogu', () => go(_Section.catalog)),
            if (orders.isNotEmpty)
              _action(Icons.copy_outlined, 'Kopiuj listę', copyList),
          ],
        ),
        if (orders.isEmpty)
          dim(
            'Lista jest pusta. Dodaj filament z katalogu lub wybierz propozycję poniżej.',
          ),
      ], distance: 6),
    );
    for (final b in orders) {
      rows.add(
        () => panel(
          stack([
            _variantTitle(
              b.item,
              trailing: IconButton(
                tooltip: 'Usuń z listy',
                icon: const Icon(Icons.close),
                onPressed: () => change(
                  () => stock.setQuantity(b.item.code, 0),
                  'Usunięto z listy',
                ),
              ),
            ),
            txt(
              '${b.quantity} × ${b.pack} g  •  W magazynie ${b.grams} g',
              15,
              lime,
              FontWeight.bold,
            ),
            if (b.refills > 0)
              dim('W tym wkłady bez szpuli (refill)  •  ${b.refills} szt.')
            else
              dim(
                b.automatic
                    ? 'Ilość zależy od zapasu${b.manual > 0 ? ' • Ręcznie ${b.manual} szt.' : ''}'
                    : 'Dodano ręcznie',
              ),
            Wrap(
              spacing: 6,
              children: [
                _action(
                  Icons.edit_outlined,
                  'Ilość',
                  () => form(_Action.order, b),
                ),
                _action(
                  Icons.inventory_outlined,
                  'Kupione',
                  () => form(_Action.receive, b),
                ),
              ],
            ),
          ], distance: 8),
          padding: 16,
        ),
      );
    }
    rows.add(
      () => stack([
        const Divider(),
        heading('Do uzupełnienia (${suggestions.length})'),
        dim(
          'Sumujemy masę wszystkich szpul tego samego koloru i serii. Jeśli zapas nie przekracza progu, proponujemy zakup z uwzględnieniem listy.',
        ),
        if (suggestions.isEmpty)
          txt('Nie ma dodatkowych braków.', 14, lime)
        else if (suggestions.length > 1)
          OutlinedButton.icon(
            onPressed: () => change(
              () => stock.addSuggestions(suggestions),
              'Zaktualizowano listę zakupów',
            ),
            icon: const Icon(Icons.playlist_add),
            label: const Text('Dodaj wszystkie'),
          ),
      ], distance: 10),
    );
    for (final b in suggestions) {
      rows.add(
        () => panel(
          stack([
            _variantTitle(b.item),
            txt('Zostało ${b.grams} g  •  Próg ${b.minimum} g', 14, amber),
            _action(
              Icons.add_shopping_cart,
              'Dodaj ${b.needed - b.quantity} × ${b.pack} g',
              () => change(
                () => stock.addSuggestions([b]),
                'Zaktualizowano listę zakupów',
              ),
            ),
          ], distance: 9),
          padding: 16,
        ),
      );
    }
    rows.add(() => ShoppingProjection(stock));
  }
}

Widget _variantTitle(Variant v, {String? extra, Widget? trailing}) {
  final colors = v.colors
      .map((c) => pigment(c).withAlpha(int.parse(c.substring(7), radix: 16)))
      .toList();
  return Row(
    children: [
      Container(
        width: 46,
        height: 46,
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(
            colors: [Colors.white, Colors.white, Colors.grey, Colors.grey],
            stops: [0, .5, .5, 1],
          ),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white24),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: colors.length > 1 ? colors : [colors.first, colors.first],
            ),
          ),
          child: Center(
            child: Container(
              width: 17,
              height: 17,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: surface,
                border: Border.all(color: Colors.white30, width: 2),
              ),
            ),
          ),
        ),
      ),
      gap(12),
      Expanded(
        child: stack([
          txt(v.name, 16, ink, FontWeight.w700),
          dim(v.description),
          if (extra != null) txt(extra, 12, muted),
        ], distance: 2),
      ),
      ?trailing,
    ],
  );
}
