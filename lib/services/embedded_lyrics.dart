import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';

import 'audio_tag_writer.dart';

final RegExp _syncedLyricHint = RegExp(
  r'\[\d{1,2}:\d{2}(?:[.:]\d{1,3})?\]|<tt\b|<p\b[^>]*\bbegin=',
  caseSensitive: false,
);
final RegExp _vorbisLangPrefix = RegExp(r'^[a-zA-Z]{3}\|\|');

String? _normalizeEmbeddedLyricText(String? raw, {bool stripLangPrefix = false}) {
  if (raw == null) return null;
  var text = raw.trim();
  if (stripLangPrefix && _vorbisLangPrefix.hasMatch(text)) {
    text = text.replaceFirst(_vorbisLangPrefix, '').trim();
  }
  return text.isEmpty ? null : text;
}

String? _pickBestEmbeddedLyric(List<String> candidates) {
  if (candidates.isEmpty) return null;
  for (final c in candidates) {
    if (_syncedLyricHint.hasMatch(c)) return c;
  }
  return candidates.first;
}

String? extractEmbeddedLyricsFromFile(File file) {
  try {
    final raw = readAllMetadata(file, getImage: false);
    final candidates = <String>[];
    void add(String? value, {bool stripLangPrefix = false}) {
      final cleaned = _normalizeEmbeddedLyricText(
        value,
        stripLangPrefix: stripLangPrefix,
      );
      if (cleaned != null && !candidates.contains(cleaned)) {
        candidates.add(cleaned);
      }
    }

    if (raw is VorbisMetadata) {
      add(raw.unknowns['SYNCEDLYRICS'], stripLangPrefix: true);
      add(raw.lyric);
      add(raw.unknowns['LYRICS']);
      add(raw.unknowns['UNSYNCEDLYRICS'], stripLangPrefix: true);
      add(raw.unknowns['UNSYNCHRONIZEDLYRICS'], stripLangPrefix: true);
      add(raw.unknowns['LYRIC'], stripLangPrefix: true);
    } else if (raw is Mp3Metadata) {
      String? lookupCustom(String target) {
        for (final entry in raw.customMetadata.entries) {
          if (entry.key.trim().toUpperCase() == target) {
            return entry.value;
          }
        }
        return null;
      }

      add(lookupCustom('SYNCEDLYRICS'), stripLangPrefix: true);
      add(raw.lyric);
      add(lookupCustom('LYRICS'));
      add(lookupCustom('UNSYNCEDLYRICS'), stripLangPrefix: true);
      add(lookupCustom('UNSYNCHRONIZEDLYRICS'), stripLangPrefix: true);
      add(lookupCustom('LYRIC'), stripLangPrefix: true);
    } else if (raw is Mp4Metadata) {
      add(raw.lyrics);
    } else if (raw is ApeMetadata) {
      add(raw.lyric);
    }
    final picked = _pickBestEmbeddedLyric(candidates);
    if (picked != null) return picked;
  } catch (_) {}
  return _normalizeEmbeddedLyricText(readMetadata(file, getImage: false).lyrics);
}

Future<String?> readEmbeddedLyrics(File file) =>
    Isolate.run(() => extractEmbeddedLyricsFromFile(file));

Future<int> writeEmbeddedLyrics(
  File file, {
  required DateTime dateAdded,
  required String? lyrics,
}) => runAudioFileEdit(
  () => _writeEmbeddedLyrics(file, dateAdded: dateAdded, lyrics: lyrics),
);

Future<int> _writeEmbeddedLyrics(
  File file, {
  required DateTime dateAdded,
  required String? lyrics,
}) async {
  final expected = lyrics?.trim() ?? '';
  final before = extractEmbeddedLyricsFromFile(file) ?? '';
  if (before == expected) return file.length();
  final raw = readAllMetadata(file, getImage: false);
  bool matches(AudioMetadata tags) => (tags.lyrics?.trim() ?? '') == expected;

  if (raw is Mp3Metadata ||
      (raw is VorbisMetadata && file.path.toLowerCase().endsWith('.flac'))) {
    return rewriteVerifiedAudioFile(
      file,
      dateAdded: dateAdded,
      rewrite: (source, staged) => raw is Mp3Metadata
          ? _rewriteId3Lyrics(source, staged, expected, raw)
          : _rewriteFlacLyrics(source, staged, expected),
      verify: (staged) => matches(readMetadata(staged, getImage: false)),
    );
  }
  if (raw is Mp4Metadata || raw is ApeMetadata) {
    return writeAudioTags(
      file,
      dateAdded: dateAdded,
      update: (tags) => tags.setLyrics(expected.isEmpty ? null : expected),
      verify: matches,
    );
  }
  throw const FormatException(
    'This audio format cannot store lyrics in the app.',
  );
}

