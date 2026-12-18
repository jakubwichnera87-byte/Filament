part of 'main.dart';

class History extends StatelessWidget {
  final Monitor m;
  const History(this.m, {super.key});
  @override
  Widget build(BuildContext context) => stack([
    if (m.stock != null) usageButton(context, m.stock!),
    if (m.stock?.archiveIndex.containsKey('prints') == true)
      OutlinedButton.icon(
        icon: const Icon(Icons.history),
        label: const Text('Wydruki ze SpoolPilot'),
        onPressed: () => Navigator.push(
          context,
          MaterialPageRoute<void>(builder: (_) => PrintArchive(m.stock!)),
        ),
      ),
    if (m.syncing) const LinearProgressIndicator(),
    if (m.syncError.isNotEmpty) notice(m.syncError),
    if (m.history.isEmpty)
      panel(
        dim(
          m.syncing ? 'Pobieranie historii…' : 'Brak wydruków na tym koncie.',
        ),
      ),
    for (final job in m.history)
      panel(
        Row(
          children: [
            Thumbnail(
              job.cover,
              62,
              demo: m.demo && job.title == 'Lis polarny',
            ),
            gap(),
            Expanded(
              child: stack([
                Text(
                  job.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: font(16, ink, FontWeight.w600),
                ),
                dim(
                  '${job.start == null ? '—' : DateFormat('dd.MM.yyyy • HH:mm').format(job.start!)}   ·   ${duration(job.minutes)}',
                ),
                Wrap(
                  spacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    badge(job.result, job.status == 3 ? amber : lime),
                    if (job.grams != null)
                      dim('≈ ${job.grams!.toStringAsFixed(1)} g'),
                  ],
                ),
                if (job.done &&
                    !m.demo &&
                    m.stock != null &&
                    m.stock!.pastKey(job) != null)
                  _printAllocation(
                    context,
                    m.stock!,
                    m.stock!.pastKey(job)!,
                    job: job,
                  ),
              ], distance: 5),
            ),
          ],
        ),
        padding: 15,
      ),
    if (m.more)
      Center(
        child: OutlinedButton(
          onPressed: m.syncing ? null : () => m.sync(older: true),
          child: const Text('Wczytaj starsze wydruki'),
        ),
      ),
  ], distance: 10);
}

class Statistics extends StatefulWidget {
  final Monitor? m;
  final Inventory? warehouse;
  const Statistics(this.m, {super.key}) : warehouse = null;
  const Statistics.local(this.warehouse, {super.key}) : m = null;
  @override
  State<Statistics> createState() => _StatisticsState();
}

