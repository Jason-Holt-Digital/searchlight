import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Does nothing on platforms with `dart:io` and `dart:ffi`; the web
/// stand-in throws [UnsupportedError].
void checkFileSystem() {}

/// Runs [body] while holding an exclusive lock on the file at [path],
/// creating the file when missing. Blocks while any other holder, in this
/// isolate, another isolate, or another process, has the lock.
///
/// `RandomAccessFile.lock` cannot serve here on POSIX: it takes `fcntl`
/// locks, which belong to the process, so two isolates of one process both
/// get them. `flock` locks belong to the open file, so each holder opens its
/// own. Windows `LockFileEx` locks belong to the handle already.
T withFileLock<T>(String path, T Function() body) {
  File(path).createSync();
  if (Platform.isWindows) {
    final file = File(path).openSync(mode: FileMode.append);
    try {
      file.lockSync(FileLock.blockingExclusive);
      return body();
    } finally {
      file.closeSync();
    }
  }
  final fd = _openReadOnly(path);
  try {
    var failures = 0;
    while (_libc.flock(fd, _lockExclusive) != 0) {
      // The VM's signal handlers restart interrupted calls, so a failure
      // that repeats is an error such as a file system without locks.
      if (++failures == 100) {
        throw FileSystemException('Cannot lock the file', path);
      }
    }
    return body();
  } finally {
    _libc.close(fd);
  }
}

/// Flushes the directory entries of [path] to disk, so a rename inside it
/// survives a power loss. Windows has no such call; NTFS journals renames.
void syncDirectory(String path) {
  if (Platform.isWindows) return;
  final fd = _openReadOnly(path);
  try {
    _libc.fsync(fd);
  } finally {
    _libc.close(fd);
  }
}

const _lockExclusive = 2;

int _openReadOnly(String path) {
  final native = path.toNativeUtf8();
  try {
    final fd = _libc.open(native, 0);
    if (fd < 0) throw FileSystemException('Cannot open', path);
    return fd;
  } finally {
    malloc.free(native);
  }
}

final _libc = _Libc(
  Platform.isAndroid
      ? DynamicLibrary.open('libc.so')
      : DynamicLibrary.process(),
);

final class _Libc {
  _Libc(DynamicLibrary lib)
      : open = lib.lookupFunction<Int32 Function(Pointer<Utf8>, Int32),
            int Function(Pointer<Utf8>, int)>('open'),
        flock = lib.lookupFunction<Int32 Function(Int32, Int32),
            int Function(int, int)>('flock'),
        fsync = lib
            .lookupFunction<Int32 Function(Int32), int Function(int)>('fsync'),
        close = lib
            .lookupFunction<Int32 Function(Int32), int Function(int)>('close');

  final int Function(Pointer<Utf8>, int) open;
  final int Function(int, int) flock;
  final int Function(int) fsync;
  final int Function(int) close;
}
