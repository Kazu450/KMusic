import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'player_options.dart';

import 'package:path/path.dart' as p;

import '../models/release_type.dart';
import 'storage_service.dart';

class AlbumScanResult {
  const AlbumScanResult({
    required this.releaseType,
    required this.source,
    required this.scannedAt,
    this.releaseTypeScanVersion = 0,
    this.genre,
    this.albumArtists = const [],
    this.trackCount,
    this.releaseDate,
    this.collectionViewUrl,
    this.animatedArtworkPath,
    this.animatedArtworkStreamUrl,
    this.tallAnimatedArtworkPath,
    this.tallAnimatedArtworkStreamUrl,
    this.tallAnimatedArtworkBgColor,
    this.animatedArtworkChecked = false,
    this.animatedArtworkVersion = 0,
    this.animatedArtworkQuality = StorageService.defaultAnimatedArtworkQuality,
  });

  final String releaseType;
  final int releaseTypeScanVersion;
  final String? genre;
  final List<String> albumArtists;
  final int? trackCount;
  final DateTime? releaseDate;
  final String source;
  final DateTime scannedAt;
  final String? collectionViewUrl;
  final String? animatedArtworkPath;
  final String? animatedArtworkStreamUrl;
  final String? tallAnimatedArtworkPath;
  final String? tallAnimatedArtworkStreamUrl;
  final String? tallAnimatedArtworkBgColor;
  final bool animatedArtworkChecked;
  final int animatedArtworkVersion;
  final int animatedArtworkQuality;

  /// Returns `null` for cached clean misses (`source == 'none'`) so they never
  /// override local track release-type heuristics.
  String? get effectiveReleaseType => source == 'none' ? null : releaseType;

  AlbumScanResult copyWith({
    String? releaseType,
    int? releaseTypeScanVersion,
    String? genre,
    List<String>? albumArtists,
    int? trackCount,
    DateTime? releaseDate,
    String? source,
    DateTime? scannedAt,
    String? collectionViewUrl,
    bool clearCollectionViewUrl = false,
    String? animatedArtworkPath,
    bool clearAnimatedArtworkPath = false,
    String? animatedArtworkStreamUrl,
    bool clearAnimatedArtworkStreamUrl = false,
    String? tallAnimatedArtworkPath,
    bool clearTallAnimatedArtworkPath = false,
    String? tallAnimatedArtworkStreamUrl,
    bool clearTallAnimatedArtworkStreamUrl = false,
    String? tallAnimatedArtworkBgColor,
    bool clearTallAnimatedArtworkBgColor = false,
    bool? animatedArtworkChecked,
    int? animatedArtworkVersion,
    int? animatedArtworkQuality,
  }) {
    return AlbumScanResult(
      releaseType: releaseType ?? this.releaseType,
      releaseTypeScanVersion:
          releaseTypeScanVersion ?? this.releaseTypeScanVersion,
      genre: genre ?? this.genre,
      albumArtists: albumArtists ?? this.albumArtists,
      trackCount: trackCount ?? this.trackCount,
      releaseDate: releaseDate ?? this.releaseDate,
      source: source ?? this.source,
      scannedAt: scannedAt ?? this.scannedAt,
      collectionViewUrl: clearCollectionViewUrl
          ? null
          : (collectionViewUrl ?? this.collectionViewUrl),
      animatedArtworkPath: clearAnimatedArtworkPath
          ? null
          : (animatedArtworkPath ?? this.animatedArtworkPath),
      animatedArtworkStreamUrl: clearAnimatedArtworkStreamUrl
          ? null
          : (animatedArtworkStreamUrl ?? this.animatedArtworkStreamUrl),
      tallAnimatedArtworkPath: clearTallAnimatedArtworkPath
          ? null
          : (tallAnimatedArtworkPath ?? this.tallAnimatedArtworkPath),
      tallAnimatedArtworkStreamUrl: clearTallAnimatedArtworkStreamUrl
          ? null
          : (tallAnimatedArtworkStreamUrl ?? this.tallAnimatedArtworkStreamUrl),
      tallAnimatedArtworkBgColor: clearTallAnimatedArtworkBgColor
          ? null
          : (tallAnimatedArtworkBgColor ?? this.tallAnimatedArtworkBgColor),
      animatedArtworkChecked:
          animatedArtworkChecked ?? this.animatedArtworkChecked,
      animatedArtworkVersion:
          animatedArtworkVersion ?? this.animatedArtworkVersion,
      animatedArtworkQuality:
          animatedArtworkQuality ?? this.animatedArtworkQuality,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'releaseType': releaseType,
      'releaseTypeScanVersion': releaseTypeScanVersion,
      'genre': genre,
      if (albumArtists.isNotEmpty) 'albumArtists': albumArtists,
      'trackCount': trackCount,
      'releaseDate': releaseDate?.toIso8601String(),
      'source': source,
      'scannedAt': scannedAt.toIso8601String(),
      'collectionViewUrl': collectionViewUrl,
      'animatedArtworkPath': animatedArtworkPath,
      'animatedArtworkStreamUrl': animatedArtworkStreamUrl,
      if (tallAnimatedArtworkPath != null)
        'tallAnimatedArtworkPath': tallAnimatedArtworkPath,
      if (tallAnimatedArtworkStreamUrl != null)
        'tallAnimatedArtworkStreamUrl': tallAnimatedArtworkStreamUrl,
      if (tallAnimatedArtworkBgColor != null)
        'tallAnimatedArtworkBgColor': tallAnimatedArtworkBgColor,
      'animatedArtworkChecked': animatedArtworkChecked,
      'animatedArtworkVersion': animatedArtworkVersion,
      'animatedArtworkQuality': animatedArtworkQuality,
    };
  }

  factory AlbumScanResult.fromJson(Map<String, dynamic> json) {
    final rawAlbumArtists = json['albumArtists'] as List<dynamic>? ?? const [];
    return AlbumScanResult(
      releaseType:
          normalizeReleaseType(json['releaseType'] as String?) ?? 'Album',
      releaseTypeScanVersion: json['releaseTypeScanVersion'] as int? ?? 0,
      genre: json['genre'] as String?,
      albumArtists: rawAlbumArtists
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList(),
      trackCount: json['trackCount'] as int?,
      releaseDate: json['releaseDate'] != null
          ? DateTime.tryParse(json['releaseDate'].toString())
          : null,
      source: json['source'] as String? ?? 'cache',
      scannedAt:
          DateTime.tryParse(json['scannedAt'] as String? ?? '') ??
          DateTime.now(),
      collectionViewUrl: json['collectionViewUrl'] as String?,
      animatedArtworkPath: json['animatedArtworkPath'] as String?,
      animatedArtworkStreamUrl: json['animatedArtworkStreamUrl'] as String?,
      tallAnimatedArtworkPath: json['tallAnimatedArtworkPath'] as String?,
      tallAnimatedArtworkStreamUrl:
          json['tallAnimatedArtworkStreamUrl'] as String?,
      tallAnimatedArtworkBgColor: json['tallAnimatedArtworkBgColor'] as String?,
      animatedArtworkChecked: json['animatedArtworkChecked'] as bool? ?? false,
      animatedArtworkVersion: json['animatedArtworkVersion'] as int? ?? 0,
      animatedArtworkQuality:
          json['animatedArtworkQuality'] as int? ??
          StorageService.defaultAnimatedArtworkQuality,
    );
  }
}

class ArtistGenreResult {
  const ArtistGenreResult({
    required this.genres,
    required this.source,
    required this.scannedAt,
    this.genreChecked = false,
    this.imagePath,
    this.imageSource,
    this.imageVersion = 0,
    this.videoProfileStreamUrl,
    this.videoProfileWideStreamUrl,
    this.videoProfileChecked = false,
    this.videoProfileVersion = 0,
  });

  final List<String> genres;
  final String source;
  final DateTime scannedAt;
  final bool genreChecked;
  final String? imagePath;
  final String? imageSource;
  final int imageVersion;
  final String? videoProfileStreamUrl;
  final String? videoProfileWideStreamUrl;
  final bool videoProfileChecked;
  final int videoProfileVersion;

  ArtistGenreResult copyWith({
    List<String>? genres,
    String? source,
    DateTime? scannedAt,
    bool? genreChecked,
    String? imagePath,
    bool clearImagePath = false,
    String? imageSource,
    bool clearImageSource = false,
    int? imageVersion,
    String? videoProfileStreamUrl,
    bool clearVideoProfileStreamUrl = false,
    String? videoProfileWideStreamUrl,
    bool clearVideoProfileWideStreamUrl = false,
    bool? videoProfileChecked,
    int? videoProfileVersion,
  }) {
    return ArtistGenreResult(
      genres: genres ?? this.genres,
      source: source ?? this.source,
      scannedAt: scannedAt ?? this.scannedAt,
      genreChecked: genreChecked ?? this.genreChecked,
      imagePath: clearImagePath ? null : (imagePath ?? this.imagePath),
      imageSource: clearImageSource ? null : (imageSource ?? this.imageSource),
      imageVersion: imageVersion ?? this.imageVersion,
      videoProfileStreamUrl: clearVideoProfileStreamUrl
          ? null
          : (videoProfileStreamUrl ?? this.videoProfileStreamUrl),
      videoProfileWideStreamUrl: clearVideoProfileWideStreamUrl
          ? null
          : (videoProfileWideStreamUrl ?? this.videoProfileWideStreamUrl),
      videoProfileChecked: videoProfileChecked ?? this.videoProfileChecked,
      videoProfileVersion: videoProfileVersion ?? this.videoProfileVersion,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'genres': genres,
      'source': source,
      'scannedAt': scannedAt.toIso8601String(),
      'genreChecked': genreChecked || genres.isNotEmpty,
      'imagePath': imagePath,
      'imageSource': imageSource,
      'imageVersion': imageVersion,
      'videoProfileStreamUrl': videoProfileStreamUrl,
      'videoProfileWideStreamUrl': videoProfileWideStreamUrl,
      'videoProfileChecked': videoProfileChecked,
      'videoProfileVersion': videoProfileVersion,
    };
  }

  static String? _sanitizeHttpsUrl(dynamic raw) {
    if (raw is! String) return null;
    final trimmed = raw.trim();
    return trimmed.startsWith('https://') ? trimmed : null;
  }

  factory ArtistGenreResult.fromJson(Map<String, dynamic> json) {
    final raw = json['genres'] as List<dynamic>? ?? const [];
    final parsedGenres = raw
        .map((e) => e.toString())
        .where((e) => e.isNotEmpty)
        .toList();
    final source = json['source'] as String? ?? 'cache';
    final retiredPhoto =
        json['imageSource'] == 'theaudiodb' ||
        (json['imageVersion'] as int? ?? 0) <
            CatalogScanService.currentArtistImageVersion;
    return ArtistGenreResult(
      genres: parsedGenres,
      source: source,
      scannedAt:
          DateTime.tryParse(json['scannedAt'] as String? ?? '') ??
          DateTime.now(),
      genreChecked:
          json['genreChecked'] as bool? ??
          (parsedGenres.isNotEmpty || source == 'none'),
      imagePath: retiredPhoto ? null : json['imagePath'] as String?,
      imageSource: retiredPhoto ? null : json['imageSource'] as String?,
      imageVersion: json['imageVersion'] as int? ?? 0,
      videoProfileStreamUrl: _sanitizeHttpsUrl(json['videoProfileStreamUrl']),
      videoProfileWideStreamUrl: _sanitizeHttpsUrl(
        json['videoProfileWideStreamUrl'],
      ),
      videoProfileChecked: json['videoProfileChecked'] as bool? ?? false,
      videoProfileVersion: json['videoProfileVersion'] as int? ?? 0,
    );
  }
}

/// Automatically detects release type (`Single`, `EP`, or `Album`) and genre
/// for albums and artists using iTunes Search API + MusicBrainz Release-Group
/// fallback with persistent disk caching.
class CatalogScanService {
  CatalogScanService(this._storage, {http.Client? client})
    : _http = DownloadClient(_storage.options, client ?? http.Client());

  final StorageService _storage;
  final http.Client _http;
  http.Client get _client {
    if (_storage.scanCancelled) throw http.ClientException('Scan stopped');
    return _http;
  }

  // Metadata caches are intentionally unlimited (no entry cap or byte limit);
  // only downloaded media files (covers, lyrics, portraits) are subject to
  // per-category storage limits.
  final Map<String, AlbumScanResult> _albumCache = {};
  final Map<String, ArtistGenreResult> _artistCache = {};
  final Map<String, int> _retryAfterMs = {};
  DateTime? _musicBrainzBackoffUntil;
  bool _cacheLoaded = false;
  bool get isCacheLoaded => _cacheLoaded;

  static const int currentReleaseTypeScanVersion = 2;
  static const int currentAnimatedArtworkVersion = 9;
  static const int currentArtistImageVersion = 3;
  static const int currentArtistVideoVersion = 1;

  /// Decodes HTTP responses as UTF-8 regardless of whether the server omits
  /// `charset=utf-8` (Apple Music album HTML sends `Content-Type: text/html`,
  /// which `package:http` otherwise decodes as Latin-1, turning curly
  /// apostrophes like `Man’s` into `Manâ€™s`).
  static String _decodeBody(http.Response res) =>
      utf8.decode(res.bodyBytes, allowMalformed: true);

  static final RegExp _deluxeEditionPattern = RegExp(
    r'\b(?:deluxe|super[\s-]+deluxe|expanded|special[\s-]+edition|collector(?:\x27s)?[\s-]+edition|complete[\s-]+edition|platinum[\s-]+edition|anniversary[\s-]+edition|bonus[\s-]+track(?:s)?)\b',
    caseSensitive: false,
  );

  static final RegExp _taylorsVersionPattern = RegExp(
    r"\btaylor(?:'|’)?s\s+version\b",
    caseSensitive: false,
  );
  static final RegExp _liveEditionPattern = RegExp(
    r'(?:[\(\[]|\s[-–—]\s)[^)\]]*\blive\b|\blive\s+(?:at|from|in|on|album|session|sessions|version|ep|performance)\b',
    caseSensitive: false,
  );
  static final RegExp _remixEditionPattern = RegExp(
    r'\bremix(?:es|ed)?\b',
    caseSensitive: false,
  );
  static final RegExp _acousticEditionPattern = RegExp(
    r'\b(?:acoustic|unplugged)\b',
    caseSensitive: false,
  );
  static final RegExp _instrumentalEditionPattern = RegExp(
    r'\binstrumental(?:s)?\b',
    caseSensitive: false,
  );
  static final RegExp _karaokeEditionPattern = RegExp(
    r'\bkaraoke\b',
    caseSensitive: false,
  );
  static final RegExp _spedUpEditionPattern = RegExp(
    r'\b(?:sped[\s-]+up|slowed(?:\s*\+\s*reverb)?|nightcore|8d\s+audio)\b',
    caseSensitive: false,
  );
  static final RegExp _commentaryEditionPattern = RegExp(
    r'\b(?:commentary|track[\s-]+by[\s-]+track)\b',
    caseSensitive: false,
  );
  static final RegExp _acapellaEditionPattern = RegExp(
    r'\ba[\s-]*cap+ella\b',
    caseSensitive: false,
  );
  static final RegExp _tributeEditionPattern = RegExp(
    r'\b(?:tribute\s+to|made\s+famous|originally\s+performed|cover\s+version|in\s+the\s+style\s+of|lullaby\s+renditions?|piano\s+tribute)\b',
    caseSensitive: false,
  );
  static final RegExp _soundtrackEditionPattern = RegExp(
    r'\b(?:original\s+(?:motion\s+picture|film|television|series|game|video\s+game|broadway|cast)\s+soundtrack|music\s+from\s+(?:and\s+inspired\s+by\s+)?the\s+motion\s+picture)\b',
    caseSensitive: false,
  );

  /// Returns `true` when an album title or URL slug identifies a Deluxe /
  /// Expanded / Special / Anniversary / Bonus-track edition.
  static bool isDeluxeEdition(String value) {
    final normalized = value.replaceAll('-', ' ').replaceAll('_', ' ');
    return _deluxeEditionPattern.hasMatch(normalized);
  }

  static Set<String> _editionQualifiers(String value) {
    final normalized = value.replaceAll('_', ' ');
    final out = <String>{};
    if (isDeluxeEdition(normalized)) out.add('deluxe');
    if (_taylorsVersionPattern.hasMatch(normalized)) out.add('taylors_version');
    if (_liveEditionPattern.hasMatch(normalized)) out.add('live');
    if (_remixEditionPattern.hasMatch(normalized)) out.add('remix');
    if (_acousticEditionPattern.hasMatch(normalized)) out.add('acoustic');
    if (_instrumentalEditionPattern.hasMatch(normalized)) {
      out.add('instrumental');
    }
    if (_karaokeEditionPattern.hasMatch(normalized)) out.add('karaoke');
    if (_spedUpEditionPattern.hasMatch(normalized)) out.add('sped_up');
    if (_commentaryEditionPattern.hasMatch(normalized)) out.add('commentary');
    if (_acapellaEditionPattern.hasMatch(normalized)) out.add('acapella');
    if (_tributeEditionPattern.hasMatch(normalized)) out.add('tribute');
    if (_soundtrackEditionPattern.hasMatch(normalized)) out.add('soundtrack');
    return out;
  }

  /// Returns `true` when [candidate] represents a different edition/variant
  /// from [target] (Deluxe vs Standard, Taylor's Version, Live, Remix,
  /// Instrumental, Acoustic, Sped Up, Tribute, Soundtrack, etc.).
  static bool hasConflictingEdition(
    String target,
    String candidate, {
    String? candidateUrl,
    String? expectedReleaseType,
  }) {
    final targetIsDeluxe = isDeluxeEdition(target);
    final candidateIsDeluxe =
        isDeluxeEdition(candidate) ||
        (candidateUrl != null && isDeluxeEdition(candidateUrl));
    if (targetIsDeluxe != candidateIsDeluxe) return true;

    final targetQuals = _editionQualifiers(target);
    final candQuals = _editionQualifiers(candidate);
    if (candidateUrl != null) {
      final urlText = candidateUrl.replaceAll('-', ' ');
      if (_taylorsVersionPattern.hasMatch(urlText)) {
        candQuals.add('taylors_version');
      }
      if (_karaokeEditionPattern.hasMatch(urlText)) candQuals.add('karaoke');
      if (_tributeEditionPattern.hasMatch(urlText)) candQuals.add('tribute');
    }

    final expected = expectedReleaseType?.trim().toLowerCase();
    if (expected == 'live') targetQuals.add('live');
    if (expected == 'remix') targetQuals.add('remix');
    if (expected == 'soundtrack') targetQuals.add('soundtrack');

    return targetQuals.difference(candQuals).isNotEmpty ||
        candQuals.difference(targetQuals).isNotEmpty;
  }

  static const _timeout = Duration(seconds: 8);
  static const _userAgent = 'KMusic/1.0';

  static List<String> allArtistSearchCandidates(String artist) {
    final trimmed = artist.trim();
    if (trimmed.isEmpty || trimmed.toLowerCase() == 'unknown artist') {
      return const [];
    }
    final seen = <String>{};
    final out = <String>[];
    void addUnique(String value) {
      final cleaned = value.trim();
      if (cleaned.isEmpty || cleaned.toLowerCase() == 'unknown artist') return;
      if (seen.add(cleaned.toLowerCase())) {
        out.add(cleaned);
      }
    }

    addUnique(trimmed);
    final parts = trimmed.split(
      RegExp(
        r'\s+(?:feat\.?|ft\.?|featuring|with|vs\.?|x)\s+|[,;/&]',
        caseSensitive: false,
      ),
    );
    for (final part in parts) {
      addUnique(part);
    }
    return out;
  }

