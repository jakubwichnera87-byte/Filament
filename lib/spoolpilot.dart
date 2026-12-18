part of 'inventory.dart';

// Only these projections leave the parser. In particular no account, token,
// URL, device, model path or connection object is serialized to SQLite.
typedef _Fields = Map<String, dynamic>;
typedef BackupSpool = ({
  int id,
  String code,
  int capacity,
  num grams,
  String location,
  bool archived,
  String tag,
});
typedef BackupDrying = ({
  int id,
  int spool,
  DateTime start,
  int minutes,
  int temperature,
  String note,
});
typedef BackupOrder = ({
  int id,
  String code,
  int quantity,
  int pack,
  int refills,
});
typedef ArchiveRow = ({String kind, int id, String title, String details});

const archiveLabels = {
  'prints': 'Wydruki',
  'spool_usage_logs': 'Zużycie filamentu',
  'library': 'Biblioteka modeli',
  'maintenance_items': 'Konserwacja',
};

String _text(Object? value, [int max = 150]) {
  if (value is! String) return '';
  final s = value.replaceAll(RegExp(r'[\x00-\x1f]'), ' ').trim();
  return s.length <= max ? s : s.substring(0, max);
}

num? _number(Object? v) {
  final n = v is num ? v : num.tryParse(_text(v).replaceAll(',', '.'));
  return n != null && n.isFinite ? n : null;
}

int _integer(Object? value, {int min = 1, int max = 2147483647}) {
  final n = _number(value);
  if (n == null || n < min || n > max || n != n.round()) {
    throw const FormatException();
  }
  return n.toInt();
}

bool _yes(Object? v) => v == true || v == 1 || v == '1' || v == 'true';

class SpoolBackup {
  final String version;
  final int minimum;
  final List<BackupSpool> rolls = [];
  final List<BackupDrying> logs = [];
  final List<BackupOrder> orders = [];
  final List<ArchiveRow> archive = [];
  final Map<String, Variant> extras = {};
  late final Map<int, _PrintDraft> _prints;
  int skipped = 0, matchedColors = 0, bought = 0;
  SpoolBackup._(this.version, this.minimum);

