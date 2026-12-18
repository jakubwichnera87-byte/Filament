part of 'main.dart';

int? parsePrice(String input) {
  final raw = input.trim().replaceAll(',', '.');
  if (!RegExp(r'^\d{1,5}(\.\d{1,2})?$').hasMatch(raw)) return null;
  return (double.parse(raw) * 100).round();
}

String pln(int grosz) =>
    '${(grosz / 100).toStringAsFixed(2).replaceAll('.', ',')} PLN';

Widget costSummary(PrintCost cost) {
  final filament = cost.material, power = cost.power;
  if (filament == null) {
    return dim('Aby obliczyć koszt, wpisz ceny PLN/kg w edycji szpul.');
  }
  return stack([
    txt('Filament • ${pln(filament)}'),
    if (power != null) ...[
      dim('Energia ≈ ${pln(power)}'),
      txt(
        'Koszt wydruku ≈ ${pln(filament + power)}',
        15,
        lime,
        FontWeight.w700,
      ),
    ] else
      dim('Koszt bez energii. Ustaw moc i taryfę w opcjach magazynu.'),
  ], distance: 4);
}

Future<void> powerDialog(BuildContext context, Inventory stock) async {
  final old = stock.rates['energy'];
  String watts = str(old?['watts']);
  String rate = old == null
      ? ''
      : (stock.price('energy')! / 100).toStringAsFixed(2).replaceAll('.', ',');
  final key = GlobalKey<FormState>();
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Koszt energii'),
      scrollable: true,
      content: Form(
        key: key,
        child: stack([
          dim(
            'Podaj średni pobór mocy w trakcie drukowania i swoją stawkę. Wpisz 0, aby wyłączyć szacunek.',
          ),
          TextFormField(
            initialValue: watts,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Średnia moc (W)'),
            validator: (v) =>
                int.tryParse(v ?? '')?.clamp(0, 10000).toString() == v
                ? null
                : 'Podaj 0–10 000 W',
            onChanged: (v) => watts = v,
          ),
          TextFormField(
            initialValue: rate,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Taryfa (PLN/kWh)'),
            validator: (v) => (parsePrice(v ?? '') ?? 100001) <= 100000
                ? null
                : 'Podaj 0–1000 PLN',
            onChanged: (v) => rate = v,
          ),
        ]),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Anuluj'),
        ),
        FilledButton(
          onPressed: () {
            if (!key.currentState!.validate()) return;
            stock.powerRate(int.parse(watts), parsePrice(rate)!);
            Navigator.pop(ctx);
          },
          child: const Text('Zapisz'),
        ),
      ],
    ),
  );
}

class ShoppingProjection extends StatelessWidget {
  final Inventory stock;
  const ShoppingProjection(this.stock, {super.key});
  @override
  Widget build(BuildContext context) {
    final list = stock.shoppingForecast(DateTime.now());
    return panel(
      stack([
        heading('Prognoza na 30 dni'),
        dim(
          'Zakładamy zużycie jak w ostatnich 30 dniach. Odliczamy stan wszystkich szpul i opakowania na liście.',
        ),
        if (list.isEmpty) dim('Brak rozliczonego zużycia w tym okresie.'),
        for (final p in list) ...[
          const Divider(height: 1),
          _variantTitle(
            p.stock.item,
            extra:
                'Plan ${p.projected} g  •  Zapas ${p.stock.grams} g  •  Na liście ${p.stock.quantity} szt.',
          ),
          if (p.extra > 0)
            OutlinedButton.icon(
              icon: const Icon(Icons.add_shopping_cart, size: 18),
              onPressed: () {
                final b = stock.balances[p.stock.item.code]!;
                if (identical(b, p.stock)) {
                  stock.setQuantity(b.item.code, b.quantity + p.extra);
                }
              },
              label: Text(
                'Dodaj ${p.extra} × ${p.stock.pack} g${stock.price(p.stock.item.code) == null ? '' : ' • ${pln((stock.price(p.stock.item.code)! * p.extra * p.stock.pack / 1000).round())}'}',
              ),
            )
          else
            txt('Zapas i lista pokrywają prognozę', 13, lime),
        ],
      ], distance: 10),
      padding: 16,
    );
  }
}

class PreferencesPanel extends StatefulWidget {
  final Inventory stock;
  final bool demo;
  const PreferencesPanel(this.stock, {super.key, this.demo = false});
  @override
  State<PreferencesPanel> createState() => _PreferencesState();
}

class _PreferencesState extends State<PreferencesPanel> {
  bool busy = false;
  String warning = '';
  @override
  Widget build(BuildContext context) {
    final db = widget.stock;
    final prefs = db.local('alerts') ?? {};
    final tariff = db.rates['energy'];
    return panel(
      stack([
        heading('Powiadomienia'),
        if (widget.demo) dim('W demo powiadomienia systemowe są wyłączone.'),
        dim(
          'Ostrzeżenie o zmianie do 5 min przed przełączeniem i po zmianie slotu. Aplikacja musi być uruchomiona.',
        ),
        for (final e in {
          ...alertNames,
          if (Platform.isAndroid)
            'background': 'Stałe powiadomienie i praca w tle',
        }.entries)
          SwitchListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: txt(e.value),
            value: prefs[e.key] == true,
            onChanged: busy || widget.demo
                ? null
                : (value) async {
                    setState(() {
                      busy = true;
                      warning = '';
                    });
                    try {
                      if (value &&
                          Platform.isAndroid &&
                          await alertsChannel.invokeMethod<bool>(
                                'permission',
                              ) !=
                              true) {
                        if (mounted) {
                          setState(
                            () => warning =
                                'Włącz powiadomienia Filament w ustawieniach Androida.',
                          );
                        }
                        return;
                      }
                      if (!mounted) return;
                      db.remember('alerts', {...prefs, e.key: value});
                      db.updates.add(++db.revision);
                    } on PlatformException {
                      if (mounted) {
                        setState(
                          () => warning = 'Nie udało się zmienić uprawnienia.',
                        );
                      }
                    } finally {
                      if (mounted) setState(() => busy = false);
                    }
                  },
          ),
        if (warning.isNotEmpty) notice(warning),
        if (Platform.isAndroid)
          dim(
            'Widżety „Wydruk” i „Szpula” dodasz z ekranu głównego. Rozwiń powiadomienie podczas druku, aby zobaczyć warstwę, czas, zmianę koloru i stan szpuli. Monitorowanie działa też po zminimalizowaniu aplikacji. Android może je ograniczyć.',
          ),
        const Divider(),
        OutlinedButton.icon(
          icon: const Icon(Icons.bar_chart_rounded),
          label: const Text('Statystyki magazynu'),
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => Scaffold(
                appBar: AppBar(title: const Text('Statystyki magazynu')),
                body: ListView(
                  padding: const EdgeInsets.all(14),
                  children: [Statistics.local(db)],
                ),
              ),
            ),
          ),
        ),
        heading('Koszt wydruku'),
        dim(
          'Cenę PLN/kg wpisz w Magazyn → Zmień masę. Koszt energii szacujemy z czasu pracy i średniej mocy.',
        ),
        if (tariff != null)
          txt('${tariff['watts']} W • ${pln(tariff['grosz'])}/kWh'),
        OutlinedButton.icon(
          icon: const Icon(Icons.bolt),
          label: const Text('Koszt energii'),
          onPressed: () async {
            await powerDialog(context, db);
            if (mounted) setState(() {});
          },
        ),
      ], distance: 8),
    );
  }
}
