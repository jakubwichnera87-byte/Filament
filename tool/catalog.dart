import 'dart:convert';
import 'dart:io';

// dart run tool/catalog.dart path/to/filaments_color_codes.json
void main(List<String> args) {
  final source = jsonDecode(File(args.single).readAsStringSync());
  final seen = <String>{};
  final lines = <String>[];
  for (final row in source['data'] as List) {
    final code = row['fila_color_code'] as String;
    if (!seen.add(code)) throw FormatException('Duplicate $code');
    lines.add(
      jsonEncode([
        code,
        row['fila_id'],
        row['fila_type'],
        row['fila_color_name']['en'],
        row['fila_color'],
      ]),
    );
  }
  if (lines.isEmpty) throw const FormatException('No rows');
  File('assets/bambu.json').writeAsStringSync('[\n${lines.join(',\n')}\n]\n');
}