  static SpoolBackup parse(Uint8List bytes, Map<String, Variant> catalog) {
    if (bytes.length > 32 * 1024 * 1024) throw const FormatException();
    final root = jsonDecode(utf8.decode(bytes));
    if (root is! _Fields ||
        (root['app_name'] != null &&
            _text(root['app_name']).toLowerCase() != 'spoolpilot') ||
        ![
          'spools',
          'archived_spools',
          'drying_logs',
          'shopping_items',
          'prints',
          'catalog_colors',
          '_catalogColors',
        ].any((k) => root[k] is List)) {
      throw const FormatException();
    }
    final settings = root['settings'];
    final threshold = settings is _Fields
        ? _number(
            settings['low_spool_threshold_g'] ?? settings['low_spool_grams'],
          )
        : null;
    final result = SpoolBackup._(
      _text(root['backup_version'] ?? root['version'], 16),
      threshold != null && threshold >= 0 && threshold <= 100000
          ? threshold.round()
          : 150,
    );
    final byName = <String, Variant>{};
    final byHex = <String, List<Variant>>{};
    String key(String brand, String series) =>
        '$brand|$series'.toLowerCase().replaceAll(RegExp(r'\s+'), '');
    void index(Variant v) {
      final k = key(v.brand, v.series);
      byName.putIfAbsent('$k|${v.name.toLowerCase()}', () => v);
      if (v.colors.length == 1) {
        final hex = v.colors.single.substring(0, 7).toUpperCase();
        (byHex['$k|$hex'] ??= []).add(v);
      }
    }

    for (final v in catalog.values) {
      index(v);
    }
    String resolve(_Fields r, {bool palette = false}) {
      var brand = _text(r['brand'] ?? r['manufacturer'], 60);
      if (brand.isEmpty) brand = 'Inny';
      if ([
        'bambu',
        'bambulab',
      ].contains(brand.toLowerCase().replaceAll(' ', ''))) {
        brand = 'Bambu Lab';
      }
      var series = _text(r['material'], 80);
      final subtype = _text(r['subtype'], 60);
      if (series.isEmpty) throw const FormatException();
      if (subtype.isNotEmpty &&
          !series.toLowerCase().endsWith(subtype.toLowerCase())) {
        series = '$series $subtype';
      }
      final k = key(brand, series);
      final raw = _text(
        r['hex'] ?? r['hex_color'] ?? r['rgba'],
        12,
      ).replaceFirst('#', '').toUpperCase();
      final valid = RegExp(r'^[A-F0-9]{6}([A-F0-9]{2})?$').hasMatch(raw);
      final rgb = valid ? '#${raw.substring(0, 6)}' : '';
      final name = _text(r['color_name'], 100);
      final existing = byName['$k|${name.toLowerCase()}'];
      if (existing != null) return existing.code;
      final matches = byHex['$k|$rgb'];
      if (!palette &&
          matches != null &&
          matches.length == 1 &&
          (name.isEmpty || name.startsWith('#') || name.toUpperCase() == raw)) {
        return matches.single.code;
      }
      if (!valid) throw const FormatException();
      final title = name.isEmpty ? rgb : name;
      final hash = sha256
          .convert(utf8.encode('$k|${title.toLowerCase()}'))
          .toString();
      final v = Variant('SP-${hash.substring(0, 16)}', '', series, title, [
        raw.length == 8 ? '#$raw' : '${rgb}FF',
      ], brand);
      result.extras[v.code] = v;
      index(v);
      return v.code;
    }

    final seen = <String>{};
    void read(
      String field,
      void Function(_Fields row, int id) add, {
      bool palette = false,
    }) {
      final list = root[field];
      if (list == null) return;
      if (list is! List || list.length > 100000) throw const FormatException();
      for (final r in list) {
        try {
          if (r is! _Fields) throw const FormatException();
          final id = palette ? 0 : _integer(r['id']);
          final key = field == 'archived_spools' ? 'spools|$id' : '$field|$id';
          if (!palette && seen.contains(key)) {
            result.skipped++;
            continue;
          }
          add(r, id);
          if (!palette) seen.add(key);
        } on FormatException {
          result.skipped++;
        }
      }
    }

    for (final field in ['spools', 'archived_spools']) {
      read(field, (r, id) {
        final capacity = _integer(r['label_weight'], max: 10000);
        final used = _number(r['weight_used']);
        final net =
            _number(r['remaining_g']) ??
            (used == null ? null : capacity - used);
        if (net == null || net < 0 || net > capacity) {
          throw const FormatException();
        }
        final assigned = r['assigned_slots'];
        final labels = assigned is List
            ? assigned
                  .whereType<_Fields>()
                  .map((s) => _text(s['label'], 40))
                  .where((s) => s.isNotEmpty)
                  .take(8)
                  .join(', ')
            : '';
        final archive = field == 'archived_spools' || _yes(r['archived']);
        result.rolls.add((
          id: id,
          code: resolve(r),
          capacity: capacity,
          grams: cleanGrams(net),
          location: labels.isEmpty ? _text(r['location'], 100) : labels,
          archived: archive,
          tag: [r['tag_uid'], r['tray_uuid']]
              .map((v) => Accounting.hashTag(_text(v, 128)))
              .firstWhere((s) => s.isNotEmpty, orElse: () => ''),
        ));
      });
    }
    read('drying_logs', (r, id) {
      final hours = _number(r['duration_hours']);
      if (hours == null || hours <= 0 || hours > 168) {
        throw const FormatException();
      }
      final start = DateTime.parse(_text(r['dried_at'])).toLocal();
      if (start.year < 2000 || start.year > 2100) throw const FormatException();
      result.logs.add((
        id: id,
        spool: _integer(r['spool_id']),
        start: start,
        minutes: _integer((hours * 60).round(), max: 10080),
        temperature: _integer(r['temp_c'], max: 200),
        note: _text(r['notes'], 500),
      ));
    });
    read('shopping_items', (r, id) {
      if (_yes(r['bought'])) {
        result.bought++;
        return;
      }
      final quantity = _integer(
        r['qty'] ??
            ((_number(r['refill_qty']) ?? 0) + (_number(r['spool_qty']) ?? 0)),
        max: 1000,
      );
      final refills = _integer(
        r['refill_qty'] ?? (_yes(r['is_refill']) ? quantity : 0),
        min: 0,
        max: quantity,
      );
      final pack = _integer(r['label_weight'] ?? 1000, max: 10000);
      result.orders.add((
        id: id,
        code: resolve(r),
        quantity: quantity,
        pack: pack,
        refills: refills,
      ));
    });
    read(
      root['catalog_colors'] is List ? 'catalog_colors' : '_catalogColors',
      (r, id) {
        resolve(r, palette: true);
        result.matchedColors++;
      },
      palette: true,
    );

    for (final kind in archiveLabels.keys) {
      read(
        kind == 'maintenance_items' && root[kind] == null
            ? 'maintenance'
            : kind,
        (r, id) {
          String metric(String field, String unit) {
            final n = _number(r[field]);
            return n == null || n.abs() > 1e10 ? '' : '${cleanGrams(n)} $unit';
          }

          final title = _text(r['title'] ?? r['print_title'] ?? r['name'], 250);
          final details = switch (kind) {
            'prints' => [
              _text(r['started_at']),
              _text(r['status']),
              _text(r['filament_type']),
              metric('filament_grams', 'g'),
              metric('duration_seconds', 's'),
              metric('total_cost_pln', 'zł'),
            ],
            'spool_usage_logs' => [
              _text(r['event_time'] ?? r['created_at']),
              'Szpula SP #${_integer(r['spool_id'])}',
              metric('grams_used', 'g'),
              metric('cost_pln', 'zł'),
            ],
            'library' => [
              _text(r['platform']),
              _text(r['filament_type']),
              metric('estimated_grams', 'g'),
              metric('estimated_seconds', 's'),
              _text(r['created_at']),
            ],
            _ => [
              _text(r['status']),
              _text(r['last_performed_at']),
              metric('interval_hours', 'h'),
              _text(r['description'], 500),
            ],
          };
          result.archive.add((
            kind: kind,
            id: id,
            title: title.isEmpty ? '${archiveLabels[kind]} #$id' : title,
            details: details.where((s) => s.isNotEmpty).join('  •  '),
          ));
        },
      );
    }
    result._prints = _readPrints(root, result.archive);
    return result;
  }
}

