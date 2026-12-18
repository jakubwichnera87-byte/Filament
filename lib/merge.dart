part of 'inventory.dart';

// The wire format excludes SQLite row numbers, credentials, machine paths,
// connection state and in-progress observations. References use stable UUIDs.
const _columns = <String, List<String>>{
  'extra': ['code', 'brand', 'series', 'name', 'color'],
  'product': ['code', 'minimum', 'pack', 'manual', 'refills', 'automatic'],
  'spool': [
    'uid',
    'code',
    'capacity',
    'grams',
    'location',
    'archived',
    'source',
  ],
  'drying': [
    'uid',
    'spool',
    'start',
    'temperature',
    'minutes',
    'note',
    'source',
  ],
  'archive': ['category', 'source', 'title', 'details'],
  'imported_order': ['source'],
};
String canonical(Object? value) {
  if (value is Map) {
    final keys = value.keys.cast<String>().toList()..sort();
    return '{${keys.map((k) => '${jsonEncode(k)}:${canonical(value[k])}').join(',')}}';
  }
  if (value is List) return '[${value.map(canonical).join(',')}]';
  return jsonEncode(value);
}

String stateHash(Json state) => fingerprint(canonical(state));
Json delta(Json base, Json next) => {
  for (final k in {...base.keys, ...next.keys})
    if (canonical(base[k]) != canonical(next[k])) k: next[k],
};
Json patched(Json base, Json changes) =>
    (<String, dynamic>{...base, ...changes}..removeWhere((_, v) => v == null));

Map<String, num> _totals(Json state) {
  final totals = <String, num>{};
  for (final k in state.keys.where((s) => s.startsWith('bill:'))) {
    for (final e in debits(obj(state[k])).entries) {
      if (!e.value.isFinite || e.value < 0) throw const FormatException();
      totals[e.key] = cleanGrams((totals[e.key] ?? 0) + e.value);
    }
  }
  return totals;
}

extension SharedStock on Inventory {
  Json? local(String key) {
    final r = _db.select('SELECT body FROM local_state WHERE k=?', [key]);
    return r.isEmpty ? null : obj(jsonDecode(r.single['body']));
  }

  void remember(String key, Json? data) {
    if (data == null) {
      _db.execute('DELETE FROM local_state WHERE k=?', [key]);
    } else {
      _db.execute('INSERT OR REPLACE INTO local_state VALUES(?,?)', [
        key,
        jsonEncode(data),
      ]);
    }
  }

  Json snapshot() {
    final state = <String, dynamic>{};
    for (final kind in [
      'binding',
      'bill',
      'past',
      'tag',
      'climate',
      'rate',
      'profile',
    ]) {
      for (final e in _records(kind).entries) {
        state['$kind:${e.key}'] = e.value;
      }
    }
    // Normalise the balance before merging. Independent prints then add up,
    // a duplicate print contributes just once and weighing conflicts are visible.
    final totals = _totals(state);
    final ids = <int, String>{};
    for (final t in _columns.keys) {
      for (final row in _db.select('SELECT * FROM $t')) {
        final data = <String, dynamic>{for (final c in _columns[t]!) c: row[c]};
        if (t == 'spool') {
          ids[row['id']] = row['uid'];
          data['grams'] = cleanGrams(row['grams'] + (totals[row['uid']] ?? 0));
        }
        if (t == 'drying') data['spool'] = ids[row['spool']];
        final id = t == 'archive'
            ? '${row['category']}:${row['source']}'
            : data.values.first;
        state['$t:$id'] = data;
      }
    }
    return state;
  }

  void _journal(Json before) {
    final changes = delta(before, snapshot());
    if (changes.isEmpty) return;
    _db.execute(
      'INSERT INTO revisions(operation,stamp,changes) VALUES(?,?,?)',
      [
        _uuid.v4(),
        DateTime.now().millisecondsSinceEpoch,
        jsonEncode(changes.keys.toList()),
      ],
    );
  }

  String get sequence =>
      _db
          .select('SELECT operation FROM revisions ORDER BY id DESC LIMIT 1')
          .firstOrNull?['operation'] ??
      '0';

  int? changesSince(String checkpoint) {
    final seq = local(checkpoint)?['local'];
    if (seq == null) return null;
    final id = seq == '0'
        ? 0
        : _db.select('SELECT id FROM revisions WHERE operation=?', [
            seq,
          ]).firstOrNull?['id'];
    if (id == null) return null;
    return _db.select('SELECT count(*) AS n FROM revisions WHERE id>?', [
          id,
        ]).single['n']
        as int;
  }

