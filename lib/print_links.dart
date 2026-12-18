part of 'inventory.dart';

// Historical allocations are separate from "bill". They describe which
// physical rolls were used, never a request to change today's balance.
typedef _LogLine = ({int id, int spool, num grams, String time});

int? _sourceId(dynamic v) {
  final n = number(v);
  return n != null && n > 0 && n <= 2147483647 ? n : null;
}

num? _mass(dynamic v) {
  final g = _number(v);
  return g != null && g >= 0 && g <= 100000 ? cleanGrams(g) : null;
}

class _PrintDraft {
  final int id;
  final Json info;
  final Map<int, num> amounts;
  final List<int> logs;
  final String? task;
  _PrintDraft(this.id, this.info, this.amounts, this.logs, this.task);
}

Map<int, _PrintDraft> _readPrints(Json root, List<ArchiveRow> archive) {
  final logs = <int, List<_LogLine>>{};
  final accepted = {
    for (final a in archive)
      if (a.kind == 'spool_usage_logs') a.id,
  };
  final prints = {
    for (final a in archive)
      if (a.kind == 'prints') a.id: a,
  };
  for (final l in rows(root['spool_usage_logs'])) {
    final logId = _sourceId(l['id']);
    if (logId == null || !accepted.remove(logId)) continue;
    final print = _sourceId(l['print_id']);
    final spool = _sourceId(l['spool_id']);
    final mass = _mass(l['grams_used']);
    if (print == null || spool == null || mass == null || mass <= 0) continue;
    (logs[print] ??= []).add((
      id: logId,
      spool: spool,
      grams: mass,
      time: _text(l['event_time'] ?? l['created_at']),
    ));
  }
  final single =
      rows(root['printers']).length <= 1 &&
      rows(root['printers_list']).length <= 1;
  final serial = single ? _text(obj(root['printer'])['serial_number'], 64) : '';
  final drafts = <int, _PrintDraft>{};
  for (final p in rows(root['prints'])) {
    final pid = _sourceId(p['id']);
    if (pid == null || drafts.containsKey(pid) || !prints.containsKey(pid)) {
      continue;
    }
    final total = _mass(p['filament_grams']);
    final lines = logs[pid] ?? [];
    final slots = <int, num>{};
    final zeroSpools = <int>{};
    bool incomplete = false;
    void add(Map<int, num> dst, int spool, num g) {
      dst[spool] = cleanGrams((dst[spool] ?? 0) + g);
    }

    for (final slot in rows(p['slot_breakdown'])) {
      final g = _mass(slot['grams']);
      final sid = _sourceId(slot['spool_id']);
      if (g == 0) {
        if (sid != null) zeroSpools.add(sid);
        continue;
      }
      if (sid == null || g == null) {
        incomplete = true;
      } else {
        add(slots, sid, g);
      }
    }
    final used = <int, num>{};
    String? warning;
    for (final line in lines) {
      add(used, line.spool, line.grams);
    }
    // A precise log and a rounded mirror can describe one charge. Require
    // corroboration from BOTH the print total and the per-slot breakdown.
    // Two genuine partial extrusions on the same spool must still add up.
    if (lines.length == 2 &&
        used.length == 1 &&
        slots.length == 1 &&
        lines.first.time.isNotEmpty &&
        lines.first.time == lines.last.time &&
        total != null &&
        slots[lines.first.spool] == total &&
        lines.any((e) => e.grams == total) &&
        lines.every((e) => (e.grams - total).abs() <= .050001)) {
      used[lines.first.spool] = total;
      warning =
          'Możliwy duplikat. Przyjęto masę potwierdzoną przez wydruk i slot.';
    } else if (used.isEmpty) {
      if (!incomplete &&
          slots.isNotEmpty &&
          (p['grams_deducted'] == null || _yes(p['grams_deducted'])) &&
          ![
            'printing',
            'running',
            'pending',
          ].contains(_text(p['status']).toLowerCase()) &&
          (total == null ||
              (total - slots.values.fold<num>(0, (n, g) => n + g)).abs() <=
                  .1)) {
        used.addAll(slots);
      } else if (slots.isNotEmpty || incomplete) {
        warning = 'Brak pewnego podziału zużycia na szpule.';
      }
    } else if (slots.isNotEmpty &&
        (slots.length != used.length ||
            slots.entries.any(
              (e) => used[e.key] == null || (used[e.key]! - e.value).abs() > .1,
            ))) {
      warning = 'Dziennik zużycia i sloty różnią się. Sprawdź zapis dziennika.';
    } else if (total != null &&
        (total - used.values.fold<num>(0, (n, g) => n + g)).abs() > .1) {
      warning = 'Masa z dziennika różni się od masy wydruku. Sprawdź zużycie.';
    }
    final cloud = str(p['cloud_task_id']);
    final task = serial.isNotEmpty && RegExp(r'^[1-9]\d{0,29}$').hasMatch(cloud)
        ? printKey(serial, cloud)
        : null;
    final when = lines.isNotEmpty && DateTime.tryParse(lines.first.time) != null
        ? lines.first.time
        : _text(p['completed_at']);
    final start = _text(p['started_at']);
    drafts[pid] = _PrintDraft(
      pid,
      {
        'sp': pid,
        if (zeroSpools.isNotEmpty && used.isEmpty)
          'zeroSlots': zeroSpools.toList(),
        'title': prints[pid]!.title,
        'date': start,
        'event': when.isEmpty ? start : when,
        'total': ?total,
        'result': _text(p['status'], 32),
        'material': _text(p['filament_type'], 60),
        'color': hex(p['filament_color']),
        'warning': ?warning,
        'origin': lines.isNotEmpty
            ? 'log'
            : used.isEmpty
            ? 'none'
            : 'slot',
      },
      used,
      [for (final e in lines) e.id],
      task,
    );
  }
  return drafts;
}

