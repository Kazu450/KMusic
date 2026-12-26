import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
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
    this.trackCount,
    this.releaseDate,
    this.collectionViewUrl,
    this.animatedArtworkPath,
    this.animatedArtworkStreamUrl,
    this.animatedArtworkChecked = false,
    this.animatedArtworkVersion = 0,
    this.animatedArtworkQuality = StorageService.defaultAnimatedArtworkQuality,
    this.animatedArtworkTall = false,
    this.animatedArtworkDisabled = false,
  });

  final String releaseType;
  final int releaseTypeScanVersion;
  final String? genre;
  final int? trackCount;
  final DateTime? releaseDate;
  final String source;
  final DateTime scannedAt;
  final String? collectionViewUrl;
  final String? animatedArtworkPath;
  final String? animatedArtworkStreamUrl;
  final bool animatedArtworkChecked;
  final int animatedArtworkVersion;
  final int animatedArtworkQuality;
  final bool animatedArtworkTall;
  final bool animatedArtworkDisabled;

  AlbumScanResult copyWith({
    String? releaseType,
    int? releaseTypeScanVersion,
    String? genre,
    int? trackCount,
    DateTime? releaseDate,
    String? source,
    DateTime? scannedAt,
    String? collectionViewUrl,
    String? animatedArtworkPath,
    bool clearAnimatedArtworkPath = false,
    String? animatedArtworkStreamUrl,
    bool clearAnimatedArtworkStreamUrl = false,
    bool? animatedArtworkChecked,
    int? animatedArtworkVersion,
    int? animatedArtworkQuality,
    bool? animatedArtworkTall,
    bool? animatedArtworkDisabled,
  }) {
    return AlbumScanResult(
      releaseType: releaseType ?? this.releaseType,
      releaseTypeScanVersion:
          releaseTypeScanVersion ?? this.releaseTypeScanVersion,
      genre: genre ?? this.genre,
      trackCount: trackCount ?? this.trackCount,
      releaseDate: releaseDate ?? this.releaseDate,
      source: source ?? this.source,
      scannedAt: scannedAt ?? this.scannedAt,
      collectionViewUrl: collectionViewUrl ?? this.collectionViewUrl,
      animatedArtworkPath: clearAnimatedArtworkPath
          ? null
          : (animatedArtworkPath ?? this.animatedArtworkPath),
      animatedArtworkStreamUrl: clearAnimatedArtworkStreamUrl
          ? null
          : (animatedArtworkStreamUrl ?? this.animatedArtworkStreamUrl),
      animatedArtworkChecked:
          animatedArtworkChecked ?? this.animatedArtworkChecked,
      animatedArtworkVersion:
          animatedArtworkVersion ?? this.animatedArtworkVersion,
      animatedArtworkQuality:
          animatedArtworkQuality ?? this.animatedArtworkQuality,
      animatedArtworkTall: animatedArtworkTall ?? this.animatedArtworkTall,
      animatedArtworkDisabled:
          animatedArtworkDisabled ?? this.animatedArtworkDisabled,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'releaseType': releaseType,
      'releaseTypeScanVersion': releaseTypeScanVersion,
      'genre': genre,
      'trackCount': trackCount,
      'releaseDate': releaseDate?.toIso8601String(),
      'source': source,
      'scannedAt': scannedAt.toIso8601String(),
      'collectionViewUrl': collectionViewUrl,
      'animatedArtworkPath': animatedArtworkPath,
      'animatedArtworkStreamUrl': animatedArtworkStreamUrl,
      'animatedArtworkChecked': animatedArtworkChecked,
      'animatedArtworkVersion': animatedArtworkVersion,
      'animatedArtworkQuality': animatedArtworkQuality,
      'animatedArtworkTall': animatedArtworkTall,
      'animatedArtworkDisabled': animatedArtworkDisabled,
    };
  }

  factory AlbumScanResult.fromJson(Map<String, dynamic> json) {
    return AlbumScanResult(
      releaseType: json['releaseType'] as String? ?? 'Album',
      releaseTypeScanVersion: json['releaseTypeScanVersion'] as int? ?? 0,
      genre: json['genre'] as String?,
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
      animatedArtworkChecked: json['animatedArtworkChecked'] as bool? ?? false,
      animatedArtworkVersion: json['animatedArtworkVersion'] as int? ?? 0,
      animatedArtworkQuality:
          json['animatedArtworkQuality'] as int? ??
          StorageService.defaultAnimatedArtworkQuality,
      animatedArtworkTall: json['animatedArtworkTall'] as bool? ?? false,
      animatedArtworkDisabled:
          json['animatedArtworkDisabled'] as bool? ?? false,
    );
  }
}

class ArtistGenreResult {
  const ArtistGenreResult({
    required this.genres,
    required this.source,
    required this.scannedAt,
    this.imagePath,
    this.imageSource,
  });

  final List<String> genres;
  final String source;
  final DateTime scannedAt;
  final String? imagePath;
  final String? imageSource;

  Map<String, dynamic> toJson() {
    return {
      'genres': genres,
      'source': source,
      'scannedAt': scannedAt.toIso8601String(),
      'imagePath': imagePath,
      'imageSource': imageSource,
    };
  }

  factory ArtistGenreResult.fromJson(Map<String, dynamic> json) {
    final raw = json['genres'] as List<dynamic>? ?? const [];
    return ArtistGenreResult(
      genres: raw.map((e) => e.toString()).where((e) => e.isNotEmpty).toList(),
      source: json['source'] as String? ?? 'cache',
      scannedAt:
          DateTime.tryParse(json['scannedAt'] as String? ?? '') ??
          DateTime.now(),
      imagePath: json['imagePath'] as String?,
      imageSource: json['imageSource'] as String?,
    );
  }
}

/// Automatically detects release type (`Single`, `EP`, or `Album`) and genre
/// for albums and artists using iTunes Search API + MusicBrainz Release-Group
/// fallback with persistent disk caching.
class CatalogScanService {
  CatalogScanService(this._storage, {http.Client? client})
    : _client = client ?? http.Client();

  final StorageService _storage;
  final http.Client _client;

  final Map<String, AlbumScanResult> _albumCache = {};
  final Map<String, ArtistGenreResult> _artistCache = {};
  bool _cacheLoaded = false;

  static const int currentReleaseTypeScanVersion = 1;
  static const int currentAnimatedArtworkVersion = 7;

  static final RegExp _deluxeEditionPattern = RegExp(
    r'\b(?:deluxe|super[\s-]+deluxe|expanded|special[\s-]+edition|collector(?:\x27s)?[\s-]+edition|complete[\s-]+edition|platinum[\s-]+edition|anniversary[\s-]+edition|bonus[\s-]+track(?:s)?)\b',
    caseSensitive: false,
  );

