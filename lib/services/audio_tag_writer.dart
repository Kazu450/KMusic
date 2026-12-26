import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
// The public readAllMetadata API returns this type without exporting it.
// ignore: implementation_imports
import 'package:audio_metadata_reader/src/metadata/base.dart' show ParserTag;
import 'package:path/path.dart' as p;

import '../models/release_type.dart';

typedef AudioTagTarget = ({String path, DateTime dateAdded});
typedef AudioTagResult = ({int? bytes, String? error});

class AudioTagChanges {
  const AudioTagChanges({
    this.title,
    this.artist,
    this.album,
    this.trackNumber,
    this.year,
    this.genre,
    this.releaseType,
    this.artwork,
    this.clearArtwork = false,
    this.originalTextTags = const {},
  });

  final String? title;
  final String? artist;
  final String? album;
  final ({int? value})? trackNumber;
  final ({int? value})? year;
  final ({String? value})? genre;
  final ({String? value})? releaseType;
  final Picture? artwork;
  final bool clearArtwork;
  final Map<String, dynamic> originalTextTags;

  bool get hasChanges =>
      title != null ||
      artist != null ||
      album != null ||
      trackNumber != null ||
      year != null ||
      genre != null ||
      releaseType != null ||
      artwork != null ||
      clearArtwork ||
      originalTextTags.isNotEmpty;
}

Future<void> _audioEditTail = Future.value();

/// Keep edits serialized across screens and run synchronous tag codecs off the UI.
Future<T> runAudioFileEdit<T>(Future<T> Function() operation) {
  final edit = _audioEditTail.then((_) => Isolate.run(operation));
  _audioEditTail = edit.then<void>(
    (_) {},
    onError: (Object _, StackTrace _) {},
  );
  return edit;
}

Future<List<AudioTagResult>> writeEditedAudioTags(
  List<AudioTagTarget> files,
  AudioTagChanges changes,
) => writeAudioTagEdits([
  for (final file in files) (file: file, changes: changes),
]);

Future<List<AudioTagResult>> writeAudioTagEdits(
  List<({AudioTagTarget file, AudioTagChanges changes})> edits,
) => runAudioFileEdit(() => _writeEditedAudioTags(edits));

Future<List<AudioTagResult>> _writeEditedAudioTags(
  List<({AudioTagTarget file, AudioTagChanges changes})> edits,
) async {
  final results = <AudioTagResult>[];
  for (final (:file, :changes) in edits) {
    try {
      if (!changes.hasChanges) {
        results.add((bytes: await File(file.path).length(), error: null));
        continue;
      }
      final bytes = await writeAudioTags(
        File(file.path),
        dateAdded: file.dateAdded,
        update: (meta) {
          if (changes.title case final String title) meta.setTitle(title);
          if (changes.artist case final String artist) _setArtist(meta, artist);
          if (changes.album case final String album) meta.setAlbum(album);
          if (changes.trackNumber case final number?) {
            meta.setTrackNumber(number.value);
          }
          if (changes.year case final year?) {
            if (meta is Mp3Metadata) meta.originalReleaseYear = null;
            final value = year.value;
            meta.setYear(value == null ? null : DateTime(value));
          }
          if (changes.genre case final genre?) {
            if (meta is Mp3Metadata) meta.contentType = null;
            final value = genre.value;
            meta.setGenres([?value]);
          }
          if (changes.releaseType case final releaseType?) {
            setEmbeddedReleaseType(meta, releaseType.value);
          }
          if (changes.artwork case final artwork?) meta.setPictures([artwork]);
          if (changes.clearArtwork) meta.setPictures([]);
          _restoreTextTags(meta, changes.originalTextTags);
        },
        verifyExtra:
            changes.releaseType == null && changes.originalTextTags.isEmpty
            ? null
            : (staged) {
                final raw = readAllMetadata(staged, getImage: false);
                if (changes.releaseType != null &&
                    embeddedReleaseType(raw) != changes.releaseType!.value) {
                  return false;
                }
                if (changes.originalTextTags.isEmpty) return true;
                final restored = _editableTextTags(raw);
                return changes.originalTextTags.entries.every(
                  (entry) =>
                      jsonEncode(restored[entry.key]) ==
                      jsonEncode(entry.value),
                );
              },
        verifyArtwork: changes.artwork != null || changes.clearArtwork,
        verify: (tags) =>
            (changes.title == null || tags.title?.trim() == changes.title) &&
            (changes.album == null || tags.album?.trim() == changes.album) &&
            (changes.artist == null || tags.artist?.trim() == changes.artist) &&
            (changes.trackNumber == null ||
                tags.trackNumber == changes.trackNumber!.value) &&
            (changes.year == null ||
                editableTagYear(tags) == changes.year!.value) &&
            (changes.genre == null ||
                (changes.genre!.value == null
                    ? tags.genres.isEmpty
                    : tags.genres.map((genre) => genre.trim()).join(', ') ==
                          changes.genre!.value)) &&
            (!changes.clearArtwork || tags.pictures.isEmpty) &&
            (changes.artwork == null ||
                tags.pictures.any(
                  (picture) =>
                      _sameBytes(picture.bytes, changes.artwork!.bytes),
                )),
      );
      results.add((bytes: bytes, error: null));
    } catch (error) {
      results.add((
        bytes: null,
        error: switch (error) {
          FormatException() => error.message,
          FileSystemException() => error.message,
          _ => 'Could not write the audio file',
        },
      ));
    }
  }
  return results;
}

