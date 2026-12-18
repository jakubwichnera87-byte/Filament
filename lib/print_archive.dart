part of 'main.dart';

String _weight(num amount) =>
    '${cleanGrams(amount).toString().replaceAll('.', ',')} g';

bool _needsCheck(Inventory db, Json? row) =>
    row == null ||
    debits(row).isEmpty ||
    debits(row).keys.any((uid) => !db.byUid.containsKey(uid)) ||
    (row['manual'] != true && row['warning'] != null);

Widget _printAllocation(
  BuildContext context,
  Inventory db,
  String key, {
  Job? job,
}) {
  final bill = db.bills[key];
  final item = bill ?? db.past[key];
  final entries = debits(item);
  final manual = item?['manual'] == true;
  return stack([
    if (item?['sp'] != null && job != null)
      dim('SpoolPilot • wydruk #${item!['sp']}'),
    for (final e in entries.entries)
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (db.byUid[e.key] case final s?) ...[
            CircleAvatar(
              radius: 7,
              backgroundColor: pigment(db.catalog[s.code]!.colors.first),
            ),
            gap(8),
          ],
          Expanded(child: txt(db.spoolLabel(e.key), 13)),
          gap(5),
          txt(_weight(e.value), 13, lime, FontWeight.w700),
        ],
      ),
    if (!manual && item?['zeroSlots'] is List)
      dim(
        'Slot z zapisem 0 g • ${(item!['zeroSlots'] as List).map((id) => 'SP #$id').join(', ')}',
      )
    else if (entries.isEmpty)
      dim(
        bill == null ? 'Bez przypisanej szpuli' : 'Brak rozliczonego zużycia',
      ),
    if (bill == null && !manual && item?['warning'] != null)
      txt(str(item!['warning']), 13, amber),
    if (manual) dim('Przypisano ręcznie • bez zmiany zapasu'),
    if (bill != null)
      TextButton(
        onPressed: () => UsagePage(db).edit(context, key, bill),
        child: const Text('Sprawdź rozliczenie'),
      )
    else
      TextButton(
        onPressed: () => _editPast(context, db, key, job: job),
        child: Text(entries.isEmpty ? 'Przypisz szpule' : 'Popraw przypisanie'),
      ),
  ], distance: 7);
}

Future<void> _editPast(
  BuildContext context,
  Inventory db,
  String key, {
  Job? job,
}) async {
  final row = db.past[key] ?? db.historicalJob(job!);
  final expected = db.sequence;
  final original = debits(row);
  final fields = <String, String>{
    for (final e in original.entries)
      if (db.byUid.containsKey(e.key)) e.key: '${e.value}',
  };
  final choices = db.allSpools.values.toList()
    ..sort((a, b) {
      if (a.archived != b.archived) return a.archived ? 1 : -1;
      return a.id.compareTo(b.id);
    });
  String error = '';
  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, refresh) {
        final remaining = choices
            .where((s) => !fields.containsKey(s.uid))
            .toList();
        final total = fields.values.fold<num>(0, (n, v) {
          final g = num.tryParse(v.replaceAll(',', '.'));
          return n + (g != null && g.isFinite && g > 0 && g <= 100000 ? g : 0);
        });
        return AlertDialog(
          title: const Text('Szpule w historii'),
          scrollable: true,
          content: SizedBox(
            width: 460,
            child: stack([
              txt(str(row['title']), 15, ink, FontWeight.w700),
              dim(
                'Wpisz zużycie na każdej szpuli. Zmiana dotyczy historii i raportów. Dzisiejszy zapas pozostanie bez zmian.',
              ),
              if (str(row['material']).isNotEmpty)
                dim(
                  'Materiał w źródle • ${row['material']}${str(row['color']).isEmpty ? '' : ' #${row['color']}'}',
                ),
              if (row['total'] case final num g)
                dim('Masa w źródle • ${_weight(g)}'),
              if (row['warning'] != null) txt(str(row['warning']), 13, amber),
              for (final uid in fields.keys)
                Column(
                  key: ValueKey(uid),
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    txt(db.spoolLabel(uid), 13),
                    gap(5),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            initialValue: fields[uid],
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            onChanged: (v) => refresh(() {
                              fields[uid] = v.trim();
                              error = '';
                            }),
                            decoration: const InputDecoration(
                              labelText: 'Zużycie',
                              suffixText: 'g',
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Usuń przypisanie',
                          onPressed: () => refresh(() => fields.remove(uid)),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                  ],
                ),
              if (remaining.isNotEmpty)
                DropdownButtonFormField<String>(
                  key: ValueKey('picker/${fields.keys.join('/')}'),
                  decoration: const InputDecoration(labelText: 'Dodaj szpulę'),
                  isExpanded: true,
                  itemHeight: null,
                  menuMaxHeight: 330,
                  items: [
                    for (final s in remaining)
                      DropdownMenuItem(
                        value: s.uid,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 9),
                          child: txt(db.spoolLabel(s.uid), 13),
                        ),
                      ),
                  ],
                  onChanged: (uid) {
                    if (uid != null) {
                      refresh(() {
                        fields[uid] = '';
                        error = '';
                      });
                    }
                  },
                ),
              txt('Razem • ${_weight(total)}', 15, lime, FontWeight.bold),
              if (fields.isEmpty && original.isNotEmpty)
                notice('Zapis usunie powiązania tego wydruku.'),
              if (error.isNotEmpty) notice(error),
            ]),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Anuluj'),
            ),
            FilledButton(
              onPressed: fields.isEmpty && original.isEmpty
                  ? null
                  : () {
                      try {
                        final used = {
                          for (final e in fields.entries)
                            e.key: num.parse(e.value.replaceAll(',', '.')),
                        };
                        db.correctPast(key, used, expected: expected, job: job);
                        Navigator.pop(ctx);
                      } on StateError {
                        refresh(
                          () => error =
                              'W międzyczasie zmieniono magazyn. Otwórz ponownie wydruk.',
                        );
                      } catch (_) {
                        refresh(
                          () => error =
                              'Wpisz dodatnią masę dla każdej wybranej szpuli.',
                        );
                      }
                    },
              child: const Text('Zapisz w historii'),
            ),
          ],
        );
      },
    ),
  );
}

