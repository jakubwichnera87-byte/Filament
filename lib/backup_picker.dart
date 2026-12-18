import 'dart:ffi';
import 'dart:typed_data';
import 'dart:io';
import 'dart:isolate';
import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:win32/win32.dart';

const _limit = 32 * 1024 * 1024;

String? _windowsPath() => using((arena) {
  final buffer = arena.pwstrBuffer(32768);
  final dialog = arena<OPENFILENAME>();
  dialog.ref
    ..lStructSize = sizeOf<OPENFILENAME>()
    ..hwndOwner = GetForegroundWindow()
    ..lpstrTitle = arena.pwstr('Kopia bazy SpoolPilot')
    ..lpstrFilter = arena.pwstr(
      'Kopia SpoolPilot (*.json)\u0000*.json\u0000\u0000',
    )
    ..lpstrFile = buffer
    ..nMaxFile = 32768
    ..Flags =
        OFN_FILEMUSTEXIST | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR | OFN_EXPLORER;
  if (GetOpenFileName(dialog)) return buffer.toDartString();
  final error = DynamicLibrary.open(
    'comdlg32.dll',
  ).lookupFunction<Uint32 Function(), int Function()>('CommDlgExtendedError');
  if (error() != 0) throw const FileSystemException();
  return null;
});

Future<Uint8List?> pickBackup() async {
  if (Platform.isAndroid) {
    return const MethodChannel(
      'filament/backup',
    ).invokeMethod<Uint8List>('pick');
  }
  if (!Platform.isWindows) throw UnsupportedError('Platform');
  final file = await Isolate.run(_windowsPath);
  if (file == null) return null;
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in File(file).openRead(0, _limit + 1)) {
    if (bytes.length + chunk.length > _limit) {
      throw PlatformException(code: 'size');
    }
    bytes.add(chunk);
  }
  return bytes.takeBytes();
}
