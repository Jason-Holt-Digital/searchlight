import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:searchlight/src/text/tokenizer.dart';

/// Version of the segment file layout. A reader refuses any other version.
const segmentFormatVersion = 1;

// "SLSG", little-endian.
const _magic = 0x47534c53;
const _headerBytes = 16;
const _sectionBytes = 12;
const _docBytes = 16;
const _termBytes = 16;

// Section ids. Readers skip ids they do not know, so a later writer can add
// a section, such as vectors, that older readers of this version ignore.
const _fieldsSection = 1;
const _docsSection = 2;
const _dictSection = 3;
const _termsSection = 4;
const _postingsSection = 5;
const _storedSection = 6;

/// A segment file that this version cannot read.
final class SegmentFormatException implements Exception {
  /// Creates the exception.
  const SegmentFormatException(this.message);

  /// What did not match.
  final String message;

  @override
  String toString() => 'SegmentFormatException: $message';
}

/// Builds one segment file in memory: from pages, or by appending other
/// segments in order.
///
/// Layout, all integers little-endian:
///
/// - Header: magic, format version, section count, reserved (4 x u32).
/// - Section table: id, offset, length (3 x u32) per section.
/// - fields: the field names (varint count, then varint length + UTF-8).
/// - docs: per document page, token count, stored offset, stored length
///   (4 x u32).
/// - dict: per term, sorted by UTF-8 bytes: term offset, document frequency,
///   postings offset, postings length (4 x u32).
/// - terms: the UTF-8 term bytes the dict points into.
/// - postings: per term, entries sorted by document. Each entry is varints:
///   document delta, field, occurrence count, then per occurrence the word
///   position delta, start offset delta, and length in UTF-16 code units.
/// - stored: per document, varint field count, then per field the field
///   index, the UTF-8 length, and the text.
final class SegmentBuilder {
  /// Creates an empty builder that analyzes text with [tokenizer].
  SegmentBuilder(Tokenizer tokenizer) : _tokenizer = tokenizer;

  final Tokenizer _tokenizer;
  final _fields = <String, int>{};
  final _docs = _Bytes();
  final _stored = _Bytes();
  final _postings = <String, _TermPostings>{};
  var _docCount = 0;

  int _field(String name) => _fields.putIfAbsent(name, () => _fields.length);

  /// Analyzes and adds one page.
  void addPage(int page, Map<String, String> fields) {
    final doc = _docCount++;
    final storedStart = _stored.length;
    var tokens = 0;
    _stored.varint(fields.length);
    for (final MapEntry(key: name, value: text) in fields.entries) {
      final field = _field(name);
      final bytes = utf8.encode(text);
      _stored
        ..varint(field)
        ..varint(bytes.length)
        ..add(bytes);
      final occurrences = <String, List<int>>{};
      for (final token in _tokenizer.analyze(text, keepStopWords: true)) {
        (occurrences[token.term] ??= [])
            .addAll([token.position, token.start, token.end - token.start]);
        tokens++;
      }
      occurrences.forEach(
        (term, occ) =>
            (_postings[term] ??= _TermPostings()).add(doc, field, occ),
      );
    }
    _docs
      ..u32(page)
      ..u32(tokens)
      ..u32(storedStart)
      ..u32(_stored.length - storedStart);
  }

  /// Appends every document of [segment], whose postings and stored
  /// sections are [postings] and [stored], after the documents added so far.
  void addSegment(SegmentReader segment, Uint8List postings, Uint8List stored) {
    final base = _docCount;
    final fieldMap = [for (final name in segment.fields) _field(name)];
    for (var doc = 0; doc < segment.docCount; doc++) {
      final storedStart = _stored.length;
      final r = _Reader(stored, segment._storedOffset(doc));
      final count = r.varint();
      _stored.varint(count);
      for (var i = 0; i < count; i++) {
        final field = fieldMap[r.varint()];
        final length = r.varint();
        _stored
          ..varint(field)
          ..varint(length)
          ..add(Uint8List.sublistView(stored, r.pos, r.pos + length));
        r.pos += length;
      }
      _docs
        ..u32(segment.page(doc))
        ..u32(segment.tokens(doc))
        ..u32(storedStart)
        ..u32(_stored.length - storedStart);
    }
    _docCount += segment.docCount;
    for (var t = 0; t < segment.termCount; t++) {
      final target = _postings[segment.term(t)] ??= _TermPostings();
      final (offset, length) = segment._postingsRange(t);
      forEachPosting(
        Uint8List.sublistView(postings, offset, offset + length),
        (doc, field, occ) => target.add(base + doc, fieldMap[field], occ),
      );
    }
  }