class ImportPlan {
  final SpoolBackup backup;
  final List<BackupSpool> rolls = [], updates = [];
  final List<BackupDrying> logs = [];
  final List<BackupOrder> orders = [];
  final List<ArchiveRow> archive = [];
  final List<_ReadyPrint> _links = [];
  final String revision;
  int get repairs => _links.where((e) => e.previous).length;
  int get withSpools =>
      _links.where((e) => !e.missing && e.draft.amounts.isNotEmpty).length;
  int get unassigned => _links.length - withSpools;
  int get multi =>
      _links.where((e) => !e.missing && e.draft.amounts.length > 1).length;
  int skipped = 0, existing = 0;
  ImportPlan(Inventory db, this.backup) : revision = db.sequence {
    skipped = backup.skipped;
    final known = {
      for (final s in db.allSpools.values)
        if (s.source != null) s.source!: s,
    };
    for (final r in backup.rolls) {
      final old = known[r.id];
      if (old == null) {
        rolls.add(r);
      } else if (old.code != r.code) {
        skipped++;
      } else if (old.capacity != r.capacity ||
          old.grams != r.grams ||
          old.archived != r.archived ||
          old.location != r.location) {
        updates.add(r);
      } else {
        existing++;
      }
    }
    final knownIds = known.keys.toSet();
    final ids = {...knownIds, ...rolls.map((s) => s.id)};
    final conflicts = {
      for (final r in backup.rolls)
        if (known[r.id] != null && known[r.id]!.code != r.code) r.id,
    };
    for (final d in backup.logs) {
      if (db.importedDryings.contains(d.id)) {
        existing++;
      } else if (!ids.contains(d.spool) || conflicts.contains(d.spool)) {
        skipped++;
      } else {
        logs.add(d);
      }
    }
    final amounts = <String, int>{};
    for (final r in backup.orders) {
      final count = amounts[r.code] ?? db.balances[r.code]?.manual ?? 0;
      if (db.importedOrders.contains(r.id)) {
        existing++;
      } else if (count + r.quantity > 1000) {
        skipped++;
      } else {
        orders.add(r);
        amounts[r.code] = count + r.quantity;
      }
    }
    final oldRecords = {
      for (final kind in ['prints', 'spool_usage_logs'])
        for (final entry in db.records(kind)) '$kind/${entry.id}': entry,
    };
    final mismatched = <String>{};
    final priorLogs = <int>{};
    for (final row in backup.archive) {
      final key = '${row.kind}/${row.id}';
      final old = oldRecords[key];
      if (old == null) continue;
      if (old != row) mismatched.add(key);
      if (row.kind == 'spool_usage_logs') priorLogs.add(row.id);
    }
    final tasks = <String, int>{};
    for (final d in backup._prints.values) {
      if (d.task case final String key) tasks[key] = (tasks[key] ?? 0) + 1;
    }
    for (final d in backup._prints.values) {
      final id = d.id;
      if (mismatched.contains('prints/$id') ||
          d.logs.any((i) => mismatched.contains('spool_usage_logs/$i'))) {
        skipped++;
        continue;
      }
      final key =
          db.archiveKeys[id] ?? (tasks[d.task] == 1 ? d.task! : 'sp-$id');
      final old = db.past[key];
      if (old != null && old['sp'] != null) {
        final recorded = (old['logs'] as List? ?? const [])
            .whereType<int>()
            .toSet();
        final moreLogs = d.logs.any((log) => !recorded.contains(log));
        final canResolve =
            old['manual'] != true &&
            debits(old).isEmpty &&
            d.amounts.isNotEmpty &&
            ids.containsAll(d.amounts.keys) &&
            !d.amounts.keys.any(conflicts.contains);
        if (old['sp'] != id || (!moreLogs && !canResolve)) {
          continue;
        }
      }
      final missing =
          !ids.containsAll(d.amounts.keys) ||
          d.amounts.keys.any(conflicts.contains);
      final previous =
          oldRecords.containsKey('prints/$id') &&
          priorLogs.containsAll(d.logs) &&
          knownIds.containsAll(d.amounts.keys);
      _links.add(_ReadyPrint(key, d, previous, missing));
    }
    for (final r in backup.archive) {
      if (db.archiveIndex[r.kind]?.contains(r.id) ?? false) {
        existing++;
      } else {
        archive.add(r);
      }
    }
  }
  int get total =>
      rolls.length +
      logs.length +
      orders.length +
      backup.extras.length +
      archive.length +
      _links.length;
}