Future<Map<String, dynamic>?> readEditableTagDefaults(String path) =>
    Isolate.run(() {
      try {
        return _editableTextTags(readAllMetadata(File(path), getImage: false));
      } catch (_) {
        return null;
      }
    });

Map<String, dynamic> _editableTextTags(ParserTag tags) => switch (tags) {
  Mp3Metadata() => {
    'title': tags.songName,
    'album': tags.album,
    'artist': [tags.leadPerformer, tags.bandOrOrchestra],
  },
  VorbisMetadata() => {
    'title': tags.title,
    'album': tags.album,
    'artist': [tags.artist, tags.albumArtist, tags.performer],
  },
  Mp4Metadata() => {
    'title': tags.title,
    'album': tags.album,
    'artist': tags.artist,
  },
  RiffMetadata() => {
    'title': tags.title,
    'album': tags.album,
    'artist': tags.artist,
  },
  ApeMetadata() => {
    'title': tags.title,
    'album': tags.album,
    'artist': tags.artist,
  },
};

void _restoreTextTags(ParserTag tags, Map<String, dynamic> defaults) {
  if (tags is VorbisMetadata) {
    if (defaults.containsKey('title'))
      tags.title = List<String>.from(defaults['title'] as List);
    if (defaults.containsKey('album'))
      tags.album = List<String>.from(defaults['album'] as List);
    if (defaults['artist'] case final List credits) {
      tags.artist = List<String>.from(credits[0] as List);
      tags.albumArtist = List<String>.from(credits[1] as List);
      tags.performer = List<String>.from(credits[2] as List);
    }
    return;
  }

  if (defaults.containsKey('title'))
    tags.setTitle(defaults['title'] as String?);
  if (defaults.containsKey('album'))
    tags.setAlbum(defaults['album'] as String?);
  if (!defaults.containsKey('artist')) return;
  if (tags is Mp3Metadata) {
    final credits = defaults['artist'] as List;
    tags.leadPerformer = credits[0] as String?;
    tags.bandOrOrchestra = credits[1] as String?;
    return;
  }
  tags.setArtist(defaults['artist'] as String?);
}

bool _sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var index = 0; index < a.length; index++) {
    if (a[index] != b[index]) return false;
  }
  return true;
}

void _setArtist(ParserTag tags, String artist) {
  switch (tags) {
    case VorbisMetadata():
      tags.artist = [artist];
      tags.performer = [];
      tags.albumArtist = [artist];
    case Mp3Metadata():
      tags.leadPerformer = artist;
      tags.bandOrOrchestra = artist;
    case Mp4Metadata():
      tags.artist = artist;
    case RiffMetadata():
      tags.artist = artist;
    case ApeMetadata():
      tags.artist = artist;
  }
}

