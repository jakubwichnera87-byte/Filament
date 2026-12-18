import 'dart:async';
import 'dart:convert';
import 'package:uuid/uuid.dart';
import 'gcode.dart';
import 'model.dart';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';

import 'package:sqlite3/sqlite3.dart';

part 'spoolpilot.dart';
part 'print_links.dart';
part 'consumption.dart';
part 'merge.dart';
part 'planning.dart';
part 'analytics.dart';

num cleanGrams(num n) {
  final rounded = (n * 1000).round();
  return rounded % 1000 == 0 ? rounded ~/ 1000 : rounded / 1000;
}

String _normalize(String value) {
  const accented = 'ąćęłńóśźż';
  const plain = 'acelnoszz';
  return value.toLowerCase().replaceAllMapped(
    RegExp('[$accented]'),
    (m) => plain[accented.indexOf(m[0]!)],
  );
}

class Variant {
  final String code, materialId, series, name, brand;
  final List<String> colors;
  Variant(
    this.code,
    this.materialId,
    this.series,
    this.name,
    this.colors, [
    this.brand = 'Bambu Lab',
  ]);
  bool get imported => code.startsWith('SP-');
  String get description => imported ? '$brand $series' : '$series  •  $code';

  static Map<String, Variant> catalog(String source) {
    final result = <String, Variant>{};
    for (final fields in jsonDecode(source) as List) {
      final item = Variant(
        fields[0],
        fields[1],
        fields[2],
        fields[3],
        List<String>.from(fields[4]),
      );
      if (result.containsKey(item.code) ||
          item.colors.isEmpty ||
          !item.colors.every((c) => RegExp(r'^#[\da-fA-F]{8}$').hasMatch(c))) {
        throw FormatException('Nieprawidłowy wariant ${item.code}');
      }
      result[item.code] = item;
    }
    return result;
  }

  static const _terms = {
    'black': 'czarny',
    'white': 'bialy',
    'green': 'zielony',
    'red': 'czerwony',
    'blue': 'niebieski blekitny',
    'navy': 'granatowy',
    'yellow': 'zolty',
    'gray': 'szary',
    'grey': 'szary',
    'orange': 'pomaranczowy',
    'purple': 'fioletowy',
    'violet': 'fioletowy',
    'pink': 'rozowy',
    'gold': 'zloty',
    'silver': 'srebrny',
    'brown': 'brazowy',
    'beige': 'bezowy',
    'clear': 'przezroczysty',
    'transparent': 'przezroczysty',
    'translucent': 'polprzezroczysty',
    'matte': 'matowy',
    'silk': 'jedwabny',
    'wood': 'drewno',
    'marble': 'marmur',
    'support': 'podpory',
  };
  late final _keywords = _normalize(
    [
      code,
      materialId,
      brand,
      series,
      name,
      ...colors,
      if (colors.length > 1) 'wielokolorowy gradient',
      for (final word in '$series $name'.toLowerCase().split(RegExp('[^a-z]+')))
        if (_terms.containsKey(word)) _terms[word],
    ].join(' '),
  );

  bool matches(String query, [String extra = '']) {
    final haystack = '$_keywords ${_normalize(extra)}';
    return _normalize(
      query,
    ).trim().split(RegExp(r'\s+')).every(haystack.contains);
  }
}

class Spool {
  final int id, capacity;
  final num grams;
  final int? source;
  final bool archived;
  final String code, location, uid;
  Spool._(Row row)
    : id = row['id'],
      uid = row['uid'],
      code = row['code'],
      source = row['source'],
      archived = row['archived'] == 1,
      capacity = row['capacity'],
      grams = row['grams'],
      location = row['location'];
}

class Drying {
  final String uid;
  final int id, spool, temperature, minutes;
  final DateTime start;
  final String note;
  Drying._(Row row)
    : uid = row['uid'],
      id = row['id'],
      spool = row['spool'],
      temperature = row['temperature'],
      minutes = row['minutes'],
      start = DateTime.fromMillisecondsSinceEpoch(row['start']),
      note = row['note'];
}

// One minimum and purchase size per exact product, even with multiple spools.
class Balance {
  final Variant item;
  final num grams;
  final int count, minimum, pack, manual, refills;
  final bool automatic;
  Balance._(this.item, Row? row)
    : grams = cleanGrams(row?['grams'] ?? 0),
      count = row?['n'] ?? 0,
      minimum = row?['minimum'] ?? 150,
      pack = row?['pack'] ?? 1000,
      manual = row?['manual'] ?? 0,
      refills = row?['refills'] ?? 0,
      automatic = row?['automatic'] == 1;

