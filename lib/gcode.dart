import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:archive/archive_io.dart';
import 'model.dart';
import 'package:xml/xml.dart';

class Segment {
  final int tool, layer;
  final double start;
  final String color;
  // Lengths are relative weights for dividing a tool's planned grams.
  // Samples use the same print progress as the colour bar.
  final double feed;
  final List<(double, double)> samples;
  Segment(
    this.tool,
    this.layer,
    this.start,
    this.color, [
    this.feed = 0,
    this.samples = const [],
  ]);
  Json toJson() => {
    't': tool,
    'l': layer,
    's': start,
    'c': color,
    if (feed > 0) 'e': feed,
    if (samples.isNotEmpty)
      'm': [
        for (final m in samples) [m.$1, m.$2],
      ],
  };
  factory Segment.from(Json j) => Segment(
    j['t'],
    j['l'],
    (j['s'] as num).toDouble(),
    j['c'],
    (j['e'] as num?)?.toDouble() ?? 0,
    [
      for (final m in j['m'] as List? ?? const [])
        ((m[0] as num).toDouble(), (m[1] as num).toDouble()),
    ],
  );

  double feedAt(double position, double end) {
    var from = start, amount = 0.0;
    for (final (at, length) in samples) {
      if (at <= from || at >= end) continue;
      if (position <= at) {
        return amount + (length - amount) * (position - from) / (at - from);
      }
      from = at;
      amount = length;
    }
    return amount + (feed - amount) * (position - from) / (end - from);
  }
}

class ColorTimeline {
  final List<Segment> parts;
  final bool timed;
  final int layers;
  final int? reportedChanges;
  final Map<int, double> weights;
  // Part of the sliced mass, never an additional debit.
  final double? flushGrams;
  ColorTimeline(
    this.parts,
    this.timed,
    this.layers, [
    this.reportedChanges,
    this.weights = const {},
    this.flushGrams,
  ]);
  String save() => jsonEncode({
    'parts': parts,
    'timed': timed,
    'layers': layers,
    'changes': reportedChanges,
    'flush': ?flushGrams,
    'weights': {for (final e in weights.entries) '${e.key}': e.value},
  });
  factory ColorTimeline.read(String s) {
    final j = obj(jsonDecode(s));
    return ColorTimeline(
      rows(j['parts']).map(Segment.from).toList(),
      j['timed'],
      j['layers'],
      j['changes'],
      {
        for (final e in obj(j['weights']).entries)
          int.parse(e.key): (e.value as num).toDouble(),
      },
      (j['flush'] as num?)?.toDouble(),
    );
  }
  double position(PrinterState p) => timed && p.percent != null
      ? p.percent! / 100
      : ((p.layer ?? 1) - 1).clamp(0, layers) / layers;
  int current(PrinterState p, Mapping map) {
    final layer = p.layer;
    final pos = position(p);
    int current = 0;
    for (int i = 1; i < parts.length; i++) {
      final item = parts[i];
      if (layer != null && layer > 0) {
        if (item.layer > layer) break;
        if (item.layer < layer) {
          current = i;
          continue;
        }
      }
      if (item.start <= pos) current = i;
    }
    if (layer != null &&
        p.active != null &&
        map.slots[parts[current].tool] != p.active) {
      double best = double.infinity;
      for (int i = 0; i < parts.length; i++) {
        if (parts[i].layer > layer) break;
        if (i + 1 < parts.length && parts[i + 1].layer < layer) continue;
        final delta = (parts[i].start - pos).abs();
        if (map.slots[parts[i].tool] == p.active && delta < best) {
          best = delta;
          current = i;
        }
      }
    }
    return current;
  }