/// Checks the rewritten tags and preserves the library date before replacing
/// the original file. A failed or unsupported write leaves the original intact.
Future<int> writeAudioTags(
  File file, {
  required DateTime dateAdded,
  required void Function(ParserTag tags) update,
  required bool Function(AudioMetadata tags) verify,
  bool Function(File staged)? verifyExtra,
  bool verifyArtwork = false,
}) {
  return rewriteVerifiedAudioFile(
    file,
    dateAdded: dateAdded,
    rewrite: (source, staged) async {
      final tags = readAllMetadata(source);
      update(tags);
      switch (tags) {
        case Mp3Metadata():
          await writeStreamingId3(source, staged, tags);
        case Mp4Metadata():
          Mp4Writer().writeContents(source, staged, tags);
        case VorbisMetadata() when _isFlac(source):
          await _writeStreamingFlac(source, staged, tags);
        case RiffMetadata():
          RiffWriter().writeContents(source, staged, tags);
        case ApeMetadata():
          ApeWriter().writeContents(source, staged, tags);
        default:
          throw const FormatException(
            'The audio format does not support editing tags',
          );
      }
    },
    verify: (staged) =>
        verify(readMetadata(staged, getImage: verifyArtwork)) &&
        verifyExtra?.call(staged) != false,
  );
}

// The package writers serialize tags correctly but read the whole input.
// Give them only the tag region, then stream the untouched audio after it.
Future<void> writeStreamingId3(
  File source,
  File destination,
  Mp3Metadata tags,
) async {
  final input = await source.open();
  var audioOffset = 0;
  try {
    final length = await input.length();
    while (length - audioOffset >= 10) {
      await input.setPosition(audioOffset);
      final header = await input.read(10);
      if (header.length != 10 ||
          header[0] != 0x49 ||
          header[1] != 0x44 ||
          header[2] != 0x33 ||
          header.skip(6).any((byte) => byte >= 128)) {
        break;
      }
      final size =
          (header[6] << 21) | (header[7] << 14) | (header[8] << 7) | header[9];
      final footer = header[3] == 4 && (header[5] & 0x10) != 0 ? 10 : 0;
      final end = audioOffset + 10 + size + footer;
      if (end > length) break;
      audioOffset = end;
    }
  } finally {
    await input.close();
  }
  final empty = File('${destination.path}.metadata-source');
  try {
    await empty.create();
    Id3v4Writer().writeContents(empty, destination, tags);
    await _appendAudio(source, destination, audioOffset);
  } finally {
    if (await empty.exists()) await empty.delete();
  }
}

Future<void> _writeStreamingFlac(
  File source,
  File destination,
  VorbisMetadata tags,
) async {
  final input = await source.open();
  var audioOffset = 4;
  try {
    final length = await input.length();
    while (true) {
      await input.setPosition(audioOffset);
      final header = await input.read(4);
      if (header.length != 4)
        throw const FormatException('Invalid FLAC metadata');
      audioOffset += 4 + ((header[1] << 16) | (header[2] << 8) | header[3]);
      if (audioOffset > length)
        throw const FormatException('Invalid FLAC block size');
      if ((header[0] & 0x80) != 0) break;
    }
  } finally {
    await input.close();
  }
  final prefix = File('${destination.path}.metadata-source');
  try {
    final sink = prefix.openWrite();
    try {
      await sink.addStream(source.openRead(0, audioOffset));
    } finally {
      await sink.close();
    }
    FlacWriter().writeContents(prefix, destination, tags);
    await _appendAudio(source, destination, audioOffset);
  } finally {
    if (await prefix.exists()) await prefix.delete();
  }
}

Future<void> _appendAudio(File source, File destination, int start) async {
  final sink = destination.openWrite(mode: FileMode.append);
  try {
    await sink.addStream(source.openRead(start));
  } finally {
    await sink.close();
  }
}

