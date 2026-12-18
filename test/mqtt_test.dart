import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:filament/cloud.dart';
import 'package:filament/model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mqtt_client/mqtt_server_client.dart';

// An ephemeral TLS broker exercises the real MQTT client. It has no route to a
// printer. Short packets here use the single-byte MQTT length encoding.
void main() {
  test(
    'MQTT authenticates, subscribes, requests status only and receives telemetry',
    () async {
      final dir = await Directory.systemTemp.createTemp('filament-tls');
      addTearDown(() => dir.delete(recursive: true));
      final key = '${dir.path}/key.pem';
      final crt = '${dir.path}/cert.pem';
      final result = await Process.run('openssl', [
        'req',
        '-x509',
        '-newkey',
        'rsa:2048',
        '-nodes',
        '-days',
        '1',
        '-subj',
        '/CN=localhost',
        '-addext',
        'subjectAltName=IP:127.0.0.1',
        '-keyout',
        key,
        '-out',
        crt,
      ]);
      expect(result.exitCode, 0, reason: result.stderr.toString());
      final tls = SecurityContext()
        ..useCertificateChain(crt)
        ..usePrivateKey(key);
      final trust = SecurityContext()..setTrustedCertificates(crt);
      final broker = await SecureServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
        tls,
      );
      addTearDown(broker.close);
      final service = MqttService.forTest(
        (name) => MqttServerClient.withPort(
          '127.0.0.1',
          name,
          broker.port,
          maxConnectionAttempts: 1,
        )..securityContext = trust,
      );
      addTearDown(service.close);
      final report = Completer<Json>();
      final messages = <int>[];
      final statuses = <String>[];
      final connected = broker.first;
      final stream = service.listen(
        'AA',
        'u_1',
        'demo',
        (j) => report.complete(j),
        (s, ok) => statuses.add(s),
      );
      final socket = await connected.timeout(const Duration(seconds: 5));
      addTearDown(socket.destroy);
      const topic = 'device/AA/report';
      final buf = <int>[];
      socket.listen((packet) {
        buf.addAll(packet);
        while (buf.length >= 2 && buf.length >= buf[1] + 2) {
          final type = buf.first >> 4;
          final data = buf.sublist(2, buf[1] + 2);
          buf.removeRange(0, buf[1] + 2);
          messages.add(type);
          switch (type) {
            case 1:
              expect(data[6], 4);
              expect(String.fromCharCodes(data), contains('u_1'));
              expect(String.fromCharCodes(data), endsWith('demo'));
              socket.add([0x20, 2, 0, 0]);
            case 8:
              expect(utf8.decode(data.sublist(4, data.length - 1)), topic);
              socket.add([0x90, 3, data[0], data[1], 0]);
            case 3:
              final len = data[1];
              expect(
                utf8.decode(data.sublist(2, len + 2)),
                'device/AA/request',
              );
              final request = jsonDecode(utf8.decode(data.sublist(len + 2)));
              expect(request, {
                'pushing': {'command': 'pushall', 'sequence_id': '0'},
              });
              final body = [
                0,
                topic.length,
                ...utf8.encode(topic),
                ...utf8.encode(
                  '{"print":{"gcode_state":"RUNNING","layer_num":42}}',
                ),
              ];
              socket.add([0x30, body.length, ...body]);
          }
        }
      });
      await stream;
      final data = await report.future.timeout(const Duration(seconds: 5));
      expect(data['layer_num'], 42);
      expect(messages, [1, 8, 3]);
      expect(statuses.last, 'Połączono');
      service.close();
    },
    skip: Platform.isWindows
        ? 'Local TLS fixture requires the OpenSSL command-line tools.'
        : false,
  );
}
