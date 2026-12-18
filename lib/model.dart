import 'dart:convert';

typedef Json = Map<String, dynamic>;
Json obj(dynamic value) => value is Json ? value : {};
List<Json> rows(dynamic a) => a is List ? a.whereType<Json>().toList() : [];
int? number(dynamic v) => int.tryParse('$v');
String str(dynamic v) => v?.toString().trim() ?? '';
String id(dynamic v) => ['', '0', '-1'].contains(str(v)) ? '' : str(v);
String hex(dynamic v) {
  final s = str(v).replaceFirst('#', '').toUpperCase();
  return RegExp(r'^[\dA-F]{6}([\dA-F]{2})?$').hasMatch(s)
      ? s.substring(0, 6)
      : '';
}

String duration(int? minutes) {
  if (minutes == null || minutes < 0) return '—';
  if (minutes < 60) return '$minutes min';
  return '${minutes ~/ 60} h ${minutes % 60} min';
}

String label(int? slot) => slot != null && slot >= 0 && slot < 4
    ? 'A${slot + 1}'
    : slot == 254
    ? 'Zewn.'
    : '—';

class Printer {
  final String serial, name, model;
  final bool online;
  Printer(this.serial, this.name, this.model, this.online);
  factory Printer.from(Json j) => Printer(
    str(j['dev_id']),
    str(j['name']),
    str(j['dev_product_name'] ?? j['dev_model_name']),
    j['online'] == true,
  );
  Json toJson() => {
    'dev_id': serial,
    'name': name,
    'dev_product_name': model,
    'online': online,
  };
}

class Slot {
  final int index;
  final String color, material;
  final int? remain;
  final String tag;
  const Slot(
    this.index, [
    this.color = '',
    this.material = '',
    this.remain,
    this.tag = '',
  ]);
  Slot merge(Json j) {
    final r = number(j['remain']);
    final changed = j.containsKey('tray_type') && j['tray_type'] != material;
    return Slot(
      index,
      j.containsKey('tray_color')
          ? hex(j['tray_color'])
          : changed
          ? ''
          : color,
      str(j['tray_type'] ?? material),
      j.containsKey('remain')
          ? (r != null && r >= 0 && r <= 100 ? r : null)
          : changed
          ? null
          : remain,
      j.containsKey('tag_uid') || j.containsKey('tray_uuid')
          ? [str(j['tag_uid']), str(j['tray_uuid'])].firstWhere(
              (s) => s.isNotEmpty && !RegExp(r'^0+$').hasMatch(s),
              orElse: () => '',
            )
          : changed
          ? ''
          : tag,
    );
  }
}

class Job {
  final Json data;
  Job(this.data);
  String get key => id(data['id']);
  String get serial => str(data['deviceId']);
  int? get plate => number(data['plateIndex']);
  String get title =>
      str(data['title']).isEmpty ? 'Wydruk' : str(data['title']);
  String get cover => str(data['cover']);
  DateTime? get start => DateTime.tryParse(str(data['startTime']))?.toLocal();
  DateTime? get end => DateTime.tryParse(str(data['endTime']))?.toLocal();
  int? get minutes => start != null && end != null && end!.isAfter(start!)
      ? end!.difference(start!).inMinutes
      : null;
  double? get grams => double.tryParse(str(data['weight']));
  int? get status => number(data['status']);
  bool get done => status == 2 || status == 3;
  String get result => switch (status) {
    2 => 'Ukończono',
    3 => 'Przerwano',
    1 || 4 => 'W toku',
    _ => 'Nieznany',
  };
  String get saved => jsonEncode({
    for (final k in [
      'id',
      'deviceId',
      'title',
      'startTime',
      'endTime',
      'weight',
      'status',
      'plateIndex',
      'profileId',
      'modelId',
    ])
      k: data[k],
    if (cover.startsWith('https://') && !cover.contains('?')) 'cover': cover,
  });
}

class PrinterState {
  final Json fields = {};
  final slots = List.generate(4, Slot.new);
  Slot external = const Slot(254);
  Slot slot(int i) => i == 254 ? external : slots[i];
  int? active, target;
  String get state => str(fields['gcode_state']);
  bool get printing =>
      ['RUNNING', 'PREPARE', 'PAUSE', 'SLICING', 'INIT'].contains(state);
  String get status => switch (state) {
    'RUNNING' => 'Drukowanie',
    'PAUSE' => 'Wstrzymano',
    'PREPARE' || 'SLICING' || 'INIT' => 'Przygotowanie',
    'FINISH' => 'Ukończono',
    'FAILED' => 'Błąd wydruku',
    'IDLE' => 'Gotowa',
    _ => 'Oczekiwanie',
  };
  Set<String> get ids =>
      {id(fields['subtask_id']), id(fields['task_id'])}..remove('');
  String get title => str(fields['subtask_name'] ?? fields['gcode_file']);
  String get marker => ids.isNotEmpty
      ? ids.join('/')
      : '${str(fields['gcode_start_time'])}/$title';
  int? get layer => number(fields['layer_num']);
  int? get total => number(fields['total_layer_num']);
  int? get remaining => number(fields['mc_remaining_time']);
  int? get percent => number(fields['mc_percent'])?.clamp(0, 100);
  int? get plate {
    final raw = number(fields['plate_idx'] ?? fields['plate_id']);
    final match = RegExp(
      r'plate_(\d+)\.gcode',
      caseSensitive: false,
    ).firstMatch('${fields['param']} ${fields['gcode_file']}');
    return number(match?.group(1)) ?? (raw != null && raw > 0 ? raw : null);
  }

