import 'dart:convert';
import 'dart:io';
import 'package:archive/archive_io.dart';
import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:filament/cloud.dart';
import 'package:filament/gcode.dart';
import 'package:filament/model.dart';
import 'package:filament/monitor.dart';
import 'package:filament/store.dart';
import 'package:flutter_test/flutter_test.dart';

const multi = '''
; filament_colour = #AABBCC;#112233;#ffffff
M73 P0 R100
M620 S0A
T0
M621 S0A
T1000
; layer num/total_layer_count: 1/5
M73 L1
M73 E2
G1 X1
M73 P12 R88
; layer num/total_layer_count: 2/5
M73 L2
M620 S1A
M620.1 E F1200 T220
T1
M621 S1A
M73 P22 R78
T1
G1 X2
M620 S2A
T2
M621 S2A
M73 P40 R60
M73 L5
T255
M73 P100 R0
''';
Future<ColorTimeline> parse(String s) =>
    GCodeAnalyzer.parse(Stream.fromIterable(s.split('\n')));

void main() {
  test('Only count material changes, including two in one layer', () async {
    final t = await parse(multi);
    expect(t.parts.map((e) => e.tool), [0, 1, 2]);
    expect(t.parts.map((e) => e.layer), [1, 2, 2]);
    expect(t.parts.first.color, 'AABBCC');
    expect(t.reportedChanges, 2);
    expect(t.layers, 5);
    expect(t.timed, true);
    expect(t.parts[1].start, inExclusiveRange(.12, .22));
    expect(t.parts[2].start, inExclusiveRange(.22, .40));
    final p = PrinterState()
      ..update({
        'gcode_state': 'RUNNING',
        'mc_percent': 19,
        'mc_remaining_time': 81,
        'layer_num': 2,
        'ams_mapping': [2, 0, 1],
        'ams': {'tray_now': '0'},
      });
    expect(t.current(p, Mapping(p, null)), 1);
    expect(t.eta(p, 2), isPositive);
    p.update({
      'ams': {'tray_now': '1'},
      'gcode_state': 'PAUSE',
    });
    expect(t.current(p, Mapping(p, null)), 2);
    expect(t.eta(p, 2), isNull);
  });
  test('Without time anchors show a layer axis and no ETA', () async {
    final value = await parse('T0\nM73 L2\nT1\nT2\nM73 L4\nT255');
    expect(value.timed, false);
    expect(value.parts.map((s) => s.start), [0, .25, .375]);
    expect(value.eta(PrinterState(), 1), isNull);
    expect((await parse('T0\nT1000\nT0\nT255')).parts.length, 1);
    await expectLater(parse('G1 X111\nT255'), throwsFormatException);
  });
  test('Multi-plate 3MF and plain G-code in an isolate', () async {
    final tmp = await Directory.systemTemp.createTemp('plates');
    addTearDown(() => tmp.delete(recursive: true));
    final file = File('${tmp.path}/job');
    final archive = Archive()
      ..addFile(ArchiveFile.string('Metadata/plate_1.gcode', 'T1\nT0\n'))
      ..addFile(ArchiveFile.string('Metadata/plate_2.gcode', multi));
    await file.writeAsBytes(ZipEncoder().encode(archive));
    await expectLater(
      BambuCloudService.parseFile(file.path, null),
      throwsFormatException,
    );
    expect((await BambuCloudService.parseFile(file.path, 2)).parts.length, 3);
    expect(File('${file.path}.plate').existsSync(), false);
    await file.writeAsString(multi);
    expect((await BambuCloudService.parseFile(file.path, 1)).parts.length, 3);
  });
  test('Bind tasks to printer, plate and current id only', () {
    final p = PrinterState()
      ..update({
        'gcode_state': 'RUNNING',
        'subtask_id': '105',
        'task_id': '11',
        'param': 'Metadata/plate_2.gcode',
      });
    Job item(String serial, int task, int plate) => Job({
      'id': task,
      'deviceId': serial,
      'plateIndex': plate,
      'title': 'Lis',
    });
    expect(
      p.match('A', [item('B', 105, 2), item('A', 105, 1), item('A', 101, 2)]),
      isNull,
    );
    expect(p.match('A', [item('A', 105, 2)])!.key, '105');
    p.update({'subtask_id': '106', 'url': 'new'});
    expect(p.match('A', [item('A', 105, 2)]), isNull);
    expect(p.plate, isNull);
    p.update({'gcode_state': 'FINISH'});
    expect(p.match('A', [item('A', 106, 2)]), isNull);
  });
  test('Delta reports preserve slot data and pending print source', () {
    final p = PrinterState()..update({'gcode_state': 'IDLE'});
    p.update({
      'command': 'project_file',
      'url': 'https://model-file.bambulab.com/job',
      'ams_mapping': [3, 0],
    });
    p.update({
      'gcode_state': 'RUNNING',
      'task_id': '42',
      'ams': {
        'tray_now': '3',
        'ams': [
          {
            'id': '0',
            'tray': [
              {
                'id': '3',
                'tray_color': 'FFAABBff',
                'tray_type': 'PLA',
                'remain': -1,
              },
            ],
          },
        ],
      },
    });
    p.update({
      'mc_percent': 50,
      'ams': {'tray_tar': '0'},
    });
    expect(p.active, 3);
    expect(p.target, 0);
    expect(p.slots[3].color, 'FFAABB');
    expect(p.slots[3].remain, isNull);
    expect(Mapping(p, null).slots[0], 3);
    expect(p.fields['url'], isNotNull);
    p.update({'gcode_state': 'FINISH'});
    p.update({'gcode_state': 'PREPARE'});
    expect(p.fields['url'], isNull);
  });
  test('Reject untrusted storage URLs', () {
    for (final u in [
      'http://model-file.bambulab.com/a',
      'file:///etc/passwd',
      'https://bambulab.com.example.org/test',
      'https://model-file.bambulab.com@host.net/x',
      'https://localhost/job',
      'https://model-file.bambulab.com:8080/job',
      'https://s3.us-west-1.amazonaws.com/private/job',
    ]) {
      expect(trusted(u), isNull);
    }
    expect(
      trusted('https://model-file.bambulab.com/files/print.3mf?sig=a'),
      isNotNull,
    );
  });
  test('Cache separates accounts, excludes links and erases history', () async {
    final store = Store(NativeDatabase.memory());
    addTearDown(store.close);
    final j = Job({
      'id': '4',
      'startTime': '2026-02-04T11:00:00Z',
      'endTime': '2026-02-04T12:15:00Z',
      'status': 2,
      'weight': 16.2,
      'cover': 'https://model-file.bambulab.com/f?secret=1',
      'url': 'token',
    });
    await store.put('a', [j, j]);
    await store.save('a', '42', await parse(multi));
    expect(await store.load('b'), isEmpty);
    final saved = (await store.load('a')).single;
    expect(saved.data.containsKey('url'), false);
    expect(saved.cover, isEmpty);
    expect((await store.plan('a', '42'))!.parts.length, 3);
    final sum = Summary()
      ..add(saved)
      ..add(Job({'status': 3}))
      ..add(Job({'status': 4}));
    expect(sum.count, 2);
    expect(sum.ratio, '50%');
    expect(sum.minutes, 75);
    expect(sum.grams, 16.2);
    expect(sum.timed, 1);
    await store.clearData();
    expect(await store.load('a'), isEmpty);
    expect(await store.plan('a', '42'), isNull);
  });
  for (final challenge in Challenge.values) {
    test(
      'Login, ${challenge.name}, devices and project URL with mock Bambu Cloud',
      () async {
        final client = Dio(BaseOptions(baseUrl: 'https://api.bambulab.com'));
        final token =
            'header.${base64Url.encode(utf8.encode('{"username":"u_123"}'))}.signature';
        client.interceptors.add(
          InterceptorsWrapper(
            onRequest: (o, h) {
              Json json = {};
              final headers = Headers();
              if (o.path.endsWith('/csrf')) {
                headers.add('set-cookie', 'bbl_csrf_token=code; Secure');
              } else if (o.path.endsWith('tfa')) {
                expect(o.headers['x-bbl-csrf-token'], 'code');
                expect(o.data['tfaKey'], 'key');
                headers.add('set-cookie', 'token=$token; Secure');
              } else if (o.path.endsWith('/login')) {
                if (o.data['code'] != null) {
                  json = {'accessToken': token};
                } else {
                  json = challenge == Challenge.totp
                      ? {'loginType': 'tfa', 'tfaKey': 'key'}
                      : {'loginType': 'verifyCode'};
                }
              } else {
                expect(o.headers['Authorization'], 'Bearer $token');
                if (o.path.endsWith('/bind')) {
                  json = {
                    'devices': [
                      {
                        'dev_id': 'AA',
                        'name': 'A1 mini',
                        'dev_access_code': 'sensitive',
                      },
                    ],
                  };
                } else if (o.path.contains('tasks')) {
                  json = {
                    'total': 1,
                    'hits': [
                      {
                        'id': 1,
                        'deviceId': 'AA',
                        'profileId': 11,
                        'modelId': 'model',
                        'plateIndex': 1,
                      },
                    ],
                  };
                } else {
                  json = {
                    'model_id': 'model',
                    'profile_id': '11',
                    'url': 'https://model-file.bambulab.com/test.3mf',
                  };
                }
              }
              h.resolve(
                Response(
                  requestOptions: o,
                  headers: headers,
                  data: json,
                  statusCode: 200,
                ),
              );
            },
          ),
        );
        final c = BambuCloudService(client: client);
        expect(await c.login('a@example.org', 'example'), challenge);
        await c.verify(challenge, '123456');
        expect(c.username, 'u_123');
        final printer = (await c.devices()).single;
        expect(printer.serial, 'AA');
        expect(jsonEncode(printer), isNot(contains('sensitive')));
        final job = (await c.tasks('AA', 0)).jobs.single;
        expect((await c.profile(job))!.path, '/test.3mf');
      },
    );
  }
  test('No file leaves live telemetry intact and schedules a retry', () async {
    final m = Monitor()..showcase();
    addTearDown(m.dispose);
    m.report({'task_id': '83', 'gcode_state': 'RUNNING', 'mc_percent': 17});
    await Future<void>.delayed(Duration.zero);
    expect(m.live.percent, 17);
    expect(m.timeline, isNull);
    expect(m.planStatus, contains('Brak G-code'));
  });
}
