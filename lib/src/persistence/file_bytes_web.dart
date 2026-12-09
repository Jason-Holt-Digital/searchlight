import 'dart:typed_data';

/// Web stand-in: the web has no file system.
Future<void> writeFileBytes(String path, Uint8List data) async =>
    throw UnsupportedError('FileStorage needs dart:io');

/// Web stand-in: the web has no file system.
Future<Uint8List?> readFileBytes(String path) async =>
    throw UnsupportedError('FileStorage needs dart:io');
