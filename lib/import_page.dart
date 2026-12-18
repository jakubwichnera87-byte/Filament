part of 'main.dart';

Future<SpoolBackup?> _selectBackup(Map<String, Variant> catalog) async {
  final bytes = await pickBackup();
  if (bytes == null) return null;
  return Isolate.run(() => SpoolBackup.parse(bytes, catalog));
}

final backupReaderProvider = Provider((_) => _selectBackup);

class _ImportPage extends ConsumerStatefulWidget {
  final Inventory stock;
  const _ImportPage(this.stock);
  @override
  ConsumerState<_ImportPage> createState() => _ImportPageState();
}

class _ImportPageState extends ConsumerState<_ImportPage> {
  ImportPlan? plan;
  bool busy = false, update = false;
  String warning = '';
  Inventory get stock => widget.stock;

  Future<void> readFile() async {
    setState(() {
      busy = true;
      warning = '';
      update = false;
    });
    try {
      final data = await ref.read(backupReaderProvider)(stock.catalog);
      if (!mounted || data == null) return;
      plan = ImportPlan(stock, data);
    } on PlatformException catch (e) {
      warning = e.code == 'size'
          ? 'Plik przekracza 32 MB.'
          : 'Nie udało się odczytać pliku. Wybierz inną kopię.';
    } on FormatException {
      warning =
          'Nie rozpoznano kopii SpoolPilot. Wybierz plik JSON z danymi magazynu.';
    } catch (_) {
      warning =
          'Nie można otworzyć kopii. Sprawdź format pliku i dostęp do niego.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> apply({bool historyOnly = false}) async {
    final p = plan!;
    setState(() {
      busy = true;
      warning = '';
    });
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    try {
      stock.importData(p, updateSpools: update, historyOnly: historyOnly);
    } catch (_) {
      setState(() {
        busy = false;
        warning =
            'Nie udało się zapisać importu. Sprawdź wolne miejsce i wybierz plik ponownie.';
      });
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          historyOnly
              ? 'Uzupełniono historię • ${p.repairs} wydruków. Zapas bez zmian.'
              : 'Zapisano ${p.total + (update ? p.updates.length : 0)} rekordów z kopii SpoolPilot.',
        ),
      ),
    );
    Navigator.pop(context, true);
  }

  Widget count(String name, int n) => Row(
    children: [
      Expanded(child: txt(name)),
      gap(10),
      txt('$n', 16, lime, FontWeight.w700),
    ],
  );

  Widget archiveLink(String kind, int n) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(kind == 'spools' ? 'Szpule archiwalne' : archiveLabels[kind]!),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [txt('$n', 15, lime), const Icon(Icons.chevron_right)],
    ),
    onTap: () => Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => kind == 'prints'
            ? PrintArchive(stock)
            : _ArchivePage(
                title: kind == 'spools'
                    ? 'Szpule archiwalne'
                    : archiveLabels[kind]!,
                entries: kind == 'spools'
                    ? [
                        for (final s in stock.archived.values)
                          (
                            kind: kind,
                            id: s.source!,
                            title:
                                '${stock.catalog[s.code]!.name}  •  SP #${s.source}',
                            details:
                                '${stock.catalog[s.code]!.description}  •  ${s.grams} g  •  Szpula #${s.id}',
                          ),
                      ]
                    : stock.records(kind),
              ),
      ),
    ),
  );

  Widget preview(ImportPlan p) {
    final active = p.rolls.where((s) => !s.archived);
    final qty = p.orders.fold(0, (n, r) => n + r.quantity);
    final grams = active.fold<num>(0, (n, s) => n + s.grams);
    final b = p.backup;
    return stack([
      panel(
        stack([
          heading('Podgląd importu'),
          dim('SpoolPilot ${b.version}  •  Nowe rekordy'),
          count('Aktywne szpule', active.length),
          count('Szpule archiwalne', p.rolls.length - active.length),
          count('Suszenia', p.logs.length),
          count('Pozycje zakupowe ($qty szt.)', p.orders.length),
          count('Dodatkowe kolory', b.extras.length),
          for (final e in archiveLabels.entries)
            count(e.value, p.archive.where((r) => r.kind == e.key).length),
          if (p.withSpools + p.unassigned > 0) ...[
            const Divider(),
            heading('Powiązania wydruków'),
            count('Ze szpulami', p.withSpools),
            count('W tym z kilkoma szpulami', p.multi),
            count('Bez potwierdzonego zużycia', p.unassigned),
            if (p.repairs > 0) ...[
              dim(
                'Uzupełnij wcześniej wczytane wydruki bez zmiany zapasu, zakupów i suszenia. Zachowamy ręczne korekty.',
              ),
              FilledButton.icon(
                onPressed: busy ? null : () => apply(historyOnly: true),
                icon: const Icon(Icons.history),
                label: Text('Uzupełnij historię (${p.repairs})'),
              ),
            ],
          ],
          const Divider(),
          dim(
            'Nowy zapas  ${NumberFormat('#,##0.###', 'pl').format(grams)} g  •  Próg nowych wariantów  ${b.minimum} g',
          ),
          if (b.matchedColors > 0)
            dim(
              'Sprawdzono ${b.matchedColors} kolorów z kopii. Zachowano dopasowania w katalogu.',
            ),
          if (p.existing > 0) dim('Już zapisane rekordy  •  ${p.existing}'),
          if (b.bought > 0) dim('Pominięte kupione pozycje  •  ${b.bought}'),
          if (p.skipped > 0)
            notice(
              'Pominięte rekordy bez poprawnych danych lub z konfliktem identyfikatorów  •  ${p.skipped}',
            ),
          if (p.updates.isNotEmpty)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: update,
              title: Text('Zaktualizuj szpule (${p.updates.length})'),
              subtitle: const Text(
                'Zastąp masę, pojemność, miejsce i stan archiwalny wcześniej importowanych szpul wartościami z tej kopii.',
              ),
              onChanged: busy ? null : (v) => setState(() => update = v!),
            ),
          if (p.total == 0 && p.updates.isEmpty)
            txt('Brak nowych danych do importu.', 14, amber),
        ], distance: 10),
        padding: 16,
      ),
      dim(
        'Połączymy dane według identyfikatorów z jednej bazy SpoolPilot. Lokalne szpule pozostaną bez zmian. Historia zużycia nie zmniejszy zapasu.',
      ),
      Wrap(
        spacing: 8,
        children: [
          FilledButton.icon(
            icon: const Icon(Icons.download),
            label: const Text('Importuj'),
            onPressed: busy || (p.total == 0 && !update) ? null : apply,
          ),
          TextButton(
            onPressed: busy
                ? null
                : () => setState(() {
                    plan = null;
                    warning = '';
                  }),
            child: const Text('Anuluj'),
          ),
        ],
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Dane SpoolPilot')),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (busy) const LinearProgressIndicator(),
              if (warning.isNotEmpty) notice(warning),
              if (plan != null)
                preview(plan!)
              else
                stack([
                  panel(
                    stack([
                      heading('Import kopii JSON'),
                      dim(
                        'Wybierz kopię automatyczną lub eksport SpoolPilot. Zobaczysz podsumowanie przed zapisem. Maksymalny rozmiar to 32 MB.',
                      ),
                      FilledButton.icon(
                        onPressed: busy ? null : readFile,
                        icon: const Icon(Icons.folder_open),
                        label: const Text('Wybierz plik JSON'),
                      ),
                      dim(
                        'Plik jest odczytywany na tym urządzeniu. Pomijamy dane logowania, klucze i konfigurację drukarki.',
                      ),
                    ]),
                  ),
                  if (stock.archived.isNotEmpty ||
                      stock.archiveIndex.isNotEmpty)
                    panel(
                      stack([
                        heading('Archiwum lokalne'),
                        dim(
                          'Wydruki pokazują użyte szpule. Wpis z Bambu Cloud połączymy tylko przy zgodnym identyfikatorze drukarki i zadania.',
                        ),
                        if (stock.archived.isNotEmpty)
                          archiveLink('spools', stock.archived.length),
                        if (stock.archiveIndex.containsKey('prints') &&
                            stock.archiveKeys.length <
                                stock.archiveIndex['prints']!.length)
                          notice(
                            'Starszy import bez powiązań. Wybierz ponownie tę samą kopię JSON i użyj „Uzupełnij historię”.',
                          ),
                        for (final e in archiveLabels.entries)
                          if (stock.archiveIndex.containsKey(e.key))
                            archiveLink(
                              e.key,
                              stock.archiveIndex[e.key]!.length,
                            ),
                      ], distance: 4),
                    ),
                ]),
            ],
          ),
        ),
      ),
    ),
  );
}

class _ArchivePage extends StatefulWidget {
  final String title;
  final List<ArchiveRow> entries;
  const _ArchivePage({required this.title, required this.entries});
  @override
  State<_ArchivePage> createState() => _ArchivePageState();
}

class _ArchivePageState extends State<_ArchivePage> {
  String filter = '';
  @override
  Widget build(BuildContext context) {
    final list = widget.entries
        .where((e) => '${e.title} ${e.details}'.toLowerCase().contains(filter))
        .toList();
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: TextField(
                    onChanged: (v) =>
                        setState(() => filter = v.toLowerCase().trim()),
                    decoration: InputDecoration(
                      labelText: 'Szukaj w archiwum (${list.length})',
                      prefixIcon: const Icon(Icons.search),
                    ),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: list.length,
                    itemBuilder: (_, i) => ListTile(
                      title: txt(list[i].title, 15, ink, FontWeight.w600),
                      subtitle: dim(list[i].details),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
