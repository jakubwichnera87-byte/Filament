import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'cloud.dart';
import 'model.dart';
import 'gcode.dart';
import 'store.dart';
import 'inventory.dart';

final monitorProvider = ChangeNotifierProvider((ref) => Monitor()..restore());

class Monitor extends ChangeNotifier {
  final secure = const FlutterSecureStorage();
  BambuCloudService cloud = BambuCloudService();
  MqttService? mqtt;
  Store? store;
  Inventory? stock;
  String accountingWarning = '';
  void account() {
    final inventory = stock;
    final printer = selected?.serial;
    if (inventory == null || printer == null || demo) return;
    try {
      final current = job;
      if (current != null) {
        inventory.observe(printer, live, current, timeline);
      } else if (live.printing && live.ids.length == 1) {
        // Record the device's task before its cloud history becomes visible.
        inventory.observe(
          printer,
          live,
          Job({
            'id': live.ids.single,
            'deviceId': printer,
            'plateIndex': live.plate,
            'title': live.title,
          }),
          timeline,
        );
      }
      if (inventory.watching.isNotEmpty) {
        for (final j in history.where((j) => j.done)) {
          inventory.finish(printer, j);
        }
      }
      accountingWarning = '';
    } catch (_) {
      accountingWarning = 'Nie udało się rozliczyć wydruku. Sprawdź magazyn.';
    }
  }

  PrinterState live = PrinterState();
  Printer? selected;
  List<Printer> printers = [];
  List<Job> history = [];
  ColorTimeline? timeline;
  Job? get job => live.match(selected?.serial ?? '', history);
  bool demo = false,
      initializing = true,
      busy = false,
      logged = false,
      online = false,
      syncing = false,
      more = false;
  String warning = '',
      connection = 'Rozłączono',
      planStatus = '',
      syncError = '';
  Challenge? challenge;
  Timer? _timer, _retry;
  CancelToken? _cancel;
  DateTime? last;
  int _epoch = 0, _version = 0, _attempt = 0, _offset = 0;
  bool _analyzing = false, _pending = false;
  String get scope => '${cloud.username}/${selected?.serial}';
  String get identity => '${live.marker}-${live.plate ?? job?.plate}';
  bool get stale =>
      !demo &&
      (last == null ||
          DateTime.now().difference(last!) > const Duration(seconds: 90));
  bool get fresh => online && !stale;
  bool _disposed = false;
  void emit() {
    if (!_disposed) notifyListeners();
  }

  Future<void> restore() async {
    try {
      final raw = await secure.read(key: 'session');
      if (raw != null) {
        final s = obj(jsonDecode(raw));
        cloud.token = str(s['token']);
        cloud.username = str(s['user']);
        cloud.email = str(s['email']);
        final saved = obj(s['selected']);
        logged = cloud.token.isNotEmpty && cloud.username.isNotEmpty;
        if (logged && saved.isNotEmpty) {
          await select(Printer.from(saved), save: false);
        }
        if (logged) await fetchPrinters();
      }
    } catch (_) {
      warning = 'Nie udało się przywrócić sesji. Zaloguj się ponownie.';
    } finally {
      initializing = false;
      emit();
    }
  }

  Future<void> _persist() => secure.write(
    key: 'session',
    value: jsonEncode({
      'token': cloud.token,
      'user': cloud.username,
      'email': cloud.email,
      'selected': selected,
    }),
  );
  Future<void> guard(Future<void> Function() action) async {
    if (busy) return;
    busy = true;
    warning = '';
    emit();
    try {
      await action();
    } catch (e) {
      await error(e);
    } finally {
      busy = false;
      emit();
    }
  }

  Future<void> error(Object e) async {
    if (e is Problem && e.expired) await logout();
    warning = describe(e);
  }

  Future<void> authenticate(String email, String secret) => guard(() async {
    if (challenge == null) {
      challenge = await cloud.login(email, secret);
      if (challenge != null) return;
    } else {
      await cloud.verify(challenge!, secret);
    }
    challenge = null;
    await _persist();
    logged = true;
    await fetchPrinters();
  });
  void cancelChallenge() {
    challenge = null;
    warning = '';
    emit();
  }

  Future<void> fetchPrinters() async {
    final api = cloud;
    try {
      final list = await api.devices();
      if (api != cloud) return;
      printers = list;
      if (selected != null && !list.any((d) => d.serial == selected!.serial)) {
        await unselect();
      }
    } catch (e) {
      if (api == cloud) await error(e);
    }
    emit();
  }

