import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:searchlight/src/disk/file_in_use.dart';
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

/// A segment file that this version cannot read: another format, or
/// damaged.
final class SegmentFormatException implements Exception {
  /// Creates the exception.
  const SegmentFormatException(this.path, this.message);

  /// The segment file.
  final String path;

  /// What did not match.
  final String message;

  @override
  String toString() => 'SegmentFormatException: $path $message';
}

/// Builds one segment file in memory from pages.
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
  var _tokenCount = 0;

  /// The number of documents added.
  int get docCount => _docCount;

  /// The number of words indexed over every document.
  int get tokenCount => _tokenCount;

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
        (occurrences[token.term] ??= []).addAll([
          token.position,
          token.start,
          token.end - token.start,
        ]);
        tokens++;
      }
      occurrences.forEach(
        (term, occ) =>
            (_postings[term] ??= _TermPostings()).add(doc, field, occ),
      );
    }
    _tokenCount += tokens;
    _docs
      ..u32(page)
      ..u32(tokens)
      ..u32(storedStart)
      ..u32(_stored.length - storedStart);
  }

  /// The segment file, as chunks to write in order.
  List<Uint8List> build() {
    final terms = [
      for (final term in _postings.keys) (term, utf8.encode(term)),
    ]..sort((a, b) => compareBytes(a.$2, b.$2));
    final dict = _Bytes();
    final blob = _Bytes();
    var postingsLength = 0;
    for (final (term, bytes) in terms) {
      final p = _postings[term]!;
      dict
        ..u32(blob.length)
        ..u32(p.df)
        ..u32(postingsLength)
        ..u32(p.bytes.length);
      blob.add(bytes);
      postingsLength += p.bytes.length;
    }
    final postings = Uint8List(postingsLength);
    var at = 0;
    for (final (term, _) in terms) {
      final bytes = _postings[term]!.bytes.view;
      postings.setAll(at, bytes);
      at += bytes.length;
    }
    return _file(_fields.keys, _docs.view, dict.view, blob.view, postings, [
      _stored.view,
    ]);
  }
}

/// A segment's sections that a merge reads.
typedef MergeInput = ({
  SegmentReader segment,
  Uint8List postings,
  Uint8List stored,
});

/// Merges [inputs] into one segment, their documents in order, as chunks to
/// write in order.
///
/// Terms are merged from the sorted dictionaries and postings copied with
/// shifted document numbers, so no text is analyzed again and memory stays
/// near the size of the inputs.
///
/// Throws [SegmentFormatException] when an input is damaged.
List<Uint8List> mergeSegments(List<MergeInput> inputs) {
  var reading = 0;
  try {
    return _decoding('', () => _merge(inputs, (i) => reading = i));
  } on SegmentFormatException catch (e) {
    throw SegmentFormatException(inputs[reading].segment.path, e.message);
  }
}

