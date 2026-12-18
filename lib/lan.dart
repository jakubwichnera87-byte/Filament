import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:basic_utils/basic_utils.dart'
    show CryptoUtils, X509Utils, ECPrivateKey, ECPublicKey;
import 'package:crypto/crypto.dart';
import 'package:uuid/uuid.dart';
import 'inventory.dart';
import 'model.dart';

const syncPort = 45489;
const _limit = 32 * 1024 * 1024;
String secret() {
  final rng = Random.secure();
  return base64Url.encode(List.generate(32, (_) => rng.nextInt(256)));
}

bool privateIp(String ip) {
  final a = InternetAddress.tryParse(ip);
  if (a == null || a.type != InternetAddressType.IPv4) return false;
  final b = a.rawAddress;
  return b[0] == 10 ||
      b[0] == 192 && b[1] == 168 ||
      b[0] == 172 && b[1] >= 16 && b[1] <= 31;
}

// Tailscale assigns IPv4 addresses from RFC 6598. The range is shared
// with carrier NAT, so Windows must also identify the Tailscale adapter.
bool tailAddress(String ip) {
  final a = InternetAddress.tryParse(ip);
  if (a == null || a.type != InternetAddressType.IPv4) return false;
  final b = a.rawAddress;
  return b[0] == 100 && b[1] >= 64 && b[1] <= 127;
}

bool syncAdapter(String name, String ip) =>
    privateIp(ip) ||
    (tailAddress(ip) && name.toLowerCase().contains('tailscale'));

bool acceptsPeer(String bound, String remote) => bound == '127.0.0.1'
    ? remote == '127.0.0.1'
    : tailAddress(bound)
    ? tailAddress(remote)
    : privateIp(bound) && privateIp(remote);

String routeName(String ip) => tailAddress(ip) ? 'Tailscale' : 'Sieć lokalna';

Json makeIdentity() {
  final pair = CryptoUtils.generateEcKeyPair();
  final key = pair.privateKey as ECPrivateKey;
  final csr = X509Utils.generateEccCsrPem(
    {'CN': 'Filament'},
    key,
    pair.publicKey as ECPublicKey,
  );
  final pem = X509Utils.generateSelfSignedCertificate(key, csr, 3650);
  final der = base64.decode(
    pem
        .split('\n')
        .map((l) => l.trim())
        .where((l) => !l.startsWith('---'))
        .join()
        .trim(),
  );
  return {
    'pem': pem,
    'key': CryptoUtils.encodeEcPrivateKeyToPem(key),
    'pin': sha256.convert(der).toString(),
  };
}

class LanFailure implements Exception {
  final String message;
  LanFailure(this.message);
  @override
  String toString() => message;
}

class LanHost {
  final Inventory stock;
  final Json identity;
  final Future<bool> Function(String) approve;
  final Future<void> Function(String) saveToken;
  final void Function()? received, contacted;
  String? token;
  String? _ticket;
  DateTime? expires;
  HttpServer? server;
  LanHost(
    this.stock,
    this.identity, {
    required this.approve,
    required this.saveToken,
    this.token,
    this.received,
    this.contacted,
  });

  Future<void> open(String address, {int port = syncPort}) async {
    if (address != '127.0.0.1' &&
        !privateIp(address) &&
        !tailAddress(address)) {
      throw const FormatException('Niedozwolony adres');
    }
    final tls = SecurityContext()
      ..useCertificateChainBytes(utf8.encode(identity['pem']))
      ..usePrivateKeyBytes(utf8.encode(identity['key']));
    server = await HttpServer.bindSecure(address, port, tls);
    server!.idleTimeout = const Duration(seconds: 15);
    server!.listen(_serve, onError: (_) {});
  }

  Future<void> close() async {
    _ticket = null;
    await server?.close(force: true);
    server = null;
  }