  /// The segment file bytes.
  Uint8List build() {
    final terms = [
      for (final term in _postings.keys) (term, utf8.encode(term)),
    ]..sort((a, b) => compareBytes(a.$2, b.$2));
    final dict = _Bytes();
    final blob = _Bytes();
    final postings = _Bytes();
    for (final (term, bytes) in terms) {
      final p = _postings[term]!;
      dict
        ..u32(blob.length)
        ..u32(p.df)
        ..u32(postings.length)
        ..u32(p.bytes.length);
      blob.add(bytes);
      postings.add(p.bytes.view);
    }
    final fields = _Bytes()..varint(_fields.length);
    for (final name in _fields.keys) {
      final bytes = utf8.encode(name);
      fields
        ..varint(bytes.length)
        ..add(bytes);
    }
    final sections = [
      (_fieldsSection, fields),
      (_docsSection, _docs),
      (_dictSection, dict),
      (_termsSection, blob),
      (_postingsSection, postings),
      (_storedSection, _stored),
    ];
    final out = _Bytes()
      ..u32(_magic)
      ..u32(segmentFormatVersion)
      ..u32(sections.length)
      ..u32(0);
    var offset = _headerBytes + sections.length * _sectionBytes;
    for (final (id, section) in sections) {
      out
        ..u32(id)
        ..u32(offset)
        ..u32(section.length);
      offset += section.length;
    }
    for (final (_, section) in sections) {
      out.add(section.view);
    }
    return out.view;
  }
}

/// A segment's metadata, held in memory: fields, documents, and the term
/// dictionary. Postings and stored text stay on disk and are read on demand.
final class SegmentReader {
  SegmentReader._(
    this.path,
    this.fields,
    this._docs,
    this._dict,
    this._terms,
    this._postingsStart,
    this._postingsLength,
    this._storedStart,
    this._storedLength,
  );

  /// Reads the metadata of the segment file at [path].
  ///
  /// Throws [SegmentFormatException] when the file is not a segment of
  /// [segmentFormatVersion], and [PathNotFoundException] when it is gone.
  factory SegmentReader.open(String path) {
    final raf = File(path).openSync();
    try {
      return SegmentReader._parse(path, raf.lengthSync(), (offset, length) {
        raf.setPositionSync(offset);
        return raf.readSync(length);
      });
    } finally {
      raf.closeSync();
    }
  }

  /// The metadata of segment [bytes] that were just written to [path].
  factory SegmentReader.fromBytes(String path, Uint8List bytes) =>
      SegmentReader._parse(
        path,
        bytes.length,
        (offset, length) => Uint8List.fromList(
          Uint8List.sublistView(bytes, offset, offset + length),
        ),
      );