Future<void> _rewriteId3Lyrics(
  File file,
  File destination,
  String lyrics,
  Mp3Metadata metadata,
) async {
  final probe = file.openSync();
  final bool hasOnlyId3v1;
  try {
    hasOnlyId3v1 =
        !MP3Parser.hasID3v2Tag(probe) && MP3Parser.hasID3v1Tag(probe);
  } finally {
    probe.closeSync();
  }
  if (hasOnlyId3v1) {
    // Keep legacy artist and title readable once ID3v2 takes precedence.
    final upgraded = File('${destination.path}.id3v4');
    await writeStreamingId3(file, upgraded, metadata);
    await _rewriteId3Lyrics(upgraded, destination, lyrics, metadata);
    return;
  }
  final frames = BytesBuilder(copy: false);
  final input = await file.open();
  var audioOffset = 0;
  var version = 4;
  try {
    final header = await input.read(10);
    if (header.length == 10 &&
        ascii.decode(header.take(3).toList(), allowInvalid: true) == 'ID3') {
      version = header[3];
      final flags = header[5];
      if ((version != 3 && version != 4) || (flags & 0x80) != 0) {
        throw const FormatException(
          'This older ID3 tag cannot be safely edited.',
        );
      }
      final size = _readSyncSafe(header, 6);
      audioOffset = 10 + size + (version == 4 && (flags & 0x10) != 0 ? 10 : 0);
      if (size > 32 * 1024 * 1024 || audioOffset > await input.length()) {
        throw const FormatException('Invalid ID3 tag size.');
      }
      final body = await _readExactly(input, size);
      var position = 0;
      if ((flags & 0x40) != 0) {
        position = version == 4
            ? _readSyncSafe(body, 0)
            : 4 + _readUint32(body, 0);
        if (position < 4 || position > body.length) {
          throw const FormatException('Invalid extended ID3 header.');
        }
      }
      while (position + 10 <= body.length && body[position] != 0) {
        final id = String.fromCharCodes(body.sublist(position, position + 4));
        final size = version == 4
            ? _readSyncSafe(body, position + 4)
            : _readUint32(body, position + 4);
        final end = position + 10 + size;
        if (!RegExp(r'^[A-Z0-9]{4}$').hasMatch(id) || end > body.length) {
          throw const FormatException('Invalid ID3 frame.');
        }
        if (id != 'USLT') {
          frames.add(Uint8List.sublistView(body, position, end));
        }
        position = end;
      }
      if (body.skip(position).any((byte) => byte != 0)) {
        throw const FormatException('Invalid ID3 padding.');
      }
    }
  } finally {
    await input.close();
  }
  if (lyrics.isNotEmpty) {
    // ID3v2.3 uses UTF-16 with a BOM. ID3v2.4 also permits UTF-8.
    final payload = version == 4
        ? [3, ...ascii.encode('und'), 0, ...utf8.encode(lyrics)]
        : [
            1,
            ...ascii.encode('und'),
            0,
            0,
            0xff,
            0xfe,
            for (final unit in lyrics.codeUnits) ...[unit & 255, unit >> 8],
          ];
    frames
      ..add(ascii.encode('USLT'))
      ..add(version == 4 ? _syncSafe(payload.length) : _uint32(payload.length))
      ..add(const [0, 0])
      ..add(payload);
  }
  final prefix = [
    ...ascii.encode('ID3'),
    version,
    0,
    0,
    ..._syncSafe(frames.length),
    ...frames.takeBytes(),
  ];
  await _rewritePrefix(file, destination, audioOffset, prefix);
}

