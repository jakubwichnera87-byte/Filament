part of 'inventory.dart';

bool failedPrint(Json bill) =>
    bill['failed'] == true || bill['why'] == 'Wydruk przerwany';

enum UsagePeriod { day, month, year }

class ColourUsage {
  final Variant variant;
  num grams = 0;
  int uses = 0;
  ColourUsage(this.variant);
}

class UsageReport {
  final List<num> grams, flush;
  final colours = <String, ColourUsage>{};
  int failures = 0, priced = 0, cost = 0, incomplete = 0, pending = 0;
  int knownFlush = 0, unmeasured = 0;
  num get total => cleanGrams(grams.fold<num>(0, (a, b) => a + b));
  num get purged => cleanGrams(flush.fold<num>(0, (a, b) => a + b));
  UsageReport(int length)
    : grams = List.filled(length, 0),
      flush = List.filled(length, 0);

  List<ColourUsage> ranking({bool byWeight = false}) {
    return colours.values.toList()..sort((a, b) {
      final mass = b.grams.compareTo(a.grams);
      final count = b.uses.compareTo(a.uses);
      return byWeight
          ? (mass == 0 ? count : mass)
          : (count == 0 ? mass : count);
    });
  }
}

extension UsageAnalytics on Inventory {
  int _cutoff(int end) {
    var first = end;
    for (final bill in bills.values) {
      final time = number(bill['time']);
      if (time == null) continue;
      final boundary = number(bill['start']) ?? time;
      if (boundary < first) first = boundary;
    }
    return first;
  }

  // This is the archived projection shared by 1.1+ installations. Both
  // purchasing and charts use the same event window and source boundary.
  Iterable<({int time, Map<String, num> materials, Json? bill})> usageEvents(
    int start,
    int end,
  ) sync* {
    for (final b in bills.values) {
      final time = number(b['time']);
      if (time == null ||
          time < start ||
          time >= end ||
          !['auto', 'manual'].contains(b['status'])) {
        continue;
      }
      yield (time: time, materials: booked(b), bill: b);
    }
    final first = _cutoff(end);
    final linked = <int>{};
    for (final entry in past.entries) {
      final item = entry.value;
      final explicit = item['manual'] == true;
      // Suppress raw logs once the corresponding per-print allocation is
      // present. An edited or cleared allocation also supersedes its logs.
      linked.addAll((item['logs'] as List? ?? const []).whereType<int>());
      if (bills.containsKey(entry.key)) continue;
      final stamp = DateTime.tryParse(
        str(item['event']),
      )?.millisecondsSinceEpoch;
      if (stamp == null ||
          stamp < start ||
          stamp >= end ||
          (!explicit && stamp >= first)) {
        continue;
      }
      final amounts = materials(debits(item));
      if (amounts.isNotEmpty) {
        yield (time: stamp, materials: amounts, bill: null);
      }
    }
    if (start >= first) return;
    final sources = {
      for (final s in allSpools.values)
        if (s.source != null) s.source!: s.code,
    };
    for (final record in records('spool_usage_logs')) {
      if (linked.contains(record.id)) continue;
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
          grams.isFinite &&
          grams > 0 &&
          stamp != null &&
          stamp >= start &&
          stamp < first) {
        yield (time: stamp, materials: {code: grams}, bill: null);
      }
    }
  }

  UsageReport report(DateTime date, UsagePeriod span) {
    final y = date.year, m = date.month, d = date.day;
    final (first, last, count) = switch (span) {
      UsagePeriod.day => (DateTime(y, m, d), DateTime(y, m, d + 1), 24),
      UsagePeriod.month => (
        DateTime(y, m),
        DateTime(y, m + 1),
        DateTime(y, m + 1, 0).day,
      ),
      UsagePeriod.year => (DateTime(y), DateTime(y + 1), 12),
    };
    final start = first.millisecondsSinceEpoch,
        end = last.millisecondsSinceEpoch;
    final r = UsageReport(count);
    for (final e in usageEvents(start, end)) {
      final date = DateTime.fromMillisecondsSinceEpoch(e.time);
      final index = switch (span) {
        UsagePeriod.day => date.hour,
        UsagePeriod.month => date.day - 1,
        UsagePeriod.year => date.month - 1,
      };
      final seen = <String>{};
      num mass = 0;
      for (final item in e.materials.entries) {
        if (!item.value.isFinite || item.value <= 0) continue;
        mass += item.value;
        final v = catalog[item.key];
        if (v == null) continue;
        final key = v.colors.map(hex).join('/');
        final colour = r.colours.putIfAbsent(key, () => ColourUsage(v));
        colour.grams = cleanGrams(colour.grams + item.value);
        if (seen.add(key)) colour.uses++;
      }
      r.grams[index] = cleanGrams(r.grams[index] + mass);
      final g = e.bill?['flush'];
      if (g is num && g >= 0 && g <= mass) {
        r.knownFlush++;
        r.flush[index] = cleanGrams(r.flush[index] + g);
      } else {
        r.unmeasured++;
      }
    }
    for (final b in bills.values) {
      final time = number(b['time']);
      if (time == null ||
          time < start ||
          time >= end ||
          !failedPrint(b) ||
          b['status'] == 'undone') {
        continue;
      }
      r.failures++;
      if (b['status'] == 'pending') {
        r.pending++;
        continue;
      }
      final value = billCost(b);
      if (value.material != null || value.power != null) {
        r.priced++;
        r.cost += (value.material ?? 0) + (value.power ?? 0);
        if (value.material == null || value.power == null) r.incomplete++;
      }
    }
    final cutoff = _cutoff(end);
    if (start < cutoff) {
      for (final record in records('prints')) {
        if (bills.containsKey(archiveKeys[record.id])) continue;
        final fields = record.details.split('  •  ');
        if (fields.length < 2 ||
            !{
              'failed',
              'aborted',
              'canceled',
              'cancelled',
            }.contains(fields[1].toLowerCase())) {
          continue;
        }
        final stamp = DateTime.tryParse(fields.first)?.millisecondsSinceEpoch;
        if (stamp == null || stamp < start || stamp >= cutoff) continue;
        r.failures++;
        if (!fields.last.endsWith(' zł')) continue;
        final price = num.tryParse(fields.last.split(' ').first);
        if (price == null || !price.isFinite || price < 0) continue;
        r.priced++;
        r.cost += (price * 100).round();
      }
    }
    return r;
  }
}
