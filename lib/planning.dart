part of 'inventory.dart';

typedef PurchasePlan = ({Balance stock, num projected, int extra});
typedef PrintCost = ({int? material, int? power});

extension Planning on Inventory {
  int? price(String code) => number(rates[code]?['grosz']);

  void powerRate(int watts, int grosz) => _change(() {
    if (watts < 0 || watts > 10000 || grosz < 0 || grosz > 100000) {
      throw ArgumentError('Stawka za energię');
    }
    _put(
      'rate',
      'energy',
      watts == 0 || grosz == 0 ? null : {'watts': watts, 'grosz': grosz},
    );
  });

  DateTime? reminder(Drying entry) {
    final days = number(climates[entry.uid]?['days']);
    if (days == null ||
        days < 1 ||
        days > 3650 ||
        latest[entry.spool]?.uid != entry.uid ||
        (spools[entry.spool]?.grams ?? 0) <= 0) {
      return null;
    }
    return entry.start.add(Duration(minutes: entry.minutes, days: days));
  }

  Map<String, num> materials(Map<String, num> used) {
    final values = <String, num>{};
    for (final e in used.entries) {
      final code = byUid[e.key]?.code;
      if (code != null) {
        values[code] = cleanGrams((values[code] ?? 0) + e.value);
      }
    }
    return values;
  }

  PrintCost quote(Map<String, num> grams, int? minutes) {
    num total = 0;
    var priced = grams.isNotEmpty;
    for (final e in grams.entries) {
      final rate = price(e.key);
      if (rate == null) priced = false;
      total += e.value * (rate ?? 0) / 1000;
    }
    final watts = number(rates['energy']?['watts']);
    final tariff = price('energy');
    return (
      material: priced ? total.round() : null,
      power: minutes == null || minutes <= 0 || watts == null || tariff == null
          ? null
          : (watts * minutes * tariff / 60000).round(),
    );
  }

  Json valuation(Map<String, num> used, int? minutes) {
    final amounts = materials(used);
    final cost = quote(amounts, minutes);
    return {
      'materials': amounts,
      'minutes': minutes,
      'materialCost': cost.material,
      'powerCost': cost.power,
    };
  }

  Map<String, num> booked(Json bill) {
    if (bill['materials'] == null) return materials(debits(bill));
    return {
      for (final e in obj(bill['materials']).entries) e.key: e.value as num,
    };
  }

  PrintCost billCost(Json bill) {
    final fallback = quote(booked(bill), number(bill['minutes']));
    return (
      material: number(bill['materialCost']) ?? fallback.material,
      power: number(bill['powerCost']) ?? fallback.power,
    );
  }

  // A rolling 30-day observation window feeds a 30-day forecast. Imported
  // usage ends at the first tracked job so a second log cannot double it.
  List<PurchasePlan> shoppingForecast(DateTime now) {
    final start = now.subtract(const Duration(days: 30)).millisecondsSinceEpoch;
    final end = now.millisecondsSinceEpoch;
    var firstLive = end + 1;
    final amounts = <String, num>{};
    void add(String code, num grams) {
      if (grams.isFinite && grams > 0 && balances.containsKey(code)) {
        amounts[code] = cleanGrams((amounts[code] ?? 0) + grams);
      }
    }

    for (final bill in bills.values) {
      final time = number(bill['time']);
      if (time == null || time > end) continue;
      final boundary = number(bill['start']) ?? time;
      if (boundary < firstLive) firstLive = boundary;
      if (time < start || !['auto', 'manual'].contains(bill['status'])) {
        continue;
      }
      booked(bill).forEach(add);
    }
    if (firstLive > start) {
      final sources = {
        for (final s in allSpools.values)
          if (s.source != null) s.source!: s.code,
      };
      for (final record in records('spool_usage_logs')) {
        final fields = record.details.split('  •  ');
        if (fields.length < 3 ||
            !fields[1].startsWith('Szpula SP #') ||
            !fields[2].endsWith(' g')) {
          continue;
        }
        final code = sources[int.tryParse(fields[1].split('#').last)];
        final stamp = DateTime.tryParse(fields.first)?.millisecondsSinceEpoch;
        final grams = num.tryParse(fields[2].split(' ').first);
        if (code != null &&
            grams != null &&
            stamp != null &&
            stamp >= start &&
            stamp < firstLive) {
          add(code, grams);
        }
      }
    }
    final result = <PurchasePlan>[];
    for (final e in amounts.entries) {
      final b = balances[e.key]!;
      final extra = ((e.value - b.grams) / b.pack).ceil() - b.quantity;
      result.add((
        stock: b,
        projected: e.value,
        extra: extra.clamp(0, 1000 - b.quantity),
      ));
    }
    return result..sort((a, b) => b.extra.compareTo(a.extra));
  }
}
