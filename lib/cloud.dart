import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'package:dio/dio.dart';
import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';
import 'package:path_provider/path_provider.dart';
import 'gcode.dart';
import 'model.dart';
import 'version.dart';

class Problem implements Exception {
  final String message;
  final bool expired;
  const Problem(this.message, {this.expired = false});
}

String describe(Object e) => e is Problem
    ? e.message
    : 'Nie udało się połączyć. Sprawdź dostęp do internetu i spróbuj ponownie.';

Uri? trusted(String url, {bool cover = false}) {
  final u = Uri.tryParse(url);
  if (u == null ||
      u.scheme != 'https' ||
      u.userInfo.isNotEmpty ||
      u.port != 443) {
    return null;
  }
  final h = u.host;
  const bucket = 'or-cloud-model-prod';
  final s3 = RegExp(r'^s3(?:\.dualstack)?\.[a-z0-9-]+\.amazonaws\.com$');
  if (h == 'model-file.bambulab.com' ||
      h.endsWith('.bambulab.com') ||
      (h.startsWith('$bucket.') &&
          s3.hasMatch(h.substring(bucket.length + 1))) ||
      (s3.hasMatch(h) && u.path.startsWith('/$bucket/')) ||
      (cover && h == 'bbl-us-public.oss-us-west-1.aliyuncs.com')) {
    return u;
  }
  return null;
}

enum Challenge { email, totp }

class BambuCloudService {
  final Dio api;
  String token = '', email = '', username = '', _key = '';
  BambuCloudService({Dio? client})
    : api =
          client ??
          Dio(
            BaseOptions(
              baseUrl: 'https://api.bambulab.com',
              connectTimeout: const Duration(seconds: 12),
              receiveTimeout: const Duration(seconds: 20),
              followRedirects: false,
              headers: {
                'User-Agent': 'Filament/$filamentVersion',
                'Accept': 'application/json',
                'X-BBL-Client-Name': 'Filament',
                'X-BBL-Client-Version': '01.00.00.00',
                'X-BBL-Language': 'pl-PL',
                'X-BBL-OS-Type': Platform.operatingSystem,
              },
            ),
          );
  static const loginPath = '/v1/user-service/user/login';
  Future<Response<dynamic>> request(
    String path, {
    Json? body,
    Json? headers,
    bool auth = false,
  }) async {
    try {
      final r = await api.request(
        path,
        data: body,
        options: Options(
          method: body == null ? 'GET' : 'POST',
          followRedirects: false,
          headers: {...?headers, if (auth) 'Authorization': 'Bearer $token'},
        ),
      );
      if (r.data is! Map && !path.endsWith('/csrf')) {
        throw const Problem(
          'Chmura wymaga dodatkowej weryfikacji. Spróbuj ponownie później.',
        );
      }
      return r;
    } on DioException catch (e) {
      switch (e.response?.statusCode) {
        case 401:
          throw Problem(
            auth
                ? 'Sesja wygasła. Zaloguj się ponownie.'
                : 'Sprawdź dane logowania lub kod.',
            expired: auth,
          );
        case 403:
          throw const Problem(
            'Bambu Cloud odmówiło dostępu. Sprawdź konto i spróbuj ponownie później.',
          );
        case 400:
          throw const Problem(
            'Sprawdź adres e-mail, hasło lub kod weryfikacyjny.',
          );
        case 429:
          throw const Problem(
            'Limit zapytań Bambu Cloud. Poczekaj przed kolejną próbą.',
          );
        default:
          rethrow;
      }
    }
  }

  Map<String, String> cookies(Response r) {
    final result = <String, String>{};
    for (final c in r.headers['set-cookie'] ?? <String>[]) {
      final pair = c.split(';').first;
      final i = pair.indexOf('=');
      if (i > 0) result[pair.substring(0, i)] = pair.substring(i + 1);
    }
    return result;
  }