  void backupBeforeLink(String peer) {
    final name = 'backup:$peer';
    if (local(name) == null) {
      remember(name, {
        'time': DateTime.now().millisecondsSinceEpoch,
        'state': snapshot(),
      });
    }
  }

  List<String> get backups => [
    for (final row in _db.select(
      "SELECT k FROM local_state WHERE k LIKE 'backup:%'",
    ))
      row['k'] as String,
  ];

  void replaceShared(Json data, {String? checkpoint, String? operation}) {
    final totals = _totals(data);
    final ids = <String, int>{};
    final dryIds = {
      for (final row in _db.select('SELECT id,uid FROM drying'))
        row['uid']: row['id'],
    };
    var nextDryId = dryIds.values.fold<int>(
      0,
      (n, id) => n > id ? n : id as int,
    );
    final validCodes = catalog.values
        .where((v) => !v.imported)
        .map((v) => v.code)
        .toSet();
    for (final key in data.keys.where((k) => k.startsWith('extra:'))) {
      final v = obj(data[key]);
      if (!str(v['code']).startsWith('SP-') ||
          v['name'] is! String ||
          v['brand'] is! String ||
          v['series'] is! String ||
          !RegExp(r'^#[a-fA-F0-9]{8}$').hasMatch(str(v['color']))) {
        throw const FormatException('Nieprawidłowy kolor');
      }
      validCodes.add(v['code']);
    }
    _change(
      () {
        _db.execute(
          "DELETE FROM record WHERE kind IN ('binding','bill','past','tag','climate','rate','profile')",
        );
        for (final t in _columns.keys.toList().reversed) {
          _db.execute('DELETE FROM $t');
        }
        for (final e in _columns.entries) {
          final table = e.key;
          for (final key in data.keys.where((k) => k.startsWith('$table:'))) {
            final row = Map<String, dynamic>.from(obj(data[key]));
            final cols = [...e.value];
            if ((table == 'product' || table == 'spool') &&
                !validCodes.contains(row['code'])) {
              throw const FormatException('Brak wariantu');
            }
            if (table == 'spool') {
              final uid = row['uid'] as String;
              final s = byUid[uid];
              if (s != null) {
                cols.add('id');
                row['id'] = s.id;
              }
              final left = cleanGrams(
                (row['grams'] as num) - (totals[uid] ?? 0),
              );
              if (left < 0 || left > row['capacity']) {
                throw StateError('Konflikt masy szpuli');
              }
              row['grams'] = left;
            }
            if (table == 'drying') {
              final id = dryIds[row['uid']];
              cols.add('id');
              row['id'] = id ?? ++nextDryId;
              row['spool'] = ids[row['spool']]!;
            }
            // Table and column names are exclusively from the local allowlist.
            _db.execute(
              'INSERT INTO $table(${cols.join(',')}) VALUES(${cols.map((_) => '?').join(',')})',
              [for (final c in cols) row[c]],
            );
            if (table == 'spool') ids[row['uid']] = _db.lastInsertRowId;
          }
        }
        final bound = <String>{};
        for (final e in data.entries) {
          final kind = e.key.split(':').first;
          if (const {
            'binding',
            'bill',
            'past',
            'tag',
            'profile',
            'climate',
            'rate',
          }.contains(kind)) {
            final row = obj(e.value);
            if (kind == 'binding' &&
                (!ids.containsKey(row['uid']) || !bound.add(row['uid']))) {
              throw const FormatException('Sprzeczne przypisania');
            }
            _put(kind, e.key.substring(kind.length + 1), row);
          }
        }
        if (stateHash(snapshot()) != stateHash(data)) {
          throw const FormatException('Niespójna kopia');
        }
        if (checkpoint != null) {
          remember(
            checkpoint,
            checkpoint == 'receipt'
                ? {'id': operation}
                : {'state': data, 'operation': operation},
          );
        }
      },
      imported: true,
      replica: true,
    );
  }
}

class StockConflict {
  final String key, description;
  final Json? phone, pc;
  final bool allowBoth;
  StockConflict(
    this.key,
    this.description,
    this.phone,
    this.pc, {
    this.allowBoth = false,
  });
}

enum Resolution { phone, pc, both }

class MergePreview {
  final Json base, phone, pc;
  final bool first;
  int duplicates = 0;
  final choices = <String, Resolution>{};
  final conflicts = <StockConflict>[];
  late Json result;
  MergePreview(this.base, this.phone, this.pc, {this.first = false}) {
    rebuild();
  }
  void choose(String key, Resolution choice) {
    choices[key] = choice;
    rebuild();
  }