  static String primaryArtistForSearch(String artist) {
    final trimmed = artist.trim();
    if (trimmed.isEmpty || trimmed.toLowerCase() == 'unknown artist') {
      return '';
    }
    final parts = trimmed.split(
      RegExp(
        r'\s+(?:feat\.?|ft\.?|featuring|with|vs\.?|x)\s+|[,;/&]',
        caseSensitive: false,
      ),
    );
    final primary = parts.firstOrNull?.trim() ?? trimmed;
    return primary.isNotEmpty ? primary : trimmed;
  }

  static bool needsAnimatedArtworkRefresh(
    AlbumScanResult? cached, {
    int quality = StorageService.defaultAnimatedArtworkQuality,
  }) {
    if (cached == null) return true;
    if (!cached.animatedArtworkChecked) return true;
    if (cached.animatedArtworkQuality != quality) return true;
    if (cached.animatedArtworkVersion < currentAnimatedArtworkVersion) {
      return true;
    }
    final localPath = cached.tallAnimatedArtworkPath;
    if (localPath != null && localPath.isNotEmpty) {
      final f = File(localPath);
      if (!f.existsSync()) {
        return cached.tallAnimatedArtworkStreamUrl?.isNotEmpty != true;
      }
      // Older caches stored a raw fragmented HLS .mp4 without a sibling .m3u8.
      if (localPath.toLowerCase().endsWith('.mp4') &&
          p.basename(localPath).startsWith('am_')) {
        final siblingM3u8 = p.setExtension(localPath, '.m3u8');
        if (!File(siblingM3u8).existsSync()) return true;
      }
    }
    return false;
  }

  static String albumKey(String album, String artist) =>
      '${normalizeKey(album)}::${normalizeKey(artist)}';

  static String artistKey(String artist) => normalizeKey(artist);

  static String normalizeKey(String value) =>
      value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  Future<void> loadCache() async {
    if (_cacheLoaded) return;
    final raw = await _storage.loadCatalogScanCache();
    final albumsMap = raw['albums'];
    if (albumsMap is Map) {
      for (final entry in albumsMap.entries) {
        if (entry.value is Map) {
          final result = AlbumScanResult.fromJson(
            Map<String, dynamic>.from(entry.value as Map),
          );
          // Retry misses cached by the rolled-back artwork scanner.
          final wasSkipped =
              (result.animatedArtworkVersion > currentAnimatedArtworkVersion ||
                  (raw['symbolAlbumsV1'] != true &&
                      result.animatedArtworkChecked &&
                      result.tallAnimatedArtworkPath?.isNotEmpty != true &&
                      result.tallAnimatedArtworkStreamUrl?.isNotEmpty != true &&
                      _legacySymbolMiss(entry.key.toString()))) &&
              (result.animatedArtworkPath?.isNotEmpty != true) &&
              (result.animatedArtworkStreamUrl?.isNotEmpty != true);
          _albumCache[entry.key.toString()] = wasSkipped
              ? result.copyWith(animatedArtworkChecked: false)
              : result;
        }
      }
    }
    final artistsMap = raw['artists'];
    if (artistsMap is Map) {
      for (final entry in artistsMap.entries) {
        if (entry.value is Map) {
          _artistCache[entry.key.toString()] = ArtistGenreResult.fromJson(
            Map<String, dynamic>.from(entry.value as Map),
          );
        }
      }
    }
    final retryMap = raw['retryAfter'];
    if (retryMap is Map) {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      for (final entry in retryMap.entries) {
        final until = entry.value;
        if (until is int && until > nowMs) {
          _retryAfterMs[entry.key.toString()] = until;
        }
      }
    }
    _cacheLoaded = true;
  }

  int _pendingChanges = 0;

  bool canRetryCatalogKey(String key, {DateTime? now}) {
    final until = _retryAfterMs[key];
    if (until == null) return true;
    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    if (until <= nowMs) {
      _retryAfterMs.remove(key);
      _pendingChanges++;
      return true;
    }
    return false;
  }

  void recordCatalogRetry(
    String key, {
    required bool complete,
    Duration cooldown = const Duration(hours: 24),
  }) {
    if (complete) {
      if (_retryAfterMs.remove(key) != null) {
        _pendingChanges++;
      }
      return;
    }
    final until = DateTime.now().add(cooldown).millisecondsSinceEpoch;
    _retryAfterMs[key] = until;
    _pendingChanges++;
  }

  void clearRetryAfter({String? prefix}) {
    final before = _retryAfterMs.length;
    if (prefix == null) {
      _retryAfterMs.clear();
    } else {
      _retryAfterMs.removeWhere((k, _) => k.startsWith(prefix));
    }
    if (_retryAfterMs.length != before) {
      _pendingChanges++;
    }
  }

  /// Drops cached local portrait file paths after the user explicitly clears
  /// the Artist photos cache, while keeping unlimited artist metadata (genres,
  /// checked flags, video URLs) intact so restarting the app does not silently
  /// re-download cleared portraits.
  Future<void> clearCachedArtistPhotoPaths() async {
    if (!_cacheLoaded) {
      if (!_storage.hasCatalogScanCache) return;
      await loadCache();
    }
    var changed = false;
    for (final key in _artistCache.keys.toList()) {
      final entry = _artistCache[key];
      if (entry != null &&
          (entry.imagePath != null || entry.imageSource != null)) {
        _artistCache[key] = entry.copyWith(
          clearImagePath: true,
          clearImageSource: true,
        );
        changed = true;
      }
    }
    if (changed) {
      _pendingChanges++;
      await flushChanges();
    }
  }

  Future<void> _saveCache() async {
    if (++_pendingChanges < 8 && _storage.inCatalogScan) return;
    await flushChanges();
  }

  Future<void> flushChanges() async {
    if (_pendingChanges == 0) return;
    _pendingChanges = 0;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    _retryAfterMs.removeWhere((_, until) => until <= nowMs);
    await _storage.saveCatalogScanCache({
      'symbolAlbumsV1': true,
      'albums': _albumCache.map((k, v) => MapEntry(k, v.toJson())),
      'artists': _artistCache.map((k, v) => MapEntry(k, v.toJson())),
      if (_retryAfterMs.isNotEmpty)
        'retryAfter': Map<String, int>.from(_retryAfterMs),
    });
  }

  AlbumScanResult? getCachedAlbum(String album, String artist) =>
      _albumCache[albumKey(album, artist)];

  /// Looks up a cached album scan matching [album] and [artist], falling back
  /// to any cached entry for the same normalized album name that shares an
  /// artist in [candidateArtists] (helps collab albums where tracks list
  /// different primary artists).
  AlbumScanResult? findCachedAlbumForMotion(
    String album,
    String artist, {
    Iterable<String> candidateArtists = const [],
  }) {
    if (_storage.motionRemoved(albumKey(album, artist))) return null;
    final direct = getCachedAlbum(album, artist);
    const quality = StorageService.defaultAnimatedArtworkQuality;
    if (direct != null &&
        direct.animatedArtworkQuality == quality &&
        direct.animatedArtworkVersion >= currentAnimatedArtworkVersion &&
        ((direct.tallAnimatedArtworkPath != null &&
                direct.tallAnimatedArtworkPath!.isNotEmpty) ||
            (direct.tallAnimatedArtworkStreamUrl != null &&
                direct.tallAnimatedArtworkStreamUrl!.isNotEmpty))) {
      return direct;
    }

    final normAlbum = normalizeKey(album);
    if (normAlbum.isEmpty || normAlbum == 'unknown album') return direct;
    final prefix = '$normAlbum::';
    final artistSet = <String>{
      ...allArtistSearchCandidates(artist).map(normalizeKey),
      for (final candidate in candidateArtists)
        ...allArtistSearchCandidates(candidate).map(normalizeKey),
    };

    for (final entry in _albumCache.entries) {
      if (!entry.key.startsWith(prefix)) continue;
      final res = entry.value;
      if (res.animatedArtworkQuality != quality) continue;
      if (_storage.motionRemoved(entry.key)) continue;
      if (res.animatedArtworkVersion < currentAnimatedArtworkVersion) continue;
      final hasMotion =
          (res.tallAnimatedArtworkPath != null &&
              res.tallAnimatedArtworkPath!.isNotEmpty) ||
          (res.tallAnimatedArtworkStreamUrl != null &&
              res.tallAnimatedArtworkStreamUrl!.isNotEmpty);
      if (!hasMotion) continue;
      final cachedArtist = entry.key.substring(prefix.length);
      final cachedParts = allArtistSearchCandidates(cachedArtist)
          .map(normalizeKey)
          .toSet();
      if (cachedArtist == normalizeKey(artist) ||
          cachedParts.intersection(artistSet).isNotEmpty) {
        return res;
      }
    }
    return direct;
  }

  ArtistGenreResult? getCachedArtist(String artist) =>
      _artistCache[artistKey(artist)];

  Future<void> invalidateAlbum(String album, String artist) async {
    await loadCache();
    if (_albumCache.remove(albumKey(album, artist)) != null) {
      await _saveCache();
    }
  }

  Future<AlbumScanResult?> scanAlbum({
    required String album,
    required String artist,
    Iterable<String> allArtists = const [],
    String? releaseType,
    int? releaseYear,
    int? localTrackCount,
    int? expectedTrackTotal,
    String? sampleTrackTitle,
    bool forceRefresh = false,
  }) async {
    await loadCache();

    final cleanAlbum = album.trim();
    final cleanArtist = artist.trim();
    if (cleanAlbum.isEmpty || cleanAlbum.toLowerCase() == 'unknown album') {
      return null;
    }

    final key = albumKey(cleanAlbum, cleanArtist);
    if (!forceRefresh && _albumCache.containsKey(key)) {
      return _albumCache[key];
    }

    final queryArtist = cleanArtist.toLowerCase() == 'unknown artist'
        ? ''
        : cleanArtist;
    final itunes = await _lookupItunesCatalog(
      cleanAlbum: cleanAlbum,
      queryArtist: queryArtist,
      cleanArtist: cleanArtist,
      allArtists: allArtists,
      releaseType: releaseType,
      releaseYear: releaseYear,
      localTrackCount: localTrackCount,
      expectedTrackTotal: expectedTrackTotal,
      sampleTrackTitle: sampleTrackTitle,
    );
    var result = itunes.result;
    var checkedReleaseType = false;

    // 2. Cross-check / Fallback: MusicBrainz Release-Group API.
    // iTunes frequently returns a reissue, remaster, or digital licensing date
    // instead of the original release date. MusicBrainz `first-release-date`
    // reflects the true original release date of the album.
    final mbAllowed =
        forceRefresh ||
        _musicBrainzBackoffUntil == null ||
        !DateTime.now().isBefore(_musicBrainzBackoffUntil!);
    if (mbAllowed) {
      try {
        final escapedAlbum = _escapeLucene(
          result == null ? cleanAlbum : _stripEditionMarkers(cleanAlbum),
        );
        final escapedArtist = _escapeLucene(primaryArtistForSearch(queryArtist));
        if (escapedAlbum.isNotEmpty) {
          final query = escapedArtist.isNotEmpty
              ? 'releasegroup:"$escapedAlbum" AND artist:"$escapedArtist"'
              : 'releasegroup:"$escapedAlbum"';
          final uri = Uri.https('musicbrainz.org', '/ws/2/release-group/', {
            'query': query,
            'fmt': 'json',
            'limit': '8',
          });
          final res = await _client
              .get(uri, headers: const {'User-Agent': _userAgent})
              .timeout(_timeout);
          if (res.statusCode == 200) {
            _musicBrainzBackoffUntil = null;
            final mb = parseMusicBrainzReleaseGroupResponse(
              _decodeBody(res),
              album: cleanAlbum,
              artist: queryArtist,
            );
            checkedReleaseType = true;
            if (result == null) {
              result = mb;
            } else if (mb != null) {
              if ((result.genre?.trim().isEmpty ?? true) && mb.genre != null) {
                result = result.copyWith(genre: mb.genre);
              }
              if (specialReleaseTypes.containsValue(mb.releaseType)) {
                result = result.copyWith(releaseType: mb.releaseType);
              }
              final mbDate = mb.releaseDate;
              final itDate = result.releaseDate;
              if (mbDate != null && (itDate == null || mbDate.isBefore(itDate))) {
                result = result.copyWith(releaseDate: mbDate);
              }
              if (mb.albumArtists.isNotEmpty) {
                result = result.copyWith(albumArtists: mb.albumArtists);
              }
            }
          } else if (res.statusCode == 429 || res.statusCode == 503) {
            // MusicBrainz enforces a strict 1 req/s limit; back off so a large
            // library scan doesn't hammer doomed requests.
            _musicBrainzBackoffUntil = DateTime.now().add(
              const Duration(seconds: 60),
            );
          }
        }
      } catch (_) {
        // Leave iTunes result or null if offline / unreachable.
      }
    }

    if (result != null) {
      final prev = _albumCache[key];
      final merged = result.copyWith(
        releaseType:
            !checkedReleaseType &&
                specialReleaseTypes.containsValue(prev?.releaseType)
            ? prev!.releaseType
            : result.releaseType,
        releaseTypeScanVersion: checkedReleaseType
            ? currentReleaseTypeScanVersion
            : prev?.releaseTypeScanVersion,
        albumArtists: result.albumArtists.isNotEmpty
            ? result.albumArtists
            : prev?.albumArtists,
        genre: result.genre?.trim().isNotEmpty == true
            ? result.genre
            : prev?.genre,
        releaseDate: result.releaseDate ?? prev?.releaseDate,
        collectionViewUrl: result.collectionViewUrl ?? prev?.collectionViewUrl,
        animatedArtworkPath: prev?.animatedArtworkPath,
        animatedArtworkStreamUrl: prev?.animatedArtworkStreamUrl,
        tallAnimatedArtworkPath: prev?.tallAnimatedArtworkPath,
        tallAnimatedArtworkStreamUrl: prev?.tallAnimatedArtworkStreamUrl,
        tallAnimatedArtworkBgColor: prev?.tallAnimatedArtworkBgColor,
        animatedArtworkChecked: prev?.animatedArtworkChecked ?? false,
        animatedArtworkVersion: prev?.animatedArtworkVersion ?? 0,
        animatedArtworkQuality: prev?.animatedArtworkQuality,
      );
      _albumCache[key] = merged;
      await _saveCache();
      return merged;
    }

    // Both catalogs responded cleanly with no match: persist a clean-miss
    // marker in the unlimited metadata cache so restarts don't re-query it.
    if (itunes.contacted && checkedReleaseType) {
      final prev = _albumCache[key];
      _albumCache[key] =
          (prev ??
                  AlbumScanResult(
                    releaseType: 'Album',
                    source: 'none',
                    scannedAt: DateTime.now(),
                  ))
              .copyWith(
                releaseTypeScanVersion: currentReleaseTypeScanVersion,
                scannedAt: DateTime.now(),
              );
      await _saveCache();
    }
    return null;
  }

  static String? _appleCollectionId(String url) {
    final m = RegExp(r'/(\d{5,})(?:[/?#]|$)').firstMatch(url);
    return m?.group(1);
  }