extension ImportSpoolPilot on Inventory {
  List<ArchiveRow> records(String kind) => [
    for (final r in _db.select(
      'SELECT * FROM archive WHERE category=? ORDER BY source DESC',
      [kind],
    ))
      (
        kind: kind,
        id: r['source'] as int,
        title: r['title'] as String,
        details: r['details'] as String,
      ),
  ];

  void _savePrints(ImportPlan plan, {required bool historyOnly}) {
    final rolls = {
      for (final s in _db.select(
        'SELECT uid,source FROM spool WHERE source IS NOT NULL',
      ))
        s['source'] as int: s['uid'] as String,
    };
    for (final e in plan._links) {
      if (historyOnly && !e.previous) continue;
      final d = e.draft;
      final old = past[e.key];
      final manual = old?['manual'] == true;
      final prior = (old?['logs'] as List? ?? const []).whereType<int>();
      // A newer export can add logs to a print previously linked by slots.
      // Keep user edits and cover every log ID so reports never count both.
      final partial = !d.logs.toSet().containsAll(prior);
      _put('past', e.key, {
        ...d.info,
        'logs': <int>{...prior, ...d.logs}.toList()..sort(),
        if (partial)
          'warning':
              'Niepełny dziennik w kolejnej kopii. Sprawdź zapisane gramy.',
        if (e.missing) 'warning': 'Nie znaleziono zgodnej szpuli w magazynie.',
        if (manual) 'manual': true,
        'used': manual || partial
            ? old!['used']
            : {
                if (!e.missing)
                  for (final pair in d.amounts.entries)
                    rolls[pair.key]!: pair.value,
              },
      });
    }
  }

