/// Web stand-in: `DiskCollection` needs a file system, which the web does
/// not have, so opening one throws here before it touches `dart:io`.
Never checkFileSystem() =>
    throw UnsupportedError('DiskCollection needs dart:io and dart:ffi');

/// Web stand-in; unreachable after [checkFileSystem].
T withFileLock<T>(String path, T Function() body) => checkFileSystem();

/// Web stand-in; unreachable after [checkFileSystem].
void syncDirectory(String path) => checkFileSystem();