  /// Cumulative consumption by tool. A colour can leave the nozzle and
  /// return several times, so overall progress is not its consumed fraction.
  Map<int, double>? usedFractions(PrinterState p, Mapping map) {
    if (parts.isEmpty || map.conflict) return null;
    if (!timed && (layers <= 1 || (p.layer ?? 0) < 1)) {
      // A single colour can still be estimated from the printer's percentage.
      if (parts.length == 1 && p.percent != null) {
        return {parts.single.tool: p.percent! / 100};
      }
      return null;
    }
    if (timed && p.percent == null) return null;
    final at = current(p, map);
    final pos = position(p).clamp(0.0, 1.0);
    final totals = <int, double>{}, used = <int, double>{};
    final spans = <int, double>{}, elapsed = <int, double>{};
    for (int i = 0; i < parts.length; i++) {
      final part = parts[i], t = part.tool;
      final end = i + 1 < parts.length ? parts[i + 1].start : 1.0;
      final span = max(0.0, end - part.start);
      final completed = i < at || pos >= 1;
      final here = i == at && span > 0;
      final point = here ? pos.clamp(part.start, end) : part.start;
      totals[t] = (totals[t] ?? 0) + part.feed;
      used[t] =
          (used[t] ?? 0) +
          (completed
              ? part.feed
              : here
              ? part.feedAt(point, end)
              : 0.0);
      // Older cached files and some slicers have no readable E moves.
      spans[t] = (spans[t] ?? 0) + span;
      elapsed[t] = (elapsed[t] ?? 0) + (completed ? span : point - part.start);
    }
    return {
      for (final t in totals.keys)
        if (totals[t]! > 0)
          t: (used[t]! / totals[t]!).clamp(0.0, 1.0)
        else if (spans[t]! > 0)
          t: (elapsed[t]! / spans[t]!).clamp(0.0, 1.0),
    };
  }

  int? nextSwitch(PrinterState p, Mapping map) {
    if (parts.isEmpty || map.conflict) return null;
    final at = current(p, map);
    final slot = map.slots[parts[at].tool];
    for (int i = at + 1; i < parts.length; i++) {
      if (slot == null || map.slots[parts[i].tool] != slot) return i;
    }
    return null;
  }

  int? eta(PrinterState p, int next) {
    if (!timed ||
        p.state != 'RUNNING' ||
        p.percent == null ||
        p.remaining == null ||
        p.remaining! <= 0 ||
        next >= parts.length) {
      return null;
    }
    final pos = position(p);
    if (pos >= 1 || parts[next].start < pos) return null;
    return ((parts[next].start - pos) / (1 - pos) * p.remaining!).ceil();
  }
}

// Stream the extrusion axis without retaining individual G-code moves.
// Retraction and its recovery do not consume new filament.
class _Extrusion {
  static final _move = RegExp(r'^G(?:0?[0123]|92)\s');
  static final _axis = RegExp(r'\sE([-+]?(?:\d+(?:\.\d*)?|\.\d+))');
  bool relative = false;
  double last = 0, retracted = 0, feed = 0;
  final samples = <(double, double)>[];
  void read(String line) {
    if (line == 'M83' || line.startsWith('M83 ')) {
      relative = true;
    } else if (line == 'M82' || line.startsWith('M82 ')) {
      relative = false;
    } else if (line.startsWith('G') &&
        line.contains('E') &&
        _move.hasMatch(line)) {
      final m = _axis.firstMatch(line);
      final comment = line.indexOf(';');
      if (m == null || (comment >= 0 && comment < m.start)) return;
      final e = double.tryParse(m[1]!);
      if (e == null || !e.isFinite || e.abs() > 1e9) return;
      if (line.startsWith('G92')) {
        last = e;
        return;
      }
      final step = relative ? e : e - last;
      last = relative ? last + e : e;
      if (step <= retracted) {
        retracted -= step;
      } else {
        feed += step - retracted;
        retracted = 0;
      }
    }
  }
}

class GCodeAnalyzer {
  static final _layer = RegExp(
    r'^;\s*layer num/total_layer_count\s*:\s*(\d+)/(\d+)',
    caseSensitive: false,
  );
  static final _tool = RegExp(r'^T(\d+)(?:\s|;|$)');
  static final _ams = RegExp(r'^M62([01])\s+S(\d+)A?(?:\s|;|$)');
  static final _params = RegExp(r'\b([LPRE])(\d+)');
  static final _color = RegExp(
    r'^;\s*filament_colou?r\s*=\s*(.+)',
    caseSensitive: false,
  );
  static final _grams = RegExp(
    r'^;\s*(?:total filament weight|filament used)\s*\[g\]\s*[:=]\s*(.+)',
    caseSensitive: false,
  );
  static final _flushMarker = RegExp(
    r'^;\s*(?:flush|purge)[ _](start|end)\b',
    caseSensitive: false,
  );
  static final _flushMass = RegExp(
    r'^;\s*(?:filament used for flushing|flushed filament|flush(?:ed)? (?:weight|mass)|filament flush)\s*\[g\]\s*[:=]\s*(.+)',
    caseSensitive: false,
  );
  static final _property = RegExp(
    r'^;\s*filament_(density|diameter)\s*=\s*(.+)',
    caseSensitive: false,
  );

