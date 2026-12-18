part of 'main.dart';

class Dashboard extends StatelessWidget {
  final Monitor m;
  final bool columns;
  final VoidCallback openAms;
  const Dashboard(
    this.m, {
    super.key,
    required this.columns,
    required this.openAms,
  });
  @override
  Widget build(BuildContext context) {
    final p = m.live;
    final main = stack([
      JobPanel(m),
      TimelinePanel(m),
      if (m.accountingWarning.isNotEmpty) notice(m.accountingWarning),
      if (m.stock != null) ...[
        if (m.stock!.bills.values.any((b) => b['status'] == 'pending'))
          usageButton(context, m.stock!),
        if (m.live.printing) ForecastPanel(m),
      ],
    ]);
    final side = stack([
      AmsPanel(m, onTap: openAms),
      panel(
        stack([
          heading('Temperatury'),
          temperature(p, 'nozzle', 'Dysza', Icons.device_thermostat),
          temperature(p, 'bed', 'Stół', Icons.layers_outlined),
        ]),
      ),
    ]);
    return stack([
      if (p.error.isNotEmpty) notice(p.error),
      if (columns)
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(flex: 15, child: main),
            gap(18),
            Expanded(flex: 10, child: side),
          ],
        )
      else ...[
        main,
        side,
      ],
    ]);
  }

  Widget temperature(PrinterState p, String key, String title, IconData icon) {
    String temp(String field) {
      final v = double.tryParse(str(p.fields[field]));
      return v == null ? '—' : '${v.round()}°';
    }

    return Row(
      children: [
        Icon(icon, size: 22, color: amber),
        gap(10),
        Expanded(child: txt(title)),
        txt(temp('${key}_temper'), 18),
        dim(' / ${temp('${key}_target_temper')}C'),
      ],
    );
  }
}

class JobPanel extends StatelessWidget {
  final Monitor m;
  const JobPanel(this.m, {super.key});
  @override
  Widget build(BuildContext context) {
    final p = m.live;
    final job = m.job;
    final name = p.title.isNotEmpty ? p.title : job?.title;
    final active = p.printing || p.state == 'FINISH' || p.state == 'FAILED';
    return panel(
      stack([
        Row(
          children: [
            Expanded(child: txt('BIEŻĄCY WYDRUK', 11, muted, FontWeight.w700)),
            Flexible(
              child: Align(
                alignment: Alignment.centerRight,
                child: badge(p.status, p.state == 'RUNNING' ? lime : amber),
              ),
            ),
          ],
        ),
        LayoutBuilder(
          builder: (context, c) {
            final size = c.maxWidth > 460
                ? 132.0
                : c.maxWidth > 295
                ? 98.0
                : 74.0;
            return Row(
              children: [
                Thumbnail(job?.cover ?? '', size, demo: m.demo),
                gap(c.maxWidth > 460 ? 26 : 16),
                Expanded(
                  child: stack([
                    Text(
                      active
                          ? name ?? 'Wydruk'
                          : p.state == 'IDLE'
                          ? 'Brak aktywnego wydruku'
                          : 'Oczekiwanie na dane',
                      style: font(
                        c.maxWidth > 460 ? 22 : 16,
                        ink,
                        FontWeight.w600,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (active)
                      txt(
                        p.percent == null ? '—' : '${p.percent}%',
                        c.maxWidth > 460 ? 48 : 37,
                        lime,
                        FontWeight.w700,
                      ),
                  ], distance: 5),
                ),
              ],
            );
          },
        ),
        if (active) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(9),
            child: LinearProgressIndicator(
              value: (p.percent ?? 0) / 100,
              color: lime,
              minHeight: 9,
              backgroundColor: edge,
            ),
          ),
          if (p.printing) ActiveSpoolPanel(m),
          Row(
            children: [
              Expanded(
                child: metric(
                  'Warstwa',
                  '${p.layer ?? '—'} / ${p.total ?? '—'}',
                ),
              ),
              Expanded(child: metric('Pozostało', duration(p.remaining))),
              if (MediaQuery.sizeOf(context).width >= 530)
                Expanded(
                  child: metric(
                    'Koniec ok.',
                    p.state == 'RUNNING' && m.fresh && p.remaining != null
                        ? DateFormat('HH:mm').format(
                            DateTime.now().add(Duration(minutes: p.remaining!)),
                          )
                        : '—',
                  ),
                ),
            ],
          ),
        ] else
          dim(
            'Rozpocznij druk w Bambu Studio lub Handy. Panel wykryje zadanie automatycznie.',
          ),
      ], distance: 19),
    );
  }
}