  bool get ready => conflicts.every((c) => choices.containsKey(c.key));

  void rebuild() {
    conflicts.clear();
    duplicates = 0;
    final a = obj(jsonDecode(jsonEncode(phone)));
    final b = obj(jsonDecode(jsonEncode(pc)));
    final originalPhoneDebits = _totals(a);
    final pcDebits = _totals(b);
    final original = <String, Json>{};
    Json? visible(Json? row, Map<String, num> amounts) {
      if (row == null || row['grams'] == null) return row;
      return {
        ...row,
        'grams': cleanGrams(row['grams'] - (amounts[row['uid']] ?? 0)),
      };
    }

    // Old installations assigned unrelated SQLite IDs. Reconcile spools first
    // and remap every child (drying, slot, estimate and receipt) as a unit.
    final remap = <String, String>{};
    final paired = <String>{};
    for (final kind in ['spool', 'drying']) {
      final available = b.keys
          .where(
            (k) =>
                k.startsWith('$kind:') &&
                !a.containsKey(k) &&
                !base.containsKey(k),
          )
          .toList();
      for (final key
          in a.keys
              .where(
                (k) =>
                    k.startsWith('$kind:') &&
                    !b.containsKey(k) &&
                    !base.containsKey(k),
              )
              .toList()) {
        final row = obj(a[key]);
        final matches = available.where((k) {
          if (paired.contains(k)) return false;
          final other = obj(b[k]);
          if (row['source'] != null && row['source'] == other['source']) {
            return true;
          }
          if (!first || row['source'] != null || other['source'] != null) {
            return false;
          }
          return kind == 'spool'
              ? row['code'] == other['code']
              : row['spool'] == other['spool'] &&
                    row['start'] == other['start'];
        }).toList();
        if (matches.isEmpty) continue;
        final target = matches.first;
        paired.add(target);
        final other = obj(b[target]);
        final equivalent =
            canonical({...row, 'uid': other['uid']}) == canonical(other);
        final certain = row['source'] != null && equivalent;
        final keyChoice = 'match:$key';
        if (certain) duplicates++;
        if (!certain) {
          conflicts.add(
            StockConflict(
              keyChoice,
              kind == 'spool'
                  ? 'Możliwy duplikat szpuli'
                  : 'Dwa wpisy suszenia',
              visible(row, originalPhoneDebits),
              visible(other, pcDebits),
              allowBoth: true,
            ),
          );
        }
        final decision = certain ? Resolution.pc : choices[keyChoice];
        if (decision == Resolution.both || decision == null) {
          if (row['source'] != null) row['source'] = null;
          continue;
        }
        final winner = decision == Resolution.phone ? row : other;
        if (kind == 'spool') {
          remap[row['uid']] = other['uid'];
          original[target] = visible(row, originalPhoneDebits)!;
        }
        if (kind == 'drying') {
          final climate = a.remove('climate:${row['uid']}');
          if (climate != null) a['climate:${other['uid']}'] = climate;
        }
        a.remove(key);
        a[target] = b[target] = {...winner, 'uid': other['uid']};
      }
      if (kind == 'spool' && remap.isNotEmpty) {
        for (final e in a.entries) {
          final r = obj(e.value);
          if (e.key.startsWith('drying:')) {
            r['spool'] = remap[r['spool']] ?? r['spool'];
          }
          if (e.key.startsWith('binding:') || e.key.startsWith('tag:')) {
            r['uid'] = remap[r['uid']] ?? r['uid'];
          }
          if (e.key.startsWith('bill:') || e.key.startsWith('past:')) {
            for (final f in [
              'used',
              if (e.key.startsWith('bill:')) 'estimate',
            ]) {
              r[f] = {
                for (final v in obj(r[f]).entries)
                  remap[v.key] ?? v.key: v.value,
              };
            }
          }
        }
      }
    }
    final merged = <String, dynamic>{};
    final phoneDebits = _totals(a);
    final baseDebits = _totals(base);
    Json? phoneValue(String key) =>
        original[key] ?? visible(a[key], phoneDebits);
    Json? pcValue(String key) => visible(pc[key], pcDebits);
    for (final key in {...base.keys, ...a.keys, ...b.keys}) {
      final local = a[key] as Json?, remote = b[key] as Json?;
      Json? next;
      final uid = base[key]?['uid'];
      final deletedDuringUse =
          key.startsWith('spool:') &&
          uid != null &&
          (local == null) != (remote == null) &&
          ((local == null ? pcDebits : phoneDebits)[uid] ?? 0) !=
              (baseDebits[uid] ?? 0);
      if (deletedDuringUse) {
        conflicts.add(
          StockConflict(
            key,
            'Usunięcie szpuli ze zmienionym zużyciem',
            phoneValue(key),
            pcValue(key),
          ),
        );
        next = choices[key] == Resolution.phone ? local : remote;
      } else if (canonical(local) == canonical(remote) ||
          canonical(remote) == canonical(base[key])) {
        next = local;
      } else if (canonical(local) == canonical(base[key])) {
        next = remote;
      } else if (key.startsWith('bill:') &&
          local != null &&
          remote != null &&
          (local['status'] == 'pending' ||
              remote['status'] == 'pending' ||
              (canonical(local['used']) == canonical(remote['used']) &&
                  (local['flush'] == remote['flush'] ||
                      (local['status'] == 'auto' &&
                          remote['status'] == 'auto' &&
                          (local['flush'] == null ||
                              remote['flush'] == null)))))) {
        next =
            remote['status'] == 'pending' ||
                (local['status'] == 'auto' &&
                    remote['status'] == 'auto' &&
                    remote['flush'] == null)
            ? local
            : remote;
      } else {
        conflicts.add(
          StockConflict(key, _kindName(key), phoneValue(key), pcValue(key)),
        );
        next = choices[key] == Resolution.phone ? local : remote;
      }
      if (next != null) merged[key] = next;
    }
    // A concurrent deletion cannot silently drop a new drying or a new debit.
    final totals = _totals(merged);
    for (final e in merged.entries.toList()) {
      final row = obj(e.value);
      if (e.key.startsWith('drying:') &&
          !merged.containsKey('spool:${row['spool']}')) {
        final parent = 'spool:${row['spool']}';
        conflicts.add(
          StockConflict(
            parent,
            'Usunięcie szpuli z nowym suszeniem',
            phoneValue(parent),
            pcValue(parent),
          ),
        );
        final kept = choices[parent] == Resolution.phone
            ? a[parent]
            : b[parent];
        if (kept == null) {
          merged.remove(e.key);
        } else {
          merged[parent] = kept;
        }
      }
      if ((e.key.startsWith('binding:') || e.key.startsWith('tag:')) &&
          !merged.containsKey('spool:${row['uid']}')) {
        merged.remove(e.key);
      }
      if (e.key.startsWith('spool:')) {
        final left = cleanGrams(row['grams'] - (totals[row['uid']] ?? 0));
        if (left < 0 || left > row['capacity']) {
          final k = 'weigh:${e.key}';
          conflicts.add(
            StockConflict(
              k,
              'Rozbieżny zapas po połączeniu wydruków',
              phoneValue(e.key),
              pcValue(e.key),
            ),
          );
          final source = choices[k] == Resolution.phone
              ? phoneValue(e.key)
              : pcValue(e.key);
          final grams = source?['grams'] ?? 0;
          merged[e.key] = {
            ...row,
            'grams': cleanGrams(grams + (totals[row['uid']] ?? 0)),
          };
        }
      }
    }
    final assigned = <String, String>{};
    for (final k
        in merged.keys.where((s) => s.startsWith('binding:')).toList()) {
      final uid = merged[k]['uid'] as String;
      if (assigned.containsKey(uid)) {
        final c = 'bind:$uid';
        final fromPhone = a[k]?['uid'] == uid;
        final local = fromPhone ? k : assigned[uid]!;
        final remote = fromPhone ? assigned[uid]! : k;
        conflicts.add(
          StockConflict(
            c,
            'Jedna szpula w dwóch slotach',
            {'slot': local.split('/').last},
            {'slot': remote.split('/').last},
          ),
        );
        merged.remove(choices[c] == Resolution.phone ? remote : local);
      } else {
        assigned[uid] = k;
      }
    }
    merged.removeWhere(
      (k, v) =>
          k.startsWith('climate:') &&
          !merged.containsKey('drying:${k.substring(8)}'),
    );
    result = merged;
  }

  String _kindName(String k) => switch (k.split(':').first) {
    'spool' => 'Różne stany szpuli',
    'product' => 'Zakupy lub próg zapasu',
    'drying' => 'Suszenie',
    'bill' => 'Rozliczenie wydruku',
    'past' => 'Szpule w historii wydruku',
    'binding' => 'Przypisanie AMS',
    'profile' => 'Profil suszenia',
    'climate' => 'Wilgotność lub przypomnienie',
    'rate' => 'Cena materiału lub energii',
    _ => 'Dane z archiwum',
  };
}