  factory SegmentReader._parse(
    String path,
    int fileLength,
    Uint8List Function(int offset, int length) read,
  ) {
    if (fileLength < _headerBytes) {
      throw SegmentFormatException('$path is too short');
    }
    final header = ByteData.sublistView(read(0, _headerBytes));
    if (header.getUint32(0, Endian.little) != _magic) {
      throw SegmentFormatException('$path is not a segment');
    }
    final version = header.getUint32(4, Endian.little);
    if (version != segmentFormatVersion) {
      throw SegmentFormatException('$path has format version $version');
    }
    final count = header.getUint32(8, Endian.little);
    final table =
        ByteData.sublistView(read(_headerBytes, count * _sectionBytes));
    final sections = <int, (int, int)>{};
    for (var i = 0; i < count; i++) {
      final at = i * _sectionBytes;
      final offset = table.getUint32(at + 4, Endian.little);
      final length = table.getUint32(at + 8, Endian.little);
      if (offset + length > fileLength) {
        throw SegmentFormatException('$path is truncated');
      }
      sections[table.getUint32(at, Endian.little)] = (offset, length);
    }
    (int, int) section(int id) =>
        sections[id] ?? (throw SegmentFormatException('$path lacks $id'));
    Uint8List load(int id) {
      final (offset, length) = section(id);
      return read(offset, length);
    }

    final fieldBytes = _Reader(load(_fieldsSection), 0);
    final fields = List.generate(fieldBytes.varint(), (_) {
      final length = fieldBytes.varint();
      final name = utf8.decode(
        Uint8List.sublistView(
          fieldBytes.b,
          fieldBytes.pos,
          fieldBytes.pos + length,
        ),
      );
      fieldBytes.pos += length;
      return name;
    });
    final (postingsStart, postingsLength) = section(_postingsSection);
    final (storedStart, storedLength) = section(_storedSection);
    return SegmentReader._(
      path,
      List.unmodifiable(fields),
      ByteData.sublistView(load(_docsSection)),
      ByteData.sublistView(load(_dictSection)),
      load(_termsSection),
      postingsStart,
      postingsLength,
      storedStart,
      storedLength,
    );
  }

  /// The file this segment was read from.
  final String path;

  /// Field names; postings and stored text refer to them by index.
  final List<String> fields;

  final ByteData _docs;
  final ByteData _dict;
  final Uint8List _terms;
  final int _postingsStart;
  final int _postingsLength;
  final int _storedStart;
  final int _storedLength;

  /// Number of documents.
  int get docCount => _docs.lengthInBytes ~/ _docBytes;

  /// Number of distinct terms.
  int get termCount => _dict.lengthInBytes ~/ _termBytes;

  int _doc(int doc, int field) =>
      _docs.getUint32(doc * _docBytes + field * 4, Endian.little);

  /// The page number of document [doc].
  int page(int doc) => _doc(doc, 0);

  /// The number of words indexed for document [doc], over all its fields.
  int tokens(int doc) => _doc(doc, 1);

  int _storedOffset(int doc) => _doc(doc, 2);

  /// The number of words indexed over every document.
  late final int totalTokens = () {
    var sum = 0;
    for (var doc = 0; doc < docCount; doc++) {
      sum += tokens(doc);
    }
    return sum;
  }();

  int _entry(int term, int field) =>
      _dict.getUint32(term * _termBytes + field * 4, Endian.little);

  /// The UTF-8 bytes of term [term].
  Uint8List termBytes(int term) {
    final end = term + 1 < termCount ? _entry(term + 1, 0) : _terms.length;
    return Uint8List.sublistView(_terms, _entry(term, 0), end);
  }

  /// Term [term] as a string.
  String term(int term) => utf8.decode(termBytes(term));

  /// The number of documents that hold term [term].
  int df(int term) => _entry(term, 1);

  (int, int) _postingsRange(int term) => (_entry(term, 2), _entry(term, 3));

  /// The terms equal to [key], or that begin with it when [prefix], as a
  /// half-open range of term indexes.
  (int, int) lookup(Uint8List key, {required bool prefix}) {
    var lo = 0;
    var hi = termCount;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (compareBytes(termBytes(mid), key) < 0) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    if (!prefix) {
      final found = lo < termCount && compareBytes(termBytes(lo), key) == 0;
      return (lo, found ? lo + 1 : lo);
    }
    var end = lo;
    while (end < termCount && _startsWith(termBytes(end), key)) {
      end++;
    }
    return (lo, end);
  }

  /// The postings of term [term], read from [file].
  Uint8List readPostings(RandomAccessFile file, int term) {
    final (offset, length) = _postingsRange(term);
    file.setPositionSync(_postingsStart + offset);
    return file.readSync(length);
  }

  /// The whole postings section, read from [file].
  Uint8List readAllPostings(RandomAccessFile file) {
    file.setPositionSync(_postingsStart);
    return file.readSync(_postingsLength);
  }

  /// The whole stored-text section, read from [file].
  Uint8List readAllStored(RandomAccessFile file) {
    file.setPositionSync(_storedStart);
    return file.readSync(_storedLength);
  }

