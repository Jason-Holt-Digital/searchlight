import 'dart:io';
import 'dart:typed_data';

/// Writes [data] to the file at [path], replacing it.
Future<void> writeFileBytes(String path, Uint8List data) async {
  await File(path).writeAsBytes(data);
}

/// The bytes of the file at [path], or null when there is no file.
Future<Uint8List?> readFileBytes(String path) async {
  final file = File(path);
  if (!file.existsSync()) return null;
  return file.readAsBytes();
}
