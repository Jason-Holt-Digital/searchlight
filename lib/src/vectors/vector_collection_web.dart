import 'package:searchlight/src/vectors/vector_collection.dart';

/// Web stand-in: a stored [VectorCollection] needs a file system, which the
/// web does not have. [VectorCollection.memory] works everywhere.
VectorCollection openVectorCollection(String directory, VectorSpec spec) =>
    throw UnsupportedError('VectorCollection.open needs dart:io');