  int get needed =>
      count > 0 && grams <= minimum ? (minimum - grams) ~/ pack + 1 : 0;
  int get quantity => automatic && needed > manual ? needed : manual;
  bool get suggest => needed > quantity;
}

class Inventory {
  final Database _db;
  final updates = StreamController<int>.broadcast();
  int revision = 0;
  late Map<String, Spool> byUid;
  late Map<String, Json> bindings, bills, tags, past;
  late Map<int, String> archiveKeys;
  late Map<String, Json> watching, profiles, climates, rates;

  final Map<String, Variant> catalog;
  late Map<int, Spool> spools, archived, allSpools;
  late Set<int> importedOrders, importedDryings;
  late Map<String, Set<int>> archiveIndex;
  late Map<String, Balance> balances;
  late List<Drying> history;
  late Map<int, Drying> latest;
  Inventory(this._db, Map<String, Variant> base) : catalog = Map.of(base) {
    _db.execute('''
      PRAGMA foreign_keys = ON;
      CREATE TABLE IF NOT EXISTS product (
        code TEXT PRIMARY KEY, minimum INTEGER NOT NULL DEFAULT 150 CHECK(minimum BETWEEN 0 AND 100000 AND minimum < pack * 1000),
        pack INTEGER NOT NULL CHECK(pack BETWEEN 1 AND 10000),
        manual INTEGER NOT NULL DEFAULT 0 CHECK(manual BETWEEN 0 AND 1000),
        automatic INTEGER NOT NULL DEFAULT 0 CHECK(automatic IN (0,1))
      );
      CREATE TABLE IF NOT EXISTS spool (
        id INTEGER PRIMARY KEY AUTOINCREMENT, code TEXT NOT NULL REFERENCES product(code),
        capacity INTEGER NOT NULL CHECK(capacity BETWEEN 1 AND 10000),
        grams NUMERIC NOT NULL CHECK(grams BETWEEN 0 AND capacity), location TEXT NOT NULL
      );
      CREATE TABLE IF NOT EXISTS drying (
        id INTEGER PRIMARY KEY, spool INTEGER NOT NULL REFERENCES spool(id) ON DELETE CASCADE,
        start INTEGER NOT NULL, temperature INTEGER NOT NULL CHECK(temperature BETWEEN 1 AND 200),
        minutes INTEGER NOT NULL CHECK(minutes BETWEEN 1 AND 10080), note TEXT NOT NULL
      );
      CREATE TABLE IF NOT EXISTS extra (
        code TEXT PRIMARY KEY,brand TEXT,series TEXT,name TEXT,color TEXT
      );
      CREATE TABLE IF NOT EXISTS imported_order (source INTEGER PRIMARY KEY);
      CREATE TABLE IF NOT EXISTS archive (
        category TEXT NOT NULL,source INTEGER NOT NULL,title TEXT,details TEXT,
        PRIMARY KEY(category,source)
      );
      CREATE INDEX IF NOT EXISTS by_product ON spool(code);
      CREATE INDEX IF NOT EXISTS by_spool ON drying(spool);
    ''');
    if (!_db
        .select('PRAGMA table_info(spool)')
        .any((r) => r['name'] == 'source')) {
      _db.execute('''
        BEGIN;
        ALTER TABLE product ADD COLUMN refills INTEGER NOT NULL DEFAULT 0;
        ALTER TABLE spool ADD COLUMN source INTEGER;
        ALTER TABLE spool ADD COLUMN archived INTEGER NOT NULL DEFAULT 0;
        ALTER TABLE drying ADD COLUMN source INTEGER;
        CREATE UNIQUE INDEX spool_source ON spool(source);
        CREATE UNIQUE INDEX drying_source ON drying(source);
        COMMIT;
      ''');
    }
    _upgrade();
    _readImports();
    _read();
  }

  void _readImports() {
    catalog.removeWhere((k, v) => v.imported);
    for (final r in _db.select('SELECT * FROM extra')) {
      catalog[r['code']] = Variant(r['code'], '', r['series'], r['name'], [
        r['color'] as String,
      ], r['brand']);
    }
    archiveIndex = {};
    for (final r in _db.select('SELECT category,source FROM archive')) {
      (archiveIndex[r['category']] ??= <int>{}).add(r['source']);
    }
    importedOrders = {
      for (final r in _db.select('SELECT source FROM imported_order'))
        r['source'] as int,
    };
  }

  void close() {
    updates.close();
    _db.dispose();
  }