class _ReadyPrint {
  final String key;
  final _PrintDraft draft;
  final bool previous;
  final bool missing;
  _ReadyPrint(this.key, this.draft, this.previous, this.missing);
}

extension PastPrints on Inventory {
  String? pastKey(Job job) => job.key.isEmpty || job.serial.isEmpty
      ? null
      : printKey(job.serial, job.key);

  Json? pastFor(int printId) => past[archiveKeys[printId]];

  Json historicalJob(Job job) => {
    'title': job.title,
    'date': job.start?.toUtc().toIso8601String() ?? '',
    'event': (job.end ?? job.start)?.toUtc().toIso8601String() ?? '',
    'total': ?_mass(job.grams),
    'result': job.status == 3 ? 'failed' : 'completed',
    'origin': 'none',
  };

  void correctPast(
    String key,
    Map<String, num> used, {
    Job? job,
    required String expected,
  }) {
    if (sequence != expected || bills.containsKey(key)) {
      throw StateError('Odśwież historię');
    }
    final original =
        past[key] ??
        (job != null && job.done && key == pastKey(job)
            ? historicalJob(job)
            : null);
    if (original == null) throw StateError('Nieznany wydruk');
    for (final e in used.entries) {
      if (!byUid.containsKey(e.key) ||
          _mass(e.value) == null ||
          cleanGrams(e.value) <= 0) {
        throw ArgumentError('Sprawdź szpulę i masę');
      }
    }
    _change(() {
      _put('past', key, {
        ...original,
        'manual': true,
        'used': {for (final e in used.entries) e.key: cleanGrams(e.value)},
      });
    });
  }

  String spoolLabel(String uid) {
    final roll = byUid[uid];
    if (roll == null) return 'Usunięta szpula';
    final variant = catalog[roll.code]!;
    return '#${roll.id} ${variant.series} ${variant.name}${roll.source == null ? '' : ' • SP #${roll.source}'}${roll.archived ? ' • archiwalna' : ''}';
  }
}
