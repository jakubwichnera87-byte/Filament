part of 'main.dart';

class _SlotAssignment extends StatelessWidget {
  final Monitor monitor;
  final Slot slot;
  const _SlotAssignment(this.monitor, this.slot);
  @override
  Widget build(BuildContext context) {
    final db = monitor.stock!, printer = monitor.selected!.serial;
    final spool = db.assigned(printer, slot.index);
    final reason = db.slotWarning(printer, slot);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        backgroundColor: pigment(slot.color),
        child: Container(
          padding: const EdgeInsets.all(4),
          decoration: const BoxDecoration(shape: BoxShape.circle, color: bg),
          child: txt(label(slot.index), 12),
        ),
      ),
      title: txt(
        spool == null
            ? 'Brak przypisania'
            : '#${spool.id}  ${db.catalog[spool.code]!.name}',
        15,
        ink,
        FontWeight.bold,
      ),
      subtitle: stack([
        dim(
          [
            if (slot.material.isNotEmpty) slot.material,
            if (slot.remain != null) 'AMS ${slot.remain}%',
            if (spool != null) '${spool.grams} g',
            if (slot.tag.isNotEmpty) 'RFID',
          ].join(' • '),
        ),
        if (reason.isNotEmpty) txt(reason, 12, amber),
      ], distance: 3),
      trailing: const Icon(Icons.chevron_right),
      onTap: () async {
        final id = await showDialog<int>(
          context: context,
          builder: (ctx) => SimpleDialog(
            title: Text('Szpula • ${label(slot.index)}'),
            children: [
              if (db.spools.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(18),
                  child: Text('Najpierw dodaj szpulę w magazynie.'),
                ),
              for (final s in db.candidates(slot))
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(ctx, s.id),
                  child: _variantTitle(
                    db.catalog[s.code]!,
                    extra: [
                      '#${s.id}',
                      '${s.grams} g',
                      if (s.location.isNotEmpty) s.location,
                      if (db.recognized(slot, s))
                        'Zgodne RFID'
                      else if (db.mismatch(slot, s).isNotEmpty)
                        db.mismatch(slot, s)
                      else if (slot.color.isNotEmpty)
                        'Zgodny kolor',
                    ].join(' • '),
                  ),
                ),
              if (spool != null)
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(ctx, -1),
                  child: txt('Odłącz szpulę', 14, amber),
                ),
            ],
          ),
        );
        if (id == null || !context.mounted) return;
        try {
          if (id != -1 && db.spools[id] == null) {
            throw StateError('Brak szpuli');
          }
          db.assign(printer, slot, id == -1 ? null : db.spools[id]);
          monitor.account();
        } catch (_) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Nie można przypisać szpuli.')),
          );
        }
      },
    );
  }
}

class ForecastPanel extends StatelessWidget {
  final Monitor monitor;
  const ForecastPanel(this.monitor, {super.key});
  @override
  Widget build(BuildContext context) {
    final db = monitor.stock!;
    final demands = db.forecast(
      monitor.selected!.serial,
      monitor.live,
      monitor.job,
      monitor.timeline,
    );
    final bySpool = <String, num>{}, byCode = <String, num>{};
    for (final d in demands) {
      final s = d.spool;
      if (s == null || d.grams == null) continue;
      bySpool[s.uid] = cleanGrams((bySpool[s.uid] ?? 0) + d.grams!);
      byCode[s.code] = cleanGrams((byCode[s.code] ?? 0) + d.grams!);
    }
    return panel(
      stack([
        heading('Zapas na wydruk'),
        dim(
          'Szacunek dla całej płyty. Zużycie zostanie rozliczone po zakończeniu.',
        ),
        if (monitor.timeline?.flushGrams case final double flush)
          if (flush > 0) dim('W tym płukanie dyszy ≈ ${cleanGrams(flush)} g'),
        if (demands.isEmpty) dim('Czekam na dane z Bambu Cloud.'),
        for (final d in demands)
          Row(
            children: [
              Expanded(
                child: txt(
                  'T${d.tool}  •  ${label(d.slot)}  ${d.spool == null ? '' : db.catalog[d.spool!.code]!.name}',
                ),
              ),
              txt(
                d.grams == null ? 'Brak masy' : '≈ ${cleanGrams(d.grams!)} g',
                14,
                lime,
                FontWeight.bold,
              ),
            ],
          ),
        for (final d in demands)
          if (d.warning.isNotEmpty) txt('T${d.tool} • ${d.warning}', 13, amber),
        for (final e in bySpool.entries) _stockLine(db, e.key, e.value),
        if (demands.isNotEmpty &&
            demands.every(
              (d) => d.warning.isEmpty && d.grams != null && d.spool != null,
            ))
          costSummary(
            db.quote(byCode, monitor.job?.minutes ?? _durationEstimate()),
          ),
        for (final e in byCode.entries)
          if (e.value > db.balances[e.key]!.grams)
            _restock(context, db, e.key, e.value),
      ], distance: 11),
    );
  }