class PrintArchive extends ConsumerStatefulWidget {
  final Inventory stock;
  final String? uid;
  const PrintArchive(this.stock, {super.key, this.uid});
  @override
  ConsumerState<PrintArchive> createState() => _PrintArchiveState();
}

class _PrintArchiveState extends ConsumerState<PrintArchive> {
  String filter = '';
  bool review = false;
  @override
  Widget build(BuildContext context) {
    final db = widget.stock, uid = widget.uid;
    ref.watch(stockEvents(db));
    final entries = <({String? key, String title, String desc, Json? row})>[];
    if (uid == null) {
      for (final a in db.records('prints')) {
        final key = db.archiveKeys[a.id];
        entries.add((
          key: key,
          title: a.title,
          desc: 'Wydruk SP #${a.id} • ${a.details}',
          row: db.bills[key] ?? db.past[key],
        ));
      }
    } else {
      for (final e in {...db.past, ...db.bills}.entries) {
        final r = e.value;
        if (!debits(r).containsKey(uid)) continue;
        final when = number(r['time']);
        final date = when == null
            ? DateTime.tryParse(str(r['date']))?.toLocal()
            : DateTime.fromMillisecondsSinceEpoch(when);
        final label = date == null
            ? ''
            : DateFormat('dd.MM.yyyy • HH:mm').format(date);
        entries.add((
          key: e.key,
          title: str(r['title']),
          desc: '$label${r['sp'] == null ? '' : ' • Wydruk SP #${r['sp']}'}',
          row: r,
        ));
      }
    }
    final list = entries.where((e) {
      if (review && !_needsCheck(db, e.row)) return false;
      if (filter.isEmpty) return true;
      return [
        e.title,
        e.desc,
        ...debits(e.row).keys.map(db.spoolLabel),
      ].join(' ').toLowerCase().contains(filter);
    }).toList();
    return Scaffold(
      appBar: AppBar(
        title: Text(
          uid == null ? 'Wydruki ze SpoolPilot' : 'Wydruki tej szpuli',
        ),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: stack([
                    if (uid != null) txt(db.spoolLabel(uid)),
                    TextField(
                      onChanged: (v) =>
                          setState(() => filter = v.toLowerCase().trim()),
                      decoration: InputDecoration(
                        labelText:
                            'Wydruk, kolor lub numer szpuli (${list.length})',
                        prefixIcon: const Icon(Icons.search),
                      ),
                    ),
                    if (uid == null)
                      FilterChip(
                        label: const Text('Do sprawdzenia'),
                        selected: review,
                        onSelected: (v) => setState(() => review = v),
                      ),
                  ], distance: 8),
                ),
                Expanded(
                  child: list.isEmpty
                      ? Center(child: dim('Brak pasujących wydruków.'))
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(14, 0, 14, 24),
                          itemCount: list.length,
                          separatorBuilder: (_, _) => gap(10),
                          itemBuilder: (ctx, i) {
                            final e = list[i];
                            return panel(
                              stack([
                                txt(e.title, 16, ink, FontWeight.w700),
                                dim(e.desc),
                                if (e.key == null)
                                  dim(
                                    'Wczytaj oryginalną kopię JSON i wybierz „Uzupełnij historię”.',
                                  )
                                else
                                  _printAllocation(context, db, e.key!),
                              ], distance: 9),
                              padding: 16,
                            );
                          },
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
