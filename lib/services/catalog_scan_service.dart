import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'storage_service.dart';

class AlbumScanResult {
  const AlbumScanResult({
    required this.releaseType,
    required this.source,
    required this.scannedAt,
    this.genre,
    this.trackCount,
    this.releaseDate,
    this.collectionViewUrl,
    this.animatedArtworkPath,
    this.animatedArtworkStreamUrl,
    this.animatedArtworkChecked = false,
    this.animatedArtworkVersion = 0,
    this.animatedArtworkQuality = StorageService.defaultAnimatedArtworkQuality,
  });

  final String releaseType;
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

  AlbumScanResult copyWith({
    String? releaseType,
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
  }) {
    return AlbumScanResult(
      releaseType: releaseType ?? this.releaseType,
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
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'releaseType': releaseType,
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
    };
  }

  factory AlbumScanResult.fromJson(Map<String, dynamic> json) {
    return AlbumScanResult(
      releaseType: json['releaseType'] as String? ?? 'Album',
      genre: json['genre'] as String?,
      trackCount: json['trackCount'] as int?,
      releaseDate: json['releaseDate'] != null
          ? DateTime.tryParse(json['releaseDate'].toString())
          : null,
      source: json['source'] as String? ?? 'cache',
      scannedAt: DateTime.tryParse(json['scannedAt'] as String? ?? '') ??
          DateTime.now(),
      collectionViewUrl: json['collectionViewUrl'] as String?,
      animatedArtworkPath: json['animatedArtworkPath'] as String?,
      animatedArtworkStreamUrl: json['animatedArtworkStreamUrl'] as String?,
      animatedArtworkChecked: json['animatedArtworkChecked'] as bool? ?? false,
      animatedArtworkVersion: json['animatedArtworkVersion'] as int? ?? 0,
      animatedArtworkQuality: json['animatedArtworkQuality'] as int? ??
          StorageService.defaultAnimatedArtworkQuality,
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
      scannedAt: DateTime.tryParse(json['scannedAt'] as String? ?? '') ??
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

  static const int currentAnimatedArtworkVersion = 5;

  static final RegExp _deluxeEditionPattern = RegExp(
    r'\b(?:deluxe|super[\s-]+deluxe|expanded|special[\s-]+edition|collector(?:\x27s)?[\s-]+edition|complete[\s-]+edition|platinum[\s-]+edition|anniversary[\s-]+edition|bonus[\s-]+track(?:s)?)\b',
    caseSensitive: false,
  );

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
  }) {
    if (cached == null) return true;
    if (!cached.animatedArtworkChecked) return true;
    if (cached.animatedArtworkQuality != quality) return true;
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
          final wasSkipped = result.animatedArtworkVersion > currentAnimatedArtworkVersion &&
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
    final quality = _storage.loadAnimatedArtworkQuality();
    if (direct != null &&
        direct.animatedArtworkQuality == quality &&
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
    };

    for (final entry in _albumCache.entries) {
      if (!entry.key.startsWith(prefix)) continue;
      final res = entry.value;
      if (res.animatedArtworkQuality != quality) continue;
      if (res.animatedArtworkVersion < currentAnimatedArtworkVersion) continue;
      final hasMotion = (res.animatedArtworkPath != null &&
              res.animatedArtworkPath!.isNotEmpty) ||
          (res.animatedArtworkStreamUrl != null &&
              res.animatedArtworkStreamUrl!.isNotEmpty);
      if (!hasMotion) continue;
      final cachedArtist = entry.key.substring(prefix.length);
      if (artistSet.any((candidate) =>
          cachedArtist == candidate ||
          cachedArtist.contains(candidate) ||
          candidate.contains(cachedArtist))) {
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

    final queryArtist =
        cleanArtist.toLowerCase() == 'unknown artist' ? '' : cleanArtist;
    final itunes = await _lookupItunesCatalog(
      cleanAlbum: cleanAlbum,
      queryArtist: queryArtist,
      cleanArtist: cleanArtist,
      sampleTrackTitle: sampleTrackTitle,
    );
    var result = itunes.result;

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
          if (result == null) {
            result = mb;
          } else if (mb?.releaseDate != null) {
            final mbDate = mb!.releaseDate!;
            final itDate = result.releaseDate;
            if (itDate == null || mbDate.isBefore(itDate)) {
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
      ({
        AlbumScanResult? result,
        List<String> collectionUrls,
        bool contacted,
      })> _lookupItunesCatalog({
    required String cleanAlbum,
    required String queryArtist,
    required String cleanArtist,
    String? sampleTrackTitle,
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
          final term = [artistTerm, albumTerm]
              .where((s) => s.isNotEmpty)
              .join(' ');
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
          final term = [artistTerm, trackTitle]
              .where((s) => s.isNotEmpty)
              .join(' ');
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

    if (bestResult != null) {
      addUrl(bestResult.collectionViewUrl);
    }

    return (
      result: bestResult,
      collectionUrls: urlList,
      contacted: contacted,
    );
  }

  Future<void> clearAlbumAnimatedArtwork(String album, String artist) async {
    await loadCache();
    final key = albumKey(album, artist);
    final existing = _albumCache[key];
    if (existing == null) return;
    final oldPath = existing.animatedArtworkPath;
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
    _albumCache[key] = existing.copyWith(
      clearAnimatedArtworkPath: true,
      clearAnimatedArtworkStreamUrl: true,
      animatedArtworkChecked: true,
      animatedArtworkVersion: currentAnimatedArtworkVersion,
      animatedArtworkQuality: _storage.loadAnimatedArtworkQuality(),
    );
    await _saveCache();
  }

  /// Scans public Apple Music album pages for 1:1 square animated artwork
  /// (`.m3u8` + offline byte-ranged `.mp4` HLS bundle), caching locally.
  Future<String?> scanAppleMusicAnimatedArtwork({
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
    final quality = _storage.loadAnimatedArtworkQuality();
    final cached = _albumCache[key];
    final existingPath = cached?.animatedArtworkPath;
    final hasValidLocal = existingPath != null &&
        existingPath.isNotEmpty &&
        File(existingPath).existsSync() &&
        !needsAnimatedArtworkRefresh(cached, quality: quality);

    if (!forceRefresh) {
      if (hasValidLocal) return existingPath;
      if (cached != null &&
          cached.animatedArtworkChecked &&
          cached.animatedArtworkQuality == quality &&
          cached.animatedArtworkVersion >= currentAnimatedArtworkVersion) {
        return cached.animatedArtworkStreamUrl;
      }
    }

    final itunes = await _lookupItunesCatalog(
      cleanAlbum: cleanAlbum,
      queryArtist: cleanArtist,
      cleanArtist: cleanArtist,
      sampleTrackTitle: sampleTrackTitle,
    );
    final cachedUrl = cached?.collectionViewUrl;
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

        final masterUrls = extractAppleMusicMotionPlaylistUrls(pageRes.body);
        if (masterUrls.isEmpty) continue;

        for (final masterUrl in masterUrls.take(4)) {
          final masterUri = Uri.tryParse(masterUrl);
          if (masterUri == null) continue;
          final masterRes = await _client
              .get(masterUri, headers: const {'User-Agent': _browserAgent})
              .timeout(_timeout);
          if (masterRes.statusCode != 200) continue;

          final rankedVariants = rankMotionVariantUrls(
            masterRes.body,
            baseUri: masterUri,
            quality: quality,
          );
          for (final variantUrl in rankedVariants.take(4)) {
            final variantUri = Uri.tryParse(variantUrl);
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

            streamVariantUrl = variantUrl;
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
              );
              if (downloaded != null) {
                savedMotionPath = downloaded;
              }
            }
            break;
          }
          if (streamVariantUrl != null) break;
        }
        if (streamVariantUrl != null) break;
      } catch (_) {
        // Continue checking other editions if one page fails or times out.
      }
    }

    final checkedSuccessfully =
        pageFetched || (itunes.contacted && candidateUrls.isEmpty);
    if (_storage.loadAnimatedArtworkQuality() != quality) return null;
    final resolvedMotion = savedMotionPath ?? streamVariantUrl;
    final base = _albumCache[key] ??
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
      animatedArtworkVersion:
          checkedSuccessfully ? currentAnimatedArtworkVersion : base.animatedArtworkVersion,
      animatedArtworkQuality: quality,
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
    int quality,
  ) async {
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
      final stem = 'am_${_hashKey(albumKey(album, artist))}_$quality';
      final mp4Name = '$stem.mp4';
      final mp4File = File(p.join(dir.path, mp4Name));
      await mp4File.writeAsBytes(bytes, flush: true);

      final rewrittenM3u8 = rewriteVariantM3u8ForLocalFile(
        variantM3u8,
        mp4Name,
      );
      final m3u8File = File(p.join(dir.path, '$stem.m3u8'));
      await m3u8File.writeAsString(rewrittenM3u8, flush: true);
      return m3u8File.path;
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
    if (cleanArtist.isEmpty ||
        cleanArtist.toLowerCase() == 'unknown artist') {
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
    if (cleanArtist.isEmpty ||
        cleanArtist.toLowerCase() == 'unknown artist') {
      return null;
    }

    final key = artistKey(cleanArtist);
    final existing = _artistCache[key];
    final hasValidExistingImage = existing?.imagePath != null &&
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
    String? savedImageSource =
        hasValidExistingImage ? existing.imageSource : null;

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

  Future<String?> _downloadArtistPortrait(String imageUrl, String artist) async {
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
      final file = File(p.join(dir.path, '${_hashKey(artistKey(artist))}.$ext'));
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
  }) {
    final decoded = jsonDecode(body);
    if (decoded is! Map) return const [];
    final rawResults = decoded['results'];
    if (rawResults is! List || rawResults.isEmpty) return const [];

    final targetAlbum = _stripEditionMarkers(album);
    final targetArtist = _normalizeTitle(artist);
    final targetLower = album.trim().toLowerCase();
    final targetWantsSingle = targetLower.endsWith(' - single') ||
        targetLower.contains('(single)') ||
        targetLower.contains('[single]');
    final targetWantsEp = targetLower.endsWith(' - ep') ||
        targetLower.contains('(ep)') ||
        targetLower.contains('[ep]');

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

      // Strict edition matching: if the local album is NOT Deluxe, never pick
      // a Deluxe edition's animated artwork (and vice versa).
      final colIsDeluxe = isDeluxeEdition(colName) || isDeluxeEdition(url);
      if (colIsDeluxe != targetIsDeluxe) continue;

      final normCol = _stripEditionMarkers(colName);
      final normArt = _normalizeTitle(artName);
      final colLower = colName.trim().toLowerCase();
      final colIsSingle = colLower.endsWith(' - single') ||
          colLower.contains('(single)') ||
          colLower.contains('[single]');
      final colIsEp = colLower.endsWith(' - ep') ||
          colLower.contains('(ep)') ||
          colLower.contains('[ep]');
      final explicitness = (map['collectionExplicitness'] as String? ?? '')
          .toLowerCase();
      final count = (map['trackCount'] as num?)?.toInt() ?? 0;

      var score = 0;
      if (normCol == targetAlbum) {
        score += 60;
      } else if (normCol.contains(targetAlbum) || targetAlbum.contains(normCol)) {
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

      // Prefer Explicit over Clean within the matching edition tier.
      if (explicitness == 'explicit') score += 3;

      if (score >= 40) {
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
    final targetWantsSingle = targetLower.endsWith(' - single') ||
        targetLower.contains('(single)') ||
        targetLower.contains('[single]');
    final targetWantsEp = targetLower.endsWith(' - ep') ||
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
      final colIsSingle = colLower.endsWith(' - single') ||
          colLower.contains('(single)') ||
          colLower.contains('[single]');
      final colIsEp = colLower.endsWith(' - ep') ||
          colLower.contains('(ep)') ||
          colLower.contains('[ep]');
      final colUrl = (map['collectionViewUrl'] as String? ?? '').trim();
      final colIsDeluxe = isDeluxeEdition(colName) || isDeluxeEdition(colUrl);
      final count = (map['trackCount'] as num?)?.toInt() ?? 0;

      var score = 0;
      if (normCol == targetAlbum) {
        score += 60;
      } else if (normCol.contains(targetAlbum) || targetAlbum.contains(normCol)) {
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
        final artistMatches = targetArtist.isEmpty ||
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
      final colIsSingleOrEp = colLower.endsWith(' - single') ||
          colLower.contains('(single)') ||
          colLower.contains('[single]') ||
          colLower.endsWith(' - ep') ||
          colLower.contains('(ep)') ||
          colLower.contains('[ep]');
      final count = (map['trackCount'] as num?)?.toInt() ?? 0;

      var score = 0;
      if (normTrack == targetTrack) {
        score += 50;
      } else if (normTrack.contains(targetTrack) || targetTrack.contains(normTrack)) {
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
    final targetWantsSingle = targetLower.endsWith(' - single') ||
        targetLower.contains('(single)') ||
        targetLower.contains('[single]');
    final targetWantsEp = targetLower.endsWith(' - ep') ||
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
      } else if (normTitle.contains(targetAlbum) || targetAlbum.contains(normTitle)) {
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
        final lowerSec =
            secondary.map((e) => e.toString().toLowerCase()).toSet();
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
    final String releaseType;
    if (lowerType == 'single') {
      releaseType = 'Single';
    } else if (lowerType == 'ep') {
      releaseType = 'EP';
    } else {
      releaseType = 'Album';
    }

    String? topGenre;
    final rawTags = best['tags'];
    if (rawTags is List && rawTags.isNotEmpty) {
      final tags = rawTags.whereType<Map>().toList()
        ..sort(
          (a, b) => ((b['count'] as num?) ?? 0)
              .compareTo((a['count'] as num?) ?? 0),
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

  static List<String> extractAppleMusicMotionPlaylistUrls(String html) {
    final normalized = html
        .replaceAll(r'\/', '/')
        .replaceAll(r'\u002F', '/')
        .replaceAll(r'\u002f', '/');
    final decoded = normalized.replaceAllMapped(
      RegExp(r'https%3A%2F%2Fmvod\.itunes\.apple\.com[^\s"<>\\]+',
          caseSensitive: false),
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
  static List<String> rankMotionVariantUrls(
    String masterM3u8, {
    Uri? baseUri,
    int quality = StorageService.defaultAnimatedArtworkQuality,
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
      // Allow Apple Music 3:4 tall editorial covers (ratio ~0.75) as a last
      // resort; skip extreme wide banners or tiny thumbnails.
      final isAcceptable = isExactSquare || isNearSquare || (ratio >= 0.65 && h >= w);
      if (!isAcceptable) continue;

      final codecsMatch = RegExp(r'CODECS="([^"]*)"').firstMatch(header);
      final codecs = (codecsMatch?.group(1) ?? '').toLowerCase();
      final isAvc = codecs.contains('avc1') || codecs.isEmpty;

      final maxDim = w >= h ? w : h;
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
      final allSegmentsShareAsset = segmentAssets.isEmpty ||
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
    return input.split(' ').map((word) {
      if (word.isEmpty) return word;
      return word.split('-').map((part) {
        if (part.isEmpty) return part;
        if (part.toLowerCase() == 'r&b') return 'R&B';
        if (part.toLowerCase() == 'edm') return 'EDM';
        return part[0].toUpperCase() + part.substring(1).toLowerCase();
      }).join('-');
    }).join(' ');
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