class ActiveSpoolPanel extends StatelessWidget {
  final Monitor monitor;
  const ActiveSpoolPanel(this.monitor, {super.key});

  static String grams(num n) => '${NumberFormat('0.#', 'pl').format(n)} g';

  Widget amount(String title, String value, [Color color = ink]) => stack([
    txt(title, 12, muted),
    FittedBox(
      fit: BoxFit.scaleDown,
      child: txt(value, 16, color, FontWeight.bold),
    ),
  ], distance: 3);

  @override
  Widget build(BuildContext context) {
    final p = monitor.live, db = monitor.stock, printer = monitor.selected;
    if (!monitor.fresh) {
      return dim('Aktywna szpula • czekam na bieżący raport drukarki.');
    }
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: raised,
        borderRadius: BorderRadius.circular(14),
      ),
      child: stack([
        _details(p, db, printer),
        const Divider(height: 1, color: edge),
        _next(p),
      ], distance: 10),
    );
  }

  Widget _next(PrinterState p) {
    final t = monitor.timeline;
    if (t == null) return dim('Zmiana koloru • czekam na G-code.');
    final mapping = Mapping(p, monitor.job);
    if (mapping.conflict) return dim('Zmiana koloru • sprawdź mapowanie AMS.');
    final next = t.nextSwitch(p, mapping);
    if (next == null) return dim('Bez kolejnych zmian koloru');
    final segment = t.parts[next];
    final slot = mapping.slots[segment.tool];
    final color = slot == null ? '' : p.slot(slot).color;
    final eta = t.eta(p, next);
    final when = p.state == 'PAUSE'
        ? 'Pauza • zmiana na warstwie ${segment.layer}'
        : eta == null
        ? 'Zmiana koloru • warstwa ${segment.layer}'
        : eta == 0
        ? 'Zmiana koloru za mniej niż minutę'
        : 'Zmiana koloru za ok. $eta min';
    return Row(
      children: [
        Expanded(child: txt(when, 13, ink, FontWeight.w600)),
        gap(6),
        Icon(
          Icons.circle,
          size: 14,
          color: pigment(
            color.isEmpty
                ? mapping.colors[segment.tool] ?? segment.color
                : color,
          ),
        ),
        gap(5),
        txt(
          slot == null ? 'T${segment.tool}' : label(slot),
          13,
          ink,
          FontWeight.w700,
        ),
      ],
    );
  }

  Widget _details(PrinterState p, Inventory? db, Printer? printer) {
    final slot = p.active;
    if (slot == null || (slot != 254 && (slot < 0 || slot > 3))) {
      return dim('Aktywna szpula • czekam na wybór filamentu.');
    }
    final name = label(slot);
    if (db == null || printer == null) return dim('$name • Otwieram magazyn…');
    final r = db.activeSpool(printer.serial, p, monitor.job, monitor.timeline);
    if (r == null) {
      return dim(
        '$name • Przypisz szpulę w AMS Lite, aby zobaczyć zapas w gramach.',
      );
    }
    final mismatch = db.slotWarning(printer.serial, p.slot(slot));
    if (mismatch.isNotEmpty) {
      return txt(
        '$name • $mismatch. Sprawdź przypisanie w AMS Lite.',
        13,
        amber,
      );
    }
    final spool = r.spool, v = db.catalog[spool.code]!;
    final after = r.after;
    final short = after != null && after < 0;
    final metrics = [
      amount(
        r.warning.isEmpty ? 'Na starcie' : 'W magazynie',
        grams(spool.grams),
      ),
      amount(
        'Teraz',
        r.now == null ? '—' : '≈ ${grams(r.now!)}',
        r.now == null ? muted : lime,
      ),
      amount(
        short ? 'Zabraknie' : 'Po wydruku',
        after == null ? '—' : '≈ ${grams(after.abs())}',
        short
            ? amber
            : after == null
            ? muted
            : ink,
      ),
    ];
    return stack([
      Row(
        children: [
          AmsPanel.spool(Slot(slot, v.colors.first), 34),
          gap(10),
          Expanded(
            child: stack([
              txt(
                '$name  •  Szpula #${spool.id}  •  ${v.name}',
                14,
                ink,
                FontWeight.w700,
              ),
              txt('${v.series}  •  Pełna ${grams(spool.capacity)}', 12, muted),
            ], distance: 2),
          ),
        ],
      ),
      LayoutBuilder(
        builder: (context, c) {
          if (c.maxWidth < 252 * MediaQuery.textScalerOf(context).scale(1)) {
            return Wrap(spacing: 18, runSpacing: 10, children: metrics);
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 6,
            children: [for (final metric in metrics) Expanded(child: metric)],
          );
        },
      ),
      if (r.warning.isNotEmpty) txt(r.warning, 12, amber),
    ], distance: 12);
  }
}