  String get error {
    final code = number(fields['print_error']) ?? 0;
    if (code != 0) {
      return 'Błąd drukarki • ${code.toRadixString(16).padLeft(8, '0').toUpperCase()}';
    }
    final hms = rows(fields['hms']);
    return hms.isEmpty
        ? ''
        : 'HMS • ${hms.map((e) => '${e['attr']}/${e['code']}').join(', ')}';
  }

  void update(Json p) {
    final next = str(p['gcode_state']);
    // project_file may arrive before the first push_status of a cloud print.
    final project = p['command'] == 'project_file' && str(p['url']).isNotEmpty;
    final changed = ['task_id', 'subtask_id', 'gcode_start_time'].any(
      (k) =>
          id(p[k]).isNotEmpty &&
          id(fields[k]).isNotEmpty &&
          id(p[k]) != id(fields[k]),
    );
    if (changed ||
        project ||
        (!printing &&
            ['PREPARE', 'RUNNING', 'PAUSE'].contains(next) &&
            state.isNotEmpty)) {
      // Do not attribute the previous print's last slot to a new task.
      active = target = null;
      fields.removeWhere(
        (k, v) => ![
          'gcode_state',
          'nozzle_temper',
          'bed_temper',
          'nozzle_target_temper',
          'bed_target_temper',
        ].contains(k),
      );
    }
    if (project && !p.containsKey('gcode_state')) {
      fields['gcode_state'] = 'PREPARE';
    }
    fields.addAll({...p}..remove('ams'));
    if (p.containsKey('vt_tray')) external = external.merge(obj(p['vt_tray']));
    final ams = obj(p['ams']);
    if (ams.containsKey('tray_now')) active = number(ams['tray_now']);
    if (ams.containsKey('tray_tar')) target = number(ams['tray_tar']);
    for (final unit in rows(ams['ams'])) {
      if ((number(unit['id']) ?? 0) != 0) continue;
      for (final tray in rows(unit['tray'])) {
        final n = number(tray['id']);
        if (n == null || n < 0 || n > 3) continue;
        slots[n] = tray.length == 1 ? Slot(n) : slots[n].merge(tray);
      }
    }
    final mask = int.tryParse(str(ams['tray_exist_bits']), radix: 16);
    if (mask != null) {
      for (int i = 0; i < 4; i++) {
        if ((mask & (1 << i)) == 0) slots[i] = Slot(i);
      }
    }
  }

  Job? match(String serial, List<Job> jobs) {
    if (!printing || ids.isEmpty) return null;
    for (final key in ids) {
      for (final job in jobs) {
        if (job.serial == serial &&
            job.key == key &&
            (plate == null || job.plate == null || job.plate == plate)) {
          return job;
        }
      }
    }
    return null;
  }
}

class Mapping {
  final Map<int, int> slots = {};
  final Map<int, String> colors = {};
  bool conflict = false;
  Mapping(PrinterState p, Job? job) {
    final m = p.fields['ams_mapping'];
    if (m is List) {
      for (var i = 0; i < m.length; i++) {
        final n = number(m[i]);
        if (n != null && ((n >= 0 && n < 4) || n == 254)) slots[i] = n;
      }
    }
    final details = rows(job?.data['amsDetailMapping']);
    for (var i = 0; i < details.length; i++) {
      final d = details[i];
      final t = number(d['filamentIndex']) ?? i;
      final n = number(d['slotId'] ?? d['ams']);
      if (n != null && ((n >= 0 && n < 4) || n == 254)) {
        if (slots[t] != null && slots[t] != n) conflict = true;
        slots.putIfAbsent(t, () => n);
      }
      colors[t] = hex(d['targetColor'] ?? d['sourceColor']);
    }
  }
}

class Summary {
  int count = 0, success = 0, minutes = 0, timed = 0, weighed = 0;
  double grams = 0;
  void add(Job job) {
    if (!job.done) return;
    count++;
    if (job.status == 2) success++;
    if (job.minutes != null) {
      minutes += job.minutes!;
      timed++;
    }
    if (job.grams != null && job.grams! >= 0) {
      grams += job.grams!;
      weighed++;
    }
  }

  String get ratio => count == 0 ? '—' : '${(success * 100 / count).round()}%';
}
