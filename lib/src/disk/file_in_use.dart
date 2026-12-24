import 'dart:io';

// ERROR_ACCESS_DENIED and ERROR_SHARING_VIOLATION. Windows reports the first
// when a rename would replace an open file, and also when permission is
// missing, so a refusal that lasts is rethrown.
const _refusals = {5, 32};

const _longestWait = Duration(milliseconds: 128);

/// Runs [action], which opens or replaces a file. Windows refuses to replace
/// a file while it is open, and to open one while it is being replaced or
/// deleted, so there a refused [action] runs again after 1 ms, 2 ms and so on
/// up to 128 ms, about a quarter of a second in all.
///
/// Tests pass [windows] and [pause].
T retryWhileInUse<T>(
  T Function() action, {
  bool? windows,
  void Function(Duration) pause = sleep,
}) {
  if (!(windows ?? Platform.isWindows)) return action();
  for (var wait = const Duration(milliseconds: 1); ; wait *= 2) {
    try {
      return action();
    } on FileSystemException catch (e) {
      if (wait > _longestWait || !_refusals.contains(e.osError?.errorCode)) {
        rethrow;
      }
    }
    pause(wait);
  }
}

/// Opens the file at [path] for reading, through [retryWhileInUse].
RandomAccessFile openForReading(String path) =>
    retryWhileInUse(() => File(path).openSync());