class _StatisticsState extends State<Statistics> {
  UsagePeriod scale = UsagePeriod.month;
  int offset = 0;
  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final period = switch (scale) {
      UsagePeriod.day => DateTime(now.year, now.month, now.day + offset),
      UsagePeriod.month => DateTime(now.year, now.month + offset),
      UsagePeriod.year => DateTime(now.year + offset),
    };
    final fmt = DateFormat(switch (scale) {
      UsagePeriod.day => 'd MMMM y',
      UsagePeriod.month => 'LLLL y',
      UsagePeriod.year => 'y',
    }, 'pl');
    final bins = List.filled(switch (scale) {
      UsagePeriod.day => 24,
      UsagePeriod.month => DateUtils.getDaysInMonth(period.year, period.month),
      UsagePeriod.year => 12,
    }, 0);
    final totals = Summary();
    final m = widget.m;
    final db = widget.warehouse ?? m?.stock;
    for (final job in m?.history ?? const <Job>[]) {
      final d = job.start;
      if (d == null || !job.done || fmt.format(d) != fmt.format(period)) {
        continue;
      }
      totals.add(job);
      bins[switch (scale) {
        UsagePeriod.day => d.hour,
        UsagePeriod.month => d.day - 1,
        UsagePeriod.year => d.month - 1,
      }]++;
    }
    final high = math.max(1, bins.reduce(math.max));
    String unit(int i) => switch (scale) {
      UsagePeriod.day => '${i.toString().padLeft(2, '0')} h',
      UsagePeriod.month => '${i + 1}',
      UsagePeriod.year => DateFormat('MMM', 'pl').format(DateTime(2026, i + 1)),
    };
    return stack([
      if (m != null && m.syncError.isNotEmpty) notice(m.syncError),
      panel(
        stack([
          Center(
            child: SegmentedButton<UsagePeriod>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: UsagePeriod.day, label: Text('Dzień')),
                ButtonSegment(value: UsagePeriod.month, label: Text('Miesiąc')),
                ButtonSegment(value: UsagePeriod.year, label: Text('Rok')),
              ],
              selected: {scale},
              onSelectionChanged: (v) => setState(() {
                scale = v.first;
                offset = 0;
              }),
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                tooltip: 'Poprzedni okres',
                onPressed: () => setState(() => offset--),
                icon: const Icon(Icons.chevron_left),
              ),
              txt(fmt.format(period), 17),
              IconButton(
                tooltip: 'Następny okres',
                onPressed: offset == 0 ? null : () => setState(() => offset++),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
          if (m != null) ...[
            Row(
              children: [
                Expanded(child: metric('Wydruki', '${totals.count}')),
                Expanded(child: metric('Skuteczność', totals.ratio)),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: metric(
                    'Czas pracy',
                    duration(totals.timed == 0 ? null : totals.minutes),
                  ),
                ),
                Expanded(
                  child: metric(
                    'Plan płyt • chmura',
                    totals.weighed == 0
                        ? '—'
                        : '≈ ${totals.grams.toStringAsFixed(1)} g',
                  ),
                ),
              ],
            ),
          ],
        ]),
      ),
      if (db != null)
        _UsagePanels(db, period, scale, unit, key: ValueKey('$scale:$period')),
      if (m != null)
        panel(
          stack([
            heading('Liczba wydruków'),
            if (totals.count == 0)
              dim('Brak zakończonych wydruków w tym okresie.')
            else ...[
              SizedBox(
                height: 150,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (int i = 0; i < bins.length; i++)
                      Expanded(
                        child: Tooltip(
                          message: '${unit(i)} • ${bins[i]} szt.',
                          child: Container(
                            height: math.max(3, 146 * bins[i] / high),
                            margin: const EdgeInsets.symmetric(horizontal: 1.5),
                            decoration: BoxDecoration(
                              color: bins[i] > 0 ? lime : edge,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  dim(unit(0)),
                  dim(unit(bins.length ~/ 2)),
                  dim(unit(bins.length - 1)),
                ],
              ),
            ],
            const Divider(),
            dim(
              'Na podstawie wczytanej historii. Masa jest szacunkiem dla całej płyty, również po przerwaniu druku. Czas wynika z dat rozpoczęcia i zakończenia.',
            ),
            if (m.more)
              TextButton(
                onPressed: m.syncing ? null : () => m.sync(older: true),
                child: const Text('Wczytaj starsze wydruki'),
              ),
          ]),
        ),
    ]);
  }
}

class _UsagePanels extends ConsumerStatefulWidget {
  final Inventory db;
  final DateTime period;
  final UsagePeriod scale;
  final String Function(int) unit;
  const _UsagePanels(this.db, this.period, this.scale, this.unit, {super.key});
  @override
  ConsumerState<_UsagePanels> createState() => _UsagePanelsState();
}

