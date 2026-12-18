import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:win32/win32.dart';

import 'inventory.dart';
import 'gcode.dart';
import 'model.dart';
import 'monitor.dart';

const alertsChannel = MethodChannel('filament/alerts');
const alertNames = {
  'color': 'Zmiana koloru',
  'low': 'Brak filamentu na wydruk',
  'done': 'Zakończenie wydruku',
  'dry': 'Przypomnienia o suszeniu',
};
typedef Alert = ({String title, String body});

// A bounded raster keeps RemoteViews small even for 50,000 tool changes.
// Its progress coordinate is the same time/layer axis used by the dashboard.
String widgetStrip(ColorTimeline plan, PrinterState p, Mapping mapping) {
  if (plan.parts.isEmpty || mapping.conflict) return '';
  const width = 400;
  var index = 0, any = false;
  final result = StringBuffer();
  for (int x = 0; x < width; x++) {
    while (index + 1 < plan.parts.length &&
        plan.parts[index + 1].start <= (x + .5) / width) {
      index++;
    }
    final part = plan.parts[index], slot = mapping.slots[part.tool];
    final c = [
      if (slot != null) p.slot(slot).color,
      mapping.colors[part.tool],
      part.color,
    ].map(hex).firstWhere((s) => s.isNotEmpty, orElse: () => '');
    if (c.isNotEmpty) any = true;
    result.write(c.isEmpty ? '516065' : c);
  }
  return any ? result.toString() : '';
}

/// A local, opt-in policy. No printer credentials, task IDs or device tokens
/// are needed by the home screen or shared with the other installation.
class AlertTracker {
  String? activeJob;
  int? lastSlot;
  String? previousWidget;

  List<Alert> collect(Monitor m, Inventory db, DateTime now) {
    final alerts = <Alert>[];
    if (m.demo) return alerts;
    final settings = db.local('alerts') ?? {};
    final seen = db.local('delivered') ?? {};
    void add(String kind, String event, String message) {
      if (settings[kind] != true) return;
      final key = fingerprint('$kind/$event');
      if (seen.containsKey(key)) return;
      seen[key] = true;
      alerts.add((title: alertNames[kind]!, body: message));
    }

    for (final d in db.latest.values) {
      final due = db.reminder(d);
      if (due != null && !due.isAfter(now)) {
        final s = db.spools[d.spool]!;
        add(
          'dry',
          '${d.uid}/${due.millisecondsSinceEpoch}',
          'Sprawdź szpulę #${s.id} • ${db.catalog[s.code]!.name}.',
        );
      }
    }
    final printer = m.selected?.serial, p = m.live;
    if (printer == null) {
      activeJob = null;
      lastSlot = null;
    } else if (m.fresh) {
      if (p.printing) {
        final key = printKey(printer, p.marker);
        if (key != activeJob) {
          activeJob = key;
          lastSlot = null;
        }
        final t = m.timeline;
        final mapping = Mapping(p, m.job);
        final current = t?.current(p, mapping);
        final slot = p.active;
        if (slot != null && label(slot) != '—') {
          if (lastSlot != null && slot != lastSlot && p.state == 'RUNNING') {
            add(
              'color',
              '$key/change/${current ?? p.layer}/$slot',
              'Teraz drukuje ${label(slot)}.',
            );
          }
          lastSlot = slot;
        }
        final next = t?.nextSwitch(p, mapping);
        if (t != null && next != null) {
          final eta = t.eta(p, next);
          final tool = t.parts[next].tool;
          final target = mapping.slots[tool];
          if (eta != null && eta <= 5) {
            add(
              'color',
              '$key/next/$next',
              '${target == null ? 'T$tool' : label(target)} • ${eta == 0 ? 'za mniej niż minutę' : 'za ok. $eta min'}.',
            );
          }
        }
        final grams = <String, num>{};
        for (final d in db.forecast(printer, p, m.job, t)) {
          if (d.spool == null || d.grams == null || d.warning.isNotEmpty) {
            continue;
          }
          final uid = d.spool!.uid;
          grams[uid] = (grams[uid] ?? 0) + d.grams!;
        }
        for (final e in grams.entries) {
          final s = db.byUid[e.key]!;
          if (e.value > s.grams) {
            add(
              'low',
              '$key/${s.uid}',
              'Szpula #${s.id} • ${db.catalog[s.code]!.name}. Zabraknie ok. ${cleanGrams(e.value - s.grams)} g.',
            );
          }
        }
      } else if (activeJob != null &&
          (p.state == 'FINISH' || p.state == 'FAILED')) {
        add(
          'done',
          activeJob!,
          p.state == 'FINISH'
              ? 'Wydruk zakończony.'
              : 'Wydruk przerwany. Sprawdź drukarkę.',
        );
        activeJob = null;
        lastSlot = null;
      }
    }
    if (alerts.isNotEmpty) {
      while (seen.length > 256) {
        seen.remove(seen.keys.first);
      }
      db.remember('delivered', seen);
    }
    return alerts;
  }