// Calls [reading] with the index of each input before decoding from it.
List<Uint8List> _merge(
  List<MergeInput> inputs,
  void Function(int input) reading,
) {
  final fields = <String, int>{};
  final fieldMaps = [
    for (final input in inputs)
      [
        for (final name in input.segment.fields)
          fields.putIfAbsent(name, () => fields.length),
      ],
  ];
  final docs = _Bytes();
  final stored = <Uint8List>[];
  final bases = <int>[];
  var docCount = 0;
  var storedLength = 0;
  for (final (i, input) in inputs.indexed) {
    reading(i);
    final segment = input.segment;
    final fieldMap = fieldMaps[i];
    var same = true;
    for (var f = 0; f < fieldMap.length && same; f++) {
      same = fieldMap[f] == f;
    }
    final out = same ? null : _Bytes();
    for (var doc = 0; doc < segment.docCount; doc++) {
      var start = segment._storedOffset(doc);
      var length = segment._doc(doc, 3);
      if (out != null) {
        final from = _Reader(input.stored, start);
        start = out.length;
        final count = from.varint();
        out.varint(count);
        for (var f = 0; f < count; f++) {
          out.varint(fieldMap[from.varint()]);
          final n = from.varint();
          out
            ..varint(n)
            ..add(Uint8List.sublistView(input.stored, from.pos, from.pos + n));
          from.pos += n;
        }
        length = out.length - start;
      }
      docs
        ..u32(segment.page(doc))
        ..u32(segment.tokens(doc))
        ..u32(storedLength + start)
        ..u32(length);
    }
    final section = out?.view ?? input.stored;
    stored.add(section);
    storedLength += section.length;
    bases.add(docCount);
    docCount += segment.docCount;
  }

  final dict = _Bytes();
  final blob = _Bytes();
  final postings = _Bytes()
    ..reserve(inputs.fold(0, (n, input) => n + input.postings.length));
  final next = List.filled(inputs.length, 0);
  while (true) {
    Uint8List? term;
    for (final (i, input) in inputs.indexed) {
      if (next[i] == input.segment.termCount) continue;
      reading(i);
      final candidate = input.segment.termBytes(next[i]);
      if (term == null || compareBytes(candidate, term) < 0) term = candidate;
    }
    if (term == null) break;
    final start = postings.length;
    var df = 0;
    var lastDoc = 0;
    for (final (i, input) in inputs.indexed) {
      reading(i);
      final segment = input.segment;
      if (next[i] == segment.termCount ||
          compareBytes(segment.termBytes(next[i]), term) != 0) {
        continue;
      }
      df += segment.df(next[i]);
      final (offset, length) = segment._postingsRange(next[i]);
      final from = _Reader(input.postings, offset);
      var doc = 0;
      while (from.pos < offset + length) {
        doc += from.varint();
        postings
          ..varint(bases[i] + doc - lastDoc)
          ..varint(fieldMaps[i][from.varint()]);
        lastDoc = bases[i] + doc;
        final count = from.varint();
        final occurrences = from.pos;
        for (var k = 0; k < count * 3; k++) {
          from.skip();
        }
        postings
          ..varint(count)
          ..add(Uint8List.sublistView(input.postings, occurrences, from.pos));
      }
      next[i]++;
    }
    dict
      ..u32(blob.length)
      ..u32(df)
      ..u32(start)
      ..u32(postings.length - start);
    blob.add(term);
  }
  return _file(
    fields.keys,
    docs.view,
    dict.view,
    blob.view,
    postings.view,
    stored,
  );
}