  void _read() {
    allSpools = {
      for (final r in _db.select('SELECT * FROM spool ORDER BY id DESC'))
        r['id']: Spool._(r),
    };
    byUid = {for (final s in allSpools.values) s.uid: s};
    bindings = _records('binding');
    tags = _records('tag');
    bills = _records('bill');
    past = _records('past');
    archiveKeys = {
      for (final e in past.entries)
        if (e.value['sp'] is int) e.value['sp'] as int: e.key,
    };
    watching = _records('observed');
    profiles = _records('profile');
    climates = _records('climate');
    rates = _records('rate');
    spools = {
      for (final s in allSpools.values)
        if (!s.archived) s.id: s,
    };
    archived = {
      for (final s in allSpools.values)
        if (s.archived) s.id: s,
    };
    importedDryings = {
      for (final r in _db.select(
        'SELECT source FROM drying WHERE source IS NOT NULL',
      ))
        r['source'] as int,
    };
    history = _db
        .select('SELECT * FROM drying ORDER BY start DESC, id DESC')
        .map(Drying._)
        .toList();
    latest = {for (final d in history.reversed) d.spool: d};
    final summaries = {
      for (final r in _db.select('''
      SELECT p.*, COUNT(s.id) AS n, COALESCE(SUM(s.grams),0) AS grams
      FROM product p LEFT JOIN spool s ON p.code=s.code AND s.archived=0 GROUP BY p.code
    '''))
        r['code']: r,
    };
    balances = {
      for (final v in catalog.values) v.code: Balance._(v, summaries[v.code]),
    };
  }