  Map<String, String> snapshot(Monitor m, Inventory db) {
    final p = m.live, t = m.timeline, printer = m.selected?.serial;
    if (printer == null || m.demo) return const {};
    final result = {
      'status': m.fresh ? p.status : 'Brak bieżących danych',
      'progress': m.fresh ? p.percent?.toString() ?? '' : '',
      'time': m.last?.millisecondsSinceEpoch.toString() ?? '',
      'eta': m.fresh ? duration(p.remaining) : '—',
      'active': p.printing ? '1' : '0',
      'background': db.local('alerts')?['background'] == true ? '1' : '0',
    };
    if (!p.printing || !m.fresh) return result;
    final mapping = Mapping(p, m.job);
    if (p.layer != null) result['layer'] = '${p.layer} / ${p.total ?? '—'}';
    if (p.state == 'RUNNING' &&
        p.remaining != null &&
        p.remaining! >= 0 &&
        m.last != null) {
      final finish = m.last!.add(Duration(minutes: p.remaining!));
      result['finish'] =
          '${finish.hour.toString().padLeft(2, '0')}:${finish.minute.toString().padLeft(2, '0')}';
    }
    if (t != null && t.parts.isNotEmpty) {
      result['strip'] = widgetStrip(t, p, mapping);
      if (t.timed ? p.percent != null : p.layer != null) {
        final pos = t.timed
            ? t.position(p)
            : t
                  .position(p)
                  .clamp(t.parts[t.current(p, mapping)].start.clamp(0, 1), 1);
        result['position'] = (pos.clamp(0, 1) * 1000).round().toString();
      }
    }
    final next = t?.nextSwitch(p, mapping);
    if (t != null && next != null) {
      final tool = t.parts[next].tool, slot = mapping.slots[tool];
      final eta = t.eta(p, next);
      result['next'] =
          '${slot == null ? 'T$tool' : label(slot)} • ${eta == null
              ? 'warstwa ${t.parts[next].layer}'
              : eta == 0
              ? 'za mniej niż minutę'
              : 'za ok. $eta min'}';
    } else if (t != null && !mapping.conflict) {
      result['next'] = 'Bez kolejnych zmian';
    }
    final r = db.activeSpool(printer, p, m.job, t);
    result['spool'] = label(p.active);
    if (r != null && db.slotWarning(printer, p.slot(p.active!)).isEmpty) {
      final s = r.spool;
      result['spool'] =
          '${label(p.active)} • #${s.id} ${db.catalog[s.code]!.name}';
      String grams(num n) => '${n.toStringAsFixed(1).replaceAll('.', ',')} g';
      result['mass'] = r.now == null
          ? 'Magazyn • ${grams(s.grams)}'
          : 'Teraz ≈ ${grams(r.now!)}';
      if (r.after case final num after) {
        result['after'] =
            '${after < 0 ? 'Zabraknie' : 'Po druku'} ≈ ${grams(after.abs())}';
      }
    }
    return result;
  }

  Future<void> update(Monitor m, Inventory db) async {
    if (m.demo) return;
    final messages = collect(m, db, DateTime.now());
    if (Platform.isAndroid) {
      final data = snapshot(m, db);
      // A raw timestamp alone should not rebuild a widget on every MQTT frame.
      final key = {
        ...data,
        'time': (int.tryParse(data['time'] ?? '') ?? 0) ~/ 60000,
      }.toString();
      if (previousWidget != key) {
        try {
          await alertsChannel.invokeMethod<void>('widget', data);
          previousWidget = key;
        } on PlatformException {
          previousWidget = null;
        }
      }
    }
    for (final a in messages) {
      try {
        if (Platform.isAndroid) {
          await alertsChannel.invokeMethod<void>('notify', {
            'title': a.title,
            'body': a.body,
          });
        } else if (Platform.isWindows) {
          _windowsAlert(a);
        }
      } on PlatformException {
        /* A revoked permission must not interrupt telemetry. */
      }
    }
  }
}

Timer? _hideIcon;
void _windowsAlert(Alert alert) => using((arena) {
  final window = FindWindow(null, arena.pcwstr('Filament')).value;
  final data = arena<NOTIFYICONDATA>();
  data.ref
    ..cbSize = sizeOf<NOTIFYICONDATA>()
    ..hWnd = window
    ..uID = 13
    ..uFlags = NIF_ICON | NIF_TIP
    ..hIcon = LoadIcon(null, IDI_APPLICATION).value
    ..szTip = 'Filament';
  Shell_NotifyIcon(NIM_ADD, data);
  data.ref
    ..uFlags = NIF_INFO
    ..dwInfoFlags = NIIF_INFO
    ..szInfoTitle = alert.title
    ..szInfo = String.fromCharCodes(alert.body.runes.take(120));
  Shell_NotifyIcon(NIM_MODIFY, data);
  _hideIcon?.cancel();
  _hideIcon = Timer(
    const Duration(seconds: 30),
    () => using((arena) {
      final d = arena<NOTIFYICONDATA>();
      d.ref
        ..cbSize = sizeOf<NOTIFYICONDATA>()
        ..hWnd = window
        ..uID = 13;
      Shell_NotifyIcon(NIM_DELETE, d);
    }),
  );
});
