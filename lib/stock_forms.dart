part of 'main.dart';

enum _Action { spool, drying, order, receive }

class _StockForm extends StatefulWidget {
  final Inventory stock;
  final _Action action;
  final Balance balance;
  final Spool? spool;
  final Drying? entry;
  const _StockForm({
    required this.stock,
    required this.action,
    required this.balance,
    this.spool,
    this.entry,
  });

  @override
  State<_StockForm> createState() => _StockFormState();
}

class _StockFormState extends State<_StockForm> {
  final key = GlobalKey<FormState>();
  late DateTime start;
  bool saveProfile = false;
  late final Map<String, String> values;

  @override
  void initState() {
    super.initState();
    final b = widget.balance, s = widget.spool, d = widget.entry;
    final now = DateTime.now();
    start =
        d?.start ??
        DateTime(now.year, now.month, now.day, now.hour, now.minute);
    final profile = d == null
        ? widget.stock.profiles[b.item.code]
        : widget.stock.climates[d.uid];
    final mins = d?.minutes ?? number(profile?['minutes']);
    final price = widget.stock.price(b.item.code);
    values = {
      'price': price == null
          ? ''
          : (price / 100).toStringAsFixed(2).replaceAll('.', ','),
      'before': str(profile?['before']),
      'after': str(profile?['after']),
      'days': str(profile?['days']),
      'pack': '${s?.capacity ?? b.pack}',
      'grams': s == null ? '' : '${s.grams}',
      'minimum': '${b.minimum}',
      'location': s?.location ?? '',
      'quantity': '${math.max(1, b.quantity)}',
      'temperature': str(d?.temperature ?? profile?['temperature']),
      'hours': mins == null ? '' : '${mins ~/ 60}',
      'minutes': mins == null ? '0' : '${mins % 60}',
      'note': d?.note ?? '',
    };
  }

  num? get remaining {
    final s = values['grams']!.replaceAll(',', '.');
    return RegExp(r'^\d+(\.\d{1,3})?$').hasMatch(s) ? num.tryParse(s) : null;
  }

  int? read(String field) => int.tryParse(values[field]!);
  int get totalMinutes => (read('hours') ?? 0) * 60 + (read('minutes') ?? 0);
  int get pack => read('pack') ?? 0;
  int get maxMinimum => math.min(100000, pack * 1000 - 1);