List<Uint8List> _file(
  Iterable<String> fieldNames,
  Uint8List docs,
  Uint8List dict,
  Uint8List terms,
  Uint8List postings,
  List<Uint8List> stored,
) {
  final fields = _Bytes()..varint(fieldNames.length);
  for (final name in fieldNames) {
    final bytes = utf8.encode(name);
    fields
      ..varint(bytes.length)
      ..add(bytes);
  }
  final sections = [
    (_fieldsSection, [fields.view]),
    (_docsSection, [docs]),
    (_dictSection, [dict]),
    (_termsSection, [terms]),
    (_postingsSection, [postings]),
    (_storedSection, stored),
  ];
  final head = ByteData(_headerBytes + sections.length * _sectionBytes)
    ..setUint32(0, _magic, Endian.little)
    ..setUint32(4, segmentFormatVersion, Endian.little)
    ..setUint32(8, sections.length, Endian.little);
  var offset = head.lengthInBytes;
  for (final (i, (id, chunks)) in sections.indexed) {
    final length = chunks.fold(0, (n, chunk) => n + chunk.length);
    final at = _headerBytes + i * _sectionBytes;
    head
      ..setUint32(at, id, Endian.little)
      ..setUint32(at + 4, offset, Endian.little)
      ..setUint32(at + 8, length, Endian.little);
    offset += length;
  }
  return [
    head.buffer.asUint8List(),
    for (final (_, chunks) in sections) ...chunks,
  ];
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
  /// [segmentFormatVersion] or is damaged, and [PathNotFoundException] when
  /// it is gone.
  factory SegmentReader.open(String path) {
    final raf = openForReading(path);
    try {
      final fileLength = raf.lengthSync();
      return _decoding(
        path,
        () => SegmentReader._parse(
          path,
          fileLength,
          (offset, length) => _readExactly(raf, offset, length, path),
        ),
      );
    } finally {
      raf.closeSync();
    }
  }

  factory SegmentReader._parse(
    String path,
    int fileLength,
    Uint8List Function(int offset, int length) read,
  ) {
    if (fileLength < _headerBytes) {
      throw SegmentFormatException(path, 'is too short');
    }
    // One read for the header and a table of up to 16 sections, one for
    // the metadata sections, which the builder writes next to each other.
    final head = read(
      0,
      math.min(fileLength, _headerBytes + 16 * _sectionBytes),
    );
    final header = ByteData.sublistView(head);
    if (header.getUint32(0, Endian.little) != _magic) {
      throw SegmentFormatException(path, 'is not a segment');
    }
    final version = header.getUint32(4, Endian.little);
    if (version != segmentFormatVersion) {
      throw SegmentFormatException(path, 'has format version $version');
    }
    final count = header.getUint32(8, Endian.little);
    final tableEnd = _headerBytes + count * _sectionBytes;
    if (tableEnd > fileLength) {
      throw SegmentFormatException(path, 'has a section table past its end');
    }
    final table = tableEnd <= head.length
        ? header
        : ByteData.sublistView(read(0, tableEnd));
    final sections = <int, (int, int)>{};
    for (var i = 0; i < count; i++) {
      final at = _headerBytes + i * _sectionBytes;
      final offset = table.getUint32(at + 4, Endian.little);
      final length = table.getUint32(at + 8, Endian.little);
      if (offset + length > fileLength) {
        throw SegmentFormatException(path, 'is truncated');
      }
      sections[table.getUint32(at, Endian.little)] = (offset, length);
    }
    (int, int) section(int id) =>
        sections[id] ?? (throw SegmentFormatException(path, 'lacks $id'));
    final meta = [
      for (final id in [
        _fieldsSection,
        _docsSection,
        _dictSection,
        _termsSection,
      ])
        section(id),
    ];
    final lo = meta.map((s) => s.$1).reduce(math.min);
    final hi = meta.map((s) => s.$1 + s.$2).reduce(math.max);
    final block = read(lo, hi - lo);
    Uint8List load(int id) {
      final (offset, length) = section(id);
      return Uint8List.sublistView(block, offset - lo, offset - lo + length);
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

  int _entry(int term, int field) =>
      _dict.getUint32(term * _termBytes + field * 4, Endian.little);

  /// The UTF-8 bytes of term [term].
  Uint8List termBytes(int term) {
    final end = term + 1 < termCount ? _entry(term + 1, 0) : _terms.length;
    return Uint8List.sublistView(_terms, _entry(term, 0), end);
  }

  /// Term [term] as a string.
  String term(int term) => _decoding(path, () => utf8.decode(termBytes(term)));

  /// The number of documents that hold term [term].
  int df(int term) => _entry(term, 1);

  (int, int) _postingsRange(int term) => (_entry(term, 2), _entry(term, 3));

  /// The terms equal to [key], or that begin with it when [prefix], as a
  /// half-open range of term indexes.
  (int, int) lookup(Uint8List key, {required bool prefix}) =>
      _decoding(path, () => _lookup(key, prefix: prefix));

  (int, int) _lookup(Uint8List key, {required bool prefix}) {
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

  Uint8List _readSection(
    RandomAccessFile file,
    int start,
    int sectionLength,
    int offset,
    int length,
  ) {
    if (offset + length > sectionLength) {
      throw SegmentFormatException(path, 'points past a section');
    }
    return _readExactly(file, start + offset, length, path);
  }

  /// The postings of term [term], read from [file] and checked against
  /// this segment's documents and fields.
  Postings postings(RandomAccessFile file, int term) => _decoding(path, () {
    final (offset, length) = _postingsRange(term);
    final bytes = _readSection(
      file,
      _postingsStart,
      _postingsLength,
      offset,
      length,
    );
    return Postings._decode(bytes, docCount, fields.length);
  });

  /// The whole postings section, read from [file].
  Uint8List readAllPostings(RandomAccessFile file) =>
      _readSection(file, _postingsStart, _postingsLength, 0, _postingsLength);

  /// The whole stored-text section, read from [file].
  Uint8List readAllStored(RandomAccessFile file) =>
      _readSection(file, _storedStart, _storedLength, 0, _storedLength);

  /// The stored text of document [doc] by field name, read from [file].
  Map<String, String> readStored(RandomAccessFile file, int doc) =>
      _decoding(path, () {
        final bytes = _readSection(
          file,
          _storedStart,
          _storedLength,
          _storedOffset(doc),
          _doc(doc, 3),
        );
        final r = _Reader(bytes, 0);
        final count = r.varint();
        final out = <String, String>{};
        for (var i = 0; i < count; i++) {
          final field = fields[r.varint()];
          final length = r.varint();
          out[field] = utf8.decode(
            Uint8List.sublistView(r.b, r.pos, r.pos + length),
          );
          r.pos += length;
        }
        return out;
      });
}

Uint8List _readExactly(
  RandomAccessFile file,
  int offset,
  int length,
  String path,
) {
  file.setPositionSync(offset);
  final bytes = file.readSync(length);
  if (bytes.length != length) {
    throw SegmentFormatException(path, 'is truncated');
  }
  return bytes;
}

T _decoding<T>(String path, T Function() decode) {
  try {
    return decode();
    // A damaged file fails decoding with RangeError (an index or varint
    // past the end) or FormatException (bad UTF-8). Callers branch on
    // SegmentFormatException alone.
    // ignore: avoid_catching_errors
  } on RangeError catch (e) {
    throw SegmentFormatException(path, 'is damaged: $e');
  } on FormatException catch (e) {
    throw SegmentFormatException(path, 'is damaged: $e');
  }
}

/// One term's postings decoded into flat arrays, sorted by document.
///
/// Entry `e` is document `docs[e]`, field `fields[e]`. Its occurrences are
/// the indexes from `occurrenceStart[e]` to `occurrenceStart[e + 1]` of
/// [positions], [starts], and [lengths], in word order.
final class Postings {
  Postings._(int entries, int occurrences)
    : docs = Int32List(entries),
      fields = Int32List(entries),
      occurrenceStart = Int32List(entries + 1),
      positions = Int32List(occurrences),
      starts = Int32List(occurrences),
      lengths = Int32List(occurrences);

  // Throws RangeError when an entry names a document or field the segment
  // does not have.
  factory Postings._decode(Uint8List bytes, int docCount, int fieldCount) {
    final r = _Reader(bytes, 0);
    var entries = 0;
    var occurrences = 0;
    while (r.pos < bytes.length) {
      r
        ..skip()
        ..skip();
      final count = r.varint();
      for (var i = 0; i < count * 3; i++) {
        r.skip();
      }
      entries++;
      occurrences += count;
    }
    final p = Postings._(entries, occurrences);
    r.pos = 0;
    var doc = 0;
    var o = 0;
    for (var e = 0; e < entries; e++) {
      doc += r.varint();
      final field = r.varint();
      RangeError.checkValidIndex(doc, null, 'document', docCount);
      RangeError.checkValidIndex(field, null, 'field', fieldCount);
      p.docs[e] = doc;
      p.fields[e] = field;
      p.occurrenceStart[e] = o;
      final count = r.varint();
      var position = 0;
      var start = 0;
      for (var i = 0; i < count; i++, o++) {
        position += r.varint();
        start += r.varint();
        p.positions[o] = position;
        p.starts[o] = start;
        p.lengths[o] = r.varint();
      }
    }
    p.occurrenceStart[entries] = o;
    return p;
  }

  /// The document of each entry.
  final Int32List docs;

  /// The field index of each entry.
  final Int32List fields;

  /// Where each entry's occurrences begin, plus the total at the end.
  final Int32List occurrenceStart;

  /// Word position of each occurrence.
  final Int32List positions;

  /// UTF-16 start offset of each occurrence.
  final Int32List starts;

  /// UTF-16 length of each occurrence.
  final Int32List lengths;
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

  void reserve(int n) => _reserve(n);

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

  void skip() {
    while (b[pos++] >= 0x80) {}
  }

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