  static Future<ColorTimeline> parse(
    Stream<String> lines, {
    Map<int, double>? plateGrams,
  }) async {
    List<double>? grams;
    final properties = <String, List<double>>{};
    final flushed = <int, double>{};
    bool flushing = false, malformed = false;
    double? reportedFlush;
    int markedSwitches = 0, lastFlushIndex = -1;
    List<double> values(String s) => s
        .split(RegExp('[,;]'))
        .map((v) => double.tryParse(v.trim()) ?? double.nan)
        .toList();
    bool inconsistent = false;
    final changes = <(int, int, int, _Extrusion)>[];
    var axis = _Extrusion();
    final anchors = <(int, double)>[(0, 0)];
    final colors = <int, String>{};
    int line = 0, layer = 1, total = 1;
    int? pending, firstTime, reported;
    double? progress;
    void change(int t) {
      if (t < 0 || t >= 254 || changes.isNotEmpty && changes.last.$1 == t) {
        return;
      }
      if (changes.length >= 50000) throw const FormatException('Za dużo zmian');
      axis = _Extrusion()
        ..relative = axis.relative
        ..last = axis.last;
      changes.add((t, layer, line, axis));
    }

    await for (final raw in lines) {
      line++;
      final s = raw.trimLeft();
      if (s.startsWith(';')) {
        final marker = _flushMarker.firstMatch(s);
        if (marker != null) {
          final start = marker[1]!.toLowerCase() == 'start';
          if (start == flushing) malformed = true;
          flushing = start;
        }
        final mass = _flushMass.firstMatch(s);
        if (mass != null) {
          final items = values(mass[1]!);
          if (items.every((e) => e.isFinite && e >= 0)) {
            final total = items.reduce((a, b) => a + b);
            if (reportedFlush != null && (total - reportedFlush).abs() > .01) {
              malformed = true;
            }
            reportedFlush = total;
          } else {
            malformed = true;
          }
        }
        final prop = _property.firstMatch(s);
        if (prop != null) properties[prop[1]!.toLowerCase()] = values(prop[2]!);
        final weight = _grams.firstMatch(s);
        if (weight != null) {
          final next = weight[1]!
              .split(RegExp('[,;]'))
              .map((v) => double.tryParse(v.trim()) ?? double.nan)
              .toList();
          if (grams != null && grams.join(',') != next.join(',')) {
            inconsistent = true;
          }
          grams = next;
        }
        final l = _layer.firstMatch(s);
        if (l != null) {
          layer = max(1, int.parse(l[1]!));
          total = max(total, int.parse(l[2]!));
        }
        final c = _color.firstMatch(s);
        if (c != null) {
          final list = c[1]!.split(RegExp('[;,]'));
          for (int i = 0; i < list.length; i++) {
            colors[i] = hex(list[i]);
          }
        }
        continue;
      }
      final lastFeed = axis.feed;
      axis.read(s);
      // Startup priming, a prime tower and normal object moves are excluded.
      if (flushing && changes.length > 1 && axis.feed > lastFeed) {
        final tool = changes.last.$1;
        flushed[tool] = (flushed[tool] ?? 0) + axis.feed - lastFeed;
        if (lastFlushIndex != changes.length) {
          markedSwitches++;
          lastFlushIndex = changes.length;
        }
      }
      if (s.startsWith('M73 ')) {
        final args = {
          for (final m in _params.allMatches(s.split(';').first))
            m[1]: int.parse(m[2]!),
        };
        if (args['L'] != null) {
          layer = max(1, args['L']!);
          total = max(layer, total);
        }
        if (args['E'] != null) reported = max(reported ?? 0, args['E']!);
        final r = args['R'];
        if (r != null && r > 0) firstTime ??= r;
        final pc = args['P'];
        if (pc != null && pc <= 100) {
          progress = pc / 100;
        } else if (firstTime != null && r != null) {
          progress = 1 - r / firstTime;
        } else {
          continue;
        }
        if (progress > anchors.last.$2 && progress <= 1) {
          anchors.add((line, progress));
          axis.samples.add((progress, axis.feed));
        }
      } else if (s.startsWith('T')) {
        final t = _tool.firstMatch(s);
        if (t != null) change(int.parse(t[1]!));
      } else if (s.startsWith('M62')) {
        final m = _ams.firstMatch(s);
        if (m == null) continue;
        final t = int.parse(m[2]!);
        if (m[1] == '0') {
          pending = t;
        } else {
          if (pending == t) change(t);
          pending = null;
        }
      }
    }
    if (changes.isEmpty) throw const FormatException('Brak narzędzi');
    final timed = anchors.any((a) => a.$2 > 0 && a.$2 < 1);
    anchors.add((line + 1, 1));
    int cursor = 1;
    final parts = <Segment>[];
    final counts = <int, int>{}, seen = <int, int>{};
    for (final item in changes) {
      counts[item.$2] = (counts[item.$2] ?? 0) + 1;
    }
    for (int i = 0; i < changes.length; i++) {
      final (tool, l, n, extrusion) = changes[i];
      while (anchors[cursor].$1 < n) {
        cursor++;
      }
      final a = anchors[cursor - 1], b = anchors[cursor];
      // Interpolate at the tool line between the slicer's progress samples.
      final step = seen[l] ?? 0;
      seen[l] = step + 1;
      final offset = timed
          ? a.$2 + (b.$2 - a.$2) * (n - a.$1) / (b.$1 - a.$1)
          : (l - 1 + step / counts[l]!) / total;
      parts.add(
        Segment(
          tool,
          l,
          i == 0 ? 0 : offset,
          colors[tool] ?? '',
          extrusion.feed,
          timed ? extrusion.samples : const [],
        ),
      );
    }
    // Bambu Studio writes a compact list ordered by filament ID. Some
    // other slicers instead include zero placeholders for unused tools.
    final used = parts.map((p) => p.tool).toSet().toList()..sort();
    final weights = <int, double>{};
    if (grams != null && grams.every((v) => v.isFinite && v >= 0)) {
      if (grams.length == used.length) {
        for (var i = 0; i < used.length; i++) {
          weights[used[i]] = grams[i];
        }
      } else if (used.last < grams.length &&
          grams.asMap().entries.every(
            (e) => e.value == 0 || used.contains(e.key),
          )) {
        for (final t in used) {
          weights[t] = grams[t];
        }
      }
    }
    if (plateGrams != null) {
      if (weights.entries.any(
        (e) => ((plateGrams[e.key] ?? -1) - e.value).abs() > .1,
      )) {
        inconsistent = true;
      }
      weights
        ..clear()
        ..addAll(plateGrams);
    }
    if (inconsistent ||
        weights.length != used.length ||
        used.any((t) => (weights[t] ?? 0) <= 0)) {
      weights.clear();
    }
    double? flushMass() {
      if (malformed || flushing) return null;
      final total = weights.values.fold<double>(0, (n, g) => n + g);
      if (reportedFlush != null) {
        return total == 0 || reportedFlush <= total ? reportedFlush : null;
      }
      if (parts.length == 1) return (reported ?? 0) == 0 ? 0 : null;
      if (markedSwitches != parts.length - 1 ||
          (reported ?? 0) > markedSwitches) {
        return null;
      }
      final feeds = <int, double>{};
      for (final part in parts) {
        feeds[part.tool] = (feeds[part.tool] ?? 0) + part.feed;
      }
      double? setting(String name, int t) {
        final v = properties[name];
        if (v == null || v.isEmpty) return null;
        final index = v.length == 1
            ? 0
            : v.length == used.length
            ? used.indexOf(t)
            : t;
        if (index < 0 ||
            index >= v.length ||
            !v[index].isFinite ||
            v[index] <= 0) {
          return null;
        }
        return v[index];
      }

      double amount = 0;
      for (final e in flushed.entries) {
        final density = setting('density', e.key),
            diameter = setting('diameter', e.key);
        final grams = weights[e.key], feed = feeds[e.key]!;
        // Convert mm³ to cm³, or apportion a tool's reported grams by E.
        if (density != null && diameter != null) {
          amount += e.value * pi * diameter * diameter / 4 * density / 1000;
        } else if (grams != null && feed > e.value) {
          amount += grams * e.value / feed;
        } else {
          return null;
        }
      }
      if (!amount.isFinite || amount <= 0 || (total > 0 && amount > total)) {
        return null;
      }
      return amount;
    }

    return ColorTimeline(parts, timed, total, reported, weights, flushMass());
  }