  String invite() {
    _ticket = secret();
    expires = DateTime.now().add(const Duration(minutes: 3));
    return jsonEncode({
      'app': 'filament-1',
      'host': server!.address.address,
      'port': server!.port,
      'pin': identity['pin'],
      'ticket': _ticket,
    });
  }

  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    try {
      final address = request.connectionInfo?.remoteAddress;
      if (address == null ||
          !acceptsPeer(server?.address.address ?? '', address.address) ||
          request.method != 'POST' ||
          request.contentLength < 0 ||
          request.contentLength > _limit) {
        response.statusCode = 403;
        return;
      }
      final path = request.uri.path;
      final auth = request.headers.value(HttpHeaders.authorizationHeader);
      final pairing = path == '/pair';
      if (pairing) {
        if (_ticket == null ||
            auth != 'Bearer $_ticket' ||
            !expires!.isAfter(DateTime.now()) ||
            request.contentLength > 512) {
          response.statusCode = 403;
          return;
        }
        _ticket = null;
      } else if (token == null || auth != 'Bearer $token') {
        response.statusCode = 403;
        return;
      }
      final body = obj(
        jsonDecode(
          await utf8.decoder
              .bind(request)
              .join()
              .timeout(const Duration(seconds: 20)),
        ),
      );
      Json data;
      if (pairing) {
        final code = str(body['code']);
        if (!RegExp(r'^\d{6}$').hasMatch(code) ||
            !await approve(
              code,
            ).timeout(const Duration(seconds: 80), onTimeout: () => false) ||
            server == null) {
          response.statusCode = 403;
          return;
        }
        final fresh = secret();
        await saveToken(fresh);
        token = fresh;
        data = {'token': fresh};
      } else if (path == '/read') {
        contacted?.call();
        final receipt = stock.local('receipt');
        data = {'seq': stock.sequence, 'operation': receipt?['id']};
        if (body['seq'] != stock.sequence) data['state'] = stock.snapshot();
      } else if (path == '/commit') {
        final id = body['operation'] as String;
        if (stock.local('receipt')?['id'] != id) {
          if (body['seq'] != stock.sequence) {
            response.statusCode = 409;
            return;
          }
          final next = patched(stock.snapshot(), obj(body['delta']));
          if (stateHash(next) != body['hash']) throw const FormatException();
          if (body['first'] == true) {
            stock.backupBeforeLink(fingerprint(token!));
          }
          stock.replaceShared(next, checkpoint: 'receipt', operation: id);
          received?.call();
        }
        data = {'seq': stock.sequence};
      } else {
        response.statusCode = 404;
        return;
      }
      final bytes = utf8.encode(jsonEncode(data));
      if (bytes.length > _limit) {
        response.statusCode = 413;
        return;
      }
      response.headers.contentType = ContentType.json;
      response.add(bytes);
    } catch (_) {
      response.statusCode = 400;
    } finally {
      try {
        await response.close();
      } catch (_) {}
    }
  }
}

class LanPeer {
  final Inventory stock;
  final String host, pin;
  final int port;
  String? token;
  LanPeer(
    this.stock,
    this.host,
    this.port,
    this.pin, {
    this.token,
    bool loopbackTest = false,
  }) {
    if ((!privateIp(host) &&
            !tailAddress(host) &&
            !(loopbackTest && host == '127.0.0.1')) ||
        port < 1 ||
        port > 65535 ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(pin)) {
      throw const FormatException();
    }
  }
  // The checkpoint is scoped to the pinned Windows certificate, not the
  // transport address. Changing routes therefore preserves offline edits.
  LanPeer atAddress(String address) =>
      LanPeer(stock, address, port, pin, token: token);

  Json get credentials => {
    'host': host,
    'port': port,
    'pin': pin,
    'token': token,
  };
  Future<Json> _post(String path, Json data, String credential) async {
    final client = HttpClient(context: SecurityContext(withTrustedRoots: false))
      ..findProxy = ((_) => 'DIRECT')
      ..connectionTimeout = const Duration(seconds: 6)
      ..badCertificateCallback = (cert, h, p) =>
          h == host && p == port && sha256.convert(cert.der).toString() == pin;
    try {
      final bytes = utf8.encode(jsonEncode(data));
      if (bytes.length > _limit) {
        throw LanFailure('Zbyt duży pakiet synchronizacji.');
      }
      final req = await client.postUrl(
        Uri(scheme: 'https', host: host, port: port, path: path),
      );
      req.followRedirects = false;
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $credential');
      req.contentLength = bytes.length;
      req.add(bytes);
      final res = await req.close().timeout(
        Duration(seconds: path == '/pair' ? 95 : 30),
      );
      if (res.statusCode == 403) {
        throw LanFailure('Brak autoryzacji lub wygasły kod. Sparuj ponownie.');
      }
      if (res.statusCode == 409) {
        throw LanFailure('Stan komputera zmienił się. Odśwież podgląd.');
      }
      if (res.statusCode != 200) {
        throw LanFailure('Odrzucono zmiany. Sprawdź zgodność wersji.');
      }
      final buffer = <int>[];
      await for (final part in res.timeout(const Duration(seconds: 20))) {
        if (buffer.length + part.length > _limit) throw const FormatException();
        buffer.addAll(part);
      }
      return obj(jsonDecode(utf8.decode(buffer)));
    } finally {
      client.close(force: true);
    }
  }