  static final List<RegExp> _variantPatterns = [
    RegExp(r"taylor(?:'|\u2019)?s\s+version", caseSensitive: false),
    RegExp(r'\blive\b', caseSensitive: false),
    RegExp(r'\bacoustic\b', caseSensitive: false),
    RegExp(r'\binstrumental\b', caseSensitive: false),
    RegExp(r'\bkaraoke\b', caseSensitive: false),
    RegExp(r'\bremix(?:es|ed)?\b', caseSensitive: false),
    RegExp(r'\bsoundtrack\b|\bost\b', caseSensitive: false),
  ];

  /// Returns `true` when one title/URL denotes a distinct recording variant
  /// (e.g. Taylor's Version, Live, Acoustic, Instrumental, Remix) and the
  /// other does not.
  static bool hasVariantMismatch(String a, String b) {
    final normA = a.replaceAll('-', ' ').replaceAll('_', ' ');
    final normB = b.replaceAll('-', ' ').replaceAll('_', ' ');
    for (final pattern in _variantPatterns) {
      if (pattern.hasMatch(normA) != pattern.hasMatch(normB)) {
        return true;
      }
    }
    return false;
  }

  /// Strict artist matching: compares normalized full names and split collab
  /// tokens so two different artists sharing an album name never collide.
  static bool artistsMatchStrict(String candidateArtist, String targetArtist) {
    final normTarget = _normalizeTitle(targetArtist);
    if (normTarget.isEmpty || normTarget == 'unknown artist') return true;
    final normCandidate = _normalizeTitle(candidateArtist);
    if (normCandidate.isEmpty) return false;
    if (normCandidate == normTarget) return true;
    if (normCandidate == 'various artists' && normTarget == 'various artists') {
      return true;
    }
    final targetTokens = allArtistSearchCandidates(
      targetArtist,
    ).map(_normalizeTitle).where((t) => t.isNotEmpty).toSet();
    final candidateTokens = allArtistSearchCandidates(
      candidateArtist,
    ).map(_normalizeTitle).where((t) => t.isNotEmpty).toSet();
    if (targetTokens.intersection(candidateTokens).isNotEmpty) {
      return true;
    }
    return false;
  }