  void _change(
    void Function() operation, {
    bool imported = false,
    bool replica = false,
  }) {
    final before = snapshot();
    _db.execute('BEGIN IMMEDIATE');
    try {
      operation();
      _ensureIds();
      // Once replenished, a completed suggestion must not return on its own.
      if (!replica) {
        _db.execute('''
        UPDATE product SET automatic=0 WHERE automatic=1 AND NOT EXISTS (
          SELECT 1 FROM spool WHERE spool.code=product.code AND archived=0
          GROUP BY spool.code HAVING SUM(grams) <= product.minimum
        )
      ''');
      }
      _journal(before);
      _db.execute('COMMIT');
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
    if (imported) _readImports();
    _read();
    updates.add(++revision);
  }

  void _product(String code, int pack) {
    if (!catalog.containsKey(code)) throw ArgumentError.value(code);
    _db.execute(
      'INSERT INTO product(code,pack) VALUES(?,?) ON CONFLICT(code) DO NOTHING',
      [code, pack],
    );
  }

  void _insert(String code, int capacity, num grams, String location) {
    _db.execute(
      'INSERT INTO spool(code,capacity,grams,location) VALUES(?,?,?,?)',
      [code, capacity, grams, location.trim()],
    );
  }

  void saveSpool(
    String code, {
    int? id,
    required int capacity,
    required num grams,
    required String location,
    required int minimum,
    int? priceGrosz,
  }) => _change(() {
    if (priceGrosz != null) {
      if (priceGrosz < 0 || priceGrosz > 10000000) throw ArgumentError('Cena');
      _put('rate', code, priceGrosz == 0 ? null : {'grosz': priceGrosz});
    }
    _product(code, capacity);
    if (id == null) {
      _insert(code, capacity, grams, location);
    } else {
      _db.execute(
        'UPDATE spool SET capacity=?, grams=?, location=? WHERE id=? AND code=?',
        [capacity, grams, location.trim(), id, code],
      );
      if (_db.updatedRows != 1) throw StateError('Brak szpuli');
    }
    _db.execute('UPDATE product SET minimum=?,pack=? WHERE code=?', [
      minimum,
      capacity,
      code,
    ]);
  });

  void removeSpool(int id) => _change(() {
    final s = allSpools[id];
    for (final d in history.where((d) => d.spool == id)) {
      _put('climate', d.uid, null);
    }
    for (final e in bindings.entries) {
      if (e.value['uid'] == s?.uid) _put('binding', e.key, null);
    }
    for (final e in tags.entries) {
      if (e.value['uid'] == s?.uid) _put('tag', e.key, null);
    }
    _db.execute('DELETE FROM spool WHERE id=?', [id]);
  });

  void dry(
    int spool, {
    int? id,
    required DateTime start,
    required int temperature,
    required int minutes,
    required String note,
    int? humidity,
    int? afterHumidity,
    int? reminderDays,
    bool saveProfile = false,
  }) => _change(() {
    if ([
          humidity,
          afterHumidity,
        ].whereType<int>().any((v) => v < 0 || v > 100) ||
        (reminderDays != null && (reminderDays < 0 || reminderDays > 3650))) {
      throw ArgumentError('Wilgotność lub termin');
    }
    final args = [
      start.millisecondsSinceEpoch,
      temperature,
      minutes,
      note.trim(),
      spool,
    ];
    if (id == null) {
      _db.execute(
        'INSERT INTO drying(start,temperature,minutes,note,spool) VALUES(?,?,?,?,?)',
        args,
      );
    } else {
      _db.execute(
        'UPDATE drying SET start=?,temperature=?,minutes=?,note=? WHERE spool=? AND id=?',
        [...args, id],
      );
      if (_db.updatedRows != 1) throw StateError('Brak wpisu');
    }
    final key = id == null
        ? _uuid.v4()
        : history.firstWhere((e) => e.id == id).uid;
    if (id == null) {
      _db.execute('UPDATE drying SET uid=? WHERE id=?', [
        key,
        _db.lastInsertRowId,
      ]);
    }
    final info = <String, dynamic>{
      'before': ?humidity,
      'after': ?afterHumidity,
      if ((reminderDays ?? 0) > 0) 'days': reminderDays,
    };
    _put('climate', key, info.isEmpty ? null : info);
    if (saveProfile) {
      _put('profile', allSpools[spool]!.code, {
        'temperature': temperature,
        'minutes': minutes,
        'days': reminderDays ?? 0,
      });
    }
  });

  void removeDrying(int id) => _change(() {
    _put('climate', history.firstWhere((e) => e.id == id).uid, null);
    _db.execute('DELETE FROM drying WHERE id=?', [id]);
  });

  List<Balance> get suggestions =>
      balances.values.where((b) => b.suggest).toList();
  List<Balance> get shopping =>
      balances.values.where((b) => b.quantity > 0).toList();

  void addSuggestions(Iterable<Balance> entries) => _change(() {
    for (final b in entries) {
      final current = balances[b.item.code]!;
      if (!current.suggest) continue;
      _db.execute('UPDATE product SET automatic=1 WHERE code=?', [b.item.code]);
    }
  });

  void setQuantity(String code, int quantity, {int? pack}) => _change(() {
    _product(code, pack ?? 1000);
    _db.execute(
      'UPDATE product SET manual=?,refills=MIN(refills,?),automatic=0,pack=COALESCE(?,pack) WHERE code=?',
      [quantity, quantity, pack, code],
    );
  });

  void receive(
    String code, {
    required int capacity,
    required String location,
  }) => _change(() {
    final quantity = balances[code]!.quantity;
    if (quantity < 1 || quantity > 1000) {
      throw StateError('Nieprawidłowa ilość');
    }
    for (var i = 0; i < quantity; i++) {
      _insert(code, capacity, capacity, location);
    }
    _db.execute(
      'UPDATE product SET manual=0,refills=0,automatic=0,pack=? WHERE code=?',
      [capacity, code],
    );
  });

  String get shoppingText => [
    'Lista zakupów',
    for (final b in shopping)
      '${b.quantity} × ${b.pack} g • ${b.item.imported ? '${b.item.brand} ' : ''}${b.item.series} ${b.item.name} (${b.item.code})${b.refills > 0 ? ' • refill × ${b.refills}' : ''}',
  ].join('\n');

  void seedDemo() {
    void add(String code, int grams, String location) => saveSpool(
      code,
      capacity: 1000,
      grams: grams,
      location: location,
      minimum: 150,
    );
    add('10101', 870, 'Szafka');
    add('10101', 80, 'AMS Lite • A1');
    add('33601', 120, 'Półka B');
    add('10900', 650, 'Półka A');
    add('10100', 95, 'AMS Lite • A2');
    add('10501', 720, 'AMS Lite • A3');
    dry(
      spools.values.first.id,
      start: DateTime.now().subtract(const Duration(days: 2)),
      temperature: 50,
      minutes: 360,
      note: 'Po otwarciu opakowania',
    );
    setQuantity('10200', 1);
    // Example receipts live only in the isolated demo database.
    _change(() {
      for (var i = 0; i < 42; i++) {
        final when = DateTime.now().subtract(
          Duration(hours: 4 + i * i * 3 + i * 8),
        );
        final s = spools[[6, 5, 3, 6, 2, 4, 5][i % 7]]!;
        final failed = i % 9 == 4;
        final grams = cleanGrams((14.3 + (i * 17) % 90) * (failed ? .35 : 1));
        _put('bill', 'demo-$i', {
          'time': when.millisecondsSinceEpoch,
          'title': 'Wydruk demonstracyjny #${i + 1}',
          'status': failed ? 'manual' : 'auto',
          'failed': failed,
          'used': {s.uid: grams},
          'materials': {s.code: grams},
          'materialCost': (grams * 8).round(),
          'powerCost': 12,
          'flush': i % 3 == 0 ? cleanGrams(grams * .14) : 0,
        });
      }
    });
  }
}
