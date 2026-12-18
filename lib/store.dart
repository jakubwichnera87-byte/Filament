import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'gcode.dart';
import 'model.dart';

class Store extends GeneratedDatabase {
  Store(super.executor);
  static Future<Store> local() async {
    final root = await getApplicationSupportDirectory();
    return Store(NativeDatabase(File(path.join(root.path, 'filament.db'))));
  }

  @override
  int get schemaVersion => 1;
  @override
  Iterable<TableInfo> get allTables => const [];
  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) async {
      await customStatement(
        'CREATE TABLE jobs(scope TEXT, id TEXT, body TEXT NOT NULL, PRIMARY KEY(scope,id))',
      );
      await customStatement(
        'CREATE TABLE plans(scope TEXT, id TEXT, body TEXT NOT NULL, PRIMARY KEY(scope,id))',
      );
    },
  );
  Future<List<Job>> load(String scope) async {
    final data = await customSelect(
      'SELECT body FROM jobs WHERE scope=?',
      variables: [Variable(scope)],
    ).get();
    return data
        .map((e) => Job(obj(jsonDecode(e.read<String>('body')))))
        .toList();
  }

  Future<void> put(String scope, List<Job> jobs) => transaction(() async {
    for (final job in jobs) {
      await customStatement('INSERT OR REPLACE INTO jobs VALUES(?,?,?)', [
        scope,
        job.key,
        job.saved,
      ]);
    }
  });
  Future<ColorTimeline?> plan(String scope, String key) async {
    final r = await customSelect(
      'SELECT body FROM plans WHERE scope=? AND id=?',
      variables: [Variable(scope), Variable(key)],
    ).getSingleOrNull();
    return r == null ? null : ColorTimeline.read(r.read<String>('body'));
  }

  Future<void> save(String scope, String key, ColorTimeline plan) =>
      customStatement('INSERT OR REPLACE INTO plans VALUES(?,?,?)', [
        scope,
        key,
        plan.save(),
      ]);
  Future<void> clearData() => transaction(() async {
    await customStatement('DELETE FROM jobs');
    await customStatement('DELETE FROM plans');
  });
}
