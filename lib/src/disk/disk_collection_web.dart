import 'package:searchlight/src/disk/disk_collection.dart';
import 'package:searchlight/src/text/tokenizer.dart';

/// Web stand-in: a [DiskCollection] needs a file system, which the web does
/// not have.
DiskCollection openDiskCollection(String directory, {Tokenizer? tokenizer}) =>
    throw UnsupportedError('DiskCollection needs dart:io and dart:ffi');
