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

  /// Passive permission check for silent background/startup scans (never
  /// triggers an Android permission dialog).
  Future<bool> hasAudioPermission() async {
    if (!Platform.isAndroid) return true;
    if ((await Permission.audio.status).isGranted) return true;
    return (await Permission.storage.status).isGranted;
  }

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
    return _scanInBackground(directoryPaths, artDir, _storage.options.excluded);
  }

  Future<({List<AudioTrack> changed, Set<String> unchanged})> scanChanges(
    List<String> dirs,
    List<AudioTrack> indexed,
  ) async {
    final artDir = await _storage.artworkCacheDir;
    final excluded = _storage.options.excluded;
    final stamps = {
      for (final t in indexed)
        t.filePath: (
          size: t.fileSizeBytes,
          modified: t.scannedModifiedUs,
          art: t.artworkPath,
        ),
    };
    return Isolate.run(() async {
      final unchanged = <String>{};
      final artworkExists = <String, bool>{};
      final changed = await _scanDirectories(dirs, artDir, excluded, null, (
        file,
      ) {
        final old = stamps[file.path];
        if (old == null || old.modified == null) return true;
        // Synchronous stats run only on this worker isolate.
        final stat = file.statSync();
        if (stat.type != FileSystemEntityType.file ||
            stat.size != old.size ||
            stat.modified.microsecondsSinceEpoch != old.modified) {
          return true;
        }
        final art = old.art;
        if (art != null &&
            art.isNotEmpty &&
            !artworkExists.putIfAbsent(art, () => File(art).existsSync())) {
          return true;
        }
        unchanged.add(file.path);
        return false;
      });
      return (changed: changed, unchanged: unchanged);
    });
  }

  Future<List<AudioTrack>> scanNewFiles(
    List<String> dirs,
    Set<String> known,
  ) async => (await scanNewFilesWithPresence(dirs, known)).added;

  /// Walks [dirs] once in a background isolate, skipping metadata/stat reads
  /// for every file already in [known] while recording which [known] paths
  /// are still present so callers can prune deleted tracks with zero extra
  /// disk checks.
  Future<({List<AudioTrack> added, Set<String> present})>
  scanNewFilesWithPresence(List<String> dirs, Set<String> known) async {
    final artDir = await _storage.artworkCacheDir;
    final excluded = _storage.options.excluded;
    return Isolate.run(
      () => _scanNewFilesInWorker(dirs, artDir, excluded, known),
    );
  }

  static Future<({List<AudioTrack> added, Set<String> present})>
  _scanNewFilesInWorker(
    List<String> directoryPaths,
    Directory artDir,
    List<String> excluded,
    Set<String> known,
  ) async {
    final discoveredFiles = <File>[];
    final seenNewPaths = <String>{};
    final presentKnown = <String>{};
    final knownNormalized = {for (final path in known) p.normalize(path)};
    final normalizedExcluded = _normalizeExcluded(excluded);

    for (final dirPath in directoryPaths) {
      final dir = Directory(dirPath);
      if (!dir.existsSync()) continue;
      _walkDirectorySync(
        dir,
        discoveredFiles: discoveredFiles,
        seenNewPaths: seenNewPaths,
        knownNormalized: knownNormalized,
        presentKnown: presentKnown,
        normalizedExcluded: normalizedExcluded,
        isVolumeRoot: _isRemovableVolumeRootPath(dirPath),
      );
    }

    if (discoveredFiles.isEmpty) {
      return (added: const <AudioTrack>[], present: presentKnown);
    }
    final added = await _parseFiles(discoveredFiles, artDir);
    return (added: added, present: presentKnown);
  }

  static Future<List<AudioTrack>> _scanInBackground(
    List<String> directoryPaths,
    Directory artDir,
    List<String> excluded,
  ) => Isolate.run(() => _scanDirectories(directoryPaths, artDir, excluded));

  static Future<List<AudioTrack>> _scanDirectories(
    List<String> directoryPaths,
    Directory artDir,
    List<String> excluded, [
    Set<String>? known,
    bool Function(File)? shouldRead,
  ]) async {
    final discoveredFiles = <File>[];
    final seenNewPaths = <String>{};
    final knownNormalized = known == null
        ? null
        : {for (final path in known) p.normalize(path)};
    final normalizedExcluded = _normalizeExcluded(excluded);

    for (final dirPath in directoryPaths) {
      final dir = Directory(dirPath);
      if (!dir.existsSync()) continue;
      _walkDirectorySync(
        dir,
        discoveredFiles: discoveredFiles,
        seenNewPaths: seenNewPaths,
        knownNormalized: knownNormalized,
        presentKnown: null,
        normalizedExcluded: normalizedExcluded,
        isVolumeRoot: _isRemovableVolumeRootPath(dirPath),
      );
    }

    if (shouldRead != null) discoveredFiles.retainWhere(shouldRead);
    if (discoveredFiles.isEmpty) return const <AudioTrack>[];
    return _parseFiles(discoveredFiles, artDir);
  }

  static List<String> _normalizeExcluded(List<String> excluded) {
    if (excluded.isEmpty) return const [];
    return [
      for (final path in excluded)
        if (path.trim().isNotEmpty) p.normalize(path),
    ];
  }

  static bool _isExcludedDir(String dirPath, List<String> normalizedExcluded) {
    if (normalizedExcluded.isEmpty) return false;
    final normalized = p.normalize(dirPath);
    for (final ex in normalizedExcluded) {
      if (p.equals(ex, normalized) || p.isWithin(ex, normalized)) return true;
    }
    return false;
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

  static void _walkDirectorySync(
    Directory dir, {
    required List<File> discoveredFiles,
    required Set<String> seenNewPaths,
    required Set<String>? knownNormalized,
    required Set<String>? presentKnown,
    required bool isVolumeRoot,
    required List<String> normalizedExcluded,
    int depth = 0,
  }) {
    if (depth > 12 || _isExcludedDir(dir.path, normalizedExcluded)) return;
    try {
      for (final entity in dir.listSync(followLinks: false)) {
        if (entity is File) {
          final path = entity.path;
          if (!_isSupportedAudioFile(path)) continue;
          final normalizedPath = p.normalize(path);
          if (knownNormalized != null &&
              knownNormalized.contains(normalizedPath)) {
            presentKnown?.add(normalizedPath);
            continue;
          }
          if (seenNewPaths.add(normalizedPath)) {
            discoveredFiles.add(entity);
          }
        } else if (entity is Directory) {
          final name = p.basename(entity.path).toLowerCase();
          if (name.startsWith('.')) continue;
          if (isVolumeRoot && depth == 0 && _skippedDirNames.contains(name)) {
            continue;
          }
          if (name == 'android' && depth <= 1) continue;
          _walkDirectorySync(
            entity,
            discoveredFiles: discoveredFiles,
            seenNewPaths: seenNewPaths,
            knownNormalized: knownNormalized,
            presentKnown: presentKnown,
            normalizedExcluded: normalizedExcluded,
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
      List<String> albumArtists = const [];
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
        albumArtists = extra.albumArtists;
        if (albumArtists.isEmpty &&
            meta.albumArtist != null &&
            meta.albumArtist!.trim().isNotEmpty) {
          albumArtists = _parseAlbumArtistTags([meta.albumArtist!]);
        }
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
        albumArtists: albumArtists,
        durationMs: durationMs,
        format: format,
        bitrateKbps: bitrateKbps,
        sampleRateHz: sampleRateHz,
        fileSizeBytes: stat.size,
        scannedModifiedUs: stat.modified.microsecondsSinceEpoch,
        folderPath: p.dirname(file.path),
        dateAdded: stat.modified,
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
    List<String> albumArtists,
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
    List<String> albumArtists = const [];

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
        final rawFlacAlbumArtists = _readFlacAlbumArtistComments(file);
        final pluralUnknown =
            raw.unknowns['ALBUMARTISTS'] ??
            raw.unknowns['ALBUM_ARTISTS'] ??
            raw.unknowns['ALBUM ARTISTS'];
        final pluralParsed =
            pluralUnknown != null && pluralUnknown.trim().isNotEmpty
            ? _parseAlbumArtistTags([pluralUnknown])
            : const <String>[];
        final singularParsed = raw.albumArtist.isNotEmpty
            ? _parseAlbumArtistTags(raw.albumArtist)
            : const <String>[];
        final flacParsed = rawFlacAlbumArtists.isNotEmpty
            ? _parseAlbumArtistTags(rawFlacAlbumArtists)
            : const <String>[];
        if (flacParsed.length >= singularParsed.length &&
            flacParsed.length >= pluralParsed.length &&
            flacParsed.isNotEmpty) {
          albumArtists = flacParsed;
        } else if (pluralParsed.length > singularParsed.length) {
          albumArtists = pluralParsed;
        } else if (singularParsed.isNotEmpty) {
          albumArtists = singularParsed;
        }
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
        final tpe2Multi = _readId3v2MultiFrameStrings(file, 'TPE2');
        final tpe2Parsed = tpe2Multi.isNotEmpty
            ? _parseAlbumArtistTags(tpe2Multi)
            : (raw.bandOrOrchestra != null &&
                      raw.bandOrOrchestra!.trim().isNotEmpty
                  ? _parseAlbumArtistTags([raw.bandOrOrchestra!])
                  : const <String>[]);
        List<String> txxxAlbumArtists = const [];
        for (final entry in raw.customMetadata.entries) {
          final key = entry.key.trim().toUpperCase();
          if (key == 'ALBUMARTISTS' ||
              key == 'ALBUM ARTISTS' ||
              key == 'ALBUM_ARTISTS') {
            txxxAlbumArtists = _parseAlbumArtistTags([entry.value]);
            if (txxxAlbumArtists.isNotEmpty) break;
          }
        }
        albumArtists = txxxAlbumArtists.length > tpe2Parsed.length
            ? txxxAlbumArtists
            : tpe2Parsed;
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
        if (raw.albumArtist != null && raw.albumArtist!.trim().isNotEmpty) {
          albumArtists = _parseAlbumArtistTags([raw.albumArtist!]);
        }
        addCandidate(raw.artist);
        for (final perf in raw.performer) {
          addCandidate(perf);
        }
      } else if (raw is Mp4Metadata) {
        final mp4AlbumArtist = _readMp4AlbumArtist(file);
        if (mp4AlbumArtist != null && mp4AlbumArtist.trim().isNotEmpty) {
          albumArtists = _parseAlbumArtistTags([mp4AlbumArtist]);
        }
      }
    } catch (_) {
      // Ignore secondary tag inspection errors.
    }

    return (
      overridePrimaryArtist: overridePrimary,
      performers: result,
      albumArtists: albumArtists,
      releaseType: releaseType,
      artistCredit: artistCredit == null || artistCredit.isEmpty
          ? null
          : artistCredit,
      artistIds: artistIds,
    );
  }

  static List<String> _parseAlbumArtistTags(List<String> rawValues) {
    final cleaned = rawValues
        .map((v) => v.replaceAll('\u0000', ', ').trim())
        .where((v) => v.isNotEmpty && v.toLowerCase() != 'unknown artist')
        .toList();
    if (cleaned.isEmpty) return const [];
    final seen = <String>{};
    final out = <String>[];
    void addUnique(String name) {
      final trimmed = name.trim();
      if (trimmed.isEmpty || trimmed.toLowerCase() == 'unknown artist') return;
      if (seen.add(trimmed.toLowerCase())) {
        out.add(trimmed);
      }
    }

    if (cleaned.length > 1) {
      for (final entry in cleaned) {
        addUnique(entry);
      }
    } else {
      for (final part in AudioTrack.extractAllArtists(
        artist: cleaned.single,
        title: '',
      )) {
        addUnique(part);
      }
    }
    return out;
  }

  /// Reads multi-value `ALBUMARTISTS` / `ALBUM_ARTISTS` / `ALBUMARTIST` /
  /// `ALBUM_ARTIST` comments directly from a FLAC file's Vorbis comment block,
  /// preserving repeated plural tags that `VorbisMetadata.unknowns` collapses.
  static List<String> _readFlacAlbumArtistComments(File file) {
    RandomAccessFile? raf;
    try {
      raf = file.openSync();
      final magic = raf.readSync(4);
      if (magic.length < 4 || String.fromCharCodes(magic) != 'fLaC') {
        return const [];
      }
      final plural = <String>[];
      final singular = <String>[];
      var last = false;
      while (!last) {
        final header = raf.readSync(4);
        if (header.length < 4) break;
        last = (header[0] & 0x80) != 0;
        final type = header[0] & 0x7f;
        final size = (header[1] << 16) | (header[2] << 8) | header[3];
        if (size <= 0 || size > 16 * 1024 * 1024) break;
        if (type != 4) {
          raf.setPositionSync(raf.positionSync() + size);
          continue;
        }
        final data = raf.readSync(size);
        if (data.length < 8) break;
        final view = ByteData.sublistView(data);
        var pos = 0;
        final vendorLen = view.getUint32(pos, Endian.little);
        pos += 4 + vendorLen;
        if (pos + 4 > data.length) break;
        final count = view.getUint32(pos, Endian.little);
        pos += 4;
        for (var i = 0; i < count; i++) {
          if (pos + 4 > data.length) break;
          final len = view.getUint32(pos, Endian.little);
          pos += 4;
          if (pos + len > data.length) break;
          final field = data.sublist(pos, pos + len);
          pos += len;
          final sep = field.indexOf(61); // '='
          if (sep <= 0) continue;
          final key = String.fromCharCodes(field.take(sep))
              .trim()
              .toUpperCase();
          if (key == 'ALBUMARTISTS' ||
              key == 'ALBUM_ARTISTS' ||
              key == 'ALBUM ARTISTS') {
            final value = utf8
                .decode(field.sublist(sep + 1), allowMalformed: true)
                .trim();
            if (value.isNotEmpty) plural.add(value);
          } else if (key == 'ALBUMARTIST' ||
              key == 'ALBUM_ARTIST' ||
              key == 'ALBUM ARTIST') {
            final value = utf8
                .decode(field.sublist(sep + 1), allowMalformed: true)
                .trim();
            if (value.isNotEmpty) singular.add(value);
          }
        }
        break;
      }
      return plural.length > singular.length ? plural : singular;
    } catch (_) {
      return const [];
    } finally {
      try {
        raf?.closeSync();
      } catch (_) {}
    }
  }

  /// Reads the iTunes `aART` (Album Artist) atom from MP4/M4A/ALAC files,
  /// which `audio_metadata_reader`'s `MP4Parser` does not currently expose.
  static String? _readMp4AlbumArtist(File file) {
    RandomAccessFile? raf;
    try {
      raf = file.openSync();
      final totalLen = raf.lengthSync();
      String? scanBoxes(int start, int end, List<String> path) {
        var pos = start;
        while (pos + 8 <= end) {
          raf!.setPositionSync(pos);
          final hdr = raf.readSync(8);
          if (hdr.length < 8) return null;
          var size = (hdr[0] << 24) | (hdr[1] << 16) | (hdr[2] << 8) | hdr[3];
          var headerSize = 8;
          if (size == 1 && pos + 16 <= end) {
            final ext = raf.readSync(8);
            if (ext.length < 8) return null;
            size = ByteData.sublistView(ext).getUint64(0, Endian.big);
            headerSize = 16;
          } else if (size == 0) {
            size = end - pos;
          }
          if (size < headerSize || pos + size > end) return null;
          final type = String.fromCharCodes(hdr.sublist(4, 8));
          final bodyStart = pos + headerSize;
          final boxEnd = pos + size;
          if (type == path.first) {
            if (path.length == 1) {
              // Inside `aART`, locate inner `data` box (8 hdr + 8 flags/locale).
              if (boxEnd - bodyStart > 16 && boxEnd - bodyStart <= 65536) {
                raf.setPositionSync(bodyStart);
                final payload = raf.readSync(boxEnd - bodyStart);
                if (payload.length > 16 &&
                    String.fromCharCodes(payload.sublist(4, 8)) == 'data') {
                  final text = utf8
                      .decode(payload.sublist(16), allowMalformed: true)
                      .trim();
                  return text.isEmpty ? null : text;
                }
              }
              return null;
            }
            var childStart = bodyStart;
            if (type == 'meta' && boxEnd - bodyStart >= 12) {
              // `meta` is usually a FullBox (4-byte version/flags prefix).
              raf.setPositionSync(bodyStart);
              final probe = raf.readSync(8);
              final probeSize =
                  (probe[0] << 24) |
                  (probe[1] << 16) |
                  (probe[2] << 8) |
                  probe[3];
              final looksLikeChild =
                  probeSize >= 8 &&
                  probeSize <= boxEnd - bodyStart &&
                  probe.sublist(4, 8).every((b) => b >= 0x20 && b <= 0x7e);
              if (!looksLikeChild) {
                childStart += 4;
              }
            }
            final found = scanBoxes(childStart, boxEnd, path.sublist(1));
            if (found != null) return found;
          }
          pos = boxEnd;
        }
        return null;
      }

      return scanBoxes(0, totalLen, const [
        'moov',
        'udta',
        'meta',
        'ilst',
        'aART',
      ]);
    } catch (_) {
      return null;
    } finally {
      try {
        raf?.closeSync();
      } catch (_) {}
    }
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