  /// Strips track-specific query parameters (`?i=...&uo=4`) from an Apple Music
  /// collection URL so it cleanly targets the album page.
  static String _normalizeAppleAlbumUrl(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || !uri.hasScheme) return url.trim();
    if (uri.queryParameters.isEmpty) return uri.toString();
    return uri.replace(query: '').toString().replaceAll(RegExp(r'\?$'), '');
  }

  Future<
    ({
      AlbumScanResult? result,
      List<String> collectionUrls,
      List<String> bridgeUrls,
      bool contacted,
    })
  >
  _lookupItunesCatalog({
    required String cleanAlbum,
    required String queryArtist,
    required String cleanArtist,
    Iterable<String> allArtists = const [],
    String? releaseType,
    int? releaseYear,
    int? localTrackCount,
    int? expectedTrackTotal,
    bool allowReissueYearDrift = false,
    String? sampleTrackTitle,
  }) async {
    final combinedArtists = <String>[
      ...allArtistSearchCandidates(
        queryArtist.isNotEmpty ? queryArtist : cleanArtist,
      ),
      for (final a in allArtists) ...allArtistSearchCandidates(a),
    ];
    final seenArtists = <String>{};
    final artistCandidates = <String>[];
    for (final a in combinedArtists) {
      if (seenArtists.add(a.toLowerCase())) {
        artistCandidates.add(a);
      }
    }
    if (artistCandidates.isEmpty) {
      artistCandidates.add('');
    }
    final strippedAlbum = _stripEditionMarkers(cleanAlbum, artist: cleanArtist);
    final albumTerms = <String>[
      cleanAlbum,
      if (strippedAlbum.isNotEmpty &&
          strippedAlbum != cleanAlbum.trim().toLowerCase())
        strippedAlbum,
      if (normalizeKey(cleanArtist) == 'ed sheeran' &&
          _symbols.containsKey(strippedAlbum) &&
          !cleanAlbum.contains(_symbols[strippedAlbum]!))
        _symbols[strippedAlbum]!,
    ];

    var contacted = false;
    AlbumScanResult? bestResult;
    final explicitUrls = <String>[];
    final regularUrls = <String>[];
    final bridgeUrls = <String>[];
    final seenIds = <String>{};
    final seenBridgeIds = <String>{};

    void addUrl(String? url, {bool preferFront = false}) {
      if (url == null || url.trim().isEmpty) return;
      final cleaned = _normalizeAppleAlbumUrl(url);
      final idKey = _appleCollectionId(cleaned) ?? cleaned.toLowerCase();
      if (seenIds.add(idKey)) {
        if (preferFront) {
          explicitUrls.add(cleaned);
        } else {
          regularUrls.add(cleaned);
        }
      }
    }

    void addBridgeUrl(String? url) {
      if (url == null || url.trim().isEmpty) return;
      final cleaned = _normalizeAppleAlbumUrl(url);
      final idKey = _appleCollectionId(cleaned) ?? cleaned.toLowerCase();
      if (seenBridgeIds.add(idKey) && bridgeUrls.length < 2) {
        bridgeUrls.add(cleaned);
      }
    }

    for (final artistTerm in artistCandidates.take(3)) {
      for (final albumTerm in albumTerms) {
        try {
          final term = [
            artistTerm,
            albumTerm,
          ].where((s) => s.isNotEmpty).join(' ');
          final uri = Uri.https('itunes.apple.com', '/search', {
            'term': term,
            'entity': 'album',
            'limit': '15',
          });
          final res = await _client
              .get(uri, headers: const {'User-Agent': _userAgent})
              .timeout(_timeout);
          if (res.statusCode == 200) {
            contacted = true;
            final body = _decodeBody(res);
            final candidateUrls = parseItunesAlbumCollectionUrls(
              body,
              album: cleanAlbum,
              artist: artistTerm,
              allArtists: artistCandidates,
              releaseType: releaseType,
              releaseYear: releaseYear,
              localTrackCount: localTrackCount,
              expectedTrackTotal: expectedTrackTotal,
              allowReissueYearDrift: allowReissueYearDrift,
            );
            for (final u in candidateUrls) {
              addUrl(u);
            }
            for (final bu in parseItunesEditionBridgeUrls(
              body,
              album: cleanAlbum,
              artist: artistTerm,
              allArtists: artistCandidates,
            )) {
              addBridgeUrl(bu);
            }
            bestResult ??= parseItunesAlbumResponse(
              body,
              album: cleanAlbum,
              artist: artistTerm,
              allArtists: artistCandidates,
              releaseType: releaseType,
              releaseYear: releaseYear,
              localTrackCount: localTrackCount,
              expectedTrackTotal: expectedTrackTotal,
            );
          }
        } catch (_) {}
      }
      if (bestResult != null && regularUrls.length >= 3) break;
    }

    // Apple's `entity=album` search often returns only the Clean edition (which
    // frequently lacks animated artwork, e.g. UTOPIA) or hides explicit-only
    // albums altogether (e.g. BRAT). Querying `entity=song` with artist + album
    // surfaces the Explicit edition's collectionViewUrl cleanly!
    try {
      final primaryArtist = artistCandidates.first;
      final songAlbumTerm = [
        primaryArtist,
        cleanAlbum,
      ].where((s) => s.isNotEmpty).join(' ');
      if (songAlbumTerm.isNotEmpty) {
        final uri = Uri.https('itunes.apple.com', '/search', {
          'term': songAlbumTerm,
          'entity': 'song',
          'limit': '15',
        });
        final res = await _client
            .get(uri, headers: const {'User-Agent': _userAgent})
            .timeout(_timeout);
        if (res.statusCode == 200) {
          contacted = true;
          final body = _decodeBody(res);
          final songCollectionUrls = parseItunesAlbumCollectionUrls(
            body,
            album: cleanAlbum,
            artist: primaryArtist,
            allArtists: artistCandidates,
            releaseType: releaseType,
            releaseYear: releaseYear,
            localTrackCount: localTrackCount,
            expectedTrackTotal: expectedTrackTotal,
            allowReissueYearDrift: allowReissueYearDrift,
            isSongSearchResult: true,
          );
          for (final u in songCollectionUrls) {
            addUrl(u, preferFront: true);
          }
          bestResult ??= parseItunesAlbumResponse(
            body,
            album: cleanAlbum,
            artist: primaryArtist,
            allArtists: artistCandidates,
            releaseType: releaseType,
            releaseYear: releaseYear,
            localTrackCount: localTrackCount,
            expectedTrackTotal: expectedTrackTotal,
          );
        }
      }
    } catch (_) {}

    final trackTitle = sampleTrackTitle?.trim() ?? '';
    if (trackTitle.isNotEmpty &&
        (bestResult == null || (explicitUrls.isEmpty && regularUrls.isEmpty))) {
      for (final artistTerm in artistCandidates.take(3)) {
        try {
          final term = [
            artistTerm,
            trackTitle,
          ].where((s) => s.isNotEmpty).join(' ');
          final uri = Uri.https('itunes.apple.com', '/search', {
            'term': term,
            'entity': 'song',
            'limit': '10',
          });
          final res = await _client
              .get(uri, headers: const {'User-Agent': _userAgent})
              .timeout(_timeout);
          if (res.statusCode == 200) {
            contacted = true;
            final body = _decodeBody(res);
            final hit = parseItunesSongResponse(
              body,
              trackTitle: trackTitle,
              artist: artistTerm,
              allArtists: artistCandidates,
              album: cleanAlbum,
              releaseType: releaseType,
              releaseYear: releaseYear,
              localTrackCount: localTrackCount,
              expectedTrackTotal: expectedTrackTotal,
              allowReissueYearDrift: allowReissueYearDrift,
            );
            if (hit != null) {
              addUrl(hit.collectionViewUrl);
              bestResult ??= hit;
              break;
            }
          }
        } catch (_) {}
      }
    }

    if (bestResult != null) {
      addUrl(bestResult.collectionViewUrl);
    }

    return (
      result: bestResult,
      collectionUrls: [...explicitUrls, ...regularUrls],
      bridgeUrls: bridgeUrls,
      contacted: contacted,
    );
  }

  Future<void> _deleteMotionFiles(String? path) async {
    if (path == null || path.isEmpty) return;
    try {
      final f = File(path);
      if (await f.exists()) {
        await _storage.removeDownload(f);
      }
      final baseNoExt = p.withoutExtension(path);
      for (final siblingExt in const ['.mp4', '.m3u8']) {
        final sibling = File('$baseNoExt$siblingExt');
        if (sibling.path != path && await sibling.exists()) {
          await _storage.removeDownload(sibling);
        }
      }
    } catch (_) {}
  }

  Future<void> clearAlbumAnimatedArtwork(String album, String artist) async {
    await loadCache();
    final key = albumKey(album, artist);
    await _storage.setMotionRemoved(key, true);
    final existing = _albumCache[key];
    if (existing == null) return;
    await _deleteMotionFiles(existing.animatedArtworkPath);
    await _deleteMotionFiles(existing.tallAnimatedArtworkPath);
    _albumCache[key] = existing.copyWith(
      clearAnimatedArtworkPath: true,
      clearAnimatedArtworkStreamUrl: true,
      clearTallAnimatedArtworkPath: true,
      clearTallAnimatedArtworkStreamUrl: true,
      clearTallAnimatedArtworkBgColor: true,
      animatedArtworkChecked: true,
      animatedArtworkVersion: currentAnimatedArtworkVersion,
      animatedArtworkQuality: StorageService.defaultAnimatedArtworkQuality,
    );
    await _saveCache();
  }

  /// Scans public Apple Music album pages for official tall (3:4) animated
  /// artwork (`.m3u8` + offline byte-ranged `.mp4` HLS bundle), caching locally.
  ///
  /// Uses multi-signal album verification (album title, edition/Deluxe parity,
  /// artist credits, release type, track count, release year, and on-page
  /// tracklist cross-checking) and strictly scopes extraction to the primary
  /// album header so albums without animated covers never inherit another
  /// album's artwork.
  Future<String?> scanAppleMusicAnimatedArtwork({
    required String album,
    required String artist,
    Iterable<String> allArtists = const [],
    String? releaseType,
    int? releaseYear,
    int? localTrackCount,
    int? expectedTrackTotal,
    String? sampleTrackTitle,
    Iterable<String> trackTitles = const [],
    bool forceRefresh = false,
  }) async {
    await loadCache();

    final cleanAlbum = album.trim();
    final cleanArtist = artist.trim();
    if (cleanAlbum.isEmpty || cleanAlbum.toLowerCase() == 'unknown album') {
      return null;
    }

    final key = albumKey(cleanAlbum, cleanArtist);
    if (_storage.motionRemoved(key)) return null;
    const quality = StorageService.defaultAnimatedArtworkQuality;
    final cached = _albumCache[key];
    final existingSquarePath = cached?.animatedArtworkPath;
    final existingTallPath = cached?.tallAnimatedArtworkPath;
    final hasValidLocal =
        existingTallPath != null &&
        existingTallPath.isNotEmpty &&
        File(existingTallPath).existsSync() &&
        !needsAnimatedArtworkRefresh(cached, quality: quality);

    if (!forceRefresh) {
      if (hasValidLocal) return existingTallPath;
      if (cached != null &&
          cached.animatedArtworkChecked &&
          cached.animatedArtworkQuality == quality &&
          cached.animatedArtworkVersion >= currentAnimatedArtworkVersion) {
        final tallStream = cached.tallAnimatedArtworkStreamUrl;
        if (_storage.canCacheCategory(MediaCacheCategory.animatedCovers) &&
            !_storage.scanCancelled &&
            tallStream != null &&
            tallStream.isNotEmpty) {
          final recachedTall = await _cacheVariantFromStreamUrl(
            tallStream,
            cleanAlbum,
            cleanArtist,
            quality,
            isTall: true,
          );
          if (recachedTall != null) {
            _albumCache[key] = cached.copyWith(
              clearAnimatedArtworkPath: true,
              clearAnimatedArtworkStreamUrl: true,
              tallAnimatedArtworkPath: recachedTall,
            );
            await _saveCache();
            return recachedTall;
          }
        }
        return tallStream;
      }
    }

    final localTracks = <String>[
      for (final t in trackTitles)
        if (t.trim().isNotEmpty) t.trim(),
      if (sampleTrackTitle != null && sampleTrackTitle.trim().isNotEmpty)
        sampleTrackTitle.trim(),
    ];

    final itunes = await _lookupItunesCatalog(
      cleanAlbum: cleanAlbum,
      queryArtist: cleanArtist,
      cleanArtist: cleanArtist,
      allArtists: allArtists,
      releaseType: releaseType,
      releaseYear: releaseYear,
      localTrackCount: localTrackCount,
      expectedTrackTotal: expectedTrackTotal,
      allowReissueYearDrift: localTracks.isNotEmpty,
      sampleTrackTitle: sampleTrackTitle ?? localTracks.firstOrNull,
    );

    // Do NOT reuse a stale/unverified cached URL on forceRefresh or version
    // upgrades, otherwise an inaccurate URL from an earlier scanner version
    // would be checked first and re-applied.
    final canReuseCachedUrl =
        !forceRefresh &&
        cached != null &&
        cached.animatedArtworkVersion >= currentAnimatedArtworkVersion &&
        cached.collectionViewUrl != null &&
        cached.collectionViewUrl!.isNotEmpty &&
        !hasConflictingEdition(
          cleanAlbum,
          cleanAlbum,
          candidateUrl: cached.collectionViewUrl,
          expectedReleaseType: releaseType,
        );
    final candidateQueue = <String>[
      if (canReuseCachedUrl) cached.collectionViewUrl!,
      ...itunes.collectionUrls,
    ];
    final visitedIds = <String>{};
    String? savedTallPath;
    String? tallStreamVariantUrl;
    String? tallBgColor;
    String? matchedCollectionUrl = canReuseCachedUrl
        ? cached.collectionViewUrl
        : null;
    List<String> verifiedPageArtists = const [];
    var pageFetched = false;
    var sawApple404 = false;
    var hadTransientAppleError = false;
    var fetchedCount = 0;

    void enqueueMatchingOtherVersions(
      List<({String title, String url, int? trackCount, bool isExplicit})>
      otherVersions, {
      required int insertAfterIdx,
    }) {
      if (otherVersions.isEmpty) return;
      final twins =
          otherVersions
              .where(
                (ov) =>
                    _titlesMatchForEdition(cleanAlbum, ov.title, cleanArtist) &&
                    !hasConflictingEdition(
                      cleanAlbum,
                      ov.title,
                      candidateUrl: ov.url,
                      expectedReleaseType: releaseType,
                    ) &&
                    _isReleaseTypeCompatible(
                      collectionName: ov.title,
                      trackCount: ov.trackCount ?? 0,
                      targetAlbum: cleanAlbum,
                      expectedReleaseType: releaseType,
                      localTrackCount: localTrackCount,
                      expectedTrackTotal: expectedTrackTotal,
                    ),
              )
              .toList()
            ..sort(
              (a, b) => (b.isExplicit ? 1 : 0).compareTo(a.isExplicit ? 1 : 0),
            );
      var offset = 1;
      for (final twin in twins.take(2)) {
        final normalizedTwin = _normalizeAppleAlbumUrl(twin.url);
        final twinId =
            _appleCollectionId(normalizedTwin) ?? normalizedTwin.toLowerCase();
        if (!visitedIds.contains(twinId) &&
            !candidateQueue.contains(normalizedTwin)) {
          final targetIdx = insertAfterIdx + offset;
          if (targetIdx <= candidateQueue.length) {
            candidateQueue.insert(targetIdx, normalizedTwin);
          } else {
            candidateQueue.add(normalizedTwin);
          }
          offset++;
        }
      }
    }

    Future<bool> inspectCandidateUrl(
      String pageUrl, {
      required int queueIdx,
    }) async {
      final idKey = _appleCollectionId(pageUrl) ?? pageUrl.toLowerCase();
      if (!visitedIds.add(idKey)) return false;
      try {
        final pageUri = Uri.tryParse(pageUrl);
        if (pageUri == null || !pageUri.hasScheme) return false;
        final pageRes = await _client
            .get(pageUri, headers: const {'User-Agent': _browserAgent})
            .timeout(const Duration(seconds: 10));
        if (pageRes.statusCode == 404) {
          sawApple404 = true;
          return false;
        }
        if (pageRes.statusCode != 200) {
          hadTransientAppleError = true;
          return false;
        }
        pageFetched = true;
        fetchedCount++;

        final parsedPage = parseAppleMusicAlbumPage(_decodeBody(pageRes));
        if (parsedPage.isStructuredPage &&
            !verifyAppleMusicAlbumPage(
              parsedPage,
              album: cleanAlbum,
              artist: cleanArtist,
              allArtists: allArtists,
              releaseType: releaseType,
              releaseYear: releaseYear,
              localTrackCount: localTrackCount,
              expectedTrackTotal: expectedTrackTotal,
              trackTitles: localTracks,
            )) {
          return false;
        }
        if (parsedPage.isStructuredPage &&
            verifiedPageArtists.isEmpty &&
            parsedPage.artists.isNotEmpty) {
          verifiedPageArtists = parsedPage.artists;
        }

        final tallMasterUrls = parsedPage.tallMotionPlaylistUrls.isNotEmpty
            ? parsedPage.tallMotionPlaylistUrls
            : (!parsedPage.isStructuredPage
                  ? parsedPage.motionPlaylistUrls
                  : const <String>[]);
        if (tallMasterUrls.isEmpty) {
          if (parsedPage.isStructuredPage) {
            enqueueMatchingOtherVersions(
              parsedPage.otherVersions,
              insertAfterIdx: queueIdx,
            );
          }
          return false;
        }

        if (!_storage.scanCancelled) {
          final tl = await _downloadMotionFromMasterUrls(
            masterUrls: tallMasterUrls,
            album: cleanAlbum,
            artist: cleanArtist,
            quality: quality,
            preferTall: true,
            requireTallPortrait: parsedPage.tallMotionPlaylistUrls.isEmpty,
            existingLocalPath: cached?.animatedArtworkQuality == quality
                ? existingTallPath
                : null,
            existingStreamUrl: cached?.animatedArtworkQuality == quality
                ? cached?.tallAnimatedArtworkStreamUrl
                : null,
          );
          if (tl.streamUrl != null) {
            tallStreamVariantUrl = tl.streamUrl;
            savedTallPath = tl.localPath;
            tallBgColor = parsedPage.tallBgColor;
            matchedCollectionUrl = pageUrl;
          }
        }
        return tallStreamVariantUrl != null;
      } catch (_) {
        return false;
      }
    }

    var bridgeChecked = false;
    Future<void> runBridgeDiscovery(int insertAfterIdx) async {
      if (bridgeChecked || itunes.bridgeUrls.isEmpty) return;
      bridgeChecked = true;
      for (final bridgeUrl in itunes.bridgeUrls.take(1)) {
        final bId = _appleCollectionId(bridgeUrl) ?? bridgeUrl.toLowerCase();
        if (visitedIds.contains(bId)) continue;
        try {
          final bUri = Uri.tryParse(bridgeUrl);
          if (bUri == null || !bUri.hasScheme) continue;
          final bRes = await _client
              .get(bUri, headers: const {'User-Agent': _browserAgent})
              .timeout(const Duration(seconds: 10));
          if (bRes.statusCode != 200) continue;
          pageFetched = true;
          final bridgePage = parseAppleMusicAlbumPage(_decodeBody(bRes));
          if (bridgePage.isStructuredPage) {
            enqueueMatchingOtherVersions(
              bridgePage.otherVersions,
              insertAfterIdx: insertAfterIdx,
            );
          }
        } catch (_) {}
      }
    }

    for (var idx = 0; idx < candidateQueue.length && fetchedCount < 5; idx++) {
      final found = await inspectCandidateUrl(
        candidateQueue[idx],
        queueIdx: idx,
      );
      if (found) break;
      if (idx == candidateQueue.length - 1) {
        await runBridgeDiscovery(idx);
      }
    }

    // Also run bridge discovery when iTunes returned 0 direct matches
    // (e.g. Explicit-only Deluxe editions like "Short n' Sweet (Deluxe)").
    if (tallStreamVariantUrl == null &&
        candidateQueue.isEmpty &&
        itunes.bridgeUrls.isNotEmpty) {
      await runBridgeDiscovery(-1);
      for (
        var idx = 0;
        idx < candidateQueue.length && fetchedCount < 5;
        idx++
      ) {
        final found = await inspectCandidateUrl(
          candidateQueue[idx],
          queueIdx: idx,
        );
        if (found) break;
      }
    }

    final checkedSuccessfully =
        pageFetched ||
        (!hadTransientAppleError &&
            (sawApple404 || (itunes.contacted && candidateQueue.isEmpty)));

    // Clean up any legacy square animated cover bundle or replaced tall bundle.
    if (existingSquarePath != null && existingSquarePath.isNotEmpty) {
      await _deleteMotionFiles(existingSquarePath);
    }
    if (checkedSuccessfully &&
        existingTallPath != null &&
        existingTallPath.isNotEmpty &&
        savedTallPath != existingTallPath) {
      await _deleteMotionFiles(existingTallPath);
    }

    final resolvedMotion = savedTallPath ?? tallStreamVariantUrl;
    final base =
        _albumCache[key] ??
        cached ??
        itunes.result ??
        AlbumScanResult(
          releaseType: 'Album',
          source: 'apple_music',
          scannedAt: DateTime.now(),
        );
    final updated = base.copyWith(
      albumArtists: verifiedPageArtists.isNotEmpty
          ? verifiedPageArtists
          : (base.albumArtists.isEmpty && itunes.result != null
                ? itunes.result!.albumArtists
                : null),
      collectionViewUrl: matchedCollectionUrl,
      clearCollectionViewUrl:
          matchedCollectionUrl == null && !canReuseCachedUrl,
      clearAnimatedArtworkPath: true,
      clearAnimatedArtworkStreamUrl: true,
      tallAnimatedArtworkPath: savedTallPath,
      clearTallAnimatedArtworkPath: savedTallPath == null,
      tallAnimatedArtworkStreamUrl: tallStreamVariantUrl,
      clearTallAnimatedArtworkStreamUrl: tallStreamVariantUrl == null,
      tallAnimatedArtworkBgColor: tallBgColor,
      clearTallAnimatedArtworkBgColor: tallBgColor == null,
      animatedArtworkChecked: checkedSuccessfully,
      animatedArtworkVersion: checkedSuccessfully
          ? currentAnimatedArtworkVersion
          : base.animatedArtworkVersion,
      animatedArtworkQuality: quality,
    );
    // Removal may have happened while the network request was pending.
    if (_storage.motionRemoved(key)) return null;
    _albumCache[key] = updated;
    await _saveCache();
    return resolvedMotion;
  }

  Future<({String? localPath, String? streamUrl})>
  _downloadMotionFromMasterUrls({
    required List<String> masterUrls,
    required String album,
    required String artist,
    required int quality,
    required bool preferTall,
    bool requireTallPortrait = false,
    String? existingLocalPath,
    String? existingStreamUrl,
  }) async {
    for (final masterUrl in masterUrls.take(4)) {
      final masterUri = Uri.tryParse(masterUrl);
      if (masterUri == null) continue;
      final masterRes = await _client
          .get(masterUri, headers: const {'User-Agent': _browserAgent})
          .timeout(_timeout);
      if (masterRes.statusCode != 200) continue;

      final rankedVariants = rankMotionVariantUrls(
        _decodeBody(masterRes),
        baseUri: masterUri,
        quality: quality,
        preferTall: preferTall,
        requireTallPortrait: requireTallPortrait,
      );
      for (final variantUrl in rankedVariants.take(4)) {
        final variantUri = Uri.tryParse(variantUrl);
        if (variantUri == null) continue;

        if (existingLocalPath != null &&
            existingLocalPath.isNotEmpty &&
            existingStreamUrl == variantUrl &&
            File(existingLocalPath).existsSync()) {
          return (localPath: existingLocalPath, streamUrl: variantUrl);
        }

        final variantRes = await _client
            .get(variantUri, headers: const {'User-Agent': _browserAgent})
            .timeout(_timeout);
        if (variantRes.statusCode != 200) continue;
        final variantBody = _decodeBody(variantRes);
        if (RegExp(
          r'#EXT-X-KEY:METHOD=(?!NONE)',
          caseSensitive: false,
        ).hasMatch(variantBody)) {
          continue;
        }

        String? savedPath;
        final mp4Uri = extractMp4AssetFromVariantM3u8(variantBody, variantUri);
        if (mp4Uri != null &&
            _storage.canCacheCategory(MediaCacheCategory.animatedCovers) &&
            !_storage.scanCancelled) {
          savedPath = await _downloadAnimatedMotionBundle(
            mp4Uri,
            variantBody,
            album,
            artist,
            quality,
            isTall: preferTall,
          );
        }
        return (localPath: savedPath, streamUrl: variantUrl);
      }
    }
    return (localPath: null, streamUrl: null);
  }

  /// Re-downloads and caches a previously discovered HLS variant stream URL on
  /// demand (e.g. after LRU eviction) without re-scraping Apple Music pages.
  Future<String?> _cacheVariantFromStreamUrl(
    String variantUrl,
    String album,
    String artist,
    int quality, {
    required bool isTall,
  }) async {
    try {
      final variantUri = Uri.tryParse(variantUrl);
      if (variantUri == null) return null;
      final variantRes = await _client
          .get(variantUri, headers: const {'User-Agent': _browserAgent})
          .timeout(_timeout);
      if (variantRes.statusCode != 200) return null;
      final variantBody = _decodeBody(variantRes);
      if (RegExp(
        r'#EXT-X-KEY:METHOD=(?!NONE)',
        caseSensitive: false,
      ).hasMatch(variantBody)) {
        return null;
      }
      final mp4Uri = extractMp4AssetFromVariantM3u8(variantBody, variantUri);
      if (mp4Uri == null ||
          !_storage.canCacheCategory(MediaCacheCategory.animatedCovers) ||
          _storage.scanCancelled) {
        return null;
      }
      return await _downloadAnimatedMotionBundle(
        mp4Uri,
        variantBody,
        album,
        artist,
        quality,
        isTall: isTall,
      );
    } catch (_) {
      return null;
    }
  }

  /// Downloads the single-file fragmented MP4 and writes an offline companion
  /// `.m3u8` playlist referencing it so Media3 ExoPlayer plays exact `#EXTINF`
  /// timing and loops seamlessly.
  Future<String?> _downloadAnimatedMotionBundle(
    Uri mp4Uri,
    String variantM3u8,
    String album,
    String artist,
    int quality, {
    bool isTall = false,
  }) async {
    try {
      final res = await _client
          .get(mp4Uri, headers: const {'User-Agent': _browserAgent})
          .timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) return null;
      final bytes = res.bodyBytes;
      // Reject tiny error payloads or unusually huge (>35 MB) streams.
      if (bytes.length < 4096 || bytes.length > 35 * 1024 * 1024) {
        return null;
      }
      final dir = await _storage.canvasCacheDir;
      final prefix = isTall ? 'am_tall' : 'am';
      final stem = '${prefix}_${_hashKey(albumKey(album, artist))}_$quality';
      final mp4Name = '$stem.mp4';
      final mp4File = File(p.join(dir.path, mp4Name));

      final rewrittenM3u8 = rewriteVariantM3u8ForLocalFile(
        variantM3u8,
        mp4Name,
      );
      final m3u8File = File(p.join(dir.path, '$stem.m3u8'));
      final stored = await _storage.saveDownload({
        mp4File: bytes,
        m3u8File: utf8.encode(rewrittenM3u8),
      });
      return stored ? m3u8File.path : null;
    } catch (_) {
      return null;
    }
  }

  Future<ArtistGenreResult?> scanArtistGenre({
    required String artist,
    bool forceRefresh = false,
  }) async {
    await loadCache();

    final cleanArtist = artist.trim();
    if (cleanArtist.isEmpty || cleanArtist.toLowerCase() == 'unknown artist') {
      return null;
    }

    final key = artistKey(cleanArtist);
    final existing = _artistCache[key];
    if (!forceRefresh &&
        existing != null &&
        (existing.genres.isNotEmpty || existing.genreChecked)) {
      return existing;
    }

    ArtistGenreResult? result;
    var contacted = false;
    try {
      final uri = Uri.https('itunes.apple.com', '/search', {
        'term': cleanArtist,
        'entity': 'musicArtist',
        'limit': '5',
      });
      final res = await _client
          .get(uri, headers: const {'User-Agent': _userAgent})
          .timeout(_timeout);
      if (res.statusCode == 200) {
        contacted = true;
        result = parseItunesArtistResponse(
          _decodeBody(res),
          artist: cleanArtist,
        );
      }
    } catch (_) {
      // Ignore transient network errors.
    }

    if (result != null && result.genres.isNotEmpty) {
      final previous = _artistCache[key];
      if (previous != null) {
        result = previous.copyWith(
          genres: result.genres,
          source: result.source,
          scannedAt: result.scannedAt,
          genreChecked: true,
        );
      } else {
        result = result.copyWith(genreChecked: true);
      }
      _artistCache[key] = result;
      await _saveCache();
      return result;
    }

    if (contacted) {
      final previous = _artistCache[key];
      final cleanMiss =
          (previous ??
                  ArtistGenreResult(
                    genres: const [],
                    source: 'none',
                    scannedAt: DateTime.now(),
                  ))
              .copyWith(scannedAt: DateTime.now(), genreChecked: true);
      _artistCache[key] = cleanMiss;
      await _saveCache();
    }
    return result;
  }

  Future<
    ({
      List<String> appleLinkUrls,
      List<String> genres,
      String genreSource,
      bool itunesContacted,
    })
  >
  _findAppleMusicArtistUrls({
    required String cleanArtist,
    String? sampleTrackTitle,
    String? sampleAlbum,
    List<String> existingGenres = const [],
    String existingGenreSource = 'none',
  }) async {
    var genres = existingGenres;
    var genreSource = existingGenreSource;
    final appleLinkUrls = <String>[];
    final seenArtistUrls = <String>{};
    var itunesContacted = false;

    void addAppleUrl(String? raw, {bool front = false}) {
      if (raw == null || raw.trim().isEmpty) return;
      final normalized = _normalizeAppleAlbumUrl(raw);
      final idKey = _appleCollectionId(normalized) ?? normalized.toLowerCase();
      if (seenArtistUrls.add(idKey)) {
        if (front) {
          appleLinkUrls.insert(0, normalized);
        } else {
          appleLinkUrls.add(normalized);
        }
      }
    }

    // 1A & 1B. Run context-hint `entity=song` and `entity=musicArtist` in
    // parallel so artist URL discovery doesn't pay two sequential RTTs.
    final contextHint =
        (sampleAlbum?.trim().isNotEmpty == true &&
            sampleAlbum!.trim().toLowerCase() != 'unknown album')
        ? sampleAlbum.trim()
        : (sampleTrackTitle?.trim() ?? '');

    Future<({bool contacted, String? songArtistUrl})> fetchSongHint() async {
      if (contextHint.isEmpty) {
        return (contacted: false, songArtistUrl: null);
      }
      try {
        final songUri = Uri.https('itunes.apple.com', '/search', {
          'term': '$cleanArtist $contextHint',
          'entity': 'song',
          'limit': '8',
        });
        final songRes = await _client
            .get(songUri, headers: const {'User-Agent': _userAgent})
            .timeout(_timeout);
        if (songRes.statusCode == 200) {
          return (
            contacted: true,
            songArtistUrl: parseItunesSongArtistUrl(
              _decodeBody(songRes),
              artist: cleanArtist,
            ),
          );
        }
      } catch (_) {}
      return (contacted: false, songArtistUrl: null);
    }

    Future<
      ({
        bool contacted,
        List<String> genres,
        String? artistLinkUrl,
        List<String> artistLinkUrls,
      })
    >
    fetchMusicArtist() async {
      try {
        final uri = Uri.https('itunes.apple.com', '/search', {
          'term': cleanArtist,
          'entity': 'musicArtist',
          'limit': '10',
        });
        final res = await _client
            .get(uri, headers: const {'User-Agent': _userAgent})
            .timeout(_timeout);
        if (res.statusCode == 200) {
          final match = parseItunesArtistMatch(
            _decodeBody(res),
            artist: cleanArtist,
          );
          return (
            contacted: true,
            genres: match.genres,
            artistLinkUrl: match.artistLinkUrl,
            artistLinkUrls: match.artistLinkUrls,
          );
        }
      } catch (_) {}
      return (
        contacted: false,
        genres: const <String>[],
        artistLinkUrl: null,
        artistLinkUrls: const <String>[],
      );
    }

    final (songHint, artistMatch) = await (
      fetchSongHint(),
      fetchMusicArtist(),
    ).wait;

    if (songHint.contacted) itunesContacted = true;
    addAppleUrl(songHint.songArtistUrl, front: true);

    if (artistMatch.contacted) itunesContacted = true;
    if (artistMatch.genres.isNotEmpty) {
      genres = artistMatch.genres;
      genreSource = 'itunes';
    }
    for (final url in artistMatch.artistLinkUrls) {
      addAppleUrl(url);
    }
    addAppleUrl(artistMatch.artistLinkUrl);

    // 1C. If `musicArtist` didn't yield an Apple Music URL (and we didn't run
    // 1A), try a quick `entity=song` query by artist name alone.
    if (appleLinkUrls.isEmpty && contextHint.isEmpty) {
      try {
        final songUri = Uri.https('itunes.apple.com', '/search', {
          'term': cleanArtist,
          'entity': 'song',
          'limit': '5',
        });
        final songRes = await _client
            .get(songUri, headers: const {'User-Agent': _userAgent})
            .timeout(_timeout);
        if (songRes.statusCode == 200) {
          itunesContacted = true;
          addAppleUrl(
            parseItunesSongArtistUrl(_decodeBody(songRes), artist: cleanArtist),
          );
        }
      } catch (_) {}
    }

    return (
      appleLinkUrls: appleLinkUrls,
      genres: genres,
      genreSource: genreSource,
      itunesContacted: itunesContacted,
    );
  }

  /// Resolves a single streamable HTTPS HLS variant `.m3u8` URL for an artist
  /// profile video without downloading or saving any video media to disk.
  Future<String?> _resolveArtistVideoStreamUrl(
    List<String> masterUrls, {
    required bool preferWide,
  }) async {
    for (final masterUrl in masterUrls.take(3)) {
      final masterUri = Uri.tryParse(masterUrl);
      if (masterUri == null || masterUri.scheme != 'https') continue;
      try {
        final masterRes = await _client
            .get(masterUri, headers: const {'User-Agent': _browserAgent})
            .timeout(_timeout);
        if (masterRes.statusCode != 200) continue;

        final rankedVariants = rankArtistVideoVariantUrls(
          _decodeBody(masterRes),
          baseUri: masterUri,
          preferWide: preferWide,
        );
        for (final variantUrl in rankedVariants.take(3)) {
          final variantUri = Uri.tryParse(variantUrl);
          if (variantUri == null || variantUri.scheme != 'https') continue;
          final variantRes = await _client
              .get(variantUri, headers: const {'User-Agent': _browserAgent})
              .timeout(_timeout);
          if (variantRes.statusCode != 200) continue;
          final variantBody = _decodeBody(variantRes).trimLeft();
          if (!variantBody.startsWith('#EXTM3U')) continue;
          if (RegExp(
            r'#EXT-X-KEY:METHOD=(?!NONE)',
            caseSensitive: false,
          ).hasMatch(variantBody)) {
            continue;
          }
          return variantUrl;
        }
      } catch (_) {}
    }
    return null;
  }

  /// Discovers Apple Music artist video profile HLS stream URLs (stream-only:
  /// never downloads or writes video files to device storage).
  /// When [onResolved] is provided, it fires immediately once the stream URL
  /// is cached in memory—before awaiting disk JSON persistence—so the Artist
  /// page can begin streaming without waiting on disk I/O.
  Future<ArtistGenreResult?> scanArtistVideoProfile({
    required String artist,
    String? sampleTrackTitle,
    String? sampleAlbum,
    bool forceRefresh = false,
    void Function(ArtistGenreResult)? onResolved,
  }) async {
    await loadCache();

    final cleanArtist = artist.trim();
    if (cleanArtist.isEmpty || cleanArtist.toLowerCase() == 'unknown artist') {
      return null;
    }

    final key = artistKey(cleanArtist);
    final existing = _artistCache[key];
    if (!forceRefresh &&
        existing != null &&
        existing.videoProfileChecked &&
        existing.videoProfileVersion >= currentArtistVideoVersion) {
      return existing;
    }

    final lookup = await _findAppleMusicArtistUrls(
      cleanArtist: cleanArtist,
      sampleTrackTitle: sampleTrackTitle,
      sampleAlbum: sampleAlbum,
      existingGenres: existing?.genres ?? const [],
      existingGenreSource: existing?.source ?? 'none',
    );

    String? squareStreamUrl;
    String? wideStreamUrl;
    var checkedCleanly = false;
    var inspectedApplePage = false;
    var hadTransientFailure = false;

    for (final appleUrl in lookup.appleLinkUrls.take(3)) {
      final uri = Uri.tryParse(appleUrl);
      if (uri == null || !uri.hasScheme) continue;
      http.Response? pageRes;
      for (var attempt = 0; attempt < 2; attempt++) {
        try {
          final res = await _client
              .get(uri, headers: const {'User-Agent': _browserAgent})
              .timeout(const Duration(seconds: 12));
          if (res.statusCode == 200) {
            pageRes = res;
            inspectedApplePage = true;
            break;
          }
          if (res.statusCode == 404) {
            inspectedApplePage = true;
            break;
          }
          if (attempt == 1) hadTransientFailure = true;
        } catch (_) {
          if (attempt == 1) hadTransientFailure = true;
        }
      }
      if (pageRes == null) continue;

      final extracted = extractAppleMusicArtistVideoCandidates(
        _decodeBody(pageRes),
        artist: cleanArtist,
      );
      if (!extracted.artistMatched) continue;

      checkedCleanly = true;
      final results = await Future.wait<String?>([
        extracted.squareMasterUrls.isNotEmpty
            ? _resolveArtistVideoStreamUrl(
                extracted.squareMasterUrls,
                preferWide: false,
              )
            : Future<String?>.value(null),
        extracted.wideMasterUrls.isNotEmpty
            ? _resolveArtistVideoStreamUrl(
                extracted.wideMasterUrls,
                preferWide: true,
              )
            : Future<String?>.value(null),
      ]);
      squareStreamUrl = results[0];
      wideStreamUrl = results[1];
      break;
    }

    if (!checkedCleanly &&
        !hadTransientFailure &&
        (inspectedApplePage ||
            (lookup.itunesContacted && lookup.appleLinkUrls.isEmpty))) {
      checkedCleanly = true;
    }

    if (!checkedCleanly && existing != null) {
      return existing;
    }
    if (!checkedCleanly && lookup.genres.isEmpty) {
      return null;
    }

    final merged =
        (existing ??
                ArtistGenreResult(
                  genres: lookup.genres,
                  source: lookup.genreSource,
                  scannedAt: DateTime.now(),
                ))
            .copyWith(
              genres: lookup.genres.isNotEmpty
                  ? lookup.genres
                  : (existing?.genres ?? const []),
              source: lookup.genres.isNotEmpty
                  ? lookup.genreSource
                  : (existing?.source ?? 'none'),
              scannedAt: DateTime.now(),
              genreChecked:
                  (existing?.genreChecked ?? false) ||
                  lookup.genres.isNotEmpty ||
                  lookup.itunesContacted,
              videoProfileStreamUrl: squareStreamUrl,
              clearVideoProfileStreamUrl: checkedCleanly && squareStreamUrl == null,
              videoProfileWideStreamUrl: wideStreamUrl,
              clearVideoProfileWideStreamUrl:
                  checkedCleanly && wideStreamUrl == null,
              videoProfileChecked: checkedCleanly,
              videoProfileVersion: checkedCleanly
                  ? currentArtistVideoVersion
                  : (existing?.videoProfileVersion ?? 0),
            );
    _artistCache[key] = merged;
    onResolved?.call(merged);
    await _saveCache();
    return merged;
  }

  /// Auto-searches artist profile portraits — strictly preferring Apple Music
  /// first and falling back to Deezer ONLY when Apple Music
  /// genuinely has no profile picture available — plus artist genres.
  /// When [includeVideoProfile] is true, also extracts Apple Music's
  /// stream-only artist video profile URLs from the fetched page without
  /// saving any video files to storage.
  Future<ArtistGenreResult?> scanArtistProfile({
    required String artist,
    String? sampleTrackTitle,
    String? sampleAlbum,
    bool forceRefresh = false,
    bool includeVideoProfile = false,
    void Function(ArtistGenreResult)? onResolved,
  }) async {
    await loadCache();

    final cleanArtist = artist.trim();
    if (cleanArtist.isEmpty || cleanArtist.toLowerCase() == 'unknown artist') {
      return null;
    }

    final key = artistKey(cleanArtist);
    final existing = _artistCache[key];
    final hasValidExistingImage =
        existing?.imagePath != null &&
        existing!.imagePath!.isNotEmpty &&
        File(existing.imagePath!).existsSync();
    final needsPortraitRefresh =
        existing != null && existing.imageVersion < currentArtistImageVersion;
    final needsVideoRefresh =
        includeVideoProfile &&
        (existing == null ||
            !existing.videoProfileChecked ||
            existing.videoProfileVersion < currentArtistVideoVersion);
    if (!forceRefresh &&
        existing != null &&
        hasValidExistingImage &&
        !needsPortraitRefresh &&
        !needsVideoRefresh) {
      return existing;
    }

    final lookup = await _findAppleMusicArtistUrls(
      cleanArtist: cleanArtist,
      sampleTrackTitle: sampleTrackTitle,
      sampleAlbum: sampleAlbum,
      existingGenres: existing?.genres ?? const [],
      existingGenreSource: existing?.source ?? 'none',
    );
    final genres = lookup.genres;
    final genreSource = lookup.genreSource;
    final appleLinkUrls = lookup.appleLinkUrls;
    final itunesContacted = lookup.itunesContacted;

    String? savedImagePath = hasValidExistingImage ? existing.imagePath : null;
    String? savedImageSource = hasValidExistingImage
        ? existing.imageSource
        : null;
    var checkedAppleCleanly = false;
    String? videoSquareUrl = existing?.videoProfileStreamUrl;
    String? videoWideUrl = existing?.videoProfileWideStreamUrl;
    var videoCheckedCleanly = existing?.videoProfileChecked ?? false;
    var videoVersion = existing?.videoProfileVersion ?? 0;

    final shouldFetchApplePages =
        forceRefresh ||
        savedImagePath == null ||
        needsPortraitRefresh ||
        needsVideoRefresh;

    if (shouldFetchApplePages) {
      String? nextImagePath;
      String? nextImageSource;
      var applePagesConfirmedNoPhoto = false;
      var appleHadTransientFailure = false;
      var resolvedVideoThisRun = false;

      // Source A (Primary — ALWAYS exhaustively checked first): Apple Music
      // official artist portrait from `serialized-server-data` artwork and
      // `og:image`, with a single retry on transient timeout.
      for (final appleUrl in appleLinkUrls.take(3)) {
        final uri = Uri.tryParse(appleUrl);
        if (uri == null || !uri.hasScheme) continue;
        http.Response? pageRes;
        for (var attempt = 0; attempt < 2; attempt++) {
          try {
            final res = await _client
                .get(uri, headers: const {'User-Agent': _browserAgent})
                .timeout(const Duration(seconds: 12));
            if (res.statusCode == 200) {
              pageRes = res;
              break;
            }
            if (res.statusCode == 404) {
              applePagesConfirmedNoPhoto = true;
              break;
            }
          } catch (_) {
            if (attempt == 1) appleHadTransientFailure = true;
          }
        }
        if (pageRes == null) continue;

        final pageBody = _decodeBody(pageRes);

        if (includeVideoProfile && !resolvedVideoThisRun) {
          final extracted = extractAppleMusicArtistVideoCandidates(
            pageBody,
            artist: cleanArtist,
          );
          if (extracted.artistMatched) {
            resolvedVideoThisRun = true;
            videoCheckedCleanly = true;
            videoVersion = currentArtistVideoVersion;
            final videoResults = await Future.wait<String?>([
              extracted.squareMasterUrls.isNotEmpty
                  ? _resolveArtistVideoStreamUrl(
                      extracted.squareMasterUrls,
                      preferWide: false,
                    )
                  : Future<String?>.value(null),
              extracted.wideMasterUrls.isNotEmpty
                  ? _resolveArtistVideoStreamUrl(
                      extracted.wideMasterUrls,
                      preferWide: true,
                    )
                  : Future<String?>.value(null),
            ]);
            videoSquareUrl = videoResults[0];
            videoWideUrl = videoResults[1];
          }
        }

        if (forceRefresh || savedImagePath == null || needsPortraitRefresh) {
          final appleImgUrls = extractAppleMusicArtistImageCandidates(
            pageBody,
            artist: cleanArtist,
          );
          if (appleImgUrls.isEmpty) {
            applePagesConfirmedNoPhoto = true;
          } else {
            for (final imgUrl in appleImgUrls) {
              final downloaded = await _downloadArtistPortrait(
                imgUrl,
                cleanArtist,
              );
              if (downloaded != null) {
                nextImagePath = downloaded;
                nextImageSource = 'apple_music';
                checkedAppleCleanly = true;
                break;
              }
            }
            if (nextImagePath == null) {
              // All candidate Apple Music image URLs on this page failed to download.
              applePagesConfirmedNoPhoto = true;
            }
          }
        }

        final portraitDone =
            !(forceRefresh || savedImagePath == null || needsPortraitRefresh) ||
            nextImagePath != null;
        final videoDone = !includeVideoProfile || resolvedVideoThisRun;
        if (portraitDone && videoDone) break;
      }

      if (includeVideoProfile &&
          !resolvedVideoThisRun &&
          !appleHadTransientFailure &&
          (applePagesConfirmedNoPhoto ||
              (itunesContacted && appleLinkUrls.isEmpty))) {
        videoCheckedCleanly = true;
        videoVersion = currentArtistVideoVersion;
        videoSquareUrl = null;
        videoWideUrl = null;
      }

      // Only fall back to Deezer when Apple Music was cleanly
      // checked and genuinely has NO profile picture available (never because
      // of a transient network failure on Apple Music).
      final canUseFallback =
          (forceRefresh || savedImagePath == null || needsPortraitRefresh) &&
          nextImagePath == null &&
          !appleHadTransientFailure &&
          (applePagesConfirmedNoPhoto ||
              (itunesContacted && appleLinkUrls.isEmpty));

      if (canUseFallback) {
        checkedAppleCleanly = true;

        // Source B (Fallback): Deezer public artist search (1000x1000 picture_xl)
        try {
          final deezerUri = Uri.https('api.deezer.com', '/search/artist', {
            'q': cleanArtist,
            'limit': '5',
          });
          final res = await _client
              .get(deezerUri, headers: const {'User-Agent': _userAgent})
              .timeout(_timeout);
          if (res.statusCode == 200) {
            final deezerUrl = parseDeezerArtistImageUrl(
              _decodeBody(res),
              artist: cleanArtist,
            );
            if (deezerUrl != null) {
              final downloaded = await _downloadArtistPortrait(
                deezerUrl,
                cleanArtist,
              );
              if (downloaded != null) {
                nextImagePath = downloaded;
                nextImageSource = 'deezer';
              }
            }
          }
        } catch (_) {}
      }

      if (nextImagePath != null) {
        savedImagePath = nextImagePath;
        savedImageSource = nextImageSource;
      }
    }

    if (genres.isEmpty &&
        savedImagePath == null &&
        !checkedAppleCleanly &&
        !itunesContacted &&
        !videoCheckedCleanly &&
        videoSquareUrl == null &&
        videoWideUrl == null) {
      return existing;
    }

    final merged = ArtistGenreResult(
      genres: genres,
      source: genreSource,
      scannedAt: DateTime.now(),
      genreChecked:
          (existing?.genreChecked ?? false) ||
          genres.isNotEmpty ||
          itunesContacted,
      imagePath: savedImagePath,
      imageSource: savedImageSource,
      imageVersion: checkedAppleCleanly
          ? currentArtistImageVersion
          : (existing?.imageVersion ?? 0),
      videoProfileStreamUrl: videoSquareUrl,
      videoProfileWideStreamUrl: videoWideUrl,
      videoProfileChecked: videoCheckedCleanly,
      videoProfileVersion: videoVersion,
    );
    _artistCache[key] = merged;
    onResolved?.call(merged);
    await _saveCache();
    return merged;
  }

  Future<String?> _downloadArtistPortrait(
    String imageUrl,
    String artist,
  ) async {
    try {
      final uri = Uri.tryParse(imageUrl);
      if (uri == null || !uri.hasScheme) return null;
      final res = await _client
          .get(uri, headers: const {'User-Agent': _browserAgent})
          .timeout(_timeout);
      if (res.statusCode != 200 || res.bodyBytes.length < 1024) {
        return null;
      }
      if (_storage.scanCancelled) return null;
      final temporary = _storage.isCategoryDisabled(
        MediaCacheCategory.artistPhotos,
      );
      final dir = temporary
          ? await Directory(
              p.join(Directory.systemTemp.path, 'kmusic_portraits'),
            ).create(recursive: true)
          : await _storage.artistCacheDir;
      final ext = imageUrl.toLowerCase().contains('.png') ? 'png' : 'jpg';
      final file = File(
        p.join(
          dir.path,
          '${_hashKey(artistKey(artist))}_v$currentArtistImageVersion.$ext',
        ),
      );
      final stored = await _storage.saveDownload({
        file: res.bodyBytes,
      }, temporary: temporary);
      return stored ? file.path : null;
    } catch (_) {
      return null;
    }
  }

  static String _hashKey(String input) {
    var hash = 0xcbf29ce484222325;
    for (final unit in input.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
    }
    return hash.toRadixString(16).padLeft(16, '0');
  }

  static const _browserAgent =
      'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0 Mobile Safari/537.36';

  static DateTime? parseReleaseDate(dynamic raw) {
    if (raw == null) return null;
    final text = raw.toString().trim();
    if (text.isEmpty) return null;
    final parsed = DateTime.tryParse(text);
    if (parsed != null) return parsed;
    final ym = RegExp(r'^(\d{4})-(\d{2})$').firstMatch(text);
    if (ym != null) {
      return DateTime(int.parse(ym.group(1)!), int.parse(ym.group(2)!), 1);
    }
    final y = RegExp(r'^(\d{4})$').firstMatch(text);
    if (y != null) {
      return DateTime(int.parse(y.group(1)!), 1, 1);
    }
    return null;
  }

  static Set<String> _buildNormalizedArtistSet(
    String artist, [
    Iterable<String> allArtists = const [],
  ]) {
    final out = <String>{};
    void addAll(String raw) {
      for (final candidate in allArtistSearchCandidates(raw)) {
        final norm = _normalizeTitle(candidate);
        if (norm.isNotEmpty && norm != 'unknown artist') {
          out.add(norm);
        }
      }
    }

    addAll(artist);
    for (final a in allArtists) {
      addAll(a);
    }
    return out;
  }

  /// Scores how accurately [candidateArtists] match [targetArtists].
  /// Returns `-1` when [targetArtists] is non-empty and none match (hard reject).
  static int _scoreArtistsMatch(
    Iterable<String> candidateArtists,
    Set<String> targetArtists, {
    bool allowVariousArtists = false,
  }) {
    if (targetArtists.isEmpty) return 0;
    var best = -1;
    for (final raw in candidateArtists) {
      final normFull = _normalizeTitle(raw);
      if (normFull.isEmpty) continue;
      if (targetArtists.contains(normFull)) {
        return 45;
      }
      final candParts = allArtistSearchCandidates(raw)
          .map(_normalizeTitle)
          .where((s) => s.isNotEmpty)
          .toSet();
      if (candParts.intersection(targetArtists).isNotEmpty) {
        if (best < 35) best = 35;
        continue;
      }
      for (final target in targetArtists) {
        final shorter = normFull.length <= target.length ? normFull : target;
        final longer = normFull.length <= target.length ? target : normFull;
        if (shorter.length >= 4 &&
            RegExp('(?:^|\\s)${RegExp.escape(shorter)}(?:\\s|\$)')
                .hasMatch(longer)) {
          if (best < 20) best = 20;
        }
      }
      if (allowVariousArtists && normFull == 'various artists' && best < 10) {
        best = 10;
      }
    }
    return best;
  }

  static bool _isReleaseTypeCompatible({
    required String collectionName,
    required int trackCount,
    required String targetAlbum,
    String? expectedReleaseType,
    int? localTrackCount,
    int? expectedTrackTotal,
  }) {
    final targetLower = targetAlbum.trim().toLowerCase();
    final targetMarksSingle =
        targetLower.endsWith(' - single') ||
        targetLower.contains('(single)') ||
        targetLower.contains('[single]');
    final targetMarksEp =
        targetLower.endsWith(' - ep') ||
        targetLower.contains('(ep)') ||
        targetLower.contains('[ep]');

    final colLower = collectionName.trim().toLowerCase();
    final colMarksSingle =
        colLower.endsWith(' - single') ||
        colLower.contains('(single)') ||
        colLower.contains('[single]');
    final colMarksEp =
        colLower.endsWith(' - ep') ||
        colLower.contains('(ep)') ||
        colLower.contains('[ep]');
    final candType = classifyReleaseType(
      collectionName: collectionName,
      trackCount: trackCount > 0 ? trackCount : null,
    );

    final effectiveExpected = targetMarksSingle
        ? 'Single'
        : targetMarksEp
        ? 'EP'
        : (expectedReleaseType?.trim().isNotEmpty == true
              ? expectedReleaseType!.trim()
              : ((localTrackCount != null && localTrackCount >= 7) ||
                        (expectedTrackTotal != null && expectedTrackTotal >= 7)
                    ? 'Album'
                    : null));

    if (effectiveExpected == 'Single') {
      if (colMarksEp) return false;
      if (candType != 'Single' && trackCount >= 4) return false;
    } else if (effectiveExpected == 'EP') {
      if (colMarksSingle) return false;
      if (trackCount > 0 && (trackCount <= 2 || trackCount >= 9)) {
        if (!colMarksEp) return false;
      }
    } else if (effectiveExpected == 'Album') {
      if (colMarksSingle || colMarksEp) return false;
      if (trackCount > 0 && trackCount <= 3) return false;
    }

    if (localTrackCount != null &&
        localTrackCount >= 4 &&
        trackCount > 0 &&
        trackCount < localTrackCount - 2) {
      return false;
    }
    if (expectedTrackTotal != null &&
        expectedTrackTotal >= 4 &&
        trackCount > 0) {
      final allowedDiff = (expectedTrackTotal * 0.35).ceil().clamp(3, 8);
      // Reject candidates with far fewer tracks than expectedTrackTotal.
      // Do not reject candidates with more tracks once expectedTrackTotal >= 7
      // (already an Album), because multi-disc Deluxe / Taylor's Version /
      // Anthology albums store per-disc TRACKTOTAL (e.g. 16 on Disc 1 of a
      // 31-track 2-disc album) while Apple Music reports the combined total.
      if (trackCount < expectedTrackTotal - allowedDiff) {
        return false;
      }
      if (expectedTrackTotal < 7 &&
          trackCount > expectedTrackTotal + allowedDiff) {
        return false;
      }
    }
    return true;
  }

  /// Extracts base-album Apple Music URLs from an iTunes response that share
  /// the same base album title and artist (even if the edition differs), used
  /// strictly as a discovery bridge to inspect `other-versions` links for
  /// hidden Explicit-only Deluxe / named editions.
  static List<String> parseItunesEditionBridgeUrls(
    String body, {
    required String album,
    required String artist,
    Iterable<String> allArtists = const [],
  }) {
    final decoded = jsonDecode(body);
    if (decoded is! Map) return const [];
    final rawResults = decoded['results'];
    if (rawResults is! List || rawResults.isEmpty) return const [];

    final targetBase = _baseTitleBeforeEdition(album, artist);
    if (targetBase.isEmpty) return const [];
    final targetArtists = _buildNormalizedArtistSet(artist, allArtists);
    final urls = <String>[];
    final seenIds = <String>{};

    for (final item in rawResults) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      final colName = map['collectionName'] as String? ?? '';
      final artName = map['artistName'] as String? ?? '';
      final rawUrl = (map['collectionViewUrl'] as String? ?? '').trim();
      if (colName.isEmpty || rawUrl.isEmpty) continue;
      if (_baseTitleBeforeEdition(colName, artist) != targetBase) continue;
      if (_scoreArtistsMatch([artName], targetArtists) < 0) continue;
      final url = _normalizeAppleAlbumUrl(rawUrl);
      final idKey = _appleCollectionId(url) ?? url.toLowerCase();
      if (seenIds.add(idKey)) {
        urls.add(url);
      }
    }
    return urls;
  }

  /// Returns strictly verified Apple Music `collectionViewUrl`s for an album
  /// (matching album title, edition/Deluxe parity, artist, release type,
  /// track count, and release year).
  static List<String> parseItunesAlbumCollectionUrls(
    String body, {
    required String album,
    required String artist,
    Iterable<String> allArtists = const [],
    String? releaseType,
    int? releaseYear,
    int? localTrackCount,
    int? expectedTrackTotal,
    bool allowReissueYearDrift = false,
    bool isSongSearchResult = false,
  }) {
    final decoded = jsonDecode(body);
    if (decoded is! Map) return const [];
    final rawResults = decoded['results'];
    if (rawResults is! List || rawResults.isEmpty) return const [];

    final targetAlbum = _stripEditionMarkers(album, artist: artist);
    if (targetAlbum.isEmpty) return const [];
    final targetArtists = _buildNormalizedArtistSet(artist, allArtists);
    final allowVarious =
        targetArtists.contains('various artists') ||
        targetArtists.length >= 3 ||
        releaseType == 'Compilation' ||
        releaseType == 'Soundtrack';
    final targetLower = album.trim().toLowerCase();
    final targetWantsSingle =
        releaseType == 'Single' ||
        targetLower.endsWith(' - single') ||
        targetLower.contains('(single)') ||
        targetLower.contains('[single]');
    final targetWantsEp =
        releaseType == 'EP' ||
        targetLower.endsWith(' - ep') ||
        targetLower.contains('(ep)') ||
        targetLower.contains('[ep]');

    final scored = <({String url, int score, int trackCount})>[];
    final seenIds = <String>{};

    for (final item in rawResults) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      final colName = map['collectionName'] as String? ?? '';
      final artName = map['artistName'] as String? ?? '';
      final rawUrl = (map['collectionViewUrl'] as String? ?? '').trim();
      if (colName.isEmpty || rawUrl.isEmpty) continue;
      final url = isSongSearchResult ? _normalizeAppleAlbumUrl(rawUrl) : rawUrl;

      // 1. Strict edition matching (Deluxe, Taylor's Version, Live, Remix, etc.).
      // For `entity=song` hits, the URL slug is a song title rather than the
      // album title, so check edition qualifiers on `collectionName` only.
      if (hasConflictingEdition(
        album,
        colName,
        candidateUrl: isSongSearchResult ? null : url,
        expectedReleaseType: releaseType,
      )) {
        continue;
      }

      // 2. Strict album title match (never match unrelated albums via loose
      // substring containment like "Red" -> "Red Pill Blues" or "Dawn" -> "Dawn FM").
      if (!_titlesMatchForEdition(album, colName, artist)) continue;

      // 3. Strict artist match (never match a same-named album by another artist).
      final artistScore = _scoreArtistsMatch(
        [artName],
        targetArtists,
        allowVariousArtists: allowVarious,
      );
      if (artistScore < 0) continue;

      // 4. Release type & track count compatibility.
      final count = (map['trackCount'] as num?)?.toInt() ?? 0;
      if (!_isReleaseTypeCompatible(
        collectionName: colName,
        trackCount: count,
        targetAlbum: album,
        expectedReleaseType: releaseType,
        localTrackCount: localTrackCount,
        expectedTrackTotal: expectedTrackTotal,
      )) {
        continue;
      }

      // 5. Release year compatibility.
      var score = 60 + artistScore;
      final candDate = parseReleaseDate(map['releaseDate']);
      if (releaseYear != null && candDate != null) {
        final yearDiff = (candDate.year - releaseYear).abs();
        if (yearDiff == 0) {
          score += 30;
        } else if (yearDiff == 1) {
          score += 15;
        } else if (yearDiff == 2) {
          score += 0;
        } else {
          // Reject mismatched-year albums unless caller has local track titles
          // to verify on-page tracklist identity for digital reissues.
          if (!allowReissueYearDrift) continue;
          score -= 25;
        }
      }

      final colLower = colName.trim().toLowerCase();
      final colIsSingle =
          colLower.endsWith(' - single') ||
          colLower.contains('(single)') ||
          colLower.contains('[single]');
      final colIsEp =
          colLower.endsWith(' - ep') ||
          colLower.contains('(ep)') ||
          colLower.contains('[ep]');
      final explicitness = (map['collectionExplicitness'] as String? ?? '')
          .toLowerCase();

      if (!targetWantsSingle && !targetWantsEp) {
        if (!colIsSingle && !colIsEp) {
          score += count >= 7 ? 15 : 8;
        }
      } else if (targetWantsEp && colIsEp) {
        score += 15;
      } else if (targetWantsSingle && colIsSingle) {
        score += 15;
      }

      // Strongly prefer Explicit over Clean within the matching edition tier,
      // since Apple Music frequently attaches animated artwork only to the
      // Explicit release.
      if (explicitness == 'explicit') score += 10;

      final idKey = _appleCollectionId(url) ?? url.toLowerCase();
      if (seenIds.add(idKey)) {
        scored.add((url: url, score: score, trackCount: count));
      }
    }

    scored.sort((a, b) {
      final cmp = b.score.compareTo(a.score);
      if (cmp != 0) return cmp;
      return b.trackCount.compareTo(a.trackCount);
    });
    return scored.map((e) => e.url).toList();
  }

  static AlbumScanResult? parseItunesAlbumResponse(
    String body, {
    required String album,
    required String artist,
    Iterable<String> allArtists = const [],
    String? releaseType,
    int? releaseYear,
    int? localTrackCount,
    int? expectedTrackTotal,
  }) {
    final decoded = jsonDecode(body);
    if (decoded is! Map) return null;
    final rawResults = decoded['results'];
    if (rawResults is! List || rawResults.isEmpty) return null;

    final targetAlbum = _stripEditionMarkers(album, artist: artist);
    final targetArtists = _buildNormalizedArtistSet(artist, allArtists);
    final allowVarious =
        targetArtists.contains('various artists') ||
        targetArtists.length >= 3 ||
        releaseType == 'Compilation' ||
        releaseType == 'Soundtrack';
    final targetLower = album.trim().toLowerCase();
    final targetWantsSingle =
        releaseType == 'Single' ||
        targetLower.endsWith(' - single') ||
        targetLower.contains('(single)') ||
        targetLower.contains('[single]');
    final targetWantsEp =
        releaseType == 'EP' ||
        targetLower.endsWith(' - ep') ||
        targetLower.contains('(ep)') ||
        targetLower.contains('[ep]');

    final targetIsDeluxe = isDeluxeEdition(album);
    Map<String, dynamic>? best;
    var bestScore = -1;
    var bestTrackCount = -1;
    final matchingEditions = <Map<String, dynamic>>[];

    for (final item in rawResults) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      final colName = map['collectionName'] as String? ?? '';
      final artName = map['artistName'] as String? ?? '';
      if (colName.isEmpty) continue;

      final normCol = _stripEditionMarkers(colName, artist: artist);
      final colLower = colName.trim().toLowerCase();
      final colIsSingle =
          colLower.endsWith(' - single') ||
          colLower.contains('(single)') ||
          colLower.contains('[single]');
      final colIsEp =
          colLower.endsWith(' - ep') ||
          colLower.contains('(ep)') ||
          colLower.contains('[ep]');
      final colUrl = (map['collectionViewUrl'] as String? ?? '').trim();
      final colIsDeluxe = isDeluxeEdition(colName) || isDeluxeEdition(colUrl);
      final count = (map['trackCount'] as num?)?.toInt() ?? 0;

      var score = 0;
      if (normCol == targetAlbum) {
        score += 60;
      } else if (normCol.contains(targetAlbum) ||
          targetAlbum.contains(normCol)) {
        score += 25;
      } else {
        continue;
      }

      final artistScore = _scoreArtistsMatch(
        [artName],
        targetArtists,
        allowVariousArtists: allowVarious,
      );
      if (artistScore < 0) continue;
      score += artistScore;

      // Prefer full albums over remix/single/EP editions of the same title
      // unless the user's album title explicitly asks for Single/EP.
      if (!targetWantsSingle && !targetWantsEp) {
        if (!colIsSingle && !colIsEp) {
          score += count >= 7 ? 15 : 8;
        }
      } else if (targetWantsEp && colIsEp) {
        score += 12;
      } else if (targetWantsSingle && colIsSingle) {
        score += 12;
      }

      // Strongly prefer matching Deluxe vs non-Deluxe edition so standard
      // albums don't inherit a Deluxe edition's URL or track count.
      if (colIsDeluxe == targetIsDeluxe) {
        score += 20;
      }
      if (releaseYear != null) {
        final candDate = parseReleaseDate(map['releaseDate']);
        if (candDate != null) {
          final diff = (candDate.year - releaseYear).abs();
          if (diff == 0) {
            score += 20;
          } else if (diff == 1) {
            score += 10;
          }
        }
      }

      if (score >= 55) {
        // Track exact-title matching editions by the same artist so we can
        // pick the original (earliest) release date rather than a later
        // Deluxe / Remastered reissue date.
        if (normCol == targetAlbum) {
          matchingEditions.add(map);
        }
        if (score > bestScore ||
            (score == bestScore && count > bestTrackCount)) {
          bestScore = score;
          bestTrackCount = count;
          best = map;
        }
      }
    }

    if (best == null) return null;

    final rawName = best['collectionName'] as String? ?? album;
    final trackCount = best['trackCount'] as int?;
    final genre = _cleanGenre(best['primaryGenreName'] as String?);
    final resolvedReleaseType = classifyReleaseType(
      collectionName: rawName,
      trackCount: trackCount,
    );

    // Choose the earliest valid releaseDate among matching editions of the
    // same release type so remasters/deluxe reissues don't replace the
    // original release date.
    DateTime? resolvedDate = parseReleaseDate(best['releaseDate']);
    for (final ed in matchingEditions) {
      final edName = ed['collectionName'] as String? ?? '';
      final edCount = ed['trackCount'] as int?;
      final edType = classifyReleaseType(
        collectionName: edName,
        trackCount: edCount,
      );
      if (edType != resolvedReleaseType) continue;
      final d = parseReleaseDate(ed['releaseDate']);
      if (d != null && (resolvedDate == null || d.isBefore(resolvedDate))) {
        resolvedDate = d;
      }
    }

    final bestUrl = (best['collectionViewUrl'] as String? ?? '').trim();
    final safeCollectionUrl =
        bestUrl.isNotEmpty &&
            _stripEditionMarkers(rawName, artist: artist) == targetAlbum &&
            !hasConflictingEdition(
              album,
              rawName,
              candidateUrl: bestUrl,
              expectedReleaseType: releaseType,
            ) &&
            _isReleaseTypeCompatible(
              collectionName: rawName,
              trackCount: trackCount ?? 0,
              targetAlbum: album,
              expectedReleaseType: releaseType,
              localTrackCount: localTrackCount,
              expectedTrackTotal: expectedTrackTotal,
            )
        ? bestUrl
        : null;

    final rawArtistName = (best['artistName'] as String? ?? '').trim();
    final parsedAlbumArtists = _parseCatalogArtistNames(rawArtistName);

    return AlbumScanResult(
      releaseType: resolvedReleaseType,
      genre: genre,
      albumArtists: parsedAlbumArtists,
      trackCount: trackCount,
      releaseDate: resolvedDate,
      source: 'itunes',
      scannedAt: DateTime.now(),
      collectionViewUrl: safeCollectionUrl,
    );
  }

  static AlbumScanResult? parseItunesSongResponse(
    String body, {
    required String trackTitle,
    required String artist,
    Iterable<String> allArtists = const [],
    required String album,
    String? releaseType,
    int? releaseYear,
    int? localTrackCount,
    int? expectedTrackTotal,
    bool allowReissueYearDrift = false,
  }) {
    final decoded = jsonDecode(body);
    if (decoded is! Map) return null;
    final rawResults = decoded['results'];
    if (rawResults is! List || rawResults.isEmpty) return null;

    final targetTrack = _stripEditionMarkers(trackTitle);
    final targetAlbum = _stripEditionMarkers(album, artist: artist);
    final targetArtists = _buildNormalizedArtistSet(artist, allArtists);
    final allowVarious =
        targetArtists.contains('various artists') ||
        targetArtists.length >= 3 ||
        releaseType == 'Compilation' ||
        releaseType == 'Soundtrack';

    Map<String, dynamic>? best;
    var bestScore = -1;
    var bestTrackCount = -1;

    for (final item in rawResults) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      final name = map['trackName'] as String? ?? '';
      final colName = map['collectionName'] as String? ?? '';
      final artName = map['artistName'] as String? ?? '';
      final colUrl = (map['collectionViewUrl'] as String? ?? '').trim();
      if (name.isEmpty) continue;

      final normTrack = _stripEditionMarkers(name);
      final normCol = _stripEditionMarkers(colName, artist: artist);
      final count = (map['trackCount'] as num?)?.toInt() ?? 0;

      // Require matching track title.
      var score = 0;
      if (normTrack == targetTrack) {
        score += 50;
      } else if (normTrack.length >= 4 &&
          targetTrack.length >= 4 &&
          (normTrack.startsWith('$targetTrack ') ||
              targetTrack.startsWith('$normTrack '))) {
        score += 25;
      } else {
        continue;
      }

      // Require matching artist (never return another artist's album).
      final artistScore = _scoreArtistsMatch(
        [artName],
        targetArtists,
        allowVariousArtists: allowVarious,
      );
      if (artistScore < 0) continue;
      score += artistScore;

      // Require matching album title & edition when target album is known so a
      // Single never inherits a full Album's artwork (or vice versa).
      if (targetAlbum.isNotEmpty) {
        if (normCol != targetAlbum) continue;
        if (hasConflictingEdition(
          album,
          colName,
          candidateUrl: colUrl,
          expectedReleaseType: releaseType,
        )) {
          continue;
        }
        if (!_isReleaseTypeCompatible(
          collectionName: colName,
          trackCount: count,
          targetAlbum: album,
          expectedReleaseType: releaseType,
          localTrackCount: localTrackCount,
          expectedTrackTotal: expectedTrackTotal,
        )) {
          continue;
        }
        score += 30;
      }

      final candDate = parseReleaseDate(map['releaseDate']);
      if (releaseYear != null && candDate != null) {
        final diff = (candDate.year - releaseYear).abs();
        if (diff == 0) {
          score += 25;
        } else if (diff == 1) {
          score += 10;
        } else if (diff >= 3 && !allowReissueYearDrift) {
          continue;
        }
      }

      if (score >= 70 &&
          (score > bestScore ||
              (score == bestScore && count > bestTrackCount))) {
        bestScore = score;
        bestTrackCount = count;
        best = map;
      }
    }

    if (best == null) return null;

    final colName = best['collectionName'] as String? ?? '';
    final trackCount = best['trackCount'] as int?;
    final genre = _cleanGenre(best['primaryGenreName'] as String?);
    final resolvedReleaseType = classifyReleaseType(
      collectionName: colName,
      trackCount: trackCount,
    );

    final bestUrl = (best['collectionViewUrl'] as String? ?? '').trim();
    final safeCollectionUrl =
        bestUrl.isNotEmpty &&
            (targetAlbum.isEmpty ||
                (_stripEditionMarkers(colName, artist: artist) == targetAlbum &&
                    !hasConflictingEdition(
                      album,
                      colName,
                      candidateUrl: bestUrl,
                      expectedReleaseType: releaseType,
                    )))
        ? bestUrl
        : null;

    return AlbumScanResult(
      releaseType: resolvedReleaseType,
      genre: genre,
      trackCount: trackCount,
      releaseDate: parseReleaseDate(best['releaseDate']),
      source: 'itunes',
      scannedAt: DateTime.now(),
      collectionViewUrl: safeCollectionUrl,
    );
  }

  static AlbumScanResult? parseMusicBrainzReleaseGroupResponse(
    String body, {
    required String album,
    required String artist,
  }) {
    final decoded = jsonDecode(body);
    if (decoded is! Map) return null;
    final groups = decoded['release-groups'];
    if (groups is! List || groups.isEmpty) return null;

    final targetAlbum = _stripEditionMarkers(album, artist: artist);
    final targetArtist = _normalizeTitle(artist);
    final targetLower = album.trim().toLowerCase();
    final targetWantsSingle =
        targetLower.endsWith(' - single') ||
        targetLower.contains('(single)') ||
        targetLower.contains('[single]');
    final targetWantsEp =
        targetLower.endsWith(' - ep') ||
        targetLower.contains('(ep)') ||
        targetLower.contains('[ep]');

    Map<String, dynamic>? best;
    var bestScore = -1;
    DateTime? bestDate;

    for (final item in groups) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      final title = map['title'] as String? ?? '';
      if (title.isEmpty) continue;

      final normTitle = _stripEditionMarkers(title, artist: artist);
      var score = 0;
      if (normTitle == targetAlbum) {
        score += 60;
      } else if (normTitle.contains(targetAlbum) ||
          targetAlbum.contains(normTitle)) {
        score += 30;
      } else {
        continue;
      }

      final credits = map['artist-credit'];
      var artistMatches = targetArtist.isEmpty;
      if (targetArtist.isNotEmpty && credits is List) {
        final joinedCredit = credits
            .whereType<Map>()
            .map((c) => (c['name'] ?? '').toString())
            .join(' ')
            .toLowerCase();
        final normCredit = _normalizeTitle(joinedCredit);
        if (normCredit == targetArtist) {
          score += 45;
          artistMatches = true;
        } else if (normCredit.contains(targetArtist) ||
            targetArtist.contains(normCredit)) {
          score += 35;
          artistMatches = true;
        } else {
          score -= 20;
        }
      }

      final pType = (map['primary-type'] as String? ?? '').trim().toLowerCase();
      if (!targetWantsSingle && !targetWantsEp && pType == 'album') {
        score += 15;
      } else if (targetWantsEp && pType == 'ep') {
        score += 15;
      } else if (targetWantsSingle && pType == 'single') {
        score += 15;
      }

      final secondary = map['secondary-types'];
      if (secondary is List && secondary.isNotEmpty) {
        final lowerSec = secondary
            .map((e) => e.toString().toLowerCase())
            .toSet();
        if (lowerSec.contains('remix') ||
            lowerSec.contains('live') ||
            lowerSec.contains('compilation')) {
          score -= 10;
        }
      }

      final itemDate = parseReleaseDate(map['first-release-date']);
      if (score >= 50 && artistMatches) {
        if (score > bestScore) {
          bestScore = score;
          best = map;
          bestDate = itemDate;
        } else if (score == bestScore &&
            itemDate != null &&
            (bestDate == null || itemDate.isBefore(bestDate))) {
          best = map;
          bestDate = itemDate;
        }
      }
    }

    if (best == null) return null;

    final primaryType = (best['primary-type'] as String? ?? '').trim();
    final lowerType = primaryType.toLowerCase();
    final secondary = best['secondary-types'];
    final secondaryTypes = secondary is List
        ? secondary
              .whereType<String>()
              .map((type) => type.toLowerCase())
              .toSet()
        : const <String>{};
    final releaseType = isMixtape(lowerType) || secondaryTypes.any(isMixtape)
        ? 'Album'
        : specialReleaseTypes.entries
                  .where((entry) => secondaryTypes.contains(entry.key))
                  .firstOrNull
                  ?.value ??
              specialReleaseTypes[lowerType] ??
              switch (lowerType) {
                'single' => 'Single',
                'ep' => 'EP',
                _ => 'Album',
              };
    String? topGenre;
    final rawTags = best['tags'];
    if (rawTags is List && rawTags.isNotEmpty) {
      final tags = rawTags.whereType<Map>().toList()
        ..sort(
          (a, b) =>
              ((b['count'] as num?) ?? 0).compareTo((a['count'] as num?) ?? 0),
        );
      for (final tag in tags) {
        final cleaned = _cleanGenre(
          _titleCaseTag((tag['name'] as String? ?? '').trim()),
        );
        if (cleaned != null) {
          topGenre = cleaned;
          break;
        }
      }
    }

    final rawMbCredits = best['artist-credit'];
    final mbAlbumArtists = <String>[];
    if (rawMbCredits is List) {
      final seen = <String>{};
      for (final credit in rawMbCredits) {
        if (credit is! Map) continue;
        final name = (credit['name'] as String? ?? '').trim();
        if (name.isNotEmpty && seen.add(name.toLowerCase())) {
          mbAlbumArtists.add(name);
        }
      }
    }

    final count = best['count'] as int?;
    return AlbumScanResult(
      releaseType: releaseType,
      genre: topGenre,
      albumArtists: mbAlbumArtists,
      trackCount: count,
      releaseDate: parseReleaseDate(best['first-release-date']),
      source: 'musicbrainz',
      scannedAt: DateTime.now(),
    );
  }

  static List<String> _parseCatalogArtistNames(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed.toLowerCase() == 'unknown artist') {
      return const [];
    }
    final seen = <String>{};
    final out = <String>[];
    final parts = trimmed.split(
      RegExp(
        r'\s*(?:;|/|&|\+|×|\bx\b|\bvs\.?\b|,(?!\s*(?:the|jr\.?|sr\.?|ii|iii)\b))\s*',
        caseSensitive: false,
      ),
    );
    for (final part in parts) {
      final cleaned = part.trim();
      if (cleaned.isEmpty || cleaned.toLowerCase() == 'unknown artist') {
        continue;
      }
      if (seen.add(cleaned.toLowerCase())) {
        out.add(cleaned);
      }
    }
    return out.isEmpty ? [trimmed] : out;
  }

  static ArtistGenreResult? parseItunesArtistResponse(
    String body, {
    required String artist,
  }) {
    final match = parseItunesArtistMatch(body, artist: artist);
    if (match.genres.isEmpty) return null;
    return ArtistGenreResult(
      genres: match.genres,
      source: 'itunes',
      scannedAt: DateTime.now(),
    );
  }

  static ({
    List<String> genres,
    String? artistLinkUrl,
    List<String> artistLinkUrls,
  })
  parseItunesArtistMatch(String body, {required String artist}) {
    final decoded = jsonDecode(body);
    if (decoded is! Map) {
      return (genres: const [], artistLinkUrl: null, artistLinkUrls: const []);
    }
    final rawResults = decoded['results'];
    if (rawResults is! List || rawResults.isEmpty) {
      return (genres: const [], artistLinkUrl: null, artistLinkUrls: const []);
    }

    final target = _normalizeTitle(artist);
    if (target.isEmpty)
      return (genres: const [], artistLinkUrl: null, artistLinkUrls: const []);
    final exactUrls = <String>[];
    final seenUrls = <String>{};
    String? exactGenre;

    for (final item in rawResults) {
      if (item is! Map) continue;
      final name = item['artistName'] as String? ?? '';
      if (_normalizeTitle(name) != target) continue;
      final url = (item['artistLinkUrl'] as String? ?? '').trim();
      if (url.isNotEmpty && seenUrls.add(url.toLowerCase())) {
        exactUrls.add(url);
      }
      exactGenre ??= _cleanGenre(item['primaryGenreName'] as String?);
    }

    if (exactUrls.isNotEmpty || exactGenre != null) {
      return (
        genres: exactGenre != null ? [exactGenre] : const [],
        artistLinkUrl: exactUrls.firstOrNull,
        artistLinkUrls: exactUrls,
      );
    }

    return (genres: const [], artistLinkUrl: null, artistLinkUrls: const []);
  }

  static String? parseItunesSongArtistUrl(
    String body, {
    required String artist,
  }) {
    final decoded = jsonDecode(body);
    if (decoded is! Map) return null;
    final rawResults = decoded['results'];
    if (rawResults is! List || rawResults.isEmpty) return null;
    final target = _normalizeTitle(artist);
    if (target.isEmpty) return null;
    for (final item in rawResults) {
      if (item is! Map) continue;
      final name = item['artistName'] as String? ?? '';
      final url = (item['artistViewUrl'] as String? ?? '').trim();
      if (url.isEmpty) continue;
      if (_normalizeTitle(name) == target) return url;
    }
    return null;
  }

  static String? parseDeezerArtistImageUrl(
    String body, {
    required String artist,
  }) {
    final decoded = jsonDecode(body);
    if (decoded is! Map) return null;
    final data = decoded['data'];
    if (data is! List || data.isEmpty) return null;

    final target = _normalizeTitle(artist);
    Map<String, dynamic>? best;
    for (final item in data) {
      if (item is! Map) continue;
      final name = _normalizeTitle(item['name'] as String? ?? '');
      if (name.isEmpty || name != target) continue;
      best = Map<String, dynamic>.from(item);
      break;
    }
    if (best == null) return null;

    for (final key in const [
      'picture_xl',
      'picture_big',
      'picture_medium',
      'picture',
    ]) {
      final url = (best[key] as String? ?? '').trim();
      if (url.isEmpty) continue;
      // Ignore Deezer default empty placeholder hash.
      if (url.contains('d41d8cd98f00b204e9800998ecf8427e') ||
          url.contains('/images/artist//')) {
        continue;
      }
      return url;
    }
    return null;
  }

  static bool _isGenericAppleMusicPlaceholderImage(String url) {
    final lower = url.toLowerCase();
    return lower.contains('apple-music') ||
        lower.contains('apple_music') ||
        lower.contains('/assets/meta/');
  }

  /// Extracts ranked Apple Music artist portrait URLs from both
  /// `serialized-server-data` primary artist header artwork AND `og:image`,
  /// skipping Apple's generic logo placeholder when an artist has no portrait.
  static List<String> extractAppleMusicArtistImageCandidates(
    String html, {
    String? artist,
  }) {
    final out = <String>[];
    final seen = <String>{};

    void addUrl(String? raw) {
      if (raw == null) return;
      final trimmed = raw.trim();
      if (trimmed.isEmpty ||
          !trimmed.startsWith('http') ||
          _isGenericAppleMusicPlaceholderImage(trimmed)) {
        return;
      }
      // Social previews can contain a circular mask and white margins.
      final uri = Uri.tryParse(trimmed);
      var square = trimmed;
      if (uri != null &&
          uri.host.endsWith('.mzstatic.com') &&
          uri.path.contains('/image/thumb/')) {
        final size = uri.path.endsWith('/600x600bb.jpg') ? 600 : 1000;
        final path = uri.path.replaceFirst(
          RegExp(r'/\d+x\d+[^/]*\.(jpg|jpeg|webp|png)$', caseSensitive: false),
          '/${size}x${size}bb.jpg',
        );
        square = uri.replace(path: path).toString();
      }
      if (seen.add(square)) {
        out.add(square);
      }
    }

    // 1. Primary Apple Music artist header artwork in `serialized-server-data`.
    final scriptMatch = RegExp(
      r'''<script[^>]+id=["']serialized-server-data["'][^>]*>([\s\S]*?)</script>''',
      caseSensitive: false,
    ).firstMatch(html);
    if (scriptMatch != null) {
      try {
        final decoded = jsonDecode(scriptMatch.group(1)!);
        final sections = _findAppleMusicSections(decoded);
        if (sections != null && sections.isNotEmpty) {
          for (final rawSec in sections) {
            if (rawSec is! Map) continue;
            final sectionId = rawSec['id'].toString().toLowerCase();
            if (!sectionId.contains('header') && !sectionId.contains('hero'))
              continue;
            final items = rawSec['items'];
            if (items is! List || items.isEmpty || items.first is! Map)
              continue;
            final header = Map<String, dynamic>.from(items.first as Map);
            final title = header['title'];
            if (artist != null &&
                title is String &&
                title.trim().isNotEmpty &&
                _normalizeTitle(title) != _normalizeTitle(artist)) {
              return const [];
            }
            for (final artKey in const [
              'artwork',
              'heroArtwork',
              'editorialArtwork',
            ]) {
              final art = header[artKey];
              if (art is! Map) continue;
              final dict = art['dictionary'];
              final template =
                  (dict is Map ? dict['url'] : art['url']) as String?;
              if (template == null || template.trim().isEmpty) continue;
              final cleanTemplate = template.trim();
              if (cleanTemplate.contains('{w}')) {
                addUrl(
                  cleanTemplate
                      .replaceAll('{w}', '1000')
                      .replaceAll('{h}', '1000')
                      .replaceAll('{c}', 'bb')
                      .replaceAll('{f}', 'jpg'),
                );
                addUrl(
                  cleanTemplate
                      .replaceAll('{w}', '600')
                      .replaceAll('{h}', '600')
                      .replaceAll('{c}', 'bb')
                      .replaceAll('{f}', 'jpg'),
                );
              } else {
                addUrl(cleanTemplate);
              }
            }
          }
        }
      } catch (_) {}
    }

    // 2. `<meta property="og:image">` fallback (upgrading mzstatic thumbnails
    // to 1000x1000bb.jpg first, with the raw og:image URL as a fallback).
    final patterns = [
      RegExp(
        r'''<meta[^>]+property=["']og:image["'][^>]+content=["']([^"']+)["']''',
        caseSensitive: false,
      ),
      RegExp(
        r'''<meta[^>]+content=["']([^"']+)["'][^>]+property=["']og:image["']''',
        caseSensitive: false,
      ),
    ];
    for (final regex in patterns) {
      final match = regex.firstMatch(html);
      final raw = match?.group(1)?.trim();
      if (raw == null || raw.isEmpty) continue;
      if (_isGenericAppleMusicPlaceholderImage(raw)) continue;
      addUrl(raw);
    }

    return out;
  }

  static String? extractAppleMusicArtistImage(String html) =>
      extractAppleMusicArtistImageCandidates(html).firstOrNull;

  /// Extracts Apple Music artist header video profile HLS master playlists
  /// (`videoArtwork` / `wideVideoArtwork` / `editorialVideo`) strictly from
  /// the primary `artistDetailHeader` section in `serialized-server-data`.
  /// Never scrapes album/music-video `.m3u8` URLs from elsewhere on the page.
  static ({
    bool artistMatched,
    List<String> squareMasterUrls,
    List<String> wideMasterUrls,
  })
  extractAppleMusicArtistVideoCandidates(String html, {String? artist}) {
    final scriptMatch = RegExp(
      r'''<script[^>]+id=["']serialized-server-data["'][^>]*>([\s\S]*?)</script>''',
      caseSensitive: false,
    ).firstMatch(html);
    if (scriptMatch == null) {
      return (
        artistMatched: false,
        squareMasterUrls: const [],
        wideMasterUrls: const [],
      );
    }
    try {
      final decoded = jsonDecode(scriptMatch.group(1)!);
      final sections = _findAppleMusicSections(decoded);
      if (sections == null || sections.isEmpty) {
        return (
          artistMatched: false,
          squareMasterUrls: const [],
          wideMasterUrls: const [],
        );
      }
      Map<String, dynamic>? header;
      for (final rawSec in sections) {
        if (rawSec is! Map) continue;
        final kind = (rawSec['itemKind'] as String? ?? '').toLowerCase();
        final sectionId = (rawSec['id'] as String? ?? '').toLowerCase();
        final isExactArtistHeader =
            kind == 'artistdetailheader' ||
            sectionId.contains('artistdetailheader');
        final isFallbackHeader =
            sectionId.contains('header') || sectionId.contains('hero');
        if (!isExactArtistHeader && !isFallbackHeader) continue;
        final items = rawSec['items'];
        if (items is! List || items.isEmpty || items.first is! Map) continue;
        if (isExactArtistHeader) {
          header = Map<String, dynamic>.from(items.first as Map);
          break;
        }
        header ??= Map<String, dynamic>.from(items.first as Map);
      }
      if (header == null) {
        return (
          artistMatched: false,
          squareMasterUrls: const [],
          wideMasterUrls: const [],
        );
      }

      final title = header['title'];
      if (artist != null &&
          title is String &&
          title.trim().isNotEmpty &&
          _normalizeTitle(title) != _normalizeTitle(artist)) {
        return (
          artistMatched: false,
          squareMasterUrls: const [],
          wideMasterUrls: const [],
        );
      }

      final square = <String>[];
      final wide = <String>[];
      final seenSquare = <String>{};
      final seenWide = <String>{};

      void collectUrls(
        dynamic node, {
        required bool preferWide,
      }) {
        if (node == null) return;
        if (node is String) {
          for (final url in _extractRawMotionUrls(node)) {
            if (preferWide) {
              if (seenWide.add(url)) wide.add(url);
            } else {
              if (seenSquare.add(url)) square.add(url);
            }
          }
        } else if (node is List) {
          for (final item in node) {
            collectUrls(item, preferWide: preferWide);
          }
        } else if (node is Map) {
          // Prioritize canonical Apple Music artist motion keys first.
          final entries = node.entries.toList();
          entries.sort((a, b) {
            int priority(String k) {
              final l = k.toLowerCase();
              if (l == 'motionartistsquare1x1') return 0;
              if (l == 'motionartistfullscreen16x9') return 1;
              if (l == 'motionartistwide16x9') return 2;
              return 3;
            }

            return priority(a.key.toString())
                .compareTo(priority(b.key.toString()));
          });
          for (final entry in entries) {
            final key = entry.key.toString().toLowerCase();
            final isWideKey =
                key.contains('wide') ||
                key.contains('fullscreen') ||
                key.contains('16x9');
            final isSquareKey =
                key.contains('square') || key.contains('1x1');
            collectUrls(
              entry.value,
              preferWide: isSquareKey ? false : (preferWide || isWideKey),
            );
          }
        }
      }

      collectUrls(header['videoArtwork'], preferWide: false);
      collectUrls(header['wideVideoArtwork'], preferWide: true);
      collectUrls(header['editorialVideo'], preferWide: false);

      return (
        artistMatched: true,
        squareMasterUrls: square,
        wideMasterUrls: wide,
      );
    } catch (_) {
      return (
        artistMatched: false,
        squareMasterUrls: const [],
        wideMasterUrls: const [],
      );
    }
  }

  static String classifyReleaseType({
    required String collectionName,
    int? trackCount,
  }) {
    final lower = collectionName.trim().toLowerCase();
    if (lower.endsWith(' - single') ||
        lower.contains('(single)') ||
        lower.contains('[single]')) {
      return 'Single';
    }
    if (lower.endsWith(' - ep') ||
        lower.contains('(ep)') ||
        lower.contains('[ep]')) {
      return 'EP';
    }
    if (trackCount != null && trackCount > 0) {
      if (trackCount <= 3) return 'Single';
      return 'Album';
    }
    return 'Album';
  }

  static ({
    bool isStructuredPage,
    String? title,
    List<String> artists,
    int? trackCount,
    int? releaseYear,
    List<String> trackTitles,
    List<String> motionPlaylistUrls,
    List<String> tallMotionPlaylistUrls,
    String? tallBgColor,
    List<({String title, String url, int? trackCount, bool isExplicit})>
    otherVersions,
  })
  parseAppleMusicAlbumPage(String html) {
    final scriptMatch = RegExp(
      r'''<script[^>]+id=["']serialized-server-data["'][^>]*>([\s\S]*?)</script>''',
      caseSensitive: false,
    ).firstMatch(html);
    if (scriptMatch != null) {
      try {
        final decoded = jsonDecode(scriptMatch.group(1)!);
        final sections = _findAppleMusicSections(decoded);
        if (sections != null) {
          Map<String, dynamic>? headerItem;
          final trackTitles = <String>[];
          final otherVersions =
              <
                ({String title, String url, int? trackCount, bool isExplicit})
              >[];
          for (final rawSec in sections) {
            if (rawSec is! Map) continue;
            final sec = Map<String, dynamic>.from(rawSec);
            final id = (sec['id'] as String? ?? '').toLowerCase();
            final kind = (sec['itemKind'] as String? ?? '').toLowerCase();
            final items = sec['items'];
            if (headerItem == null &&
                (kind == 'containerdetailheaderlockup' ||
                    id.startsWith('album-detail-header-section')) &&
                items is List &&
                items.isNotEmpty &&
                items.first is Map) {
              headerItem = Map<String, dynamic>.from(items.first as Map);
            } else if ((kind == 'tracklockup' ||
                    (id.startsWith('track-list') &&
                        !id.contains('footer') &&
                        !id.startsWith('track-list-section'))) &&
                items is List) {
              for (final rawTrack in items) {
                if (rawTrack is! Map) continue;
                final t = (rawTrack['title'] as String? ?? '').trim();
                if (t.isNotEmpty) trackTitles.add(t);
              }
            } else if (id.contains('other-versions') && items is List) {
              for (final rawOv in items) {
                if (rawOv is! Map) continue;
                final ov = Map<String, dynamic>.from(rawOv);
                var ovTitle = (ov['title'] as String? ?? '').trim();
                if (ovTitle.isEmpty && ov['titleLinks'] is List) {
                  final links = ov['titleLinks'] as List;
                  if (links.isNotEmpty && links.first is Map) {
                    ovTitle = ((links.first as Map)['title'] as String? ?? '')
                        .trim();
                  }
                }
                if (ovTitle.isEmpty) {
                  ovTitle = (ov['accessibilityLabel'] as String? ?? '').trim();
                }
                String? ovUrl;
                final cd = ov['contentDescriptor'];
                if (cd is Map) {
                  ovUrl = (cd['url'] as String?)?.trim();
                }
                if (ovTitle.isEmpty || ovUrl == null || ovUrl.isEmpty) continue;
                otherVersions.add((
                  title: ovTitle,
                  url: ovUrl,
                  trackCount: (ov['trackCount'] as num?)?.toInt(),
                  isExplicit: ov['showExplicitBadge'] == true,
                ));
              }
            }
          }
          if (headerItem != null) {
            final title = (headerItem['title'] as String?)?.trim();
            final artists = <String>[];
            final subtitleLinks = headerItem['subtitleLinks'];
            if (subtitleLinks is List) {
              for (final link in subtitleLinks) {
                if (link is Map) {
                  final a = (link['title'] as String? ?? '').trim();
                  if (a.isNotEmpty) artists.add(a);
                }
              }
            } else if (subtitleLinks is Map) {
              final a = (subtitleLinks['title'] as String? ?? '').trim();
              if (a.isNotEmpty) artists.add(a);
            }
            if (artists.isEmpty) {
              final rawArtist = (headerItem['artistName'] as String?)?.trim();
              if (rawArtist != null && rawArtist.isNotEmpty) {
                artists.add(rawArtist);
              }
            }
            final trackCount =
                (headerItem['trackCount'] as num?)?.toInt() ??
                (trackTitles.isNotEmpty ? trackTitles.length : null);
            int? releaseYear;
            for (final candidateText in [
              headerItem['quaternaryTitle'],
              headerItem['releaseDate'],
            ]) {
              if (candidateText == null) continue;
              final ym = RegExp(r'\b(19\d{2}|20\d{2})\b')
                  .firstMatch(candidateText.toString());
              if (ym != null) {
                releaseYear = int.tryParse(ym.group(1)!);
                break;
              }
            }
            // Extract motion playlist URLs ONLY from the primary album header's
            // artwork fields — NEVER from "More by Artist", "Other Versions",
            // "Related Videos", or "You Might Also Like" sections!
            final squareUrls = <String>[];
            final tallUrls = <String>[];
            final otherUrls = <String>[];
            final seenSquare = <String>{};
            final seenTall = <String>{};
            final seenOther = <String>{};
            void collectUrls(
              dynamic node, {
              required bool preferSquare,
              required bool preferTall,
            }) {
              if (node == null) return;
              if (node is String) {
                for (final u in _extractRawMotionUrls(node)) {
                  if (preferTall) {
                    if (seenTall.add(u)) tallUrls.add(u);
                  } else if (preferSquare) {
                    if (seenSquare.add(u)) squareUrls.add(u);
                  } else {
                    if (seenOther.add(u)) otherUrls.add(u);
                  }
                }
              } else if (node is List) {
                for (final item in node) {
                  collectUrls(
                    item,
                    preferSquare: preferSquare,
                    preferTall: preferTall,
                  );
                }
              } else if (node is Map) {
                for (final entry in node.entries) {
                  final key = entry.key.toString().toLowerCase();
                  final isTallKey =
                      key.contains('tall') ||
                      key.contains('3x4') ||
                      key.contains('portrait');
                  final isSqKey = key.contains('square') || key.contains('1x1');
                  collectUrls(
                    entry.value,
                    preferSquare: isTallKey ? false : (preferSquare || isSqKey),
                    preferTall: isSqKey ? false : (preferTall || isTallKey),
                  );
                }
              }
            }

            String? findPreviewBgColor(dynamic node) {
              if (node is Map) {
                final gradient = node['gradient'];
                if (gradient is Map) {
                  final gc = gradient['color'];
                  if (gc is String &&
                      RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(gc.trim())) {
                    return gc.trim();
                  }
                }
                final bg = node['bgColor'];
                if (bg is String &&
                    RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(bg.trim())) {
                  return bg.trim();
                }
                for (final value in node.values) {
                  final found = findPreviewBgColor(value);
                  if (found != null) return found;
                }
              } else if (node is List) {
                for (final item in node) {
                  final found = findPreviewBgColor(item);
                  if (found != null) return found;
                }
              }
              return null;
            }

            collectUrls(
              headerItem['videoArtwork'],
              preferSquare: true,
              preferTall: false,
            );
            collectUrls(
              headerItem['editorialVideo'],
              preferSquare: false,
              preferTall: false,
            );
            collectUrls(
              headerItem['tallVideoArtwork'],
              preferSquare: false,
              preferTall: true,
            );

            final allMotion = <String>[];
            final seenAll = <String>{};
            for (final u in [...squareUrls, ...otherUrls, ...tallUrls]) {
              if (seenAll.add(u)) allMotion.add(u);
            }
            final tallBgColor =
                findPreviewBgColor(headerItem['tallVideoArtwork']) ??
                findPreviewBgColor(headerItem['videoArtwork']) ??
                findPreviewBgColor(headerItem['artwork']);

            return (
              isStructuredPage: true,
              title: title,
              artists: artists,
              trackCount: trackCount,
              releaseYear: releaseYear,
              trackTitles: trackTitles,
              motionPlaylistUrls: allMotion,
              tallMotionPlaylistUrls: tallUrls,
              tallBgColor: tallBgColor,
              otherVersions: otherVersions,
            );
          }
        }
      } catch (_) {
        // Fall through to raw URL extraction only when JSON wasn't structured.
      }
    }
    return (
      isStructuredPage: false,
      title: null,
      artists: const <String>[],
      trackCount: null,
      releaseYear: null,
      trackTitles: const <String>[],
      motionPlaylistUrls: _extractRawMotionUrls(html),
      tallMotionPlaylistUrls: const <String>[],
      tallBgColor: null,
      otherVersions:
          const <
            ({String title, String url, int? trackCount, bool isExplicit})
          >[],
    );
  }

  static List<dynamic>? _findAppleMusicSections(dynamic node) {
    if (node is Map) {
      final sections = node['sections'];
      if (sections is List && sections.isNotEmpty) return sections;
      final data = node['data'];
      if (data != null) {
        final found = _findAppleMusicSections(data);
        if (found != null) return found;
      }
    } else if (node is List) {
      for (final item in node) {
        final found = _findAppleMusicSections(item);
        if (found != null) return found;
      }
    }
    return null;
  }

  static bool verifyAppleMusicAlbumPage(
    ({
      bool isStructuredPage,
      String? title,
      List<String> artists,
      int? trackCount,
      int? releaseYear,
      List<String> trackTitles,
      List<String> motionPlaylistUrls,
      List<String> tallMotionPlaylistUrls,
      String? tallBgColor,
      List<({String title, String url, int? trackCount, bool isExplicit})>
      otherVersions,
    })
    page, {
    required String album,
    required String artist,
    Iterable<String> allArtists = const [],
    String? releaseType,
    int? releaseYear,
    int? localTrackCount,
    int? expectedTrackTotal,
    Iterable<String> trackTitles = const [],
  }) {
    if (!page.isStructuredPage) return true;

    // 1. Title & edition parity.
    final pageTitle = page.title?.trim() ?? '';
    if (pageTitle.isNotEmpty) {
      if (hasConflictingEdition(
        album,
        pageTitle,
        expectedReleaseType: releaseType,
      )) {
        return false;
      }
      if (!_titlesMatchForEdition(album, pageTitle, artist)) {
        return false;
      }
    }

    // 2. Artist verification.
    final targetArtists = _buildNormalizedArtistSet(artist, allArtists);
    if (targetArtists.isNotEmpty && page.artists.isNotEmpty) {
      final allowVarious =
          targetArtists.contains('various artists') ||
          targetArtists.length >= 3 ||
          releaseType == 'Compilation' ||
          releaseType == 'Soundtrack';
      if (_scoreArtistsMatch(
            page.artists,
            targetArtists,
            allowVariousArtists: allowVarious,
          ) <
          0) {
        return false;
      }
    }

    // 3. Release type & track count compatibility.
    if (!_isReleaseTypeCompatible(
      collectionName: pageTitle.isNotEmpty ? pageTitle : album,
      trackCount: page.trackCount ?? 0,
      targetAlbum: album,
      expectedReleaseType: releaseType,
      localTrackCount: localTrackCount,
      expectedTrackTotal: expectedTrackTotal,
    )) {
      return false;
    }

    // 4. Tracklist cross-check (proves this page is genuinely the user's album).
    final localNormTracks = trackTitles
        .map(_normalizeTrackTitleForCompare)
        .where((t) => t.isNotEmpty)
        .toSet();
    final remoteNormTracks = page.trackTitles
        .map(_normalizeTrackTitleForCompare)
        .where((t) => t.isNotEmpty)
        .toSet();
    var confirmedTracklist = false;
    if (localNormTracks.isNotEmpty && remoteNormTracks.isNotEmpty) {
      var matched = 0;
      for (final local in localNormTracks) {
        final hit = remoteNormTracks.any(
          (remote) =>
              remote == local ||
              (local.length >= 4 &&
                  remote.length >= 4 &&
                  (remote.startsWith('$local ') ||
                      local.startsWith('$remote ') ||
                      (local.length >= 5 && remote.contains(local)) ||
                      (remote.length >= 5 && local.contains(remote)))),
        );
        if (hit) matched++;
      }
      final passes = localNormTracks.length <= 2
          ? matched >= 1
          : (matched >= 2 || matched * 2 >= localNormTracks.length);
      if (!passes) return false;
      confirmedTracklist = true;
    }

    // 5. Release year check (allow legitimate digital reissue date drift ONLY
    // when on-page tracklist overlap confirmed the album identity).
    if (releaseYear != null && page.releaseYear != null) {
      final diff = (page.releaseYear! - releaseYear).abs();
      if (diff >= 3 && !confirmedTracklist) {
        return false;
      }
    }

    return true;
  }

  static String _normalizeTrackTitleForCompare(String title) {
    var s = title.trim().toLowerCase();
    s = s.replaceFirst(RegExp(r'^\d{1,2}\s*[.\-]\s+'), '');
    s = s.replaceAll(
      RegExp(
        r'\s*[\(\[]\s*(?:feat\.?|ft\.?|featuring|with|remaster(?:ed)?|explicit|clean|bonus\s+track|radio\s+edit|album\s+version|official\s+(?:audio|video|music\s+video|lyric\s+video|visualizer)|lyric\s+video|visualizer|audio)[^)\]]*[\)\]]',
      ),
      '',
    );
    s = s.replaceAll(
      RegExp(r'\s+-\s+(?:feat\.?|ft\.?|remaster(?:ed)?).*$'),
      '',
    );
    return _normalizeTitle(s.replaceAll('&', ' and '));
  }

  static List<String> extractAppleMusicMotionPlaylistUrls(String html) {
    return parseAppleMusicAlbumPage(html).motionPlaylistUrls;
  }

  static List<String> _extractRawMotionUrls(String html) {
    final normalized = html
        .replaceAll(r'\/', '/')
        .replaceAll(r'\u002F', '/')
        .replaceAll(r'\u002f', '/');
    final decoded = normalized.replaceAllMapped(
      RegExp(
        r'https%3A%2F%2Fmvod\.itunes\.apple\.com[^\s"<>\\]+',
        caseSensitive: false,
      ),
      (m) {
        try {
          return Uri.decodeComponent(m.group(0)!);
        } catch (_) {
          return m.group(0)!;
        }
      },
    );

    final matches = RegExp(
      r'''https://mvod\.itunes\.apple\.com/[^"'\s<>\\)]+\.m3u8(?:\?[^"'\s<>\\)]*)?''',
      caseSensitive: false,
    ).allMatches(decoded);
    final seen = <String>{};
    final square = <String>[];
    final other = <String>[];
    for (final m in matches) {
      final url = m.group(0);
      if (url == null || url.isEmpty || !seen.add(url)) continue;
      final lower = url.toLowerCase();
      if (lower.contains('square') ||
          lower.contains('1x1') ||
          lower.contains('svc') ||
          lower.contains('sq')) {
        square.add(url);
      } else {
        other.add(url);
      }
    }
    return [...square, ...other];
  }

  /// Ranks Apple Music artist profile video HLS variant URLs for direct
  /// streaming, strictly capped at [maxDimension] (default 1080p: max
  /// 1080×1080 square or 1920×1080 widescreen) and preferring SDR + H.264/AVC
  /// at a moderate bitrate for fast startup and low data usage.
  static List<String> rankArtistVideoVariantUrls(
    String masterM3u8, {
    Uri? baseUri,
    bool preferWide = false,
    int maxDimension = StorageService.defaultAnimatedArtworkQuality,
  }) {
    final lines = masterM3u8
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    final maxWideWidth = (maxDimension * 16 / 9).round();
    final variants =
        <
          ({
            String url,
            int tierDim,
            bool isSdr,
            bool isAvc,
            int bandwidth,
          })
        >[];
    final seen = <String>{};
    for (var i = 0; i < lines.length - 1; i++) {
      final header = lines[i];
      if (!header.startsWith('#EXT-X-STREAM-INF:')) continue;
      final urlLine = lines[i + 1];
      if (urlLine.startsWith('#')) continue;

      final resMatch = RegExp(r'RESOLUTION=(\d+)x(\d+)').firstMatch(header);
      if (resMatch == null) continue;
      final w = int.tryParse(resMatch.group(1)!) ?? 0;
      final h = int.tryParse(resMatch.group(2)!) ?? 0;
      if (w <= 0 || h <= 0) continue;

      final maxDim = w >= h ? w : h;
      final minDim = w <= h ? w : h;
      final ratio = minDim / maxDim;
      final isShapeMatch = preferWide
          ? (w > h && ratio >= 0.45 && ratio <= 0.78)
          : (ratio >= 0.85);
      if (!isShapeMatch) continue;

      // Hard cap: never exceed 1080p (1080×1080 square or 1920×1080 wide).
      final withinCap = preferWide
          ? (h <= maxDimension && w <= maxWideWidth)
          : (w <= maxDimension && h <= maxDimension);
      if (!withinCap) continue;

      final tierDim = preferWide ? h : maxDim;

      final codecsMatch = RegExp(r'CODECS="([^"]*)"').firstMatch(header);
      final codecs = (codecsMatch?.group(1) ?? '').toLowerCase();
      final isAvc = codecs.contains('avc1') || codecs.isEmpty;

      final rangeMatch = RegExp(
        r'VIDEO-RANGE=([^,\s]+)',
        caseSensitive: false,
      ).firstMatch(header);
      final videoRange = (rangeMatch?.group(1) ?? '').toLowerCase();
      final isSdr = videoRange.isEmpty || videoRange == 'sdr';

      final bwMatch =
          RegExp(r'AVERAGE-BANDWIDTH=(\d+)').firstMatch(header) ??
          RegExp(r'(?:^|,)BANDWIDTH=(\d+)').firstMatch(header);
      final bandwidth = int.tryParse(bwMatch?.group(1) ?? '') ?? 0;

      final resolved = baseUri != null
          ? baseUri.resolve(urlLine).toString()
          : urlLine;
      if (seen.add(resolved)) {
        variants.add((
          url: resolved,
          tierDim: tierDim,
          isSdr: isSdr,
          isAvc: isAvc,
          bandwidth: bandwidth,
        ));
      }
    }

    variants.sort((a, b) {
      if (a.isSdr != b.isSdr) return a.isSdr ? -1 : 1;
      if (a.isAvc != b.isAvc) return a.isAvc ? -1 : 1;
      if (a.tierDim != b.tierDim) {
        return b.tierDim.compareTo(a.tierDim);
      }
      final aBw = a.bandwidth > 0 ? a.bandwidth : 0x7fffffff;
      final bBw = b.bandwidth > 0 ? b.bandwidth : 0x7fffffff;
      return aBw.compareTo(bBw);
    });
    return variants.map((v) => v.url).toList();
  }

  /// Selects the best single motion variant URL (prefers 1:1 H.264 up to 1080p).
  static String? selectBestSquareMotionVariantUrl(
    String masterM3u8, {
    Uri? baseUri,
  }) {
    final ranked = rankMotionVariantUrls(masterM3u8, baseUri: baseUri);
    return ranked.isEmpty ? null : ranked.first;
  }

  /// Ranks cover variants within the selected resolution first. Within each
  /// shape, prefer higher resolutions and use H.264 as the tiebreaker.
  /// When [preferTall] is true, prefers Apple Music's official 3:4 tall
  /// portrait streams (e.g. 486×648, 664×886, 1080×1440).
  static List<String> rankMotionVariantUrls(
    String masterM3u8, {
    Uri? baseUri,
    int quality = StorageService.defaultAnimatedArtworkQuality,
    bool preferTall = false,
    bool requireTallPortrait = false,
  }) {
    final lines = masterM3u8
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    final variants = <({String url, int w, int h, bool isAvc, int score})>[];
    final seen = <String>{};
    for (var i = 0; i < lines.length - 1; i++) {
      final header = lines[i];
      if (!header.startsWith('#EXT-X-STREAM-INF:')) continue;
      final urlLine = lines[i + 1];
      if (urlLine.startsWith('#')) continue;

      final resMatch = RegExp(r'RESOLUTION=(\d+)x(\d+)').firstMatch(header);
      if (resMatch == null) continue;
      final w = int.tryParse(resMatch.group(1)!) ?? 0;
      final h = int.tryParse(resMatch.group(2)!) ?? 0;
      if (w <= 0 || h <= 0) continue;

      final ratio = w >= h ? (h / w) : (w / h);
      final isExactSquare = w == h;
      final isNearSquare = ratio >= 0.85;
      final isTallPortrait = h > w && ratio >= 0.60 && ratio <= 0.88;
      if (requireTallPortrait && !isTallPortrait) continue;
      // Allow 1:1 square and Apple Music 3:4 tall editorial covers; skip
      // extreme wide banners or tiny thumbnails.
      final isAcceptable = isExactSquare || isNearSquare || isTallPortrait;
      if (!isAcceptable) continue;

      final codecsMatch = RegExp(r'CODECS="([^"]*)"').firstMatch(header);
      final codecs = (codecsMatch?.group(1) ?? '').toLowerCase();
      final isAvc = codecs.contains('avc1') || codecs.isEmpty;

      final maxDim = w >= h ? w : h;
      final minDim = w <= h ? w : h;
      if (preferTall) {
        // Allow up to 1080×1440 (3:4 portrait); skip giant 4K 2048×2732 HEVC.
        if (maxDim > 1600) continue;
        final tierDim = isTallPortrait ? minDim : maxDim;
        final tierCap = quality + 16;
        var score = 0;
        if (isTallPortrait) {
          score += 30000;
        } else if (isNearSquare) {
          score += 12000;
        } else {
          score += 10000;
        }
        if (isAvc) score += 100;
        score += tierDim <= tierCap
            ? 50000 + 2 * tierDim
            : -2 * (tierDim - quality);
        final resolved = baseUri != null
            ? baseUri.resolve(urlLine).toString()
            : urlLine;
        if (seen.add(resolved)) {
          variants.add((url: resolved, w: w, h: h, isAvc: isAvc, score: score));
        }
        continue;
      }

      if (maxDim > StorageService.defaultAnimatedArtworkQuality) continue;
      var score = 0;
      if (isExactSquare) {
        score += 30000;
      } else if (isNearSquare) {
        score += 18000;
      } else {
        score += 5000;
      }
      if (isAvc) score += 1;
      score += maxDim <= quality ? 50000 + 2 * maxDim : -2 * (maxDim - quality);

      final resolved = baseUri != null
          ? baseUri.resolve(urlLine).toString()
          : urlLine;
      if (seen.add(resolved)) {
        variants.add((url: resolved, w: w, h: h, isAvc: isAvc, score: score));
      }
    }

    variants.sort((a, b) => b.score.compareTo(a.score));
    return variants.map((v) => v.url).toList();
  }

  /// Rewrites a byte-ranged Apple Music variant `.m3u8` so `#EXT-X-MAP` and
  /// segment URIs resolve against [localMp4FileName] in the same folder.
  static String rewriteVariantM3u8ForLocalFile(
    String variantM3u8,
    String localMp4FileName,
  ) {
    final mapUriPattern = RegExp(
      r'(#EXT-X-MAP:[^\r\n]*?URI=")([^"]+)(")',
      caseSensitive: false,
    );
    final out = <String>[];
    for (final rawLine in variantM3u8.split(RegExp(r'\r?\n'))) {
      final trimmed = rawLine.trim();
      if (trimmed.isEmpty) continue;
      if (trimmed.startsWith('#EXT-X-MAP:')) {
        out.add(
          trimmed.replaceFirstMapped(
            mapUriPattern,
            (m) => '${m.group(1)}$localMp4FileName${m.group(3)}',
          ),
        );
      } else if (trimmed.startsWith('#')) {
        out.add(trimmed);
      } else {
        out.add(localMp4FileName);
      }
    }
    return '${out.join('\n')}\n';
  }

  /// Resolve the same MP4 the offline downloader selects, without saving it.
  Future<Uri?> motionFrameSource(String source) async {
    final uri = Uri.tryParse(source);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return null;
    if (uri.path.toLowerCase().endsWith('.mp4')) return uri;
    try {
      final response = await _client
          .get(uri, headers: const {'User-Agent': _browserAgent})
          .timeout(_timeout);
      if (response.statusCode != 200) return null;
      final manifest = _decodeBody(response).trimLeft();
      if (!manifest.startsWith('#EXTM3U') ||
          RegExp(
            r'#EXT-X-KEY:METHOD=(?!NONE)',
            caseSensitive: false,
          ).hasMatch(manifest))
        return null;
      final asset = extractMp4AssetFromVariantM3u8(manifest, uri);
      return asset != null && asset.scheme == 'https' && asset.host.isNotEmpty
          ? asset
          : null;
    } catch (_) {
      return null;
    }
  }

  /// Extracts a direct unencrypted `.mp4` asset URI from a variant `.m3u8`
  /// when segments map cleanly onto one self-contained `.mp4` file.
  static Uri? extractMp4AssetFromVariantM3u8(
    String variantM3u8,
    Uri variantUri,
  ) {
    String cleanBasename(String raw) {
      final pathOnly = Uri.tryParse(raw)?.path ?? raw.split('?').first;
      return p.posix.basename(pathOnly);
    }

    final segmentAssets = <String>{};
    for (final line in variantM3u8.split(RegExp(r'\r?\n'))) {
      final trimmed = line.trim();
      if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
      segmentAssets.add(trimmed);
    }

    final mapMatch = RegExp(
      r'''#EXT-X-MAP:[^\r\n]*?URI="([^"]+)"''',
      caseSensitive: false,
    ).firstMatch(variantM3u8);
    if (mapMatch != null) {
      final rawMap = mapMatch.group(1)!.trim();
      final mapBase = cleanBasename(rawMap);
      final allSegmentsShareAsset =
          segmentAssets.isEmpty ||
          segmentAssets.every((s) => cleanBasename(s) == mapBase);
      if (mapBase.toLowerCase().endsWith('.mp4') && allSegmentsShareAsset) {
        return variantUri.resolve(rawMap);
      }
    }

    if (segmentAssets.length == 1 &&
        cleanBasename(segmentAssets.first).toLowerCase().endsWith('.mp4')) {
      return variantUri.resolve(segmentAssets.first);
    }
    return null;
  }

  static String? _cleanGenre(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final lower = trimmed.toLowerCase();
    if (lower == 'music' || lower == 'unknown' || lower == 'other') {
      return null;
    }
    return trimmed;
  }

  static String _titleCaseTag(String input) {
    if (input.isEmpty) return input;
    // Preserve hyphenated genre tags like "j-pop", "r&b", "hip-hop", "k-pop".
    return input
        .split(' ')
        .map((word) {
          if (word.isEmpty) return word;
          return word
              .split('-')
              .map((part) {
                if (part.isEmpty) return part;
                if (part.toLowerCase() == 'r&b') return 'R&B';
                if (part.toLowerCase() == 'edm') return 'EDM';
                return part[0].toUpperCase() + part.substring(1).toLowerCase();
              })
              .join('-');
        })
        .join(' ');
  }

  // Catalog aliases are deliberately restricted to this artist and complete
  // album names. Never rewrite punctuation in library tags or cache keys.
  static const _symbols = {
    'divide': '÷',
    'plus': '+',
    'equals': '=',
    'subtract': '−',
    'multiply': '×',
  };
  static String _albumName(String value, String artist) {
    if (normalizeKey(artist) != 'ed sheeran') return value;
    return switch (value.trim().toLowerCase()) {
      '÷' || 'devide' => 'divide',
      '+' => 'plus',
      '=' => 'equals',
      '−' || '-' || '–' || 'minus' => 'subtract',
      '×' || 'x' => 'multiply',
      _ => value,
    };
  }

  static bool _legacySymbolMiss(String key) {
    final split = key.lastIndexOf('::');
    if (split < 0 || key.substring(split + 2) != 'ed sheeran') return false;
    return _symbols.containsKey(
      _stripEditionMarkers(key.substring(0, split), artist: 'ed sheeran'),
    );
  }

  static String _stripEditionMarkers(String value, {String artist = ''}) {
    var s = value.trim().toLowerCase();
    s = s.replaceAll(RegExp(r'\s*-\s*(single|ep)$'), '');
    s = s.replaceAll(
      RegExp(
        r'\s*[\(\[]\s*(?:\+|super[\s-]+deluxe|video[\s-]+deluxe|slightly[\s-]+deluxe|deluxe|remaster(?:ed)?|explicit|clean|expanded|standard(?:\s+edition)?|digital(?:\s+edition)?|original(?:\s+edition)?|apple\s+music\s+edition|dolby\s+atmos|spatial\s+audio|mastered\s+for\s+itunes|hi[\s-]*res|special(?:\s+edition)?|complete(?:\s+edition)?|platinum(?:\s+edition)?|collector(?:\x27s|’s)?(?:\s+edition)?|anniversary(?:\s+edition)?|single|ep|bonus track[^)\]]*|feat\.?\s+[^)\]]*|ft\.?\s+[^)\]]*)[^)\]]*[\)\]]',
      ),
      '',
    );
    s = s.replaceAll(
      RegExp(
        r'\s+(?:super[\s-]+deluxe|deluxe(?:\s+(?:edition|version))?|expanded(?:\s+(?:edition|version))?)$',
      ),
      '',
    );
    s = s.replaceAll('&', ' and ');
    return _normalizeTitle(_albumName(s, artist));
  }

  /// Strips parenthesized/bracketed edition qualifiers and `: <edition>` /
  /// `deluxe: ...` suffixes to recover the core album title for bridge lookup
  /// and named-Deluxe matching.
  static String _baseTitleBeforeEdition(String value, String artist) {
    var s = _stripEditionMarkers(value, artist: artist);
    final deluxeIdx = RegExp(r'\b(?:super\s+)?deluxe\b').firstMatch(s);
    if (deluxeIdx != null && deluxeIdx.start > 0) {
      s = s.substring(0, deluxeIdx.start).trim();
    }
    return s;
  }

  /// Matches album titles accurately while allowing Apple Music's named
  /// Deluxe subtitles (e.g. local "SOS (Deluxe)" matching "SOS Deluxe: LANA",
  /// or "eternal sunshine (deluxe)" matching "eternal sunshine deluxe: brighter
  /// days ahead") ONLY when both target and candidate are already Deluxe.
  static bool _titlesMatchForEdition(
    String target,
    String candidate,
    String artist,
  ) {
    final normTarget = _stripEditionMarkers(target, artist: artist);
    final normCandidate = _stripEditionMarkers(candidate, artist: artist);
    if (normTarget.isEmpty || normCandidate.isEmpty) return false;
    if (normTarget == normCandidate) return true;
    if (isDeluxeEdition(target) && isDeluxeEdition(candidate)) {
      final targetBase = _baseTitleBeforeEdition(target, artist);
      final candBase = _baseTitleBeforeEdition(candidate, artist);
      if (targetBase.isNotEmpty &&
          targetBase == normTarget &&
          candBase == targetBase) {
        return true;
      }
    }
    return false;
  }

  static const _diacriticMap = <String, String>{
    'á': 'a',
    'à': 'a',
    'â': 'a',
    'ä': 'a',
    'ã': 'a',
    'å': 'a',
    'ā': 'a',
    'æ': 'ae',
    'ç': 'c',
    'ć': 'c',
    'č': 'c',
    'é': 'e',
    'è': 'e',
    'ê': 'e',
    'ë': 'e',
    'ē': 'e',
    'í': 'i',
    'ì': 'i',
    'î': 'i',
    'ï': 'i',
    'ī': 'i',
    'ñ': 'n',
    'ń': 'n',
    'ó': 'o',
    'ò': 'o',
    'ô': 'o',
    'ö': 'o',
    'õ': 'o',
    'ø': 'o',
    'ō': 'o',
    'œ': 'oe',
    'ú': 'u',
    'ù': 'u',
    'û': 'u',
    'ü': 'u',
    'ū': 'u',
    'ý': 'y',
    'ÿ': 'y',
    'ž': 'z',
    'ź': 'z',
    'ż': 'z',
    'š': 's',
    'ś': 's',
    'ß': 'ss',
  };

  static String _foldDiacritics(String input) {
    final buf = StringBuffer();
    for (final rune in input.runes) {
      final ch = String.fromCharCode(rune);
      buf.write(_diacriticMap[ch] ?? ch);
    }
    return buf.toString();
  }

  static String _normalizeTitle(String value) {
    final folded = _foldDiacritics(value.trim().toLowerCase());
    return folded
        // Remove straight/curly apostrophes before punctuation stripping so
        // "Man's", "Man’s", and "Mans" normalize identically.
        .replaceAll(RegExp("['’‘`´]"), '')
        .replaceAll(RegExp(r'[^\p{L}\p{N}\s&]+', unicode: true), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static String _escapeLucene(String value) =>
      value.replaceAll('"', '\\"').trim();
}