class _UsagePanelsState extends ConsumerState<_UsagePanels> {
  bool byWeight = false, expanded = false;
  int? selected;
  late UsageReport report;
  int revision = -1;
  @override
  Widget build(BuildContext context) {
    final db = widget.db;
    ref.watch(stockEvents(db));
    if (revision != db.revision) {
      report = db.report(widget.period, widget.scale);
      revision = db.revision;
    }
    final r = report;
    final rank = r.ranking(byWeight: byWeight);
    final maxMass = r.grams.reduce(math.max);
    final at = selected ?? r.grams.indexOf(maxMass);
    final fmt = NumberFormat('0.##', 'pl');
    String g(num n) => '${fmt.format(n)} g';
    String date(int i) => switch (widget.scale) {
      UsagePeriod.day => widget.unit(i),
      UsagePeriod.month => DateFormat(
        'd MMM',
        'pl',
      ).format(DateTime(widget.period.year, widget.period.month, i + 1)),
      UsagePeriod.year => widget.unit(i),
    };
    void move(double x, double width) {
      final i = (x / width * r.grams.length).floor().clamp(
        0,
        r.grams.length - 1,
      );
      if (selected != i) setState(() => selected = i);
    }

    return stack([
      panel(
        stack([
          heading('Zużycie filamentu'),
          Wrap(
            spacing: 24,
            runSpacing: 10,
            children: [
              metric('Łącznie', g(r.total)),
              metric(
                'W tym płukanie',
                r.knownFlush == 0 ? '—' : '≈ ${g(r.purged)}',
              ),
            ],
          ),
          if (maxMass > 0) ...[
            LayoutBuilder(
              builder: (context, c) => GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) => move(d.localPosition.dx, c.maxWidth),
                onHorizontalDragUpdate: (d) =>
                    move(d.localPosition.dx, c.maxWidth),
                child: SizedBox(
                  height: 118,
                  child: Stack(
                    children: [
                      for (final top in [0.0, 56.0, 112.0])
                        Positioned(
                          top: top,
                          left: 0,
                          right: 0,
                          child: const Divider(height: 1, color: edge),
                        ),
                      Positioned.fill(
                        bottom: 5,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            for (int i = 0; i < r.grams.length; i++)
                              Expanded(
                                child: Semantics(
                                  label: '${date(i)} • ${g(r.grams[i])}',
                                  child: Container(
                                    margin: const EdgeInsets.symmetric(
                                      horizontal: 1.5,
                                    ),
                                    height: math.max(
                                      3,
                                      110 * r.grams[i] / maxMass,
                                    ),
                                    clipBehavior: Clip.antiAlias,
                                    decoration: BoxDecoration(
                                      color: i == at
                                          ? ink
                                          : r.grams[i] == 0
                                          ? edge
                                          : lime.withValues(alpha: .77),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    alignment: Alignment.bottomCenter,
                                    child: Container(
                                      height: 110 * r.flush[i] / maxMass,
                                      color: amber,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                for (final i in [0, r.grams.length ~/ 2, r.grams.length - 1])
                  dim(widget.unit(i)),
              ],
            ),
            Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                txt(
                  '${date(at)}  •  ${g(r.grams[at])}',
                  14,
                  ink,
                  FontWeight.w700,
                ),
                if (r.flush[at] > 0)
                  txt('Płukanie ≈ ${g(r.flush[at])}', 13, amber),
              ],
            ),
            dim(
              'Wybierz słupek, aby sprawdzić zużycie. Pomarańczowa część oznacza płukanie dyszy.',
            ),
            if (r.unmeasured > 0)
              dim('Wpisy bez danych o płukaniu • ${r.unmeasured}'),
          ] else
            dim('Brak rozliczonego zużycia w tym okresie.'),
          dim(
            'Dane z rozliczeń magazynu i wcześniejszych wpisów zużycia SpoolPilot.',
          ),
        ], distance: 10),
      ),
      panel(
        stack([
          heading('Nieudane wydruki'),
          Wrap(
            spacing: 20,
            runSpacing: 8,
            children: [
              metric('Liczba zadań', '${r.failures}'),
              metric(
                'Znane koszty',
                r.failures > 0 && r.priced == 0 ? '—' : pln(r.cost),
              ),
            ],
          ),
          if (r.failures > 0)
            dim(
              'Wyceniono ${r.priced} z ${r.failures}. ${r.incomplete > 0 ? 'Częściowe koszty • ${r.incomplete}. ' : ''}Sumujemy rozliczony materiał i energię według dostępnych stawek oraz koszty z archiwum.',
            ),
          if (r.pending > 0) usageButton(context, db),
        ], distance: 10),
      ),
      panel(
        stack([
          heading('Ranking kolorów'),
          if (rank.isEmpty)
            dim('Brak danych o kolorach.')
          else ...[
            Wrap(
              spacing: 8,
              children: [
                for (final value in [false, true])
                  ChoiceChip(
                    label: Text(value ? 'Masa' : 'Liczba użyć'),
                    selected: byWeight == value,
                    onSelected: (_) => setState(() => byWeight = value),
                  ),
              ],
            ),
            for (final item in rank.take(expanded ? rank.length : 5))
              Row(
                children: [
                  AmsPanel.spool(Slot(0, item.variant.colors.first), 28),
                  gap(10),
                  Expanded(
                    child: stack([
                      txt(item.variant.name, 14, ink, FontWeight.w600),
                      dim('Użycia • ${item.uses}'),
                    ], distance: 1),
                  ),
                  gap(6),
                  txt(g(item.grams), 14, lime, FontWeight.w600),
                ],
              ),
            if (rank.length > 5)
              TextButton(
                onPressed: () => setState(() => expanded = !expanded),
                child: Text(
                  expanded ? 'Zwiń' : 'Wszystkie kolory (${rank.length})',
                ),
              ),
            dim(
              'Zliczamy kolor raz na wydruk. Osobno liczymy wpisy zużycia bez powiązanego wydruku. Łączymy warianty o tych samych próbkach koloru.',
            ),
          ],
        ], distance: 12),
      ),
    ]);
  }
}