Future<void> _rewriteFlacLyrics(
  File file,
  File destination,
  String lyrics,
) async {
  final blocks = <({int type, Uint8List data})>[];
  final input = await file.open();
  late final int audioOffset;
  try {
    if (String.fromCharCodes(await _readExactly(input, 4)) != 'fLaC') {
      throw const FormatException('Invalid FLAC header.');
    }
    var last = false;
    while (!last) {
      final header = await _readExactly(input, 4);
      last = (header[0] & 0x80) != 0;
      final type = header[0] & 0x7f;
      final size = (header[1] << 16) | (header[2] << 8) | header[3];
      if (await input.position() + size > 64 * 1024 * 1024) {
        throw const FormatException('FLAC metadata is too large to edit.');
      }
      final data = await _readExactly(input, size);
      blocks.add((
        type: type,
        data: type == 4 ? _updateVorbisLyrics(data, lyrics) : data,
      ));
    }
    audioOffset = await input.position();
  } finally {
    await input.close();
  }
  if (!blocks.any((block) => block.type == 4)) {
    blocks.add((type: 4, data: _updateVorbisLyrics(Uint8List(8), lyrics)));
  }
  final prefix = BytesBuilder(copy: false)..add(ascii.encode('fLaC'));
  for (var i = 0; i < blocks.length; i++) {
    final block = blocks[i];
    final size = block.data.length;
    if (size > 0xffffff) {
      throw const FormatException('FLAC lyrics tag is too large.');
    }
    prefix
      ..add([
        block.type | (i == blocks.length - 1 ? 0x80 : 0),
        size >> 16,
        (size >> 8) & 255,
        size & 255,
      ])
      ..add(block.data);
  }
  await _rewritePrefix(file, destination, audioOffset, prefix.takeBytes());
}

Uint8List _updateVorbisLyrics(Uint8List data, String lyrics) {
  var position = 0;
  int readLength() {
    final length = _readUint32(data, position, Endian.little);
    position += 4;
    return length;
  }

  Uint8List readField() {
    final length = readLength();
    final end = position + length;
    if (end > data.length) {
      throw const FormatException('Invalid Vorbis comment.');
    }
    final value = Uint8List.sublistView(data, position, end);
    position = end;
    return value;
  }

  final vendor = readField();
  final count = readLength();
  final comments = <List<int>>[];
  for (var i = 0; i < count; i++) {
    final field = readField();
    final separator = field.indexOf(61); // '='
    final key = separator < 0
        ? ''
        : String.fromCharCodes(field.take(separator)).toUpperCase();
    const lyricKeys = {
      'LYRICS',
      'LYRIC',
      'SYNCEDLYRICS',
      'UNSYNCEDLYRICS',
      'UNSYNCHRONIZEDLYRICS',
    };
    if (!lyricKeys.contains(key)) comments.add(field);
  }
  if (lyrics.isNotEmpty) comments.add(utf8.encode('LYRICS=$lyrics'));

  return (BytesBuilder(copy: false)
        ..add(_uint32(vendor.length, Endian.little))
        ..add(vendor)
        ..add(_uint32(comments.length, Endian.little))
        ..add([
          for (final field in comments) ...[
            ..._uint32(field.length, Endian.little),
            ...field,
          ],
        ]))
      .takeBytes();
}

Future<Uint8List> _readExactly(RandomAccessFile file, int size) async {
  final bytes = await file.read(size);
  if (bytes.length != size) throw const FormatException('Truncated audio tag.');
  return bytes;
}

int _readUint32(Uint8List bytes, int offset, [Endian endian = Endian.big]) {
  if (offset + 4 > bytes.length) {
    throw const FormatException('Truncated tag size.');
  }
  return ByteData.sublistView(bytes).getUint32(offset, endian);
}

Uint8List _uint32(int size, [Endian endian = Endian.big]) =>
    (ByteData(4)..setUint32(0, size, endian)).buffer.asUint8List();

int _readSyncSafe(Uint8List bytes, int offset) {
  if (offset + 4 > bytes.length) {
    throw const FormatException('Truncated ID3 size.');
  }
  var size = 0;
  for (var i = offset; i < offset + 4; i++) {
    if (bytes[i] > 127) throw const FormatException('Invalid ID3 size.');
    size = (size << 7) | bytes[i];
  }
  return size;
}

List<int> _syncSafe(int size) {
  if (size > 0x0fffffff) {
    throw const FormatException('ID3 lyrics tag is too large.');
  }
  return [
    (size >> 21) & 127,
    (size >> 14) & 127,
    (size >> 7) & 127,
    size & 127,
  ];
}

Future<void> _rewritePrefix(
  File source,
  File destination,
  int offset,
  List<int> prefix,
) async {
  final output = destination.openWrite();
  try {
    output.add(prefix);
    await output.addStream(source.openRead(offset));
    await output.flush();
  } finally {
    await output.close();
  }
}