  Future<Challenge?> login(String account, String password) async {
    email = account;
    _key = '';
    final r = await request(
      loginPath,
      body: {'account': email, 'password': password, 'apiError': ''},
    );
    final j = obj(r.data);
    if (j['loginType'] == 'verifyCode') return Challenge.email;
    if (j['loginType'] == 'tfa' || id(j['tfaKey']).isNotEmpty) {
      _key = str(j['tfaKey']);
      return Challenge.totp;
    }
    await _finish(r);
    return null;
  }

  Future<void> resend() async {
    await request(
      '/v1/user-service/user/sendemail/code',
      body: {'email': email, 'type': 'codeLogin'},
    );
  }

  Future<void> verify(Challenge mode, String code) async {
    if (mode == Challenge.email) {
      return _finish(
        await request(loginPath, body: {'account': email, 'code': code}),
      );
    }
    const host = 'https://bambulab.com/api';
    final jar = cookies(await request('$host/csrf'));
    final csrf = jar['bbl_csrf_token'];
    if (csrf == null || _key.isEmpty) {
      throw const Problem('Nie udało się rozpocząć weryfikacji 2FA.');
    }
    await _finish(
      await request(
        '$host/sign-in/tfa',
        body: {'tfaKey': _key, 'tfaCode': code},
        headers: {
          'Cookie': jar.entries.map((e) => '${e.key}=${e.value}').join('; '),
          'x-bbl-csrf-token': csrf,
        },
      ),
    );
  }

  Future<void> _finish(Response r) async {
    final data = obj(r.data);
    token = str(data['accessToken'] ?? data['token'] ?? cookies(r)['token']);
    if (token.isEmpty) {
      throw const Problem(
        'Brak potwierdzenia logowania. Sprawdź hasło lub kod weryfikacyjny.',
      );
    }
    _key = '';
    username = '';
    try {
      final payload = token.split('.')[1];
      final claims = obj(
        jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(payload)))),
      );
      username = str(claims['username']);
    } catch (_) {
      /* Opaque access token. Retrieve the user id from the API. */
    }
    if (!RegExp(r'^u_\d+$').hasMatch(username)) {
      final uid = obj(
        (await request(
          '/v1/design-user-service/my/preference',
          auth: true,
        )).data,
      )['uid'];
      if (number(uid) == null) {
        throw const Problem('Nie udało się ustalić identyfikatora konta MQTT.');
      }
      username = 'u_$uid';
    }
  }

  Future<List<Printer>> devices() async {
    final res = await request('/v1/iot-service/api/user/bind', auth: true);
    final list = obj(res.data)['devices'];
    if (list is! List) {
      throw const Problem('Nie udało się odczytać listy drukarek.');
    }
    return rows(list)
        .map(Printer.from)
        .where((p) => RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(p.serial))
        .toList();
  }

  Future<({List<Job> jobs, int count, int? total})> tasks(
    String serial,
    int offset,
  ) async {
    final res = await request(
      '/v1/user-service/my/tasks?deviceId=$serial&limit=50&offset=$offset',
      auth: true,
    );
    final j = obj(res.data);
    if (j['hits'] is! List) {
      throw const Problem('Historia wydruków jest teraz niedostępna.');
    }
    final list = rows(j['hits']);
    return (
      jobs: list
          .map(Job.new)
          .where((e) => e.serial == serial && e.key.isNotEmpty)
          .toList(),
      count: list.length,
      total: number(j['total']),
    );
  }

  Future<Uri?> profile(Job job) async {
    final mid = id(job.data['modelId']), profile = id(job.data['profileId']);
    if (number(profile) == null || mid.isEmpty) return null;
    final r = await request(
      '/v1/iot-service/api/user/profile/$profile?model_id=${Uri.encodeQueryComponent(mid)}',
      auth: true,
    );
    final j = obj(r.data);
    if (str(j['profile_id']) != profile || str(j['model_id']) != mid) {
      return null;
    }
    final plates = rows(obj(j['context'])['plates']);
    final sel = plates
        .where((e) => number(e['index']) == job.plate)
        .singleOrNull;
    return trusted(str(obj(sel?['gcode'])['url'])) ?? trusted(str(j['url']));
  }

  static Future<ColorTimeline> parseFile(String path, int? plate) =>
      Isolate.run(() => GCodeAnalyzer.file(path, plate));

  Future<ColorTimeline> download(
    Uri link,
    int? plate,
    CancelToken cancel,
  ) async {
    final dir = await (await getTemporaryDirectory()).createTemp('filament-');
    final path = '${dir.path}/job';
    final storage = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 30),
        followRedirects: false,
      ),
    );
    try {
      if (trusted(link.toString()) == null) throw const FormatException();
      await storage.download(
        link.toString(),
        path,
        cancelToken: cancel,
        onReceiveProgress: (count, total) {
          if (max(count, total) > 256 * 1024 * 1024) {
            cancel.cancel('Limit pliku');
          }
        },
      );
      return await parseFile(path, plate);
    } finally {
      storage.close(force: true);
      if (dir.existsSync()) await dir.delete(recursive: true);
    }
  }
}