  Widget numeric(
    String field,
    String label,
    int min,
    int max, {
    String? hint,
    String? Function(num n)? validate,
    bool optional = false,
  }) => TextFormField(
    key: ValueKey(field),
    initialValue: values[field],
    keyboardType: TextInputType.numberWithOptions(decimal: field == "grams"),
    inputFormatters: [
      if (field == "grams")
        FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))
      else
        FilteringTextInputFormatter.digitsOnly,
      LengthLimitingTextInputFormatter(7),
    ],
    decoration: InputDecoration(
      labelText: label,
      hintText: hint,
      errorMaxLines: 2,
      floatingLabelBehavior: FloatingLabelBehavior.always,
    ),
    onChanged: (v) => values[field] = v,
    validator: (text) {
      if (optional && text!.isEmpty) return null;
      final n = field == "grams" ? remaining : int.tryParse(text ?? '');
      if (n == null || n < min || n > max) return 'Wpisz od $min do $max';
      return validate?.call(n);
    },
  );

  Widget words(String field, String label) => TextFormField(
    initialValue: values[field],
    decoration: InputDecoration(labelText: label),
    inputFormatters: [
      LengthLimitingTextInputFormatter(field == 'note' ? 500 : 100),
    ],
    onChanged: (value) => values[field] = value,
    maxLines: field == 'note' ? 3 : 1,
  );

  Future<void> pickDate() async {
    final day = await showDatePicker(
      context: context,
      initialDate: start,
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
    );
    if (day != null && mounted) {
      setState(
        () => start = DateTime(
          day.year,
          day.month,
          day.day,
          start.hour,
          start.minute,
        ),
      );
    }
  }

  Future<void> pickTime() async {
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(start),
    );
    if (t != null && mounted) {
      setState(
        () => start = DateTime(
          start.year,
          start.month,
          start.day,
          t.hour,
          t.minute,
        ),
      );
    }
  }

  void save() {
    if (!key.currentState!.validate()) return;
    final stock = widget.stock;
    final b = widget.balance;
    final s = widget.spool;
    final code = b.item.code;
    final id = widget.entry?.id;
    final VoidCallback operation = switch (widget.action) {
      _Action.spool => () => stock.saveSpool(
        code,
        id: s?.id,
        capacity: pack,
        grams: remaining ?? pack,
        location: values['location']!,
        minimum: read('minimum')!,
        priceGrosz: parsePrice(values['price']!) ?? 0,
      ),
      _Action.drying => () => stock.dry(
        s!.id,
        id: id,
        start: start,
        temperature: read('temperature')!,
        minutes: totalMinutes,
        note: values['note']!,
        humidity: read('before'),
        afterHumidity: read('after'),
        reminderDays: read('days'),
        saveProfile: saveProfile,
      ),
      _Action.order => () => stock.setQuantity(
        code,
        read('quantity')!,
        pack: pack,
      ),
      _Action.receive => () => stock.receive(
        code,
        capacity: pack,
        location: values['location']!,
      ),
    };
    Navigator.of(context).pop(operation);
  }

  @override
  Widget build(BuildContext context) {
    final b = widget.balance, s = widget.spool;
    final action = widget.action;
    final title = switch (action) {
      _Action.spool => s == null ? 'Dodaj szpulę' : 'Edytuj szpulę #${s.id}',
      _Action.drying =>
        widget.entry == null ? 'Zapisz suszenie' : 'Edytuj suszenie',
      _Action.order => 'Lista zakupów',
      _Action.receive => 'Przyjmij do magazynu',
    };
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
      scrollable: true,
      title: heading(title),
      content: SizedBox(
        width: 420,
        child: Form(
          key: key,
          child: stack([
            _variantTitle(
              b.item,
              extra: s == null
                  ? 'W magazynie ${b.grams} g'
                  : 'Szpula #${s.id}  •  ${s.grams} g',
            ),
            if (action == _Action.receive)
              txt(
                'Do magazynu trafią pełne szpule (${b.quantity} szt.). Pozycja zniknie z listy zakupów.',
              ),
            if (action == _Action.order) ...[
              numeric('quantity', 'Liczba szpul na liście', 1, 1000),
              if (b.automatic)
                dim('Po zapisaniu liczba szpul będzie ustalana ręcznie.'),
            ],
            if (action != _Action.drying)
              numeric(
                'pack',
                'Masa pełnej szpuli netto (g)',
                1,
                10000,
                validate: (n) =>
                    action != _Action.spool && b.minimum > maxMinimum
                    ? 'Zwiększ masę lub zmniejsz próg zapasu'
                    : null,
              ),
            if (action == _Action.spool) ...[
              numeric(
                'grams',
                'Pozostało netto (g)',
                0,
                10000,
                optional: s == null,
                hint: 'Puste pole = pełna szpula',
                validate: (g) =>
                    g > pack ? 'Masa przekracza pojemność szpuli' : null,
              ),
              TextFormField(
                key: const ValueKey('price'),
                initialValue: values['price'],
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Cena wariantu (PLN/kg)',
                  hintText: 'Opcjonalnie',
                ),
                onChanged: (v) => values['price'] = v,
                validator: (v) => v!.isNotEmpty && parsePrice(v) == null
                    ? 'Podaj cenę do dwóch miejsc po przecinku'
                    : null,
              ),
              numeric(
                'minimum',
                'Próg zakupów (g)',
                0,
                100000,
                validate: (n) => n > maxMinimum ? 'Zmniejsz próg zapasu' : null,
              ),
              dim(
                'Próg i masa pełnej szpuli dotyczą zakupów całego wariantu. Wpisz 0 g jako pozostałą masę pustej szpuli.',
              ),
            ],
            if (action == _Action.spool || action == _Action.receive)
              words('location', 'Miejsce (opcjonalnie)'),
            if (action == _Action.drying) ...[
              FormField<DateTime>(
                validator: (_) => start.isAfter(DateTime.now())
                    ? 'Wybierz początek w przeszłości'
                    : null,
                builder: (field) => stack([
                  dim('Początek suszenia'),
                  Wrap(
                    spacing: 8,
                    children: [
                      TextButton.icon(
                        icon: const Icon(
                          Icons.calendar_today_outlined,
                          size: 16,
                        ),
                        onPressed: pickDate,
                        label: Text(DateFormat('dd.MM.yyyy').format(start)),
                      ),
                      TextButton.icon(
                        icon: const Icon(Icons.schedule, size: 16),
                        onPressed: pickTime,
                        label: Text(DateFormat('HH:mm').format(start)),
                      ),
                    ],
                  ),
                  if (field.hasError) txt(field.errorText!, 13, amber),
                ], distance: 3),
              ),
              numeric('temperature', 'Temperatura (°C)', 1, 200),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: numeric(
                      'hours',
                      'Godziny',
                      0,
                      168,
                      hint: '0',
                      optional: true,
                    ),
                  ),
                  gap(10),
                  Expanded(
                    child: numeric(
                      'minutes',
                      'Minuty',
                      0,
                      59,
                      validate: (_) => totalMinutes == 0
                          ? 'Podaj czas'
                          : totalMinutes > 10080
                          ? 'Maks. 7 dni'
                          : null,
                    ),
                  ),
                ],
              ),
              dim(
                'Odczyt higrometru w miejscu suszenia. Wpisz wilgotność względną powietrza.',
              ),
              numeric('before', 'Wilgotność przed (%)', 0, 100, optional: true),
              numeric('after', 'Wilgotność po (%)', 0, 100, optional: true),
              numeric(
                'days',
                'Przypomnij po ilu dniach',
                0,
                3650,
                optional: true,
                hint: 'Od końca suszenia, 0 wyłącza',
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: saveProfile,
                onChanged: (v) => setState(() => saveProfile = v),
                title: const Text('Zapisz profil wariantu'),
                subtitle: const Text(
                  'Użyj temperatury, czasu i terminu przy następnym suszeniu.',
                ),
              ),
              words('note', 'Notatka (opcjonalnie)'),
            ],
          ]),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Anuluj'),
        ),
        FilledButton(
          onPressed: save,
          child: Text(action == _Action.receive ? 'Przyjmij' : 'Zapisz'),
        ),
      ],
    );
  }
}