  /// Returns `true` when an album title or URL slug identifies a Deluxe /
  /// Expanded / Special / Anniversary / Bonus-track edition.
  static bool isDeluxeEdition(String value) {
    final normalized = value.replaceAll('-', ' ').replaceAll('_', ' ');
    return _deluxeEditionPattern.hasMatch(normalized);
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
    bool tall = false,
  }) {
    if (cached == null) return true;
    if (cached.animatedArtworkDisabled) return false;
    if (!cached.animatedArtworkChecked) return true;
    if (cached.animatedArtworkQuality != quality) return true;
    if (cached.animatedArtworkTall != tall) return true;
    if (cached.animatedArtworkVersion < currentAnimatedArtworkVersion) {
      return true;
    }
    final localPath = cached.animatedArtworkPath;
    if (localPath != null && localPath.isNotEmpty) {
      final f = File(localPath);
      if (!f.existsSync()) return true;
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
              result.animatedArtworkVersion > currentAnimatedArtworkVersion &&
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
    _cacheLoaded = true;
  }

  Future<void> _saveCache() async {
    await _storage.saveCatalogScanCache({
      'albums': _albumCache.map((k, v) => MapEntry(k, v.toJson())),
      'artists': _artistCache.map((k, v) => MapEntry(k, v.toJson())),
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
    final direct = getCachedAlbum(album, artist);
    if (direct != null && direct.animatedArtworkDisabled) {
      return direct;
    }
    final quality = _storage.loadAnimatedArtworkQuality();
    final tall = _storage.loadTallArtwork();
    if (direct != null &&
        direct.animatedArtworkQuality == quality &&
        direct.animatedArtworkTall == tall &&
        direct.animatedArtworkVersion >= currentAnimatedArtworkVersion &&
        ((direct.animatedArtworkPath != null &&
                direct.animatedArtworkPath!.isNotEmpty) ||
            (direct.animatedArtworkStreamUrl != null &&
                direct.animatedArtworkStreamUrl!.isNotEmpty))) {
      return direct;
    }

    final normAlbum = normalizeKey(album);
    if (normAlbum.isEmpty || normAlbum == 'unknown album') return direct;
    final prefix = '$normAlbum::';
    final artistSet = <String>{
      ...allArtistSearchCandidates(artist).map(normalizeKey),
      for (final candidate in candidateArtists)
        ...allArtistSearchCandidates(candidate).map(normalizeKey),
    }..removeWhere((e) => e.isEmpty || e == 'unknown artist');

    for (final entry in _albumCache.entries) {
      if (!entry.key.startsWith(prefix)) continue;
      final res = entry.value;
      if (res.animatedArtworkQuality != quality) continue;
      if (res.animatedArtworkTall != tall) continue;
      if (res.animatedArtworkVersion < currentAnimatedArtworkVersion) continue;
      final hasMotion =
          (res.animatedArtworkPath != null &&
              res.animatedArtworkPath!.isNotEmpty) ||
          (res.animatedArtworkStreamUrl != null &&
              res.animatedArtworkStreamUrl!.isNotEmpty);
      if (!hasMotion) continue;
      final cachedArtist = entry.key.substring(prefix.length);
      final cachedTokens = allArtistSearchCandidates(
        cachedArtist,
      ).map(normalizeKey).where((e) => e.isNotEmpty).toSet();
      if (cachedTokens.intersection(artistSet).isNotEmpty) {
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
      sampleTrackTitle: sampleTrackTitle,
    );
    var result = itunes.result;
    var checkedReleaseType = false;

    // 2. Cross-check / Fallback: MusicBrainz Release-Group API.
    // iTunes frequently returns a reissue, remaster, or digital licensing date
    // instead of the original release date. MusicBrainz `first-release-date`
    // reflects the true original release date of the album.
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
          final mb = parseMusicBrainzReleaseGroupResponse(
            res.body,
            album: cleanAlbum,
            artist: queryArtist,
          );
          checkedReleaseType = true;
          if (result == null) {
            result = mb;
          } else if (mb != null) {
            if (specialReleaseTypes.containsValue(mb.releaseType)) {
              result = result.copyWith(releaseType: mb.releaseType);
            }
            final mbDate = mb.releaseDate;
            final itDate = result.releaseDate;
            if (mbDate != null && (itDate == null || mbDate.isBefore(itDate))) {
              result = result.copyWith(releaseDate: mbDate);
            }
          }
        }
      }
    } catch (_) {
      // Leave iTunes result or null if offline / unreachable.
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
        releaseDate: result.releaseDate ?? prev?.releaseDate,
        collectionViewUrl: result.collectionViewUrl ?? prev?.collectionViewUrl,
        animatedArtworkPath: prev?.animatedArtworkPath,
        animatedArtworkStreamUrl: prev?.animatedArtworkStreamUrl,
        animatedArtworkChecked: prev?.animatedArtworkChecked ?? false,
        animatedArtworkVersion: prev?.animatedArtworkVersion ?? 0,
        animatedArtworkQuality: prev?.animatedArtworkQuality,
      );
      _albumCache[key] = merged;
      await _saveCache();
      return merged;
    }
    return null;
  }

  static String? _appleCollectionId(String url) {
    final m = RegExp(r'/(\d{5,})(?:[/?#]|$)').firstMatch(url);
    return m?.group(1);
  }

  Future<
    ({AlbumScanResult? result, List<String> collectionUrls, bool contacted})
  >
  _lookupItunesCatalog({
    required String cleanAlbum,
    required String queryArtist,
    required String cleanArtist,
    String? sampleTrackTitle,
    int? releaseYear,
    String? releaseType,
    int? trackCount,
  }) async {
    final artistCandidates = allArtistSearchCandidates(
      queryArtist.isNotEmpty ? queryArtist : cleanArtist,
    );
    if (artistCandidates.isEmpty) {
      artistCandidates.add('');
    }
    final strippedAlbum = _stripEditionMarkers(cleanAlbum);
    final albumTerms = <String>[
      cleanAlbum,
      if (strippedAlbum.isNotEmpty &&
          strippedAlbum != cleanAlbum.trim().toLowerCase())
        strippedAlbum,
    ];

    var contacted = false;
    AlbumScanResult? bestResult;
    final urlList = <String>[];
    final seenIds = <String>{};

    void addUrl(String? url) {
      if (url == null || url.trim().isEmpty) return;
      final trimmed = url.trim();
      final idKey = _appleCollectionId(trimmed) ?? trimmed.toLowerCase();
      if (seenIds.add(idKey)) {
        urlList.add(trimmed);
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
            final candidateUrls = parseItunesAlbumCollectionUrls(
              res.body,
              album: cleanAlbum,
              artist: artistTerm,
              releaseYear: releaseYear,
              releaseType: releaseType,
              trackCount: trackCount,
            );
            for (final u in candidateUrls) {
              addUrl(u);
            }
            bestResult ??= parseItunesAlbumResponse(
              res.body,
              album: cleanAlbum,
              artist: artistTerm,
            );
          }
        } catch (_) {}
      }
      if (bestResult != null && urlList.length >= 3) break;
    }

    final trackTitle = sampleTrackTitle?.trim() ?? '';
    if (trackTitle.isNotEmpty && (bestResult == null || urlList.isEmpty)) {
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
            final hit = parseItunesSongResponse(
              res.body,
              trackTitle: trackTitle,
              artist: artistTerm,
              album: cleanAlbum,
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

    if (bestResult != null && urlList.isEmpty) {
      addUrl(bestResult.collectionViewUrl);
    }

    return (result: bestResult, collectionUrls: urlList, contacted: contacted);
  }

  Future<void> clearAlbumAnimatedArtwork(String album, String artist) async {
    await loadCache();
    final key = albumKey(album, artist);
    final existing = _albumCache[key];
    final oldPath = existing?.animatedArtworkPath;
    if (oldPath != null && oldPath.isNotEmpty) {
      try {
        final f = File(oldPath);
        if (await f.exists()) {
          await f.delete();
        }
        final baseNoExt = p.withoutExtension(oldPath);
        for (final siblingExt in const ['.mp4', '.m3u8']) {
          final sibling = File('$baseNoExt$siblingExt');
          if (sibling.path != oldPath && await sibling.exists()) {
            await sibling.delete();
          }
        }
      } catch (_) {}
    }
    // Remove all cached square/tall quality bundles for this album on disk
    // so switching layouts or quality cannot revive removed artwork.
    try {
      final dir = await _storage.canvasCacheDir;
      final prefix = 'am_${_hashKey(key)}_';
      if (await dir.exists()) {
        await for (final entity in dir.list()) {
          if (entity is File && p.basename(entity.path).startsWith(prefix)) {
            try {
              await entity.delete();
            } catch (_) {}
          }
        }
      }
    } catch (_) {}

    final base =
        existing ??
        AlbumScanResult(
          releaseType: 'Album',
          source: 'user',
          scannedAt: DateTime.now(),
        );
    _albumCache[key] = base.copyWith(
      clearAnimatedArtworkPath: true,
      clearAnimatedArtworkStreamUrl: true,
      animatedArtworkChecked: true,
      animatedArtworkDisabled: true,
      animatedArtworkVersion: currentAnimatedArtworkVersion,
      animatedArtworkQuality: _storage.loadAnimatedArtworkQuality(),
      animatedArtworkTall: _storage.loadTallArtwork(),
    );
    await _saveCache();
  }

  /// Scans public Apple Music album pages for 1:1 square animated artwork
  /// (`.m3u8` + offline byte-ranged `.mp4` HLS bundle), caching locally.
  Future<String?> scanAppleMusicAnimatedArtwork({
    required String album,
    required String artist,
    String? sampleTrackTitle,
    int? releaseYear,
    String? releaseType,
    int? trackCount,
    bool forceRefresh = false,
    bool allowDisabled = false,
  }) async {
    await loadCache();

    final cleanAlbum = album.trim();
    final cleanArtist = artist.trim();
    if (cleanAlbum.isEmpty || cleanAlbum.toLowerCase() == 'unknown album') {
      return null;
    }

    final key = albumKey(cleanAlbum, cleanArtist);
    final quality = _storage.loadAnimatedArtworkQuality();
    final preferTall = _storage.loadTallArtwork();
    final cached = _albumCache[key];
    if (cached != null && cached.animatedArtworkDisabled && !allowDisabled) {
      return null;
    }
    final existingPath = cached?.animatedArtworkPath;
    final hasValidLocal =
        existingPath != null &&
        existingPath.isNotEmpty &&
        File(existingPath).existsSync() &&
        !needsAnimatedArtworkRefresh(
          cached,
          quality: quality,
          tall: preferTall,
        );

    if (!forceRefresh) {
      if (hasValidLocal) return existingPath;
      if (cached != null &&
          cached.animatedArtworkChecked &&
          cached.animatedArtworkQuality == quality &&
          cached.animatedArtworkTall == preferTall &&
          cached.animatedArtworkVersion >= currentAnimatedArtworkVersion) {
        return cached.animatedArtworkStreamUrl;
      }
    }

    // Fast path: if the user previously downloaded this exact (quality, tall)
    // bundle on disk, reuse it immediately when toggling Square <-> Tall.
    if (cached != null &&
        cached.animatedArtworkVersion >= currentAnimatedArtworkVersion) {
      final dir = await _storage.canvasCacheDir;
      final suffix = preferTall ? '_tall' : '';
      final stem = 'am_${_hashKey(key)}_$quality$suffix';
      final localM3u8 = File(p.join(dir.path, '$stem.m3u8'));
      final localMp4 = File(p.join(dir.path, '$stem.mp4'));
      if (localM3u8.existsSync() && localMp4.existsSync()) {
        _albumCache[key] = cached.copyWith(
          animatedArtworkPath: localM3u8.path,
          animatedArtworkChecked: true,
          animatedArtworkDisabled: false,
          animatedArtworkVersion: currentAnimatedArtworkVersion,
          animatedArtworkQuality: quality,
          animatedArtworkTall: preferTall,
        );
        await _saveCache();
        return localM3u8.path;
      }
    }

    final itunes = await _lookupItunesCatalog(
      cleanAlbum: cleanAlbum,
      queryArtist: cleanArtist,
      cleanArtist: cleanArtist,
      sampleTrackTitle: sampleTrackTitle,
      releaseYear: releaseYear,
      releaseType: releaseType,
      trackCount: trackCount,
    );
    final cachedUrl =
        (cached != null &&
            cached.animatedArtworkVersion >= currentAnimatedArtworkVersion)
        ? cached.collectionViewUrl
        : null;
    final candidateUrls = <String>{
      if (cachedUrl != null && cachedUrl.isNotEmpty) cachedUrl,
      ...itunes.collectionUrls,
    };
    String? savedMotionPath;
    String? streamVariantUrl;
    String? matchedCollectionUrl = cached?.collectionViewUrl;
    var pageFetched = false;

    for (final pageUrl in candidateUrls.take(5)) {
      try {
        final pageUri = Uri.tryParse(pageUrl);
        if (pageUri == null || !pageUri.hasScheme) continue;
        final pageRes = await _client
            .get(pageUri, headers: const {'User-Agent': _browserAgent})
            .timeout(const Duration(seconds: 10));
        if (pageRes.statusCode != 200) continue;
        pageFetched = true;

        final masterUrls = extractAppleMusicMotionPlaylistUrls(
          pageRes.body,
          preferTall: preferTall,
        );
        if (masterUrls.isEmpty) continue;

        String? fallbackStreamUrl;
        String? fallbackVariantBody;
        Uri? fallbackVariantUri;
        String? fallbackPageUrl;

        for (final masterUrl in masterUrls.take(6)) {
          final masterUri = Uri.tryParse(masterUrl);
          if (masterUri == null) continue;
          final masterRes = await _client
              .get(masterUri, headers: const {'User-Agent': _browserAgent})
              .timeout(_timeout);
          if (masterRes.statusCode != 200) continue;

          final rankedVariants = rankMotionVariantEntries(
            masterRes.body,
            baseUri: masterUri,
            quality: quality,
            preferTall: preferTall,
          );
          for (final entry in rankedVariants.take(4)) {
            final variantUri = Uri.tryParse(entry.url);
            if (variantUri == null) continue;

            final variantRes = await _client
                .get(variantUri, headers: const {'User-Agent': _browserAgent})
                .timeout(_timeout);
            if (variantRes.statusCode != 200) continue;
            if (RegExp(
              r'#EXT-X-KEY:METHOD=(?!NONE)',
              caseSensitive: false,
            ).hasMatch(variantRes.body)) {
              continue;
            }

            // When tall cover is requested, keep checking remaining master
            // playlists until we find a genuine portrait (3:4) stream, saving
            // the first valid square stream only as a fallback.
            if (preferTall && !entry.isPortrait) {
              fallbackStreamUrl ??= entry.url;
              fallbackVariantBody ??= variantRes.body;
              fallbackVariantUri ??= variantUri;
              fallbackPageUrl ??= pageUrl;
              break;
            }

            streamVariantUrl = entry.url;
            matchedCollectionUrl = pageUrl;

            final mp4Uri = extractMp4AssetFromVariantM3u8(
              variantRes.body,
              variantUri,
            );
            if (mp4Uri != null) {
              final downloaded = await _downloadAnimatedMotionBundle(
                mp4Uri,
                variantRes.body,
                cleanAlbum,
                cleanArtist,
                quality,
                preferTall: preferTall,
              );
              if (downloaded != null) {
                savedMotionPath = downloaded;
              }
            }
            break;
          }
          if (streamVariantUrl != null) break;
        }
        if (streamVariantUrl == null &&
            fallbackStreamUrl != null &&
            fallbackVariantBody != null &&
            fallbackVariantUri != null) {
          streamVariantUrl = fallbackStreamUrl;
          matchedCollectionUrl = fallbackPageUrl;
          final mp4Uri = extractMp4AssetFromVariantM3u8(
            fallbackVariantBody,
            fallbackVariantUri,
          );
          if (mp4Uri != null) {
            final downloaded = await _downloadAnimatedMotionBundle(
              mp4Uri,
              fallbackVariantBody,
              cleanAlbum,
              cleanArtist,
              quality,
              preferTall: preferTall,
            );
            if (downloaded != null) {
              savedMotionPath = downloaded;
            }
          }
        }
        if (streamVariantUrl != null) break;
      } catch (_) {
        // Continue checking other editions if one page fails or times out.
      }
    }

    final checkedSuccessfully =
        pageFetched || (itunes.contacted && candidateUrls.isEmpty);
    if (_storage.loadAnimatedArtworkQuality() != quality ||
        _storage.loadTallArtwork() != preferTall) {
      return null;
    }
    final resolvedMotion = savedMotionPath ?? streamVariantUrl;
    final base =
        _albumCache[key] ??
        cached ??
        itunes.result ??
        AlbumScanResult(
          releaseType: 'Album',
          source: 'apple_music',
          scannedAt: DateTime.now(),
        );
    _albumCache[key] = base.copyWith(
      collectionViewUrl: matchedCollectionUrl ?? base.collectionViewUrl,
      animatedArtworkPath: savedMotionPath,
      clearAnimatedArtworkPath: savedMotionPath == null,
      animatedArtworkStreamUrl: streamVariantUrl,
      clearAnimatedArtworkStreamUrl: streamVariantUrl == null,
      animatedArtworkChecked: checkedSuccessfully,
      animatedArtworkDisabled: false,
      animatedArtworkVersion: checkedSuccessfully
          ? currentAnimatedArtworkVersion
          : base.animatedArtworkVersion,
      animatedArtworkQuality: quality,
      animatedArtworkTall: preferTall,
    );
    await _saveCache();
    return resolvedMotion;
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
    bool preferTall = false,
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
      final suffix = preferTall ? '_tall' : '';
      final stem = 'am_${_hashKey(albumKey(album, artist))}_$quality$suffix';
      final mp4Name = '$stem.mp4';
      final mp4File = File(p.join(dir.path, mp4Name));
      await mp4File.writeAsBytes(bytes, flush: true);

      final rewrittenM3u8 = rewriteVariantM3u8ForLocalFile(
        variantM3u8,
        mp4Name,
      );
      final m3u8File = File(p.join(dir.path, '$stem.m3u8'));
      await m3u8File.writeAsString(rewrittenM3u8, flush: true);

      // Keep only one cached video bundle per album (remove older quality /
      // opposite orientation duplicates for this album).
      final albumPrefix = 'am_${_hashKey(albumKey(album, artist))}_';
      try {
        await for (final entity in dir.list()) {
          if (entity is File) {
            final name = p.basename(entity.path);
            if (name.startsWith(albumPrefix) &&
                name != mp4Name &&
                name != '$stem.m3u8') {
              try {
                await entity.delete();
              } catch (_) {}
            }
          }
        }
      } catch (_) {}

      return m3u8File.path;
    } catch (_) {
      return null;
    }
  }

  /// Removes cached `am_*` video bundles that do not match the currently
  /// active [quality] and [tall] layout so switching layouts/quality does not
  /// accumulate hundreds of megabytes of duplicate videos.
  Future<int> pruneUnusedAnimatedArtworkBundles({
    required int quality,
    required bool tall,
  }) async {
    var freedBytes = 0;
    try {
      final dir = await _storage.canvasCacheDir;
      if (!await dir.exists()) return 0;
      final expectedSuffix = '_$quality${tall ? '_tall' : ''}';
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        if (!name.startsWith('am_')) continue;
        final stem = p.withoutExtension(name);
        if (stem.endsWith(expectedSuffix)) continue;
        try {
          freedBytes += await entity.length();
          await entity.delete();
        } catch (_) {}
      }
    } catch (_) {}
    return freedBytes;
  }

  /// Deletes all downloaded animated artwork videos (`am_*`) while preserving
  /// custom user-picked canvases and per-album `animatedArtworkDisabled` flags.
  Future<int> clearAllAnimatedArtworkCache() async {
    await loadCache();
    var freedBytes = 0;
    try {
      final dir = await _storage.canvasCacheDir;
      if (await dir.exists()) {
        await for (final entity in dir.list()) {
          if (entity is! File) continue;
          final name = p.basename(entity.path);
          if (!name.startsWith('am_')) continue;
          try {
            freedBytes += await entity.length();
            await entity.delete();
          } catch (_) {}
        }
      }
    } catch (_) {}

    var changed = false;
    for (final entry in _albumCache.entries.toList()) {
      final value = entry.value;
      if (value.animatedArtworkPath != null ||
          value.animatedArtworkStreamUrl != null ||
          (!value.animatedArtworkDisabled && value.animatedArtworkChecked)) {
        _albumCache[entry.key] = value.copyWith(
          clearAnimatedArtworkPath: true,
          clearAnimatedArtworkStreamUrl: true,
          animatedArtworkChecked: value.animatedArtworkDisabled,
        );
        changed = true;
      }
    }
    if (changed) {
      await _saveCache();
    }
    return freedBytes;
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
    if (!forceRefresh && _artistCache.containsKey(key)) {
      return _artistCache[key];
    }

    ArtistGenreResult? result;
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
        result = parseItunesArtistResponse(res.body, artist: cleanArtist);
      }
    } catch (_) {
      // Ignore transient network errors.
    }

    if (result != null && result.genres.isNotEmpty) {
      _artistCache[key] = result;
      await _saveCache();
    }
    return result;
  }

  /// Auto-searches artist profile portraits (Apple Music, Deezer, TheAudioDB)
  /// plus artist genres, caching the downloaded square portrait locally.
  Future<ArtistGenreResult?> scanArtistProfile({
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
    final hasValidExistingImage =
        existing?.imagePath != null &&
        existing!.imagePath!.isNotEmpty &&
        File(existing.imagePath!).existsSync();
    if (!forceRefresh && existing != null && hasValidExistingImage) {
      return existing;
    }

    List<String> genres = existing?.genres ?? const [];
    String genreSource = existing?.source ?? 'none';
    String? appleLinkUrl;

    // 1. Fetch genres & Apple Music artist page URL via iTunes Search API.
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
        final match = parseItunesArtistMatch(res.body, artist: cleanArtist);
        if (match.genres.isNotEmpty) {
          genres = match.genres;
          genreSource = 'itunes';
        }
        appleLinkUrl = match.artistLinkUrl;
      }
    } catch (_) {}

    String? savedImagePath = hasValidExistingImage ? existing.imagePath : null;
    String? savedImageSource = hasValidExistingImage
        ? existing.imageSource
        : null;

    if (forceRefresh || savedImagePath == null) {
      final candidates = <({String url, String source})>[];

      // Source A (Primary): Apple Music official artist portrait (via artistLinkUrl og:image)
      if (appleLinkUrl != null && appleLinkUrl.isNotEmpty) {
        try {
          final uri = Uri.tryParse(appleLinkUrl);
          if (uri != null && uri.hasScheme) {
            final res = await _client
                .get(uri, headers: const {'User-Agent': _browserAgent})
                .timeout(_timeout);
            if (res.statusCode == 200) {
              final ogImage = extractAppleMusicArtistImage(res.body);
              if (ogImage != null) {
                candidates.add((url: ogImage, source: 'apple_music'));
              }
            }
          }
        } catch (_) {}
      }

      // Source B (Fallback): Deezer public artist search (returns 1000x1000 picture_xl)
      if (candidates.isEmpty) {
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
              res.body,
              artist: cleanArtist,
            );
            if (deezerUrl != null) {
              candidates.add((url: deezerUrl, source: 'deezer'));
            }
          }
        } catch (_) {}
      }

      // Source C (Fallback): TheAudioDB public artist photo fallback
      if (candidates.isEmpty) {
        try {
          final audioDbUri = Uri.https(
            'www.theaudiodb.com',
            '/api/v1/json/2/search.php',
            {'s': cleanArtist},
          );
          final res = await _client
              .get(audioDbUri, headers: const {'User-Agent': _userAgent})
              .timeout(_timeout);
          if (res.statusCode == 200) {
            final adbUrl = parseAudioDbArtistImageUrl(
              res.body,
              artist: cleanArtist,
            );
            if (adbUrl != null) {
              candidates.add((url: adbUrl, source: 'theaudiodb'));
            }
          }
        } catch (_) {}
      }

      for (final candidate in candidates) {
        final downloaded = await _downloadArtistPortrait(
          candidate.url,
          cleanArtist,
        );
        if (downloaded != null) {
          savedImagePath = downloaded;
          savedImageSource = candidate.source;
          break;
        }
      }

      // If Apple Music returned an og:image URL that failed to download,
      // try Deezer as a clean secondary fallback.
      if (savedImagePath == null &&
          candidates.any((c) => c.source == 'apple_music')) {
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
              res.body,
              artist: cleanArtist,
            );
            if (deezerUrl != null) {
              final downloaded = await _downloadArtistPortrait(
                deezerUrl,
                cleanArtist,
              );
              if (downloaded != null) {
                savedImagePath = downloaded;
                savedImageSource = 'deezer';
              }
            }
          }
        } catch (_) {}
      }
    }

    if (genres.isEmpty && savedImagePath == null) {
      return existing;
    }

    final merged = ArtistGenreResult(
      genres: genres,
      source: genreSource,
      scannedAt: DateTime.now(),
      imagePath: savedImagePath,
      imageSource: savedImageSource,
    );
    _artistCache[key] = merged;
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
      final dir = await _storage.artistCacheDir;
      final ext = imageUrl.toLowerCase().contains('.png') ? 'png' : 'jpg';
      final file = File(
        p.join(dir.path, '${_hashKey(artistKey(artist))}.$ext'),
      );
      await file.writeAsBytes(res.bodyBytes, flush: true);
      return file.path;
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

  /// Returns all matching Apple Music `collectionViewUrl`s for an album
  /// (ranked by match quality, preferring explicit/deluxe/full editions that
  /// are most likely to include animated album artwork).
  static List<String> parseItunesAlbumCollectionUrls(
    String body, {
    required String album,
    required String artist,
    int? releaseYear,
    String? releaseType,
    int? trackCount,
  }) {
    final decoded = jsonDecode(body);
    if (decoded is! Map) return const [];
    final rawResults = decoded['results'];
    if (rawResults is! List || rawResults.isEmpty) return const [];

    final targetAlbum = _stripEditionMarkers(album);
    final targetArtist = _normalizeTitle(artist);
    final targetLower = album.trim().toLowerCase();
    final normReleaseType = releaseType?.trim().toLowerCase();
    final targetWantsSingle =
        normReleaseType == 'single' ||
        targetLower.endsWith(' - single') ||
        targetLower.contains('(single)') ||
        targetLower.contains('[single]');
    final targetWantsEp =
        normReleaseType == 'ep' ||
        targetLower.endsWith(' - ep') ||
        targetLower.contains('(ep)') ||
        targetLower.contains('[ep]');
    final targetWantsAlbum =
        normReleaseType == 'album' && !targetWantsSingle && !targetWantsEp;

    final targetIsDeluxe = isDeluxeEdition(album);
    final scored = <({String url, int score, int trackCount})>[];
    final seenIds = <String>{};

    for (final item in rawResults) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      final colName = map['collectionName'] as String? ?? '';
      final artName = map['artistName'] as String? ?? '';
      final url = (map['collectionViewUrl'] as String? ?? '').trim();
      if (colName.isEmpty || url.isEmpty) continue;

      // Strict artist matching: never grab another artist's album that happens
      // to share the same title.
      if (targetArtist.isNotEmpty &&
          targetArtist != 'unknown artist' &&
          !artistsMatchStrict(artName, artist)) {
        continue;
      }

      // Strict edition & variant matching: Deluxe vs non-Deluxe and recording
      // variants (Taylor's Version, Live, Acoustic, Instrumental, Remix).
      final colIsDeluxe = isDeluxeEdition(colName) || isDeluxeEdition(url);
      if (colIsDeluxe != targetIsDeluxe) continue;
      if (hasVariantMismatch(colName, album) ||
          hasVariantMismatch(url, album)) {
        continue;
      }

      final normCol = _stripEditionMarkers(colName);
      final normArt = _normalizeTitle(artName);
      final colLower = colName.trim().toLowerCase();
      final count = (map['trackCount'] as num?)?.toInt() ?? 0;
      final colReleaseType = classifyReleaseType(
        collectionName: colName,
        trackCount: count > 0 ? count : null,
      );
      final colIsSingle =
          colReleaseType == 'Single' ||
          colLower.endsWith(' - single') ||
          colLower.contains('(single)') ||
          colLower.contains('[single]');
      final colIsEp =
          colReleaseType == 'EP' ||
          colLower.endsWith(' - ep') ||
          colLower.contains('(ep)') ||
          colLower.contains('[ep]');

      // Strict release-type matching when the local album's type is known.
      if (targetWantsSingle && !colIsSingle) continue;
      if (targetWantsAlbum && colIsSingle) continue;
      if (targetWantsEp && colIsSingle) continue;

      // Release year check: reject releases from a completely different era
      // (3+ years apart, e.g., original 2014 vs 2023 re-recording).
      final colDate = DateTime.tryParse(map['releaseDate'] as String? ?? '');
      final colYear = colDate?.year;
      if (releaseYear != null &&
          releaseYear > 1900 &&
          colYear != null &&
          (colYear - releaseYear).abs() >= 3) {
        continue;
      }

      final explicitness = (map['collectionExplicitness'] as String? ?? '')
          .toLowerCase();

      var score = 0;
      if (normCol == targetAlbum) {
        score += 60;
      } else if (normCol.contains(targetAlbum) ||
          targetAlbum.contains(normCol)) {
        score += 30;
      } else {
        continue;
      }

      if (targetArtist.isNotEmpty) {
        if (normArt == targetArtist) {
          score += 40;
        } else {
          score += 24;
        }
      }

      if (releaseYear != null && colYear != null) {
        final diff = (colYear - releaseYear).abs();
        if (diff == 0) {
          score += 30;
        } else if (diff == 1) {
          score += 18;
        } else if (diff == 2) {
          score += 6;
        }
      }

      if (!targetWantsSingle && !targetWantsEp) {
        if (!colIsSingle && !colIsEp) {
          score += count >= 7 ? 15 : 8;
        }
      } else if (targetWantsEp && colIsEp) {
        score += 20;
      } else if (targetWantsSingle && colIsSingle) {
        score += 20;
      }

      if (trackCount != null && trackCount > 0 && count > 0) {
        final diff = (count - trackCount).abs();
        if (diff == 0) {
          score += 15;
        } else if (diff <= 2) {
          score += 8;
        }
      }

      // Strongly prefer matching Deluxe vs non-Deluxe edition so standard
      // albums don't inherit a Deluxe edition's URL or track count.
      if (colIsDeluxe == targetIsDeluxe) {
        score += 20;
      }

      // Prefer Explicit over Clean within the matching edition tier.
      if (explicitness == 'explicit') score += 3;

      if (score >= 60) {
        final idKey = _appleCollectionId(url) ?? url.toLowerCase();
        if (seenIds.add(idKey)) {
          scored.add((url: url, score: score, trackCount: count));
        }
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
  }) {
    final decoded = jsonDecode(body);
    if (decoded is! Map) return null;
    final rawResults = decoded['results'];
    if (rawResults is! List || rawResults.isEmpty) return null;

    final targetAlbum = _stripEditionMarkers(album);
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

      final normCol = _stripEditionMarkers(colName);
      final normArt = _normalizeTitle(artName);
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
        score += 30;
      } else {
        continue;
      }

      if (targetArtist.isNotEmpty) {
        if (normArt == targetArtist) {
          score += 40;
        } else if (normArt.contains(targetArtist) ||
            targetArtist.contains(normArt)) {
          score += 20;
        } else if (normArt != 'various artists') {
          score -= 20;
        }
      }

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

      if (score >= 40) {
        // Track exact-title matching editions by the same artist so we can
        // pick the original (earliest) release date rather than a later
        // Deluxe / Remastered reissue date.
        final artistMatches =
            targetArtist.isEmpty ||
            normArt == targetArtist ||
            normArt.contains(targetArtist) ||
            targetArtist.contains(normArt);
        if (normCol == targetAlbum && artistMatches) {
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
    final releaseType = classifyReleaseType(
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
      if (edType != releaseType) continue;
      final d = parseReleaseDate(ed['releaseDate']);
      if (d != null && (resolvedDate == null || d.isBefore(resolvedDate))) {
        resolvedDate = d;
      }
    }

    final bestUrl = (best['collectionViewUrl'] as String? ?? '').trim();
    final bestNameIsDeluxe =
        isDeluxeEdition(rawName) || isDeluxeEdition(bestUrl);
    final safeCollectionUrl =
        bestUrl.isNotEmpty && bestNameIsDeluxe == targetIsDeluxe
        ? bestUrl
        : null;

    return AlbumScanResult(
      releaseType: releaseType,
      genre: genre,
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
    required String album,
  }) {
    final decoded = jsonDecode(body);
    if (decoded is! Map) return null;
    final rawResults = decoded['results'];
    if (rawResults is! List || rawResults.isEmpty) return null;

    final targetTrack = _stripEditionMarkers(trackTitle);
    final targetAlbum = _stripEditionMarkers(album);
    final targetArtist = _normalizeTitle(artist);
    final targetIsDeluxe = isDeluxeEdition(album);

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
      final normCol = _stripEditionMarkers(colName);
      final normArt = _normalizeTitle(artName);
      final colIsDeluxe = isDeluxeEdition(colName) || isDeluxeEdition(colUrl);
      final colLower = colName.trim().toLowerCase();
      final colIsSingleOrEp =
          colLower.endsWith(' - single') ||
          colLower.contains('(single)') ||
          colLower.contains('[single]') ||
          colLower.endsWith(' - ep') ||
          colLower.contains('(ep)') ||
          colLower.contains('[ep]');
      final count = (map['trackCount'] as num?)?.toInt() ?? 0;

      var score = 0;
      if (normTrack == targetTrack) {
        score += 50;
      } else if (normTrack.contains(targetTrack) ||
          targetTrack.contains(normTrack)) {
        score += 25;
      } else {
        continue;
      }

      if (normCol.isNotEmpty &&
          (normCol == targetAlbum ||
              normCol.contains(targetAlbum) ||
              targetAlbum.contains(normCol))) {
        score += 20;
        if (!colIsSingleOrEp && count >= 7) {
          score += 12;
        }
        if (colIsDeluxe == targetIsDeluxe) {
          score += 15;
        }
      }
      if (targetArtist.isNotEmpty) {
        if (normArt == targetArtist) {
          score += 35;
        } else if (normArt.contains(targetArtist) ||
            targetArtist.contains(normArt)) {
          score += 15;
        }
      }

      if (score >= 50 &&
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
    final releaseType = classifyReleaseType(
      collectionName: colName,
      trackCount: trackCount,
    );

    final bestUrl = (best['collectionViewUrl'] as String? ?? '').trim();
    final bestIsDeluxe = isDeluxeEdition(colName) || isDeluxeEdition(bestUrl);
    final safeCollectionUrl =
        bestUrl.isNotEmpty && bestIsDeluxe == targetIsDeluxe ? bestUrl : null;

    return AlbumScanResult(
      releaseType: releaseType,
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

    final targetAlbum = _stripEditionMarkers(album);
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

      final normTitle = _stripEditionMarkers(title);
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
    final releaseType =
        specialReleaseTypes.entries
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

    final count = best['count'] as int?;
    return AlbumScanResult(
      releaseType: releaseType,
      genre: topGenre,
      trackCount: count,
      releaseDate: parseReleaseDate(best['first-release-date']),
      source: 'musicbrainz',
      scannedAt: DateTime.now(),
    );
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

  static ({List<String> genres, String? artistLinkUrl}) parseItunesArtistMatch(
    String body, {
    required String artist,
  }) {
    final decoded = jsonDecode(body);
    if (decoded is! Map) return (genres: const [], artistLinkUrl: null);
    final rawResults = decoded['results'];
    if (rawResults is! List || rawResults.isEmpty) {
      return (genres: const [], artistLinkUrl: null);
    }

    final target = _normalizeTitle(artist);
    String? linkUrl;
    for (final item in rawResults) {
      if (item is! Map) continue;
      final name = item['artistName'] as String? ?? '';
      if (_normalizeTitle(name) != target) continue;
      linkUrl ??= item['artistLinkUrl'] as String?;
      final cleaned = _cleanGenre(item['primaryGenreName'] as String?);
      if (cleaned != null) {
        return (
          genres: [cleaned],
          artistLinkUrl: item['artistLinkUrl'] as String? ?? linkUrl,
        );
      }
    }

    for (final item in rawResults) {
      if (item is! Map) continue;
      final name = _normalizeTitle(item['artistName'] as String? ?? '');
      if (name.contains(target) || target.contains(name)) {
        linkUrl ??= item['artistLinkUrl'] as String?;
        final cleaned = _cleanGenre(item['primaryGenreName'] as String?);
        if (cleaned != null) {
          return (
            genres: [cleaned],
            artistLinkUrl: item['artistLinkUrl'] as String? ?? linkUrl,
          );
        }
      }
    }
    return (genres: const [], artistLinkUrl: linkUrl);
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
    var bestScore = -1;

    for (final item in data) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      final name = _normalizeTitle(map['name'] as String? ?? '');
      if (name.isEmpty) continue;
      var score = 0;
      if (name == target) {
        score = 100;
      } else if (name.contains(target) || target.contains(name)) {
        score = 50;
      } else {
        continue;
      }
      if (score > bestScore) {
        bestScore = score;
        best = map;
      }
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

  static String? extractAppleMusicArtistImage(String html) {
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
      if (raw.contains('apple-music') || raw.contains('apple_music')) {
        continue;
      }
      if (raw.contains('mzstatic.com/image/thumb/')) {
        return raw.replaceAll(
          RegExp(r'/\d+x\d+[^/]*\.(jpg|jpeg|png|webp)$', caseSensitive: false),
          '/1000x1000cc.jpg',
        );
      }
      return raw;
    }
    return null;
  }

  static String? parseAudioDbArtistImageUrl(
    String body, {
    required String artist,
  }) {
    final decoded = jsonDecode(body);
    if (decoded is! Map) return null;
    final artists = decoded['artists'];
    if (artists is! List || artists.isEmpty) return null;

    final target = _normalizeTitle(artist);
    for (final item in artists) {
      if (item is! Map) continue;
      final name = _normalizeTitle(item['strArtist'] as String? ?? '');
      if (name != target && !name.contains(target) && !target.contains(name)) {
        continue;
      }
      for (final key in const ['strArtistThumb', 'strArtistFanart']) {
        final url = (item[key] as String? ?? '').trim();
        if (url.isNotEmpty && url.startsWith('http')) {
          return url;
        }
      }
    }
    return null;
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

  static List<String> extractAppleMusicMotionPlaylistUrls(
    String html, {
    bool preferTall = false,
  }) {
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
    final tall = <String>[];
    final other = <String>[];
    final tallUrlMarkers = const [
      '3x4',
      '3_4',
      'tall',
      'editorial',
      'portrait',
      '2x3',
    ];
    final squareUrlMarkers = const ['square', '1x1', 'svc', 'sq'];
    final tallKeyMarkers = const [
      'motiondetailtall',
      'motiontallvideo',
      'tallvideo',
      'editorialvideo',
      '3x4',
      'portrait',
    ];
    final squareKeyMarkers = const [
      'motiondetailsquare',
      'motionsquarevideo',
      'squarevideo',
      '1x1',
    ];

    int lastMarkerIndex(String text, List<String> markers) {
      var best = -1;
      for (final marker in markers) {
        final idx = text.lastIndexOf(marker);
        if (idx > best) best = idx;
      }
      return best;
    }

    for (final m in matches) {
      final url = m.group(0);
      if (url == null || url.isEmpty || !seen.add(url)) continue;
      final lower = url.toLowerCase();
      if (tallUrlMarkers.any(lower.contains)) {
        tall.add(url);
      } else if (squareUrlMarkers.any(lower.contains)) {
        square.add(url);
      } else {
        final ctxStart = m.start > 140 ? m.start - 140 : 0;
        final ctx = decoded.substring(ctxStart, m.start).toLowerCase();
        final tallIdx = lastMarkerIndex(ctx, tallKeyMarkers);
        final squareIdx = lastMarkerIndex(ctx, squareKeyMarkers);
        if (tallIdx > squareIdx) {
          tall.add(url);
        } else if (squareIdx > tallIdx) {
          square.add(url);
        } else {
          other.add(url);
        }
      }
    }
    if (preferTall) {
      return [...tall, ...other, ...square];
    }
    return [...square, ...other, ...tall];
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
  /// When [preferTall] is true, 3:4 portrait streams are preferred over 1:1.
  static List<String> rankMotionVariantUrls(
    String masterM3u8, {
    Uri? baseUri,
    int quality = StorageService.defaultAnimatedArtworkQuality,
    bool preferTall = false,
  }) {
    return rankMotionVariantEntries(
      masterM3u8,
      baseUri: baseUri,
      quality: quality,
      preferTall: preferTall,
    ).map((v) => v.url).toList();
  }

  static List<({String url, int w, int h, bool isPortrait})>
  rankMotionVariantEntries(
    String masterM3u8, {
    Uri? baseUri,
    int quality = StorageService.defaultAnimatedArtworkQuality,
    bool preferTall = false,
  }) {
    final lines = masterM3u8
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    final variants =
        <({String url, int w, int h, bool isPortrait, bool isAvc, int score})>[];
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
      final isTallPortrait = h > w && ratio >= 0.50 && ratio < 0.85;
      final isAcceptable =
          isExactSquare ||
          isNearSquare ||
          isTallPortrait ||
          (ratio >= 0.65 && h >= w);
      if (!isAcceptable) continue;

      final codecsMatch = RegExp(r'CODECS="([^"]*)"').firstMatch(header);
      final codecs = (codecsMatch?.group(1) ?? '').toLowerCase();
      final isAvc = codecs.contains('avc1') || codecs.isEmpty;

      // For tall 3:4 covers (e.g. 1080x1440), compare the shorter edge (width)
      // against the quality cap so 1080p tall covers aren't filtered out.
      final sizeDim = isTallPortrait ? w : (w >= h ? w : h);
      if (sizeDim > StorageService.defaultAnimatedArtworkQuality) continue;
      var score = 0;
      if (preferTall) {
        if (isTallPortrait) {
          score += 30000;
        } else if (isExactSquare) {
          score += 18000;
        } else if (isNearSquare) {
          score += 12000;
        } else {
          score += 5000;
        }
      } else {
        if (isExactSquare) {
          score += 30000;
        } else if (isNearSquare) {
          score += 18000;
        } else {
          score += 5000;
        }
      }
      if (isAvc) score += 1;
      score += sizeDim <= quality ? 50000 + 2 * sizeDim : -2 * (sizeDim - quality);

      final resolved = baseUri != null
          ? baseUri.resolve(urlLine).toString()
          : urlLine;
      if (seen.add(resolved)) {
        variants.add((
          url: resolved,
          w: w,
          h: h,
          isPortrait: isTallPortrait,
          isAvc: isAvc,
          score: score,
        ));
      }
    }

    variants.sort((a, b) => b.score.compareTo(a.score));
    return variants
        .map((v) => (url: v.url, w: v.w, h: v.h, isPortrait: v.isPortrait))
        .toList();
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

  static String _stripEditionMarkers(String value) {
    var s = value.trim().toLowerCase();
    s = s.replaceAll(RegExp(r'\s*-\s*(single|ep)$'), '');
    s = s.replaceAll(
      RegExp(
        r'\s*[\(\[]\s*(deluxe|remaster(?:ed)?|explicit|expanded|standard|anniversary|single|ep|bonus track[^)\]]*)[^)\]]*[\)\]]',
      ),
      '',
    );
    return _normalizeTitle(s);
  }

  static String _normalizeTitle(String value) {
    return value
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^\p{L}\p{N}\s&]+', unicode: true), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static String _escapeLucene(String value) =>
      value.replaceAll('"', '\\"').trim();
}