  /// The stored text of document [doc] by field name, read from [file].
  Map<String, String> readStored(RandomAccessFile file, int doc) {
    file.setPositionSync(_storedStart + _storedOffset(doc));
    final r = _Reader(file.readSync(_doc(doc, 3)), 0);
    final count = r.varint();
    final out = <String, String>{};
    for (var i = 0; i < count; i++) {
      final field = fields[r.varint()];
      final length = r.varint();
      out[field] =
          utf8.decode(Uint8List.sublistView(r.b, r.pos, r.pos + length));
      r.pos += length;
    }
    return out;
  }
}

/// Calls [f] for each entry of one term's [postings]: the document, the
/// field index, and the occurrences as flat (position, start, length)
/// triples.
void forEachPosting(
  Uint8List postings,
  void Function(int doc, int field, List<int> occurrences) f,
) {
  final r = _Reader(postings, 0);
  var doc = 0;
  while (r.pos < postings.length) {
    doc += r.varint();
    final field = r.varint();
    final count = r.varint();
    final occ = List<int>.filled(count * 3, 0);
    var position = 0;
    var start = 0;
    for (var i = 0; i < count * 3; i += 3) {
      position += r.varint();
      start += r.varint();
      occ[i] = position;
      occ[i + 1] = start;
      occ[i + 2] = r.varint();
    }
    f(doc, field, occ);
  }
}

/// Compares byte strings in lexicographic order.
int compareBytes(List<int> a, List<int> b) {
  final n = a.length < b.length ? a.length : b.length;
  for (var i = 0; i < n; i++) {
    if (a[i] != b[i]) return a[i] - b[i];
  }
  return a.length - b.length;
}

bool _startsWith(Uint8List bytes, Uint8List prefix) {
  if (bytes.length < prefix.length) return false;
  for (var i = 0; i < prefix.length; i++) {
    if (bytes[i] != prefix[i]) return false;
  }
  return true;
}

final class _TermPostings {
  final bytes = _Bytes();
  int df = 0;
  var _lastDoc = -1;

  void add(int doc, int field, List<int> occurrences) {
    if (doc != _lastDoc) df++;
    bytes
      ..varint(doc - (_lastDoc < 0 ? 0 : _lastDoc))
      ..varint(field)
      ..varint(occurrences.length ~/ 3);
    _lastDoc = doc;
    var position = 0;
    var start = 0;
    for (var i = 0; i < occurrences.length; i += 3) {
      bytes
        ..varint(occurrences[i] - position)
        ..varint(occurrences[i + 1] - start)
        ..varint(occurrences[i + 2]);
      position = occurrences[i];
      start = occurrences[i + 1];
    }
  }
}

final class _Bytes {
  var _buf = Uint8List(16);
  int length = 0;

  Uint8List get view => Uint8List.sublistView(_buf, 0, length);

  void _reserve(int n) {
    if (length + n <= _buf.length) return;
    var size = _buf.length * 2;
    while (size < length + n) {
      size *= 2;
    }
    _buf = Uint8List(size)..setRange(0, length, _buf);
  }

  void varint(int v) {
    _reserve(10);
    var rest = v;
    while (rest >= 0x80) {
      _buf[length++] = (rest & 0x7f) | 0x80;
      rest >>= 7;
    }
    _buf[length++] = rest;
  }

  void u32(int v) {
    _reserve(4);
    _buf
      ..[length++] = v & 0xff
      ..[length++] = (v >> 8) & 0xff
      ..[length++] = (v >> 16) & 0xff
      ..[length++] = (v >> 24) & 0xff;
  }

  void add(List<int> bytes) {
    _reserve(bytes.length);
    _buf.setRange(length, length + bytes.length, bytes);
    length += bytes.length;
  }
}

final class _Reader {
  _Reader(this.b, this.pos);

  final Uint8List b;
  int pos;

  int varint() {
    var v = 0;
    var shift = 0;
    while (true) {
      final c = b[pos++];
      v |= (c & 0x7f) << shift;
      if (c < 0x80) return v;
      shift += 7;
    }
  }
}
