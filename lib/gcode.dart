import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:archive/archive_io.dart';
import 'model.dart';

class Segment {
  final int tool, layer;
  final double start;
  final String color;
  Segment(this.tool, this.layer, this.start, this.color);
  Json toJson() => {'t': tool, 'l': layer, 's': start, 'c': color};
  factory Segment.from(Json j) =>
      Segment(j['t'], j['l'], (j['s'] as num).toDouble(), j['c']);
}

class ColorTimeline {
  final List<Segment> parts;
  final bool timed;
  final int layers;
  final int? reportedChanges;
  ColorTimeline(this.parts, this.timed, this.layers, [this.reportedChanges]);
  String save() => jsonEncode({
    'parts': parts,
    'timed': timed,
    'layers': layers,
    'changes': reportedChanges,
  });
  factory ColorTimeline.read(String s) {
    final j = obj(jsonDecode(s));
    return ColorTimeline(
      rows(j['parts']).map(Segment.from).toList(),
      j['timed'],
      j['layers'],
      j['changes'],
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
  static Future<ColorTimeline> parse(Stream<String> lines) async {
    final changes = <(int, int, int)>[];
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
      changes.add((t, layer, line));
    }

    await for (final raw in lines) {
      line++;
      final s = raw.trimLeft();
      if (s.startsWith(';')) {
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
      final (tool, l, n) = changes[i];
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
      parts.add(Segment(tool, l, i == 0 ? 0 : offset, colors[tool] ?? ''));
    }
    return ColorTimeline(parts, timed, total, reported);
  }

  static Future<ColorTimeline> file(String path, int? plate) async {
    File source = File(path);
    File? unpacked;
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
