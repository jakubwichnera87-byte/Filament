part of 'main.dart';

class History extends StatelessWidget {
  final Monitor m;
  const History(this.m, {super.key});
  @override
  Widget build(BuildContext context) => stack([
    if (m.stock != null) usageButton(context, m.stock!),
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

enum Scale { day, month, year }

class Statistics extends StatefulWidget {
  final Monitor m;
  const Statistics(this.m, {super.key});
  @override
  State<Statistics> createState() => _StatisticsState();
}

class _StatisticsState extends State<Statistics> {
  Scale scale = Scale.month;
  int offset = 0;
  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final period = switch (scale) {
      Scale.day => DateTime(now.year, now.month, now.day + offset),
      Scale.month => DateTime(now.year, now.month + offset),
      Scale.year => DateTime(now.year + offset),
    };
    final fmt = DateFormat(switch (scale) {
      Scale.day => 'd MMMM y',
      Scale.month => 'LLLL y',
      Scale.year => 'y',
    }, 'pl');
    final bins = List.filled(switch (scale) {
      Scale.day => 24,
      Scale.month => DateUtils.getDaysInMonth(period.year, period.month),
      Scale.year => 12,
    }, 0);
    final totals = Summary();
    for (final job in widget.m.history) {
      final d = job.start;
      if (d == null || !job.done || fmt.format(d) != fmt.format(period)) {
        continue;
      }
      totals.add(job);
      bins[switch (scale) {
        Scale.day => d.hour,
        Scale.month => d.day - 1,
        Scale.year => d.month - 1,
      }]++;
    }
    final high = math.max(1, bins.reduce(math.max));
    String unit(int i) => switch (scale) {
      Scale.day => '${i.toString().padLeft(2, '0')} h',
      Scale.month => '${i + 1}',
      Scale.year => DateFormat('MMM', 'pl').format(DateTime(2026, i + 1)),
    };
    return stack([
      if (widget.m.syncError.isNotEmpty) notice(widget.m.syncError),
      panel(
        stack([
          Center(
            child: SegmentedButton<Scale>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: Scale.day, label: Text('Dzień')),
                ButtonSegment(value: Scale.month, label: Text('Miesiąc')),
                ButtonSegment(value: Scale.year, label: Text('Rok')),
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
                  'Filament',
                  totals.weighed == 0
                      ? '—'
                      : '≈ ${totals.grams.toStringAsFixed(1)} g',
                ),
              ),
            ],
          ),
        ]),
      ),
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
          if (widget.m.more)
            TextButton(
              onPressed: widget.m.syncing
                  ? null
                  : () => widget.m.sync(older: true),
              child: const Text('Wczytaj starsze wydruki'),
            ),
        ]),
      ),
    ]);
  }
}