Widget metric(String name, String value) =>
    stack([dim(name), txt(value, 17, ink, FontWeight.w600)], distance: 4);

class Thumbnail extends StatelessWidget {
  final String url;
  final double size;
  final bool demo;
  const Thumbnail(this.url, this.size, {super.key, this.demo = false});
  @override
  Widget build(BuildContext context) {
    final icon = Icon(Icons.view_in_ar_rounded, size: size * .46, color: muted);
    return Container(
      width: size,
      height: size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xff293a3b), raised],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(14),
      ),
      child: demo
          ? CustomPaint(painter: _Fox())
          : trusted(url, cover: true) == null
          ? icon
          : Image.network(
              url,
              fit: BoxFit.contain,
              cacheWidth: 350,
              errorBuilder: (_, _, _) => icon,
            ),
    );
  }
}

class _Fox extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 100);
    void facet(int color, List<int> p) {
      final path = Path()..moveTo(p.first.toDouble(), p[1].toDouble());
      for (int i = 2; i < p.length; i += 2) {
        path.lineTo(p[i].toDouble(), p[i + 1].toDouble());
      }
      canvas.drawPath(
        path..close(),
        Paint()..color = Color(0xff000000 | color),
      );
    }

    canvas.drawOval(
      const Rect.fromLTWH(17, 79, 66, 8),
      Paint()..color = bg.withValues(alpha: .32),
    );
    for (int i = 0; i < 2; i++) {
      if (i == 1) {
        canvas.translate(100, 0);
        canvas.scale(-1, 1);
      }
      facet(i == 0 ? 0xffba70 : 0xf28a51, [
        13,
        13,
        39,
        31,
        50,
        29,
        50,
        81,
        12,
        56,
        20,
        42,
      ]);
      facet(0xe56840, [14, 15, 32, 35, 20, 42]);
      facet(0x633f3c, [18, 22, 29, 35, 22, 39]);
      facet(i == 0 ? 0xff8e47 : 0xe66a33, [12, 56, 38, 31, 50, 29, 35, 52]);
      facet(i == 0 ? 0xfff3d9 : 0xe5ccab, [12, 56, 34, 51, 50, 74, 50, 82]);
      facet(i == 0 ? 0xf9d7ae : 0xc2a380, [12, 56, 37, 62, 50, 82]);
      facet(0x24282b, [27, 47, 38, 50, 36, 55, 31, 54]);
      facet(0x192329, [43, 69, 50, 68, 50, 77]);
    }
  }

  @override
  bool shouldRepaint(_Fox old) => false;
}

