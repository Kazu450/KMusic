import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:android_file_picker/android_file_picker.dart';
import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/audio_track.dart';
import 'audio_tag_writer.dart';
import 'storage_service.dart';

class LibraryScanner {
  LibraryScanner(this._storage);

  final StorageService _storage;

  static const List<String> _commonMusicSubdirs = [
    'Music',
    'Download',
    'Downloads',
    'Audio',
    'Songs',
    'FLAC',
  ];

  static const Set<String> _skippedDirNames = {
    'android',
    'dcim',
    'pictures',
    'movies',
    'lost.dir',
    'system volume information',
    'alarms',
    'notifications',
    'ringtones',
    'podcasts',
    'whatsapp',
    'telegram',
  };

  Future<bool> ensureAudioPermission() async {
    if (!Platform.isAndroid) return true;

    final audioStatus = await Permission.audio.status;
    if (audioStatus.isGranted) return true;

    final requestedAudio = await Permission.audio.request();
    if (requestedAudio.isGranted) return true;

    final storageStatus = await Permission.storage.status;
    if (storageStatus.isGranted) return true;

    final requestedStorage = await Permission.storage.request();
    return requestedStorage.isGranted;
  }

  /// Discovers internal storage music folders AND any mounted removable SD card
  /// / USB volumes on Android.
  Future<List<String>> existingDefaultDirectories() async {
    if (!Platform.isAndroid) return [];
    final dirs = <String>{};

    // 1. Internal storage common music folders.
    const internalRoot = '/storage/emulated/0';
    for (final sub in _commonMusicSubdirs) {
      final candidate = '$internalRoot/$sub';
      if (await Directory(candidate).exists()) {
        dirs.add(candidate);
      }
    }

    // 2. Discover removable SD card / external storage volume roots.
    final sdRoots = await _discoverRemovableVolumeRoots();
    for (final root in sdRoots) {
      if (await Directory(root).exists()) {
        // Scanning the SD card root with our safe walker skips system/camera
        // folders (Android, DCIM, Pictures, Movies, hidden dot-folders) while
        // finding songs in Music, Downloads, or any custom album folder.
        dirs.add(root);
      }
    }

    return dirs.toList();
  }

  Future<Set<String>> _discoverRemovableVolumeRoots() async {
    final roots = <String>{};

    // Method A: Derive volume roots from Android's external storage app dirs
    // (works even when listing /storage directly is restricted on Android 11+).
    try {
      final extDirs = await getExternalStorageDirectories();
      if (extDirs != null) {
        for (final dir in extDirs) {
          final androidIdx = dir.path.indexOf('/Android/');
          if (androidIdx <= 0) continue;
          final volumeRoot = dir.path.substring(0, androidIdx);
          if (volumeRoot != '/storage/emulated/0' &&
              !volumeRoot.startsWith('/storage/emulated/')) {
            roots.add(volumeRoot);
          }
        }
      }
    } catch (_) {}

    // Method B: Enumerate /storage/ directly as a fallback for SD / USB mounts.
    try {
      final storageDir = Directory('/storage');
      if (await storageDir.exists()) {
        await for (final entity in storageDir.list(followLinks: false)) {
          if (entity is! Directory) continue;
          final name = p.basename(entity.path).toLowerCase();
          if (name == 'emulated' ||
              name == 'self' ||
              name == 'enc_emulated' ||
              name == 'knox-emulated' ||
              name.startsWith('.')) {
            continue;
          }
          roots.add(entity.path);
        }
      }
    } catch (_) {}

    return roots;
  }

  Future<List<AudioTrack>> scanDirectories(List<String> directoryPaths) async {
    final artDir = await _storage.artworkCacheDir;
    return _scanInBackground(directoryPaths, artDir);
  }

  static Future<List<AudioTrack>> _scanInBackground(
    List<String> directoryPaths,
    Directory artDir,
  ) => Isolate.run(() => _scanDirectories(directoryPaths, artDir));