  static Map<int, double>? _metadata(Archive archive, int index) {
    final item = archive.files
        .where((e) => e.name.toLowerCase() == 'metadata/slice_info.config')
        .singleOrNull;
    if (item == null ||
        !item.isFile ||
        item.isSymbolicLink ||
        item.size > 2 * 1024 * 1024) {
      return null;
    }
    try {
      final raw = utf8.decode(item.content);
      if (raw.contains('<!DOCTYPE')) return {};
      final doc = XmlDocument.parse(raw);
      final plate = doc
          .findAllElements('plate')
          .where(
            (p) => p
                .findElements('metadata')
                .any(
                  (m) =>
                      m.getAttribute('key') == 'index' &&
                      m.getAttribute('value') == '$index',
                ),
          )
          .singleOrNull;
      if (plate == null) return {};
      final result = <int, double>{};
      for (final f in plate.findElements('filament')) {
        final t = int.parse(f.getAttribute('id')!) - 1;
        final grams = double.parse(f.getAttribute('used_g')!);
        if (!grams.isFinite || grams < 0 || t < 0 || result.containsKey(t)) {
          return {};
        }
        if (grams > 0) result[t] = grams;
      }
      return result.isEmpty ? null : result;
    } catch (_) {
      return {};
    }
  }

  static Future<ColorTimeline> file(String path, int? plate) async {
    File source = File(path);
    File? unpacked;
    Map<int, double>? plateGrams;
    try {
      final magic = await source.openRead(0, 2).first;
      if (magic.length < 2) throw const FormatException('Pusty plik');
      if (magic[0] == 80 && magic[1] == 75) {
        final input = InputFileStream(path);
        try {
          final archive = ZipDecoder().decodeStream(input);
          final candidates = archive.files
              .where(
                (f) => RegExp(
                  r'^Metadata/plate_\d+\.gcode$',
                  caseSensitive: false,
                ).hasMatch(f.name),
              )
              .toList();
          final entry = plate != null
              ? candidates
                    .where(
                      (f) =>
                          f.name.toLowerCase() == 'metadata/plate_$plate.gcode',
                    )
                    .singleOrNull
              : candidates.singleOrNull;
          if (entry == null ||
              entry.size > maxCode ||
              entry.isSymbolicLink ||
              !entry.isFile) {
            throw const FormatException('Nieprawidłowa płyta');
          }
          final index = int.parse(
            RegExp(r'_(\d+)\.').firstMatch(entry.name)![1]!,
          );
          plateGrams = _metadata(archive, index);
          source = unpacked = File('$path.plate');
          final out = _LimitedOutput(source.path);
          try {
            entry.writeContent(out);
          } finally {
            out.closeSync();
          }
          if (source.lengthSync() != entry.size) {
            throw const FormatException('Niepełny plik');
          }
        } finally {
          input.closeSync();
        }
      }
      return await parse(
        source
            .openRead()
            .transform(const Utf8Decoder(allowMalformed: true))
            .transform(const LineSplitter()),
        plateGrams: plateGrams,
      );
    } finally {
      if (unpacked != null && unpacked.existsSync()) unpacked.deleteSync();
    }
  }
}

const maxCode = 512 * 1024 * 1024;

class _LimitedOutput extends OutputFileStream {
  _LimitedOutput(String path)
    : super.withFileHandle(FileHandle(path, mode: FileAccess.write));
  @override
  void writeRange(Uint8List bytes, int start, int end) {
    if (length + end - start > maxCode) {
      throw const FormatException('Limit G-code');
    }
    super.writeRange(bytes, start, end);
  }

  @override
  void writeBytes(List<int> bytes, {int? length}) {
    if (this.length + (length ?? bytes.length) > maxCode) {
      throw const FormatException('Limit G-code');
    }
    super.writeBytes(bytes, length: length);
  }
}