class AmsPanel extends StatelessWidget {
  final Monitor m;
  final bool details;
  final VoidCallback? onTap;
  const AmsPanel(this.m, {super.key, this.details = false, this.onTap});
  @override
  Widget build(BuildContext context) {
    final p = m.live;
    return panel(
      stack([
        Row(
          children: [
            heading('AMS Lite'),
            const Spacer(),
            if (!details)
              InkWell(
                onTap: onTap,
                child: Row(
                  children: [
                    txt('Szczegóły', 13, lime),
                    const Icon(Icons.chevron_right, color: lime, size: 17),
                  ],
                ),
              ),
          ],
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            for (final s in p.slots)
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    color: p.active == s.index
                        ? lime.withValues(alpha: .06)
                        : raised,
                    border: Border.all(
                      color: p.active == s.index ? lime : Colors.transparent,
                    ),
                  ),
                  padding: const EdgeInsets.symmetric(
                    vertical: 13,
                    horizontal: 4,
                  ),
                  child: Column(
                    spacing: 8,
                    children: [
                      txt(
                        label(s.index),
                        13,
                        p.active == s.index ? lime : muted,
                        FontWeight.bold,
                      ),
                      FittedBox(child: spool(s, 46)),
                      Text(
                        s.material.isEmpty ? '—' : s.material,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: font(13),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
        Row(
          children: [
            const Icon(Icons.radio_button_checked, color: lime, size: 17),
            gap(8),
            dim('Aktywny slot'),
            const Spacer(),
            txt(label(p.active), 15, lime),
          ],
        ),
        if (details) ...[
          const Divider(),
          if (m.stock != null) ...[
            heading('Przypisania szpul'),
            dim('Dotknij pozycji, aby połączyć ją ze szpulą z magazynu.'),
            for (final s in [...p.slots, p.external]) _SlotAssignment(m, s),
            usageButton(context, m.stock!),
          ] else
            dim('Otwieram magazyn…'),
          dim(
            'Procent podaje drukarka. Gramy pochodzą z magazynu, a prognoza na pulpicie z planu wydruku.',
          ),
        ],
      ]),
    );
  }

  static Widget spool(Slot s, double size) {
    final col = pigment(s.color);
    return Container(
      height: size,
      width: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white24),
        gradient: SweepGradient(
          colors: [
            col,
            Color.lerp(col, Colors.white, .3)!,
            col,
            Color.lerp(col, Colors.black, .3)!,
            col,
          ],
        ),
      ),
      child: Center(
        child: Container(
          width: size * .42,
          height: size * .42,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: bg,
            border: Border.all(color: Colors.black26, width: 3),
          ),
        ),
      ),
    );
  }
}

