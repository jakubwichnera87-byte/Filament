part of 'inventory.dart';

const _uuid = Uuid();
String fingerprint(String text) => sha256.convert(utf8.encode(text)).toString();
String printKey(String serial, String jobId) =>
    fingerprint('print/$serial/$jobId');
String _slotKey(String serial, int slot) => '${fingerprint(serial)}/$slot';

class Demand {
  final int tool;
  final int? slot;
  final Spool? spool;
  final num? grams;
  final String warning;
  Demand(this.tool, this.slot, this.spool, this.grams, this.warning);
}

Map<String, num> debits(Json? bill) => {
  for (final e in obj(bill?['used']).entries) e.key: e.value as num,
};

class SpoolReading {
  final Spool spool;
  final num? now, after;
  final String warning;
  const SpoolReading(this.spool, {this.now, this.after, this.warning = ''});
}

extension Accounting on Inventory {
  void _upgrade() {
    _db.execute('BEGIN IMMEDIATE');
    try {
      for (final table in ['spool', 'drying']) {
        if (!_db
            .select('PRAGMA table_info($table)')
            .any((r) => r['name'] == 'uid')) {
          _db.execute('ALTER TABLE $table ADD COLUMN uid TEXT');
          _db.execute('CREATE UNIQUE INDEX ${table}_uuid ON $table(uid)');
        }
      }
      _db.execute('''
        CREATE TABLE IF NOT EXISTS record(kind TEXT,k TEXT,body TEXT NOT NULL,PRIMARY KEY(kind,k));
        CREATE TABLE IF NOT EXISTS revisions(id INTEGER PRIMARY KEY AUTOINCREMENT, operation TEXT UNIQUE, stamp INTEGER,changes TEXT);
        CREATE TABLE IF NOT EXISTS local_state(k TEXT PRIMARY KEY,body TEXT NOT NULL);
        PRAGMA user_version=2;
      ''');
      _ensureIds();
      _db.execute('COMMIT');
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  void _ensureIds() {
    for (final table in ['spool', 'drying']) {
      for (final row in _db.select('SELECT id FROM $table WHERE uid IS NULL')) {
        _db.execute('UPDATE $table SET uid=? WHERE id=?', [
          _uuid.v4(),
          row['id'],
        ]);
      }
    }
  }

  Map<String, Json> _records(String kind) => {
    for (final row in _db.select('SELECT k,body FROM record WHERE kind=?', [
      kind,
    ]))
      row['k']: obj(jsonDecode(row['body'])),
  };
  void _put(String kind, String key, Json? data) {
    if (data == null) {
      _db.execute('DELETE FROM record WHERE kind=? AND k=?', [kind, key]);
    } else {
      _db.execute('INSERT OR REPLACE INTO record VALUES(?,?,?)', [
        kind,
        key,
        jsonEncode(data),
      ]);
    }
  }

  Spool? assigned(String printer, int slot) {
    final s = byUid[bindings[_slotKey(printer, slot)]?['uid']];
    return s == null || s.archived ? null : s;
  }

  static String hashTag(String value) {
    final id = value.toUpperCase().replaceAll(RegExp('[- :]'), '');
    return id.isEmpty || RegExp(r'^0+$').hasMatch(id) ? '' : fingerprint(id);
  }

  static String tagOf(Slot s) => hashTag(s.tag);
  bool recognized(Slot slot, Spool spool) =>
      slot.tag.isNotEmpty && tags[tagOf(slot)]?['uid'] == spool.uid;

  String mismatch(Slot slot, Spool spool) {
    final v = catalog[spool.code]!;
    if (slot.material.isNotEmpty &&
        !v.series.toLowerCase().startsWith(slot.material.toLowerCase())) {
      return 'Inny materiał';
    }
    if (slot.color.isNotEmpty && !v.colors.any((c) => hex(c) == slot.color)) {
      return 'Inny kolor';
    }
    return '';
  }

  String slotWarning(String printer, Slot slot) {
    final s = assigned(printer, slot.index);
    if (s == null) return 'Przypisz szpulę';
    final tag = str(bindings[_slotKey(printer, slot.index)]?['tag']);
    if (tag.isNotEmpty && tag != tagOf(slot)) return 'Sprawdź wymianę RFID';
    if (slot.material.isEmpty && slot.color.isEmpty && slot.index != 254) {
      return 'Brak danych AMS';
    }
    return mismatch(slot, s);
  }

  List<Spool> candidates(Slot slot) {
    int rank(Spool s) {
      if (recognized(slot, s)) {
        return 0;
      }
      if (mismatch(slot, s).isEmpty) return 1;
      return 2;
    }

    return spools.values.toList()..sort((a, b) => rank(a).compareTo(rank(b)));
  }

  void assign(String printer, Slot slot, Spool? spool) => _change(() {
    final key = _slotKey(printer, slot.index);
    if (spool == null) {
      _put('binding', key, null);
      return;
    }
    if (!spools.containsKey(spool.id) || spools[spool.id]!.uid != spool.uid) {
      throw StateError('Brak szpuli');
    }
    for (final e in bindings.entries) {
      if (e.value['uid'] == spool.uid ||
          (slot.tag.isNotEmpty && e.value['tag'] == tagOf(slot))) {
        _put('binding', e.key, null);
      }
    }
    if (tagOf(slot).isNotEmpty) {
      for (final entry in tags.entries) {
        if (entry.value['uid'] == spool.uid) _put('tag', entry.key, null);
      }
      _put('tag', tagOf(slot), {'uid': spool.uid});
    }
    _put('binding', key, {'uid': spool.uid, 'tag': tagOf(slot)});
  });

  List<Demand> forecast(
    String printer,
    PrinterState p,
    Job? job,
    ColorTimeline? plan,
  ) {
    final mapping = Mapping(p, job);
    final tools =
        plan?.parts.map((s) => s.tool).toSet() ?? mapping.slots.keys.toSet();
    return [
      for (final t in tools)
        () {
          final i =
              mapping.slots[t] ??
              (tools.length == 1 && p.active == 254 ? 254 : null);
          final spool = i == null ? null : assigned(printer, i);
          final warning = mapping.conflict
              ? 'Sprzeczne mapowanie'
              : i == null
              ? 'Brak mapowania'
              : slotWarning(printer, p.slot(i));
          return Demand(t, i, spool, plan?.weights[t], warning);
        }(),
    ];
  }

  // Projection only. Neither progress updates nor tool changes debit stock.
  SpoolReading? activeSpool(
    String printer,
    PrinterState p,
    Job? job,
    ColorTimeline? plan,
  ) {
    final slot = p.active;
    if (!p.printing ||
        slot == null ||
        (slot != 254 && (slot < 0 || slot > 3))) {
      return null;
    }
    final spool = assigned(printer, slot);
    if (spool == null) return null;
    SpoolReading unknown(String warning) =>
        SpoolReading(spool, warning: warning);
    final reason = slotWarning(printer, p.slot(slot));
    if (reason.isNotEmpty) return unknown(reason);
    for (final id in p.ids) {
      final key = printKey(printer, id);
      if (bills.containsKey(key)) {
        return unknown('Wydruk jest już w rozliczeniach.');
      }
      final snapshot = watching[key];
      if (snapshot == null) continue;
      final start = obj(obj(snapshot['slots'])['$slot']);
      if (snapshot['remapped'] == true ||
          (snapshot['changed'] as List?)?.contains('$slot') == true ||
          start['uid'] != spool.uid ||
          start['mass'] != spool.grams) {
        return unknown(
          'Zmieniono szpulę, masę lub przypisanie w trakcie druku.',
        );
      }
    }
    if (p.fields['s_obj'] is List && (p.fields['s_obj'] as List).isNotEmpty) {
      return unknown('Pominięto część wydruku.');
    }
    if (plan == null) return unknown('Czekam na plan wydruku z chmury.');
    final mapping = Mapping(p, job);
    final demands = forecast(printer, p, job, plan);
    if (mapping.conflict || demands.any((d) => d.slot == null)) {
      return unknown('Niepełne lub sprzeczne mapowanie AMS.');
    }
    final active = demands.where((d) => d.slot == slot).toList();
    if (active.isEmpty || active.any((d) => d.grams == null)) {
      return unknown('Brak planu zużycia dla tej szpuli.');
    }
    final fractions = plan.usedFractions(p, mapping);
    num required = 0, consumed = 0;
    var known = true;
    for (final d in active) {
      required += d.grams!;
      final ratio = fractions?[d.tool];
      if (ratio == null) {
        known = false;
      } else {
        consumed += d.grams! * ratio;
      }
    }
    return SpoolReading(
      spool,
      now: known
          ? cleanGrams((spool.grams - consumed).clamp(0, spool.grams))
          : null,
      after: cleanGrams(spool.grams - required),
    );
  }

  // This local snapshot is captured while the matching task is live. It is
  // intentionally separate from the shared, final debit keyed by print ID.
  void observe(String printer, PrinterState p, Job job, ColorTimeline? plan) {
    if (job.key.isEmpty ||
        job.serial != printer ||
        !p.printing ||
        !p.ids.contains(job.key)) {
      return;
    }
    final key = printKey(printer, job.key);
    if (bills.containsKey(key)) return;
    final prev = watching[key];
    final old = obj(prev?['slots']);
    final now = <String, dynamic>{};
    final changed = <String>{
      ...((prev?['changed'] as List?) ?? []).cast<String>(),
    };
    for (final s in [...p.slots, p.external]) {
      final k = '${s.index}';
      final uid = assigned(printer, s.index)?.uid;
      final data = {
        'uid': uid,
        'tag': tagOf(s),
        'color': s.color,
        'material': s.material,
        'mass': byUid[uid]?.grams,
      };
      now[k] = data;
      final prior = obj(old[k]);
      if (prior.isNotEmpty &&
          (prior['uid'] != uid ||
              prior['mass'] != data['mass'] ||
              [
                'color',
                'material',
                'tag',
              ].any((f) => str(prior[f]).isNotEmpty && prior[f] != data[f]))) {
        changed.add(k);
      }
    }
    final demands = forecast(printer, p, job, plan);
    final used = <String, num>{};
    final route = <String, dynamic>{};
    final before = obj(prev?['route']);
    String reason = plan == null ? 'Brak G-code' : '';
    for (final d in demands) {
      final uid = d.spool?.uid;
      final slot = d.slot;
      if (slot != null) route['${d.tool}'] = slot;
      if (d.warning.isNotEmpty) reason = d.warning;
      if (slot != null && changed.contains('$slot')) {
        reason = 'Zmiana szpuli lub masy w trakcie druku';
      }
      if (d.grams == null) reason = 'Brak podziału masy';
      if (uid != null && d.grams != null) {
        used[uid] = cleanGrams((used[uid] ?? 0) + d.grams!);
      }
    }
    final remapped =
        prev?['remapped'] == true ||
        before.entries.any(
          (e) => route.containsKey(e.key) && route[e.key] != e.value,
        );
    if (remapped) reason = 'Zmiana mapowania AMS';
    if (p.fields['s_obj'] is List && (p.fields['s_obj'] as List).isNotEmpty) {
      reason = 'Pominięte obiekty';
    }
    final next = <String, dynamic>{
      'slots': now,
      'changed': changed.toList(),
      'remapped': remapped,
      'route': route,
      'flush': ?plan?.flushGrams,
      'plate': p.plate ?? job.plate,
      'reason': reason,
      'used': used,
      'label': job.title,
    };
    if (jsonEncode(prev) == jsonEncode(next)) return;
    _put('observed', key, next);
    watching[key] = next;
  }

  void finish(String printer, Job job) {
    if (!job.done || job.key.isEmpty || job.serial != printer) return;
    final key = printKey(printer, job.key);
    final prior = watching[key];
    if (prior == null) return;
    if (bills.containsKey(key)) {
      _put('observed', key, null);
      watching.remove(key);
      return;
    }
    final requested = debits(prior);
    String why = str(prior['reason']);
    if (job.status != 2) why = 'Wydruk przerwany';
    if (job.plate != null &&
        prior['plate'] != null &&
        prior['plate'] != job.plate) {
      why = 'Inna płyta';
    }
    if (requested.isEmpty) why = 'Brak pełnych danych';
    for (final e in obj(prior['route']).values) {
      final slot = e as int;
      final s = assigned(printer, slot);
      final frozen = obj(obj(prior['slots'])['$slot']);
      if (s == null ||
          s.uid != frozen['uid'] ||
          s.grams != frozen['mass'] ||
          s.grams < (requested[s.uid] ?? 0)) {
        why = 'Sprawdź szpule i stan magazynu';
      }
    }
    final bill = <String, dynamic>{
      'title': job.title,
      'start': job.start?.millisecondsSinceEpoch,
      ...valuation(why.isEmpty ? requested : {}, job.minutes),
      'time': (job.end ?? DateTime.now()).millisecondsSinceEpoch,
      'status': why.isEmpty ? 'auto' : 'pending',
      'why': why,
      'total': job.grams,
      'failed': job.status == 3,
      if (job.status == 2 && prior['flush'] != null)
        'flush': cleanGrams(prior['flush']),
      'estimate': job.status == 3 ? <String, num>{} : requested,
      'used': why.isEmpty ? requested : <String, num>{},
    };
    _change(() {
      _adjust({}, debits(bill));
      _put('bill', key, bill);
      _put('observed', key, null);
    });
  }

  void _adjust(Map<String, num> old, Map<String, num> next) {
    for (final uid in {...old.keys, ...next.keys}) {
      final s = byUid[uid];
      final n = next[uid] ?? 0;
      if (s == null || s.archived || !n.isFinite || n < 0) {
        throw StateError('Nieprawidłowa szpula');
      }
      final left = cleanGrams(s.grams + (old[uid] ?? 0) - n);
      if (left < 0 || left > s.capacity) {
        throw StateError('Sprawdź pozostałą masę');
      }
      _db.execute('UPDATE spool SET grams=? WHERE uid=?', [left, uid]);
    }
  }

  void correct(
    String key,
    Map<String, num> amounts, {
    num? flush,
    bool editFlush = false,
  }) => _change(() {
    final bill = bills[key]!;
    final old = debits(bill);
    final grams = cleanGrams(amounts.values.fold<num>(0, (a, b) => a + b));
    var purge = editFlush ? flush : bill['flush'] as num?;
    if (!editFlush && purge != null && purge > grams) purge = null;
    if (purge != null && (!purge.isFinite || purge < 0 || purge > grams)) {
      throw ArgumentError('Płukanie przekracza zużycie');
    }
    _adjust(old, amounts);
    _put('bill', key, {
      ...bill,
      'status': amounts.isEmpty ? 'undone' : 'manual',
      'used': amounts,
      'flush': amounts.isEmpty || purge == null ? null : cleanGrams(purge),
      ...valuation(amounts, number(bill['minutes'])),
      'edits': [
        ...bill['edits'] as List? ?? [],
        {'at': DateTime.now().millisecondsSinceEpoch, 'was': old},
      ],
    });
  });
}