  int? _durationEstimate() {
    final p = monitor.live;
    if (p.remaining == null || p.percent == null || p.percent! >= 100) {
      return null;
    }
    return (p.remaining! * 100 / (100 - p.percent!)).round();
  }

  Widget _stockLine(Inventory db, String uid, num used) {
    final s = db.byUid[uid]!;
    final left = cleanGrams(s.grams - used);
    final spare = db.spools.values
        .where((v) => v.uid != uid && v.code == s.code && v.grams >= -left)
        .firstOrNull;
    return Container(
      padding: const EdgeInsets.all(12),
      width: double.infinity,
      decoration: BoxDecoration(
        color: raised,
        borderRadius: BorderRadius.circular(12),
      ),
      child: stack([
        dim('Szpula #${s.id}  •  ${s.grams} g w magazynie'),
        txt(
          left < 0 ? 'Brakuje ${-left} g' : 'Po wydruku ≈ $left g',
          15,
          left <= db.balances[s.code]!.minimum ? amber : lime,
          FontWeight.bold,
        ),
        if (left < 0 && spare != null)
          dim('Zapasowa #${spare.id} • ${spare.grams} g  ${spare.location}'),
      ], distance: 5),
    );
  }

  Widget _restock(BuildContext context, Inventory db, String code, num need) {
    final b = db.balances[code]!;
    final extra = ((need - b.grams) / b.pack).ceil() - b.quantity;
    if (extra <= 0) {
      return dim('${b.item.name} • brakująca ilość jest na liście zakupów.');
    }
    return OutlinedButton.icon(
      icon: const Icon(Icons.add_shopping_cart),
      onPressed: () {
        db.setQuantity(code, b.quantity + extra);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Zaktualizowano listę zakupów')),
        );
      },
      label: Text('${b.item.name} • dodaj $extra × ${b.pack} g'),
    );
  }
}

Widget usageButton(BuildContext context, Inventory stock) {
  final pending = stock.bills.values
      .where((b) => b['status'] == 'pending')
      .length;
  return OutlinedButton.icon(
    onPressed: () => Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => UsagePage(stock)),
    ),
    icon: Icon(Icons.receipt_long_outlined, color: pending > 0 ? amber : lime),
    label: Text(
      pending == 0 ? 'Rozliczenia szpul' : 'Do zatwierdzenia ($pending)',
    ),
  );
}