bool _isFlac(File source) {
  final input = source.openSync();
  try {
    return FlacParser.canUserParser(input);
  } finally {
    input.closeSync();
  }
}

Future<int> rewriteVerifiedAudioFile(
  File file, {
  required DateTime dateAdded,
  required Future<void> Function(File source, File staged) rewrite,
  required bool Function(File staged) verify,
}) async {
  if (Platform.isAndroid && file.path.startsWith('/data/')) {
    throw const FileSystemException(
      'This is a temporary import. Scan the folder with the original audio file to edit it.',
    );
  }
  final original = await file.stat();
  if (original.type != FileSystemEntityType.file) {
    throw const FileSystemException('Audio file not found on storage');
  }
  final temp = await file.parent.createTemp('.kazu-tags-');
  try {
    final staged = File(p.join(temp.path, p.basename(file.path)));
    await rewrite(file, staged);
    if (!verify(staged)) {
      throw const FormatException(
        'The audio format did not save the edited tags',
      );
    }
    final size = await staged.length();
    await staged.setLastModified(dateAdded);
    if ((await staged.lastModified()).difference(dateAdded).abs() >
        const Duration(seconds: 2)) {
      throw const FileSystemException('Could not preserve the date added');
    }
    final current = await file.stat();
    if (current.modified != original.modified ||
        current.size != original.size) {
      throw const FileSystemException('Audio file changed while saving');
    }
    final installed = await staged.rename(file.path);
    // Some storage providers update the timestamp when replacing a file.
    if (!(await installed.lastModified()).isAtSameMomentAs(dateAdded)) {
      await installed.setLastModified(dateAdded);
    }
    return size;
  } finally {
    try {
      await temp.delete(recursive: true);
    } on FileSystemException {
      // The temporary directory does not affect the saved audio file.
    }
  }
}

const _releaseTypePrefix = 'KMusic release type: ';
const _legacyReleaseTypePrefix = 'Kazu Music release type: ';

int? editableTagYear(AudioMetadata tags) {
  final year = tags.year?.year;
  return year != null && year >= 1900 && year <= 2100 ? year : null;
}

String? _releaseTypeFromLine(String line) {
  for (final prefix in [_releaseTypePrefix, _legacyReleaseTypePrefix]) {
    if (line.startsWith(prefix)) return line.substring(prefix.length);
  }
  return null;
}

String? embeddedReleaseType(ParserTag tags) {
  final value = switch (tags) {
    Mp3Metadata() =>
      tags.contentGroupDescription
          ?.split('\n')
          .map(_releaseTypeFromLine)
          .whereType<String>()
          .lastOrNull,
    VorbisMetadata() =>
      tags.description.map(_releaseTypeFromLine).whereType<String>().lastOrNull,
    ApeMetadata() => tags.unknowns['KAZU_RELEASE_TYPE'],
    RiffMetadata() => tags.unknowns['IKRT'],
    _ => null,
  };
  return releaseTypeOptions.contains(value) ? value : null;
}

void setEmbeddedReleaseType(ParserTag tags, String? value) {
  final marker = value == null ? null : '$_releaseTypePrefix$value';
  switch (tags) {
    case Mp3Metadata():
      final groups = tags.contentGroupDescription?.split('\n') ?? <String>[];
      groups.removeWhere((line) => _releaseTypeFromLine(line) != null);
      if (marker != null) groups.add(marker);
      tags.contentGroupDescription = groups.isEmpty ? null : groups.join('\n');
    case VorbisMetadata():
      tags.description.removeWhere(
        (line) => _releaseTypeFromLine(line) != null,
      );
      if (marker != null) tags.description.add(marker);
    case ApeMetadata():
      tags.unknowns.remove('KAZU_RELEASE_TYPE');
      if (value != null) tags.unknowns['KAZU_RELEASE_TYPE'] = value;
    case RiffMetadata():
      tags.unknowns.remove('IKRT');
      if (value != null) tags.unknowns['IKRT'] = value;
    case Mp4Metadata():
      if (value != null) {
        throw const FormatException(
          'Release type cannot be written to this audio format',
        );
      }
  }
}