class TimelinePanel extends StatelessWidget {
  final Monitor m;
  const TimelinePanel(this.m, {super.key});
  @override
  Widget build(BuildContext context) {
    final t = m.timeline;
    final p = m.live;
    final mapping = Mapping(p, m.job);
    if (t == null) {
      return panel(
        stack([
          heading('Zmiany kolorów'),
          if (p.active != null) txt('Aktywny slot   ${label(p.active)}'),
          dim(
            !p.printing
                ? 'Plan zmian pojawi się podczas wydruku wielokolorowego.'
                : m.planStatus.isEmpty
                ? 'Oczekiwanie na dane wydruku…'
                : m.planStatus,
          ),
        ]),
      );
    }
    final parts = t.parts;
    final current = t.current(p, mapping);
    final next = current + 1;
    final pos = t.timed
        ? t.position(p)
        : math.max(t.position(p), parts[current].start);
    final eta = m.fresh ? t.eta(p, next) : null;
    String title(int i) {
      final tool = parts[i].tool;
      final slot = mapping.slots[tool];
      return slot != null ? label(slot) : 'T$tool';
    }

    Color color(int i) {
      final s = parts[i];
      final n = mapping.slots[s.tool];
      final c = n == null ? '' : p.slot(n).color;
      final alt = mapping.colors[s.tool] ?? '';
      return pigment(
        c.isNotEmpty
            ? c
            : alt.isNotEmpty
            ? alt
            : s.color,
      );
    }

    Widget chip(int i) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 14,
          height: 14,
          decoration: BoxDecoration(
            color: color(i),
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white30),
          ),
        ),
        gap(7),
        txt(title(i), 15, ink, FontWeight.w600),
      ],
    );
    void details(int at) {
      final ctrl = ScrollController(
        initialScrollOffset: math.max(0, at - 2) * 62.0,
      );
      showModalBottomSheet<void>(
        context: context,
        backgroundColor: surface,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
          child: Column(
            children: [
              heading('Kolejność filamentów'),
              gap(10),
              Expanded(
                child: ListView.builder(
                  controller: ctrl,
                  itemCount: parts.length,
                  itemExtent: 62,
                  itemBuilder: (_, i) => ListTile(
                    selected: i == at,
                    selectedTileColor: raised,
                    leading: chip(i),
                    title: Text('Warstwa ${parts[i].layer}'),
                    subtitle: Text(i == 0 ? 'Początek' : 'Zmiana $i'),
                    trailing: i == current
                        ? badge('Teraz')
                        : t.timed
                        ? dim('≈ ${(parts[i].start * 100).round()}%')
                        : null,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return panel(
      stack([
        Row(
          children: [
            Expanded(child: heading('Zmiany kolorów')),
            txt('$current / ${parts.length - 1}', 15, lime, FontWeight.w600),
          ],
        ),
        if (t.reportedChanges != null && t.reportedChanges! > parts.length - 1)
          dim(
            "Slicer zgłasza więcej zmian niż odczytano. Plan może być niepełny.",
          ),
        LayoutBuilder(
          builder: (ctx, c) => Semantics(
            button: true,
            label: 'Pokaż kolejność filamentów',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (e) {
                final frac = e.localPosition.dx / c.maxWidth;
                details(
                  math.max(0, parts.lastIndexWhere((s) => s.start <= frac)),
                );
              },
              child: SizedBox(
                height: 52,
                width: c.maxWidth,
                child: CustomPaint(
                  painter: _Strip(
                    parts,
                    List.generate(parts.length, color),
                    pos,
                  ),
                ),
              ),
            ),
          ),
        ),
        Row(
          children: [
            dim('Start'),
            const Spacer(),
            dim(t.timed ? 'Oś czasu • szacunek' : 'Oś warstw'),
            const Spacer(),
            dim('Koniec'),
          ],
        ),
        const Divider(height: 1),
        Row(
          children: [
            Expanded(child: dim('Teraz • warstwa ${p.layer ?? '—'}')),
            chip(current),
          ],
        ),
        if (next < parts.length)
          Row(
            children: [
              Expanded(
                child: stack([
                  dim('Następna • warstwa ${parts[next].layer}'),
                  if (eta != null)
                    txt(
                      eta < 1
                          ? 'Za mniej niż minutę'
                          : 'Za ok. ${duration(eta)}',
                      17,
                      ink,
                      FontWeight.bold,
                    ),
                ], distance: 3),
              ),
              chip(next),
            ],
          )
        else
          dim('Bez kolejnych zmian filamentu'),
        InkWell(
          onTap: () => details(current),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                txt('Pokaż wszystkie zmiany', 14, lime),
                const Spacer(),
                const Icon(Icons.arrow_forward_rounded, color: lime, size: 18),
              ],
            ),
          ),
        ),
      ], distance: 13),
    );
  }
}

class _Strip extends CustomPainter {
  final List<Segment> parts;
  final List<Color> colors;
  final double pos;
  _Strip(this.parts, this.colors, this.pos);
  @override
  void paint(Canvas c, Size s) {
    c.save();
    c.clipRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0, 12, s.width, 30),
        const Radius.circular(8),
      ),
    );
    for (int i = 0; i < parts.length; i++) {
      final end = i == parts.length - 1 ? 1.0 : parts[i + 1].start;
      c.drawRect(
        Rect.fromLTRB(parts[i].start * s.width, 12, end * s.width + .5, 42),
        Paint()..color = colors[i],
      );
    }
    c.restore();
    final x = pos * s.width;
    for (final width in [6.0, 3.0]) {
      c.drawLine(
        Offset(x, 8),
        Offset(x, 46),
        Paint()
          ..color = width > 3 ? bg : ink
          ..strokeWidth = width
          ..strokeCap = StrokeCap.round,
      );
    }
    c.drawCircle(Offset(x, 6), 5, Paint()..color = ink);
  }

  @override
  bool shouldRepaint(_Strip old) => true;
}