class UsagePage extends ConsumerWidget {
  final Inventory stock;
  const UsagePage(this.stock, {super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(stockEvents(stock));
    final entries = stock.bills.entries.toList()
      ..sort((a, b) => (b.value['time'] as int).compareTo(a.value['time']));
    return Scaffold(
      appBar: AppBar(title: const Text('Rozliczenia szpul')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 800),
            child: entries.isEmpty
                ? const Text('Brak nowych rozliczeń.')
                : ListView.separated(
                    padding: const EdgeInsets.all(14),
                    itemCount: entries.length,
                    separatorBuilder: (_, _) => gap(),
                    itemBuilder: (context, i) {
                      final e = entries[i], bill = e.value;
                      final state = bill['status'];
                      final used = debits(bill);
                      return panel(
                        stack([
                          heading(str(bill['title'])),
                          dim(
                            DateFormat('dd.MM.yyyy • HH:mm').format(
                              DateTime.fromMillisecondsSinceEpoch(bill['time']),
                            ),
                          ),
                          badge(switch (state) {
                            'pending' => 'Do zatwierdzenia',
                            'auto' => 'Rozliczono • szacunek',
                            'undone' => 'Cofnięto',
                            _ => 'Zatwierdzono',
                          }, state == 'pending' ? amber : lime),
                          if (state == 'pending')
                            dim(
                              '${bill['why']}${bill['total'] == null ? '' : ' • Plan całej płyty ${bill['total']} g'}',
                            ),
                          if (failedPrint(bill))
                            badge('Wydruk nieudany', amber),
                          if (used.isNotEmpty) ...[
                            costSummary(stock.billCost(bill)),
                            if (bill['flush'] case final num flush)
                              dim('W tym płukanie dyszy ≈ $flush g'),
                          ],
                          for (final line in used.entries)
                            txt('${_name(line.key)} • ${line.value} g'),
                          Wrap(
                            spacing: 8,
                            children: [
                              TextButton(
                                onPressed: () => edit(context, e.key, bill),
                                child: Text(
                                  state == 'pending'
                                      ? 'Sprawdź zużycie'
                                      : 'Skoryguj',
                                ),
                              ),
                              if (used.isNotEmpty)
                                TextButton(
                                  onPressed: () => undo(context, e.key),
                                  child: const Text('Cofnij rozliczenie'),
                                ),
                            ],
                          ),
                        ], distance: 9),
                      );
                    },
                  ),
          ),
        ),
      ),
    );
  }

  String _name(String uid) {
    final s = stock.byUid[uid];
    return s == null
        ? 'Usunięta szpula'
        : '#${s.id} ${stock.catalog[s.code]!.name}';
  }

  Future<void> undo(BuildContext context, String key) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cofnąć rozliczenie?'),
        content: const Text(
          'Odjęte gramy wrócą na szpule. Wydruk pozostanie w historii.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Anuluj'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Cofnij'),
          ),
        ],
      ),
    );
    if (ok == true && context.mounted) {
      try {
        stock.correct(key, {});
      } catch (_) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Nie można przywrócić masy. Sprawdź szpule.'),
          ),
        );
      }
    }
  }

  Future<void> edit(BuildContext context, String key, Json bill) async {
    final values = <String, String>{};
    var flush = str(bill['flush']);
    final preset = bill['status'] == 'auto' || bill['status'] == 'manual'
        ? debits(bill)
        : failedPrint(bill)
        ? <String, dynamic>{}
        : obj(bill['estimate']);
    for (final s in stock.spools.values) {
      values[s.uid] = str(preset[s.uid]);
    }
    var error = '';
    final version = stock.sequence;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, refresh) => AlertDialog(
          scrollable: true,
          title: const Text('Zużycie w gramach'),
          content: SizedBox(
            width: 430,
            child: stack([
              dim(
                'Wpisz zużycie dla każdej użytej szpuli. Puste pole oznacza 0 g.',
              ),
              for (final s in stock.spools.values)
                TextFormField(
                  initialValue: values[s.uid],
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: _name(s.uid),
                    suffixText: 'g',
                  ),
                  onChanged: (v) => values[s.uid] = v.trim(),
                ),
              TextFormField(
                initialValue: flush,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'W tym płukanie dyszy (g)',
                  hintText: 'Puste = brak danych',
                ),
                onChanged: (v) => flush = v.trim(),
              ),
              dim(
                'Płukanie jest częścią wpisanego zużycia. Nie dodawaj go drugi raz.',
              ),
              if (error.isNotEmpty) notice(error),
            ]),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Anuluj'),
            ),
            FilledButton(
              onPressed: () {
                try {
                  if (stock.sequence != version) {
                    throw StateError('Zmieniono stan');
                  }
                  final next = <String, num>{};
                  for (final e in values.entries) {
                    if (e.value.isEmpty) continue;
                    final n = num.parse(e.value.replaceAll(',', '.'));
                    if (!n.isFinite || n < 0 || n > 10000) {
                      throw const FormatException();
                    }
                    if (n > 0) next[e.key] = cleanGrams(n);
                  }
                  final purge = flush.isEmpty
                      ? null
                      : num.parse(flush.replaceAll(',', '.'));
                  if (purge != null &&
                      (!purge.isFinite ||
                          purge < 0 ||
                          purge > next.values.fold<num>(0, (a, b) => a + b))) {
                    refresh(
                      () => error =
                          'Płukanie nie może przekraczać łącznego zużycia.',
                    );
                    return;
                  }
                  stock.correct(key, next, flush: purge, editFlush: true);
                  Navigator.pop(ctx);
                } catch (_) {
                  refresh(
                    () => error =
                        'Sprawdź stan i masę szpul. Jeśli dane się zmieniły, otwórz rozliczenie ponownie.',
                  );
                }
              },
              child: const Text('Zatwierdź'),
            ),
          ],
        ),
      ),
    );
  }
}