  static Future<List<AudioTrack>> _scanDirectories(
    List<String> directoryPaths,
    Directory artDir,
  ) async {
    final discoveredFiles = <File>[];
    final seenPaths = <String>{};

    for (final dirPath in directoryPaths) {
      final dir = Directory(dirPath);
      if (!await dir.exists()) continue;
      await _walkDirectory(
        dir,
        discoveredFiles: discoveredFiles,
        seenPaths: seenPaths,
        isVolumeRoot: _isRemovableVolumeRootPath(dirPath),
      );
    }

    return _parseFiles(discoveredFiles, artDir);
  }

  static bool _isRemovableVolumeRootPath(String dirPath) {
    final normalized = dirPath
        .replaceAll('\\', '/')
        .replaceAll(RegExp(r'/+$'), '');
    final segments = normalized.split('/').where((s) => s.isNotEmpty).toList();
    // Matches `/storage/<VOLUME_ID>` (2 segments: ['storage', '<id>']).
    return segments.length == 2 &&
        segments[0] == 'storage' &&
        segments[1] != 'emulated' &&
        segments[1] != 'self';
  }

  static Future<void> _walkDirectory(
    Directory dir, {
    required List<File> discoveredFiles,
    required Set<String> seenPaths,
    required bool isVolumeRoot,
    int depth = 0,
  }) async {
    if (depth > 12) return;
    try {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is File) {
          if (_isSupportedAudioFile(entity.path) &&
              seenPaths.add(entity.path)) {
            discoveredFiles.add(entity);
          }
        } else if (entity is Directory) {
          final name = p.basename(entity.path).toLowerCase();
          if (name.startsWith('.')) continue;
          if (isVolumeRoot && depth == 0 && _skippedDirNames.contains(name)) {
            continue;
          }
          if (name == 'android' && depth <= 1) continue;
          await _walkDirectory(
            entity,
            discoveredFiles: discoveredFiles,
            seenPaths: seenPaths,
            isVolumeRoot: isVolumeRoot,
            depth: depth + 1,
          );
        }
      }
    } catch (_) {
      // Skip unreadable folders without aborting the rest of the scan.
    }
  }

  Future<List<AudioTrack>> importFiles() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: kSupportedAudioExtensions,
      androidOptions: const FilePickerAndroidOptions(),
    );
    if (files.isEmpty) return [];

    final artDir = await _storage.artworkCacheDir;
    final localFiles = <File>[];
    final seenPaths = <String>{};
    const channel = MethodChannel('com.kazu.music/media_scanner');
    for (final picked in files) {
      var path = picked.path;
      if (Platform.isAndroid && picked is AndroidPlatformFile) {
        final uri = picked.safHandle?.uri;
        if (uri != null) {
          final original = await channel.invokeMethod<String>(
            'resolveAudioPath',
            {'uri': uri.toString()},
          );
          if (original != null && await File(original).exists()) {
            path = original;
          }
        }
      }
      if (path != null && _isSupportedAudioFile(path) && seenPaths.add(path)) {
        localFiles.add(File(path));
      }
    }

    return _parseInBackground(localFiles, artDir);
  }

  Future<String?> pickFolder() async {
    // dart:io recursive directory scanning operates on filesystem paths.
    // ignore: deprecated_member_use
    return FilePicker.getDirectoryPath();
  }

  static Future<List<AudioTrack>> _parseInBackground(
    List<File> files,
    Directory artDir,
  ) => Isolate.run(() => _parseFiles(files, artDir));

  static Future<List<AudioTrack>> _parseFiles(
    List<File> files,
    Directory artDir,
  ) async {
    final tracks = <AudioTrack>[];
    for (final file in files) {
      final track = await _parseSingleFile(file, artDir);
      if (track != null) {
        tracks.add(track);
      }
    }
    return tracks;
  }

  static Future<AudioTrack?> _parseSingleFile(
    File file,
    Directory artDir, {
    String? localArtistId,
  }) async {
    try {
      if (!await file.exists()) return null;
      final stat = await file.stat();
      final ext = p.extension(file.path).replaceFirst('.', '').toUpperCase();
      final format = ext.isEmpty ? 'AUDIO' : ext;
      final id = _hashPath(file.path);

      String title = p.basenameWithoutExtension(file.path);
      String artist = 'Unknown Artist';
      String album = 'Unknown Album';
      int? trackNumber;
      int? trackTotal;
      int? year;
      String? genre;
      List<String> performers = const [];
      String? embeddedArtistCredit;
      Map<String, String> embeddedArtistIds = const {};
      String? releaseType;
      int durationMs = 0;
      int? bitrateKbps;
      int? sampleRateHz;
      String? artworkPath;

      try {
        final meta = readMetadata(file, getImage: true);
        if (meta.title != null && meta.title!.trim().isNotEmpty) {
          title = meta.title!.trim();
        }
        if (meta.artist != null && meta.artist!.trim().isNotEmpty) {
          artist = meta.artist!.trim();
        } else if (meta.albumArtist != null &&
            meta.albumArtist!.trim().isNotEmpty) {
          artist = meta.albumArtist!.trim();
        }
        if (meta.album != null && meta.album!.trim().isNotEmpty) {
          album = meta.album!.trim();
        }
        trackNumber = meta.trackNumber;
        trackTotal = meta.trackTotal;
        final metaYear = meta.year?.year;
        if (metaYear != null && metaYear >= 1900 && metaYear <= 2100) {
          year = metaYear;
        }
        try {
          performers = meta.performers
              .map((p) => p.trim())
              .where((p) => p.isNotEmpty)
              .toList();
        } catch (_) {
          performers = const [];
        }

        final extra = _extractAllCreditedPerformers(file, artist, performers);
        releaseType = extra.releaseType;
        embeddedArtistCredit = extra.artistCredit;
        embeddedArtistIds = extra.artistIds;
        if (extra.overridePrimaryArtist != null &&
            (artist == 'Unknown Artist' ||
                artist.toLowerCase() == 'various artists')) {
          artist = extra.overridePrimaryArtist!;
        }
        performers = extra.performers;
        try {
          final seenGenres = <String>{};
          final cleanGenres = <String>[];
          for (final raw in meta.genres) {
            final cleaned = raw
                .trim()
                .replaceAll(RegExp(r'^\(\d+\)\s*'), '')
                .trim();
            if (cleaned.isEmpty || RegExp(r'^\d+$').hasMatch(cleaned)) continue;
            if (seenGenres.add(cleaned.toLowerCase())) {
              cleanGenres.add(cleaned);
            }
          }
          if (cleanGenres.isNotEmpty) {
            genre = cleanGenres.join(', ');
          }
        } catch (_) {
          // Some parsers may leave genres uninitialized on malformed tags.
        }
        if (meta.duration != null) {
          durationMs = meta.duration!.inMilliseconds;
        }
        if (meta.bitrate != null && meta.bitrate! > 0) {
          bitrateKbps = meta.bitrate! > 10000
              ? meta.bitrate! ~/ 1000
              : meta.bitrate!;
        }
        sampleRateHz = meta.sampleRate;

        if (meta.pictures.isNotEmpty) {
          final pic = meta.pictures.first;
          if (pic.bytes.isNotEmpty) {
            final artExt = pic.mimetype.contains('png') ? 'png' : 'jpg';
            final artistIdentity =
                localArtistId ?? embeddedArtistIds[artist] ?? artist;
            final artKey = _hashPath('$album::$artistIdentity');
            final artFile = File(p.join(artDir.path, '$artKey.$artExt'));
            if (!await artFile.exists()) {
              await artFile.writeAsBytes(pic.bytes, flush: false);
            }
            artworkPath = artFile.path;
          }
        }
      } catch (_) {
        // Fall back to filename metadata when tags are missing or malformed.
      }

      if (durationMs > 0 && bitrateKbps == null && stat.size > 0) {
        final seconds = durationMs / 1000.0;
        if (seconds > 0) {
          bitrateKbps = ((stat.size * 8) / seconds / 1000).round();
        }
      }

      return AudioTrack(
        id: id,
        filePath: file.path,
        title: title,
        artist: artist,
        embeddedArtistCredit: embeddedArtistCredit,
        embeddedArtistIds: embeddedArtistIds,
        album: album,
        trackNumber: trackNumber,
        trackTotal: trackTotal,
        year: year,
        genre: genre,
        releaseType: releaseType,
        performers: performers,
        durationMs: durationMs,
        format: format,
        bitrateKbps: bitrateKbps,
        sampleRateHz: sampleRateHz,
        fileSizeBytes: stat.size,
        folderPath: p.dirname(file.path),
        dateAdded: stat.modified.year > 1970 ? stat.modified : DateTime.now(),
        artworkPath: artworkPath,
      );
    } catch (_) {
      return null;
    }
  }

  /// Re-reads metadata tags for an existing library track without losing its ID
  /// or date added (and preserving valid existing artwork).
  Future<List<AudioTrack>> refreshLibraryTags(List<AudioTrack> tracks) async {
    final artDir = await _storage.artworkCacheDir;
    return _refreshInBackground(tracks, artDir);
  }

  static Future<List<AudioTrack>> _refreshInBackground(
    List<AudioTrack> tracks,
    Directory artDir,
  ) => Isolate.run(() async {
    return [for (final track in tracks) await _refreshTrackTags(track, artDir)];
  });

  static Future<AudioTrack> _refreshTrackTags(
    AudioTrack existing,
    Directory artDir,
  ) async {
    final file = File(existing.filePath);
    final refreshed = await _parseSingleFile(
      file,
      artDir,
      localArtistId: existing.localArtistId,
    );
    if (refreshed == null) return existing;
    return refreshed.copyWith(
      id: existing.id,
      dateAdded: existing.dateAdded,
      artworkPath:
          existing.localArtistId != null ||
              (existing.embeddedArtistIds.isEmpty &&
                  refreshed.embeddedArtistIds.isNotEmpty)
          ? refreshed.artworkPath ?? existing.artworkPath
          : existing.artworkPath ?? refreshed.artworkPath,
      embeddedArtistIds:
          refreshed.embeddedArtistIds.isEmpty &&
              refreshed.artist == existing.artist
          ? existing.embeddedArtistIds
          : refreshed.embeddedArtistIds,
      localArtistId: existing.localArtistId,
    );
  }

  Future<String?> artworkForArtistAssignment(
    AudioTrack track,
    String artistId,
  ) async {
    final artDir = await _storage.artworkCacheDir;
    return _readAssignedArtwork(track.filePath, artDir, artistId);
  }

  static Future<String?> _readAssignedArtwork(
    String path,
    Directory artDir,
    String artistId,
  ) => Isolate.run(() async {
    final refreshed = await _parseSingleFile(
      File(path),
      artDir,
      localArtistId: artistId,
    );
    return refreshed?.artworkPath;
  });

  /// Extracts multi-value `ARTIST` / `PERFORMER` / `ARTISTS` tags from Vorbis
  /// (FLAC/OGG/Opus) and ID3v2 (`TPE1` / `TXXX`) frames that `readMetadata()`'s
  /// `.firstOrNull` and `TPE2 ?? TPE1` fallback otherwise drop.
  static ({
    String? overridePrimaryArtist,
    List<String> performers,
    String? releaseType,
    String? artistCredit,
    Map<String, String> artistIds,
  })
  _extractAllCreditedPerformers(
    File file,
    String primaryArtist,
    List<String> existingPerformers,
  ) {
    final result = <String>[];
    final seen = <String>{primaryArtist.trim().toLowerCase()};
    String? overridePrimary;
    String? releaseType;
    String? artistCredit;
    Map<String, String> artistIds = const {};

    void addCandidate(String? raw) {
      if (raw == null) return;
      final trimmed = raw.replaceAll('\u0000', ', ').trim();
      if (trimmed.isEmpty) return;
      if (seen.add(trimmed.toLowerCase())) {
        result.add(trimmed);
      }
    }

    for (final p in existingPerformers) {
      addCandidate(p);
    }

    try {
      final raw = readAllMetadata(file, getImage: false);
      releaseType = embeddedReleaseType(raw);
      if (raw is VorbisMetadata) {
        artistIds = _musicBrainzArtistIds(raw.unknowns, raw.artist);
        if (raw.artist.isNotEmpty) {
          overridePrimary = raw.artist.first.trim();
          artistCredit = raw.artist
              .map((name) => name.trim())
              .where((name) => name.isNotEmpty)
              .join(', ');
        }
        for (final a in raw.artist) {
          addCandidate(a);
        }
        for (final perf in raw.performer) {
          addCandidate(perf);
        }
        const extraKeys = [
          'ARTISTS',
          'ARTIST_CREDIT',
          'FEATURED',
          'FEATURED_ARTIST',
          'GUEST',
          'GUEST ARTIST',
          'GUEST_ARTIST',
          'PERFORMERS',
        ];
        for (final k in extraKeys) {
          addCandidate(raw.unknowns[k]);
        }
      } else if (raw is Mp3Metadata) {
        final tpe1 = raw.leadPerformer?.trim();
        if (tpe1 != null && tpe1.isNotEmpty) {
          overridePrimary = tpe1;
          addCandidate(tpe1);
        }
        final trackArtists = _readId3v2MultiFrameStrings(file, 'TPE1');
        artistIds = _musicBrainzArtistIds(
          raw.customMetadata,
          trackArtists.isNotEmpty ? trackArtists : [?tpe1],
        );
        artistCredit = trackArtists.isEmpty ? tpe1 : trackArtists.join(', ');
        for (final multi in trackArtists) {
          addCandidate(multi);
        }
        addCandidate(raw.originalArtist);
        for (final entry in raw.customMetadata.entries) {
          final key = entry.key.trim().toUpperCase();
          if (key == 'ARTISTS' ||
              key == 'GUEST ARTIST' ||
              key == 'FEATURED' ||
              key == 'FEATURED ARTIST' ||
              key == 'PERFORMER' ||
              key == 'FEATURING') {
            addCandidate(entry.value);
          }
        }
      } else if (raw is ApeMetadata) {
        artistIds = _musicBrainzArtistIds(raw.unknowns, [
          if (raw.artist != null) raw.artist!,
        ]);
        addCandidate(raw.artist);
        for (final perf in raw.performer) {
          addCandidate(perf);
        }
      }
    } catch (_) {
      // Ignore secondary tag inspection errors.
    }

    return (
      overridePrimaryArtist: overridePrimary,
      performers: result,
      releaseType: releaseType,
      artistCredit: artistCredit == null || artistCredit.isEmpty
          ? null
          : artistCredit,
      artistIds: artistIds,
    );
  }

  static Map<String, String> _musicBrainzArtistIds(
    Map<String, String> tags,
    List<String> artistNames,
  ) {
    final tag = tags.entries
        .where(
          (entry) =>
              entry.key.toLowerCase().replaceAll(RegExp('[^a-z]'), '') ==
              'musicbrainzartistid',
        )
        .firstOrNull;
    if (tag == null) return const {};
    final ids = RegExp(
      r'[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}',
      caseSensitive: false,
    ).allMatches(tag.value).map((m) => m.group(0)!.toLowerCase()).toList();
    if (ids.isEmpty) return const {};
    var names = artistNames
        .map((name) => name.trim())
        .where((name) => name.isNotEmpty)
        .toList();
    if (names.length == 1 && ids.length > 1) {
      names = AudioTrack.extractAllArtists(artist: names.single, title: '');
    }
    if (ids.length != names.length) return const {};
    return {for (var i = 0; i < names.length; i++) names[i]: 'mbid:${ids[i]}'};
  }

  /// Reads multi-string null-separated payloads (`Artist1\0Artist2`) from an
  /// ID3v2 frame such as ID3v2.4 `TPE1`.
  static List<String> _readId3v2MultiFrameStrings(
    File file,
    String targetFrameId,
  ) {
    RandomAccessFile? raf;
    try {
      raf = file.openSync();
      final header = raf.readSync(10);
      if (header.length < 10 ||
          header[0] != 0x49 ||
          header[1] != 0x44 ||
          header[2] != 0x33) {
        return const [];
      }
      final majorVersion = header[3];
      if (majorVersion < 3 || majorVersion > 4) return const [];

      final flags = header[5];
      final tagSize =
          ((header[6] & 0x7F) << 21) |
          ((header[7] & 0x7F) << 14) |
          ((header[8] & 0x7F) << 7) |
          (header[9] & 0x7F);
      if (tagSize <= 10 || tagSize > 16 * 1024 * 1024) return const [];

      var offset = 10;
      if ((flags & 0x40) != 0) {
        // Extended header present: read size and advance.
        final extBytes = raf.readSync(4);
        if (extBytes.length < 4) return const [];
        final extSize = majorVersion == 4
            ? (((extBytes[0] & 0x7F) << 21) |
                  ((extBytes[1] & 0x7F) << 14) |
                  ((extBytes[2] & 0x7F) << 7) |
                  (extBytes[3] & 0x7F))
            : ((extBytes[0] << 24) |
                  (extBytes[1] << 16) |
                  (extBytes[2] << 8) |
                  extBytes[3]);
        final skip = majorVersion == 4 ? extSize - 4 : extSize;
        if (skip > 0) raf.readSync(skip);
        offset += 4 + (skip > 0 ? skip : 0);
      }

      final remaining = tagSize - (offset - 10);
      if (remaining <= 10) return const [];
      final tagBytes = raf.readSync(remaining);
      var pos = 0;
      final out = <String>[];

      while (pos + 10 <= tagBytes.length) {
        if (tagBytes[pos] == 0) break;
        final frameId = String.fromCharCodes(tagBytes.sublist(pos, pos + 4));
        final size = majorVersion == 4
            ? (((tagBytes[pos + 4] & 0x7F) << 21) |
                  ((tagBytes[pos + 5] & 0x7F) << 14) |
                  ((tagBytes[pos + 6] & 0x7F) << 7) |
                  (tagBytes[pos + 7] & 0x7F))
            : ((tagBytes[pos + 4] << 24) |
                  (tagBytes[pos + 5] << 16) |
                  (tagBytes[pos + 6] << 8) |
                  tagBytes[pos + 7]);
        pos += 10;
        if (size <= 0 || pos + size > tagBytes.length) break;

        if (frameId == targetFrameId) {
          out.addAll(_decodeId3MultiText(tagBytes.sublist(pos, pos + size)));
        }
        pos += size;
      }
      return out;
    } catch (_) {
      return const [];
    } finally {
      try {
        raf?.closeSync();
      } catch (_) {}
    }
  }

  static List<String> _decodeId3MultiText(List<int> payload) {
    if (payload.isEmpty) return const [];
    final encoding = payload[0];
    final body = payload.sublist(1);
    if (body.isEmpty) return const [];

    String decoded;
    if (encoding == 0) {
      decoded = latin1.decode(body, allowInvalid: true);
    } else if (encoding == 3) {
      decoded = utf8.decode(body, allowMalformed: true);
    } else if (encoding == 1 || encoding == 2) {
      decoded = _decodeUtf16Parts(body, encoding == 1);
    } else {
      decoded = utf8.decode(body, allowMalformed: true);
    }

    return decoded
        .split('\u0000')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
  }

  static String _decodeUtf16Parts(List<int> bytes, bool checkBom) {
    final segments = <String>[];
    var i = 0;
    while (i + 1 < bytes.length) {
      var littleEndian = false;
      if (checkBom && i + 1 < bytes.length) {
        if (bytes[i] == 0xFF && bytes[i + 1] == 0xFE) {
          littleEndian = true;
          i += 2;
        } else if (bytes[i] == 0xFE && bytes[i + 1] == 0xFF) {
          littleEndian = false;
          i += 2;
        }
      }
      final units = <int>[];
      while (i + 1 < bytes.length) {
        final code = littleEndian
            ? (bytes[i] | (bytes[i + 1] << 8))
            : ((bytes[i] << 8) | bytes[i + 1]);
        i += 2;
        if (code == 0) break;
        units.add(code);
      }
      if (units.isNotEmpty) {
        segments.add(String.fromCharCodes(Uint16List.fromList(units)));
      }
    }
    return segments.join('\u0000');
  }

  static bool _isSupportedAudioFile(String filePath) {
    final ext = p.extension(filePath).toLowerCase().replaceFirst('.', '');
    return kSupportedAudioExtensions.contains(ext);
  }

  static String _hashPath(String input) {
    // 64-bit FNV-1a hash in hex to avoid extra package dependencies.
    var hash = 0xcbf29ce484222325;
    for (final unit in input.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
    }
    return hash.toRadixString(16).padLeft(16, '0');
  }
}