class MqttService {
  final MqttServerClient Function(String name)? _factory;
  MqttService() : _factory = null;
  MqttService.forTest(this._factory);
  MqttServerClient? _client;
  StreamSubscription? _stream;
  Timer? _timer;
  bool _closed = false;
  int _retries = 0;
  static const broker = 'us.mqtt.bambulab.com';
  void close() {
    _closed = true;
    _timer?.cancel();
    _stream?.cancel();
    _client?.onDisconnected = null;
    _client?.disconnect();
  }

  Future<void> listen(
    String serial,
    String user,
    String token,
    void Function(Json) report,
    void Function(String, bool) state,
  ) async {
    if (_closed) return;
    final name =
        'fl-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-${Random.secure().nextInt(999999)}';
    final c =
        (_factory?.call(name) ??
              MqttServerClient.withPort(
                broker,
                name,
                8883,
                maxConnectionAttempts: 1,
              ))
          ..secure = true
          ..keepAlivePeriod = 30
          ..connectionTimeout = 15000
          ..connectTimeoutPeriod = 12000
          ..setProtocolV311();
    _client = c;
    bool valid() => !_closed && _client == c;
    void retry() {
      if (!valid()) return;
      final reason = c.connectionStatus?.returnCode;
      _client = null;
      _stream?.cancel();
      c.onDisconnected = null;
      c.disconnect();
      if (reason == MqttConnectReturnCode.notAuthorized ||
          reason == MqttConnectReturnCode.badUsernameOrPassword) {
        state('MQTT odrzuciło logowanie. Zaloguj się ponownie.', false);
        return;
      }
      final seconds = 1 << min(6, ++_retries);
      state('Ponawianie za $seconds s', false);
      _timer = Timer(
        Duration(seconds: seconds),
        () => listen(serial, user, token, report, state),
      );
    }

    state('Łączenie…', false);
    c.onDisconnected = retry;
    c.onSubscribeFail = (_) => retry();
    c.onSubscribed = (_) {
      if (!valid()) return;
      _retries = 0;
      state('Połączono', true);
      // One status snapshot per subscription. No printer control commands.
      final payload = MqttClientPayloadBuilder()
        ..addString('{"pushing":{"sequence_id":"0","command":"pushall"}}');
      try {
        c.publishMessage(
          'device/$serial/request',
          MqttQos.atMostOnce,
          payload.payload!,
        );
      } catch (_) {
        retry();
      }
    };
    try {
      final status = await c.connect(user, token);
      if (!valid()) {
        c.disconnect();
        return;
      }
      if (status?.state != MqttConnectionState.connected) {
        retry();
        return;
      }
      final topic = 'device/$serial/report';
      _stream = c.updates!.listen((batch) {
        if (!valid()) return;
        for (final message in batch) {
          if (message.topic != topic) continue;
          try {
            final raw = (message.payload as MqttPublishMessage).payload.message;
            final p = obj(obj(jsonDecode(utf8.decode(raw)))['print']);
            if (p.isNotEmpty) report(p);
          } on FormatException {
            continue;
          }
        }
      }, onError: (_) => retry());
      if (c.subscribe(topic, MqttQos.atMostOnce) == null) retry();
    } catch (_) {
      retry();
    }
  }
}