  void _stop() {
    _epoch++;
    _version++;
    mqtt?.close();
    mqtt = null;
    _timer?.cancel();
    _retry?.cancel();
    _cancel?.cancel();
    history = [];
    selected = null;
    timeline = null;
    live = PrinterState();
    online = false;
    syncing = false;
    more = false;
    _offset = 0;
    last = null;
    planStatus = '';
    syncError = '';
    warning = '';
    connection = 'Rozłączono';
    _pending = false;
    _analyzing = false;
    _attempt = 0;
  }

  Future<void> logout() async {
    final local = demo;
    _stop();
    demo = false;
    logged = false;
    printers = [];
    challenge = null;
    cloud.api.close(force: true);
    cloud = BambuCloudService();
    emit();
    if (!local) {
      try {
        await secure.delete(key: 'session');
        await store?.clearData();
      } catch (_) {
        warning = 'Nie udało się usunąć wszystkich danych lokalnych.';
        emit();
      }
    }
  }

  Future<void> unselect() async {
    if (demo) return logout();
    _stop();
    emit();
    await _persist();
  }

  Future<void> select(Printer printer, {bool save = true}) async {
    _stop();
    selected = printer;
    initializing = false;
    emit();
    final epoch = _epoch;
    try {
      if (save) await _persist();
      store ??= await Store.local();
      if (epoch != _epoch) return;
      final cached = await store!.load(scope);
      if (epoch != _epoch) return;
      _merge(cached);
    } catch (_) {
      if (epoch == _epoch) warning = 'Pamięć lokalna jest niedostępna.';
    }
    if (epoch != _epoch) return;
    reconnect();
    unawaited(sync());
    int ticks = 0;
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (++ticks % 20 == 0) unawaited(sync());
      if (online && stale && ticks % 8 == 0) reconnect();
      emit();
    });
  }

  void reconnect() {
    if (demo || selected == null) return;
    mqtt?.close();
    mqtt = MqttService();
    last = null;
    unawaited(
      mqtt!.listen(selected!.serial, cloud.username, cloud.token, report, (
        s,
        ok,
      ) {
        connection = s;
        online = ok;
        emit();
      }),
    );
  }

  void report(Json data) {
    account();
    final old = identity;
    final source = live.fields['url'];
    final printing = live.printing;
    live.update(data);
    last = DateTime.now();
    if (old != identity ||
        printing != live.printing ||
        (timeline == null && source != live.fields['url'])) {
      _resetPlan();
      if (live.printing || printing) unawaited(sync());
    }
    account();
    if (live.printing &&
        timeline == null &&
        !_analyzing &&
        _retry?.isActive != true) {
      unawaited(_plan());
    }
    emit();
  }

  void _resetPlan() {
    _version++;
    _cancel?.cancel();
    _retry?.cancel();
    timeline = null;
    _analyzing = false;
    _attempt = 0;
    planStatus = '';
  }

  void _merge(List<Job> incoming) {
    final map = {
      for (final j in history) j.key: j,
      for (final j in incoming) j.key: j,
    };
    history = map.values.toList()
      ..sort(
        (a, b) => (b.start?.millisecondsSinceEpoch ?? 0).compareTo(
          a.start?.millisecondsSinceEpoch ?? 0,
        ),
      );
  }

  Future<void> sync({bool older = false}) async {
    if (demo || selected == null) return;
    if (syncing) {
      _pending = true;
      return;
    }
    final epoch = _epoch;
    syncing = true;
    syncError = '';
    emit();
    try {
      final res = await cloud.tasks(selected!.serial, older ? _offset : 0);
      if (epoch != _epoch) return;
      final previous = identity;
      final added = res.jobs.any(
        (j) => !history.any((item) => item.key == j.key),
      );
      _merge(res.jobs);
      if (!older && _offset == 0 || older) {
        _offset += res.count;
        more =
            res.count > 0 &&
            (!older || added) &&
            (_offset < (res.total ?? (_offset + 1)));
      }
      if (previous != identity) _resetPlan();
      if (live.printing && timeline == null && !_analyzing) {
        _retry?.cancel();
        unawaited(_plan());
      }
      account();
      await store?.put(scope, res.jobs);
    } catch (e) {
      if (epoch == _epoch) {
        if (e is Problem && e.expired) {
          await error(e);
        } else {
          syncError = describe(e);
        }
      }
    } finally {
      if (epoch == _epoch) {
        syncing = false;
        emit();
        if (_pending) {
          _pending = false;
          unawaited(sync());
        }
      }
    }
  }

  Future<void> _plan() async {
    final version = _version;
    final key = identity;
    _analyzing = true;
    planStatus = 'Szukam pliku w Bambu Cloud…';
    emit();
    final jobNow = job, api = cloud;
    final localScope = scope;
    final plate = live.plate ?? jobNow?.plate;
    final cacheable = live.ids.isNotEmpty;
    final cancel = _cancel = CancelToken();
    try {
      if (cacheable) {
        ColorTimeline? old;
        try {
          old = await store?.plan(localScope, key);
        } catch (_) {
          /* Recover from a broken cache by downloading the file. */
        }
        if (version != _version) return;
        if (old != null &&
            (live.total == null ||
                live.total == old.layers ||
                old.layers == 1)) {
          timeline = old;
          account();
          return;
        }
      }
      final direct = trusted(str(live.fields['url']));
      for (int pass = 0; pass < 2; pass++) {
        if (version != _version) return;
        final link = pass == 0
            ? direct
            : jobNow == null
            ? null
            : await api.profile(jobNow);
        if (link == null || version != _version) continue;
        planStatus = 'Analizuję G-code…';
        emit();
        try {
          final value = await api.download(link, plate, cancel);
          if (version != _version) return;
          if (live.total != null &&
              live.total! > 1 &&
              value.layers > 1 &&
              live.total != value.layers) {
            continue;
          }
          timeline = value;
          account();
          if (cacheable) await store?.save(localScope, key, value);
          break;
        } catch (_) {
          if (cancel.isCancelled) return;
        }
      }
    } catch (e) {
      if (e is Problem && e.expired && version == _version) await error(e);
    } finally {
      if (version == _version) {
        _analyzing = false;
        if (timeline == null) {
          planStatus =
              'Brak G-code w chmurze. Ponowię pobieranie automatycznie.';
          final delay = [15, 45, 120, 300][_attempt.clamp(0, 3)];
          _attempt++;
          _retry = Timer(Duration(seconds: delay), () async {
            await sync();
            if (version == _version &&
                timeline == null &&
                !_analyzing &&
                _retry?.isActive != true) {
              unawaited(_plan());
            }
          });
        }
        emit();
      }
    }
  }

  void showcase() {
    _stop();
    logged = demo = online = true;
    selected = Printer('DEMO', 'A1 mini', 'Bambu Lab A1 mini', true);
    connection = 'Demo';
    last = DateTime.now();
    const colors = ['00AE42', 'FFFFFF', '000000', '1F79E5'];
    live.update({
      'gcode_state': 'RUNNING',
      'subtask_name': 'Lis polarny • edycja leśna',
      'mc_percent': 62,
      'layer_num': 148,
      'total_layer_num': 240,
      'mc_remaining_time': 54,
      'nozzle_temper': 219.8,
      'nozzle_target_temper': 220,
      'bed_temper': 60,
      'bed_target_temper': 60,
      'ams_mapping': [0, 1, 2, 3],
      'ams': {
        'tray_now': '0',
        'ams': [
          {
            'id': '0',
            'tray': [
              for (int i = 0; i < 4; i++)
                {
                  'id': i,
                  'tray_color': colors[i],
                  'tray_type': i == 3 ? 'PETG' : 'PLA',
                  'remain': [71, 45, 83, 29][i],
                },
            ],
          },
        ],
      },
    });
    const progress = [0, 12, 17, 28, 34, 41, 46, 54, 68, 72, 81, 89, 95];
    const tools = [3, 1, 0, 2, 3, 1, 2, 0, 3, 2, 1, 0, 3];
    timeline = ColorTimeline(
      [
        for (int i = 0; i < progress.length; i++)
          Segment(
            tools[i],
            (progress[i] * 2.4).round() + 1,
            progress[i] / 100,
            colors[tools[i]],
          ),
      ],
      true,
      240,
      null,
      const {0: 85, 1: 120, 2: 105, 3: 110},
      18.4,
    );
    const names = [
      'Uchwyt na słuchawki',
      'Doniczka Origami',
      'Organizer na biurko',
      'Lis polarny',
      'Klips do przewodów',
      'Podstawka pod kubek',
    ];
    for (int i = 0; i < 42; i++) {
      final d = DateTime.now().subtract(Duration(hours: 4 + i * i * 3 + i * 8));
      history.add(
        Job({
          'title': names[i % 6],
          'id': i + 1,
          'startTime': d
              .subtract(Duration(minutes: 40 + i % 8 * 18))
              .toIso8601String(),
          'endTime': d.toIso8601String(),
          'status': i % 9 == 4 ? 3 : 2,
          'weight': 14.3 + (i * 17) % 90,
        }),
      );
    }
    emit();
  }

  @override
  void dispose() {
    _disposed = true;
    _stop();
    cloud.api.close(force: true);
    store?.close();
    super.dispose();
  }
}
