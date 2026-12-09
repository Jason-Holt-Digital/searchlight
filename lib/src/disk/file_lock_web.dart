/// Web stand-in for the native file lock: `DiskCollection` needs a file
/// system, which the web does not have.
T withFileLock<T>(String path, T Function() body) =>
    throw UnsupportedError('DiskCollection needs dart:io and dart:ffi');

/// Web stand-in; see [withFileLock].
void syncDirectory(String path) =>
    throw UnsupportedError('DiskCollection needs dart:io and dart:ffi');