  void importData(
    ImportPlan plan, {
    bool updateSpools = false,
    bool historyOnly = false,
  }) => _change(() {
    if (plan.revision != sequence) throw StateError('Odśwież podgląd importu');
    if (historyOnly) {
      _savePrints(plan, historyOnly: true);
      return;
    }
    final b = plan.backup;
    for (final v in b.extras.values) {
      _db.execute('INSERT INTO extra VALUES(?,?,?,?,?)', [
        v.code,
        v.brand,
        v.series,
        v.name,
        v.colors.single,
      ]);
    }
    void ensure(String code, int pack) {
      if (!catalog.containsKey(code) && !b.extras.containsKey(code)) {
        throw const FormatException();
      }
      final minimum = b.minimum >= pack * 1000 ? pack * 1000 - 1 : b.minimum;
      _db.execute(
        'INSERT INTO product(code,pack,minimum) VALUES(?,?,?) ON CONFLICT(code) DO NOTHING',
        [code, pack, minimum],
      );
    }

    for (final r in plan.rolls) {
      ensure(r.code, r.capacity);
      _db.execute(
        'INSERT INTO spool(source,code,capacity,grams,location,archived) VALUES(?,?,?,?,?,?)',
        [r.id, r.code, r.capacity, r.grams, r.location, r.archived ? 1 : 0],
      );
    }
    if (updateSpools) {
      for (final r in plan.updates) {
        _db.execute(
          'UPDATE spool SET capacity=?,grams=?,location=?,archived=? WHERE source=? AND code=?',
          [r.capacity, r.grams, r.location, r.archived ? 1 : 0, r.id, r.code],
        );
      }
    }
    _ensureIds();
    _savePrints(plan, historyOnly: false);
    for (final s in plan.backup.rolls.where(
      (r) => r.tag.isNotEmpty && !r.archived,
    )) {
      final row = _db.select(
        'SELECT uid FROM spool WHERE source=? AND code=? AND archived=0',
        [s.id, s.code],
      ).firstOrNull;
      if (row != null && !tags.containsKey(s.tag)) {
        _put('tag', s.tag, {'uid': row['uid']});
      }
    }
    for (final d in plan.logs) {
      _db.execute(
        '''INSERT INTO drying(source,spool,start,temperature,minutes,note)
        VALUES(?,(SELECT id FROM spool WHERE source=?),?,?,?,?)''',
        [
          d.id,
          d.spool,
          d.start.millisecondsSinceEpoch,
          d.temperature,
          d.minutes,
          d.note,
        ],
      );
    }
    for (final r in plan.orders) {
      ensure(r.code, r.pack);
      _db.execute('INSERT INTO imported_order(source) VALUES(?)', [r.id]);
      _db.execute(
        'UPDATE product SET manual=manual+?,refills=refills+? WHERE code=?',
        [r.quantity, r.refills, r.code],
      );
    }
    for (final r in plan.archive) {
      _db.execute('INSERT INTO archive VALUES(?,?,?,?)', [
        r.kind,
        r.id,
        r.title,
        r.details,
      ]);
    }
  }, imported: true);
}