  Future<void> pair(String ticket, String code) async {
    final data = await _post('/pair', {'code': code}, ticket);
    token = data['token'] as String;
  }

  String? seq, localSeq;
  String get checkpoint => 'common:$pin';
  // Number of local transactions since the last confirmed common revision.
  // This includes edits to the same spool made in separate transactions.
  int? get waiting => stock.changesSince(checkpoint);

  DateTime? get lastSync {
    final t = stock.local('syncTime:$pin')?['ms'];
    return t is int ? DateTime.fromMillisecondsSinceEpoch(t) : null;
  }

  void _confirmed() {
    final now = DateTime.now();
    // Avoid a disk write for every idle poll.
    if (lastSync?.difference(now).abs().inMinutes != 0) {
      stock.remember('syncTime:$pin', {'ms': now.millisecondsSinceEpoch});
    }
  }

  Future<MergePreview?> inspect() async {
    final saved = stock.local(checkpoint);
    final queued = stock.local('pending:$pin');
    final response = await _post('/read', {
      'seq': queued == null ? (saved?['seq']) : null,
    }, token!);
    seq = response['seq'] as String;
    localSeq = stock.sequence;
    if (queued == null &&
        saved != null &&
        saved['seq'] == seq &&
        saved['local'] == localSeq) {
      _confirmed();
      return null;
    }
    Json base = obj(saved?['state']);
    final remote = obj(response['state'] ?? base);
    final phone = stock.snapshot();
    final acknowledged =
        queued != null && queued['operation'] == response['operation'];
    if (acknowledged) {
      // An interrupted response may leave this device with the pre-commit
      // state plus new offline changes. Diff against that exact state.
      // Using the merged state would misread PC-only inserts as deletions.
      if (saved?['operation'] == queued['operation']) {
        base = obj(queued['state']);
      } else if (queued['local'] == localSeq) {
        base = phone;
      } else if (queued['undo'] != null) {
        base = patched(obj(queued['state']), obj(queued['undo']));
      }
    }
    if ((saved != null || acknowledged) &&
        stateHash(phone) == stateHash(remote)) {
      stock.remember(checkpoint, {
        'state': phone,
        'seq': seq,
        'local': localSeq,
        'operation': response['operation'],
      });
      if (queued != null) stock.remember('pending:$pin', null);
      _confirmed();
      return null;
    }
    return MergePreview(
      base,
      phone,
      remote,
      first: saved == null && !acknowledged,
    );
  }

  Future<void> commit(MergePreview plan) async {
    if (!plan.ready || stock.sequence != localSeq || seq == null) {
      throw LanFailure('Zmieniono magazyn. Odśwież podgląd.');
    }
    final id = const Uuid().v4();
    if (plan.first) stock.backupBeforeLink(pin);
    stock.remember('pending:$pin', {
      'operation': id,
      'state': plan.result,
      'undo': delta(plan.result, plan.phone),
      'local': localSeq,
    });
    final reply = await _post('/commit', {
      'seq': seq,
      'delta': delta(plan.pc, plan.result),
      'operation': id,
      'hash': stateHash(plan.result),
      'first': plan.first,
    }, token!);
    if (stock.sequence != localSeq) {
      throw LanFailure(
        'Lokalne zmiany w trakcie zapisu. Ponów synchronizację.',
      );
    }
    stock.replaceShared(plan.result, checkpoint: checkpoint, operation: id);
    stock.remember(checkpoint, {
      'state': plan.result,
      'seq': reply['seq'],
      'operation': id,
      'local': stock.sequence,
    });
    stock.remember('pending:$pin', null);
    _confirmed();
  }
}
