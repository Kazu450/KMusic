import 'dart:async';
import 'dart:convert';

import 'player_options.dart';

import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/audio_track.dart';
import '../models/listening_history.dart';
import '../models/playlist.dart';
import '../models/release_type.dart';
import '../theme/app_tokens.dart';

Future<void> _saveTracksSnapshot(String path, List<AudioTrack> tracks) =>
    Isolate.run(() async {
      final encoded = jsonEncode(
        tracks.map((track) => track.toJson()).toList(),
      );
      final staging = File('$path.tmp');
      await staging.writeAsString(encoded, flush: true);
      await staging.rename(path);
    });

Future<void> _saveHistorySnapshot(
  String path,
  List<PlayEvent> events,
) => Isolate.run(() async {
  final encoded = jsonEncode(events.map((event) => event.toJson()).toList());
  final staging = File('$path.tmp');
  await staging.writeAsBytes(gzip.encode(utf8.encode(encoded)), flush: true);
  await staging.rename(path);
});

Future<void> _saveCatalogSnapshot(String path, Map<String, dynamic> data) =>
    Isolate.run(() async {
      final staging = File('$path.tmp');
      await staging.writeAsString(jsonEncode(data));
      await staging.rename(path);
    });

enum RecentSearchType { track, album, artist, query }

class RecentSearchItem {
  const RecentSearchItem({
    required this.type,
    required this.id,
    required this.title,
    this.subtitle = '',
    this.artworkPath,
  });

  final RecentSearchType type;
  final String id;
  final String title;
  final String subtitle;
  final String? artworkPath;

  String get dedupeKey => '${type.name}::${id.toLowerCase()}';

  Map<String, dynamic> toJson() => {
    'type': type.name,
    'id': id,
    'title': title,
    'subtitle': subtitle,
    'artworkPath': artworkPath,
  };

  factory RecentSearchItem.fromJson(Map<String, dynamic> json) {
    final typeName = json['type'] as String? ?? 'query';
    final type = RecentSearchType.values.firstWhere(
      (t) => t.name == typeName,
      orElse: () => RecentSearchType.query,
    );
    return RecentSearchItem(
      type: type,
      id: json['id'] as String? ?? '',
      title: json['title'] as String? ?? '',
      subtitle: json['subtitle'] as String? ?? '',
      artworkPath: json['artworkPath'] as String?,
    );
  }
}

enum MediaCacheCategory { animatedCovers, lyrics, artistPhotos }

class MediaCacheBreakdown {
  const MediaCacheBreakdown({
    this.animatedCovers = 0,
    this.lyrics = 0,
    this.artistPhotos = 0,
  });

  final int animatedCovers;
  final int lyrics;
  final int artistPhotos;

  int get total => animatedCovers + lyrics + artistPhotos;

  int bytesFor(MediaCacheCategory category) => switch (category) {
    MediaCacheCategory.animatedCovers => animatedCovers,
    MediaCacheCategory.lyrics => lyrics,
    MediaCacheCategory.artistPhotos => artistPhotos,
  };

  MediaCacheBreakdown addDelta(MediaCacheCategory category, int delta) {
    int clampAdd(int current) =>
        (current + delta).clamp(0, 0x7fffffffffffffff);
    return switch (category) {
      MediaCacheCategory.animatedCovers => MediaCacheBreakdown(
        animatedCovers: clampAdd(animatedCovers),
        lyrics: lyrics,
        artistPhotos: artistPhotos,
      ),
      MediaCacheCategory.lyrics => MediaCacheBreakdown(
        animatedCovers: animatedCovers,
        lyrics: clampAdd(lyrics),
        artistPhotos: artistPhotos,
      ),
      MediaCacheCategory.artistPhotos => MediaCacheBreakdown(
        animatedCovers: animatedCovers,
        lyrics: lyrics,
        artistPhotos: clampAdd(artistPhotos),
      ),
    };
  }

  @override
  bool operator ==(Object other) =>
      other is MediaCacheBreakdown &&
      other.animatedCovers == animatedCovers &&
      other.lyrics == lyrics &&
      other.artistPhotos == artistPhotos;

  @override
  int get hashCode => Object.hash(animatedCovers, lyrics, artistPhotos);
}

class StorageService {
  static const allCacheLimits = <int, String>{
    -1: 'Disabled',
    10: '10 MB',
    25: '25 MB',
    50: '50 MB',
    100: '100 MB',
    250: '250 MB',
    500: '500 MB',
    1024: '1 GB',
    2048: '2 GB',
    5120: '5 GB',
    10240: '10 GB',
    0: 'Unlimited',
  };
  static const cacheLimits = <int, String>{
    -1: 'Disabled',
    100: '100 MB',
    250: '250 MB',
    500: '500 MB',
    1024: '1 GB',
    2048: '2 GB',
    5120: '5 GB',
    10240: '10 GB',
    0: 'Unlimited',
  };
  static Map<int, String> cacheLimitsFor(MediaCacheCategory category) =>
      switch (category) {
        MediaCacheCategory.animatedCovers => cacheLimits,
        MediaCacheCategory.lyrics => const <int, String>{
          -1: 'Disabled',
          10: '10 MB',
          25: '25 MB',
          50: '50 MB',
          100: '100 MB',
          250: '250 MB',
          500: '500 MB',
          0: 'Unlimited',
        },
        MediaCacheCategory.artistPhotos => const <int, String>{
          -1: 'Disabled',
          50: '50 MB',
          100: '100 MB',
          250: '250 MB',
          500: '500 MB',
          1024: '1 GB',
          2048: '2 GB',
          0: 'Unlimited',
        },
      };

  static const _cacheLimitKey = 'kmusic_cache_limit_mb';
  static const _categoryLimitKeys = <MediaCacheCategory, String>{
    MediaCacheCategory.animatedCovers: 'kmusic_cache_limit_animated_covers_mb',
    MediaCacheCategory.lyrics: 'kmusic_cache_limit_lyrics_mb',
    MediaCacheCategory.artistPhotos: 'kmusic_cache_limit_artist_photos_mb',
  };
  static const _categoryDefaultLimits = <MediaCacheCategory, int>{
    MediaCacheCategory.animatedCovers: 5120,
    MediaCacheCategory.lyrics: 100,
    MediaCacheCategory.artistPhotos: 500,
  };

  int cacheLimitMbFor(MediaCacheCategory category) {
    final direct = _prefs.getInt(_categoryLimitKeys[category]!);
    if (direct != null && allCacheLimits.containsKey(direct)) return direct;
    final legacy = _prefs.getInt(_cacheLimitKey);
    if (legacy != null && allCacheLimits.containsKey(legacy)) return legacy;
    return _categoryDefaultLimits[category]!;
  }

  Future<void> saveCategoryCacheLimit(
    MediaCacheCategory category,
    int value,
  ) async {
    if (!allCacheLimits.containsKey(value)) throw ArgumentError.value(value);
    await _prefs.setInt(_categoryLimitKeys[category]!, value);
    _noRoomCategories.remove(category);
  }

  int get cacheLimitMb {
    final value = _prefs.getInt(_cacheLimitKey);
    return allCacheLimits.containsKey(value) ? value! : 5120;
  }

  Future<void> saveCacheLimit(int value) async {
    if (!allCacheLimits.containsKey(value)) throw ArgumentError.value(value);
    await _prefs.setInt(_cacheLimitKey, value);
    for (final key in _categoryLimitKeys.values) {
      await _prefs.setInt(key, value);
    }
    _noRoomCategories.clear();
  }

  bool isCategoryDisabled(MediaCacheCategory category) =>
      cacheLimitMbFor(category) == -1;
  bool get downloadsDisabled =>
      MediaCacheCategory.values.every(isCategoryDisabled);
  // Only generated downloads belong to the cache. Catalog metadata and
  // user files are permanent library data, regardless of the selected limit.
  final downloadBytes = ValueNotifier<int?>(null);
  final cacheBreakdown = ValueNotifier<MediaCacheBreakdown?>(null);
  int get _estimatedBytes => downloadBytes.value ?? 0;

  static MediaCacheCategory? _cacheCategoryForPath(String filePath) {
    final folder = p.basename(p.dirname(filePath));
    return switch (folder) {
      'canvas_cache' => MediaCacheCategory.animatedCovers,
      'lyrics_cache' => MediaCacheCategory.lyrics,
      'artist_cache' || 'kmusic_portraits' => MediaCacheCategory.artistPhotos,
      _ => null,
    };
  }

  void _changeBytes(
    int delta, {
    Map<MediaCacheCategory, int> categoryDeltas = const {},
  }) {
    downloadBytes.value = (_estimatedBytes + delta).clamp(
      0,
      0x7fffffffffffffff,
    );
    final current = cacheBreakdown.value;
    if (current != null && categoryDeltas.isNotEmpty) {
      var next = current;
      for (final entry in categoryDeltas.entries) {
        if (entry.value != 0) {
          next = next.addDelta(entry.key, entry.value);
        }
      }
      cacheBreakdown.value = next;
    }
  }

  Future<void> removeDownload(File file) async {
    final stat = await file.stat();
    if (stat.type != FileSystemEntityType.file) return;
    await file.delete();
    final category = _cacheCategoryForPath(file.path);
    _changeBytes(
      -stat.size,
      categoryDeltas: category == null ? const {} : {category: -stat.size},
    );
    if (category != null) {
      _noRoomCategories.remove(category);
    } else {
      _noRoomCategories.clear();
    }
  }

  final Set<MediaCacheCategory> _noRoomCategories = {};
  int _generation = 0;
  bool _cleaning = false;
  bool get isCleaning => _cleaning;
  Future<void> _cleanupTail = Future.value();
  Future<void> waitForCleanup() => _cleaning ? _cleanupTail : Future.value();
  final _scanKey = Object();
  final _scanCategoryKey = Object();
  final _catalogKey = Object();
  Future<void> _writes = Future.value();
  Set<String> Function()? activePathsProvider;
  void Function(MediaCacheCategory category)? onCategoryEvicted;
  final Map<String, DateTime> _lastTouched = {};

  /// Refreshes a cached file's modification timestamp (throttled to once every
  /// 6 hours per path) so on-the-fly cache eviction removes least-recently-used
  /// items rather than frequently played favorites.
  void touchDownload(String? filePath) {
    if (filePath == null ||
        filePath.isEmpty ||
        filePath.startsWith('http://') ||
        filePath.startsWith('https://')) {
      return;
    }
    final category = _cacheCategoryForPath(filePath);
    if (category == null) return;
    final normalized = p.normalize(filePath);
    final now = DateTime.now();
    final previous = _lastTouched[normalized];
    if (previous != null && now.difference(previous) < const Duration(hours: 6)) {
      return;
    }
    if (_lastTouched.length > 500) {
      _lastTouched.removeWhere(
        (_, ts) => now.difference(ts) >= const Duration(hours: 6),
      );
    }
    _lastTouched[normalized] = now;
    unawaited(_touchFileAndSibling(filePath, category, now));
  }

  Future<void> _touchFileAndSibling(
    String filePath,
    MediaCacheCategory category,
    DateTime now,
  ) async {
    try {
      final file = File(filePath);
      if (await file.exists()) {
        await file.setLastModified(now);
      }
      if (category == MediaCacheCategory.animatedCovers) {
        final ext = p.extension(filePath).toLowerCase();
        final siblingExt = ext == '.m3u8'
            ? '.mp4'
            : ext == '.mp4'
            ? '.m3u8'
            : null;
        if (siblingExt != null) {
          final sibling = File(p.setExtension(filePath, siblingExt));
          if (await sibling.exists()) {
            await sibling.setLastModified(now);
          }
        }
      }
    } catch (_) {}
  }

  bool get inDownloadScan => Zone.current[_scanKey] != null;

  bool isCategoryFull(MediaCacheCategory category) {
    final limit = cacheLimitMbFor(category);
    if (limit <= 0) return false;
    final used = cacheBreakdown.value?.bytesFor(category) ?? 0;
    return _noRoomCategories.contains(category) || used >= limit * 1024 * 1024;
  }

  bool get cacheFull => MediaCacheCategory.values.any(isCategoryFull);
  bool canScanCategory(MediaCacheCategory category) =>
      options.online &&
      !_cleaning &&
      !isCategoryDisabled(category) &&
      !isCategoryFull(category);
  bool canCacheCategory(MediaCacheCategory category) =>
      options.online &&
      !_cleaning &&
      !isCategoryDisabled(category) &&
      (!inDownloadScan || !isCategoryFull(category));
  bool get canScan =>
      options.online && !_cleaning && !downloadsDisabled && !cacheFull;
  // Metadata remains available after cache cleanup. Only the media portion
  // of a running catalog scan belongs to the old download generation.
  bool get inCatalogScan => Zone.current[_catalogKey] != null;
  bool canScanMediaFor(MediaCacheCategory category) =>
      canScanCategory(category) &&
      (!inCatalogScan || Zone.current[_catalogKey] == _generation);
  bool get canScanMedia =>
      canScan && (!inCatalogScan || Zone.current[_catalogKey] == _generation);
  Future<void> runCatalogScan(Future<void> Function() scan) =>
      runZoned(scan, zoneValues: {_catalogKey: _generation});

  bool get scanCancelled {
    final token = Zone.current[_scanKey];
    if (token == null) return false;
    final category = Zone.current[_scanCategoryKey] as MediaCacheCategory?;
    final allowed = category != null ? canScanCategory(category) : canScan;
    return token != _generation || !allowed;
  }

  // Keep a cancelled library scan separate from concurrent, user-opened items.
  Future<T> runDownloadScan<T>(
    Future<T> Function() scan, {
    MediaCacheCategory? category,
  }) => runZoned(
    scan,
    zoneValues: {
      _scanKey: _generation,
      if (category != null) _scanCategoryKey: category,
    },
  );

  Future<bool> saveDownload(
    Map<File, List<int>> files, {
    bool temporary = false,
  }) {
    final generation = _generation;
    final inScan = inDownloadScan;
    final task = _writes.then((_) async {
      if (_cleaning || generation != _generation || scanCancelled) {
        return false;
      }
      var growth = 0;
      final categoryDeltas = <MediaCacheCategory, int>{};
      final incomingBytes = <MediaCacheCategory, int>{};
      for (final entry in files.entries) {
        final old = await entry.key.stat();
        final delta =
            entry.value.length -
            (old.type == FileSystemEntityType.file ? old.size : 0);
        growth += delta;
        final category = _cacheCategoryForPath(entry.key.path);
        if (category != null) {
          categoryDeltas[category] = (categoryDeltas[category] ?? 0) + delta;
          incomingBytes[category] =
              (incomingBytes[category] ?? 0) + entry.value.length;
        }
      }
      if (!temporary) {
        if (categoryDeltas.isNotEmpty) {
          final evictBudgets = <MediaCacheCategory, int>{};
          for (final entry in categoryDeltas.entries) {
            final cat = entry.key;
            final delta = entry.value;
            if (isCategoryDisabled(cat)) return false;
            final limit = cacheLimitMbFor(cat);
            if (limit <= 0) continue;
            final limitBytes = limit * 1024 * 1024;
            if ((incomingBytes[cat] ?? 0) > limitBytes) {
              // Single item exceeds the entire category limit — never wipe
              // existing cached items for something that cannot fit.
              return false;
            }
            final used = cacheBreakdown.value?.bytesFor(cat);
            if (inScan) {
              if ((used ?? 0) + delta > limitBytes) {
                _noRoomCategories.add(cat);
                return false;
              }
            } else if (used == null || used + delta > limitBytes) {
              evictBudgets[cat] = (limitBytes - delta).clamp(0, limitBytes);
            }
          }
          if (evictBudgets.isNotEmpty) {
            final root = _appDocDir.path;
            final protected = _protectedDownloadPaths();
            final active = <String>{
              ...?activePathsProvider?.call(),
              for (final file in files.keys) file.path,
            };
            final evicted = await _runTrimIsolate(
              root,
              protected,
              active: active,
              includeTemporary: true,
              categoryBudgets: evictBudgets,
            );
            if (_cleaning || generation != _generation) return false;
            downloadBytes.value = evicted.bytes;
            cacheBreakdown.value = evicted.breakdown;
            if (evicted.removed) {
              for (final cat in evictBudgets.keys) {
                onCategoryEvicted?.call(cat);
              }
            }
            for (final entry in evictBudgets.entries) {
              final cat = entry.key;
              final limitBytes = cacheLimitMbFor(cat) * 1024 * 1024;
              if (evicted.breakdown.bytesFor(cat) + categoryDeltas[cat]! >
                  limitBytes) {
                _noRoomCategories.add(cat);
                return false;
              }
              _noRoomCategories.remove(cat);
            }
          }
        } else {
          if (downloadsDisabled) return false;
          if (cacheLimitMb > 0 &&
              _estimatedBytes + growth > cacheLimitMb * 1024 * 1024) {
            _noRoomCategories.addAll(MediaCacheCategory.values);
            return false;
          }
        }
      }
      for (final entry in files.entries) {
        await entry.key.writeAsBytes(entry.value);
      }
      _changeBytes(growth, categoryDeltas: categoryDeltas);
      return true;
    });
    _writes = task.then<void>((_) {}, onError: (Object _) {});
    return task;
  }

  Future<void> saveDownloadedLyrics(File file, String text) async {
    if (!isCategoryDisabled(MediaCacheCategory.lyrics)) {
      await saveDownload({file: utf8.encode(text)});
    }
  }

  Set<String> _protectedDownloadPaths() => {
    for (final key in _prefs.getKeys())
      if (key.startsWith(_keyCanvasPrefix) ||
          key.startsWith(_keyArtistPhotoPrefix))
        if (_prefs.get(key) case final String path) path,
  };

  static Future<({bool removed, int bytes, MediaCacheBreakdown breakdown})>
  _runTrimIsolate(
    String root,
    Set<String> protected, {
    Set<String> active = const {},
    bool includeTemporary = false,
    Map<MediaCacheCategory, int>? categoryBudgets,
  }) => Isolate.run(
    () => _trimMediaCache(
      root,
      0x7fffffffffffffff,
      protected,
      active: active,
      includeTemporary: includeTemporary,
      categoryBudgets: categoryBudgets,
    ),
  );

  int _budgetForCategory(MediaCacheCategory category, {bool clear = false}) {
    if (clear) return 0;
    final limit = cacheLimitMbFor(category);
    if (limit < 0) return 0;
    if (limit == 0) return 0x7fffffffffffffff;
    return limit * 1024 * 1024;
  }

  Future<MediaCacheBreakdown?> measureDownloads() async {
    if (_cleaning) return cacheBreakdown.value;
    final generation = _generation;
    await _writes;
    if (_cleaning || generation != _generation) return cacheBreakdown.value;
    final root = _appDocDir.path;
    final protected = _protectedDownloadPaths();
    final result = await Isolate.run(
      () => _trimMediaCache(
        root,
        0x7fffffffffffffff,
        protected,
        includeTemporary: true,
      ),
    );
    if (_cleaning || generation != _generation) return cacheBreakdown.value;
    downloadBytes.value = result.bytes;
    cacheBreakdown.value = result.breakdown;
    return result.breakdown;
  }

  Future<bool> trimDownloads(
    Set<String> activePaths, {
    bool clear = false,
    MediaCacheCategory? category,
  }) async {
    final categoryBudgets = category != null
        ? {category: _budgetForCategory(category, clear: clear)}
        : {
            for (final c in MediaCacheCategory.values)
              c: _budgetForCategory(c, clear: clear),
          };
    _generation++;
    _cleaning = true;
    final cleanupDone = Completer<void>();
    _cleanupTail = cleanupDone.future;
    try {
      await _writes;
      final root = _appDocDir.path;
      final protected = _protectedDownloadPaths();
      final result = await Isolate.run(
        () => _trimMediaCache(
          root,
          0x7fffffffffffffff,
          protected,
          active: activePaths,
          includeTemporary: true,
          pruneLegacySquare: true,
          categoryBudgets: categoryBudgets,
        ),
      );
      downloadBytes.value = result.bytes;
      cacheBreakdown.value = result.breakdown;
      if (category != null) {
        _noRoomCategories.remove(category);
      } else {
        _noRoomCategories.clear();
      }
      if (activePaths.isEmpty) {
        for (final entry in categoryBudgets.entries) {
          if (result.breakdown.bytesFor(entry.key) > entry.value) {
            throw const FileSystemException(
              'Some cache files could not be removed',
            );
          }
        }
      }
      return result.removed;
    } finally {
      _cleaning = false;
      if (!cleanupDone.isCompleted) cleanupDone.complete();
      if (identical(_cleanupTail, cleanupDone.future)) {
        _cleanupTail = Future.value();
      }
    }
  }

  static const recentSearchLimit = 25;
  StorageService(this._prefs, this._appDocDir);

  final SharedPreferences _prefs;
  late final options = PlayerOptions(_prefs);

  // Never import file references, permission state or arbitrary preference keys.
  static Type? _portableType(String key) {
    if (key.startsWith('opt_')) {
      final name = key.substring(4);
      if (PlayerOptions.flags.containsKey(name)) return bool;
      if (PlayerOptions.ranges.containsKey(name)) return int;
      if (name == 'excluded') return List;
    }
    if ({
          _keyThemeDark,
          _keySortAsc,
          _keyEqEnabled,
          _keyAutoFetchLyrics,
          _keyAnimatedCanvas,
          _keyArtistVideoProfile,
          _keyColorMiniPlayer,
          _keyShowPlayerSpecs,
          _keyPersistentQueue,
          'kmusic_tall_artwork',
        }.contains(key) ||
        key.startsWith('removed_motion_'))
      return bool;
    if ({
          _keyLyricsOffset,
          _cacheLimitKey,
          ..._categoryLimitKeys.values,
        }.contains(key) ||
        key.startsWith('$_keyLyricsOffset.') ||
        key.startsWith(_keyAlbumReleaseYearPrefix))
      return int;
    if (key.startsWith(_keyCollectionSortPrefix))
      return key.endsWith('_reversed') ? bool : String;
    if (key.startsWith('kazu_library_custom_order_') ||
        {_keyEqBands, _keyHiddenAlbums}.contains(key))
      return List;
    if ({
          _keySortField,
          _keyEqPreset,
          _keyPlayerBgStyle,
        }.contains(key) ||
        key.startsWith(_keyArtistGenrePrefix) ||
        key.startsWith(_keyAlbumReleaseTypePrefix) ||
        key.startsWith(_keyCollectionViewPrefix))
      return String;
    return null;
  }

  Map<String, Object?> portableSettings() => {
    for (final key in _prefs.getKeys())
      if (_portableType(key) != null) key: _prefs.get(key),
  };

  Future<void> restoreSettings(Map data) async {
    for (final e in data.entries) {
      final k = e.key as String;
      final v = e.value;
      final type = _portableType(k);
      if (type == null || v == null) continue;
      if (k.startsWith('opt_')) {
        await options.set(k.substring(4), v);
        continue;
      }
      if (type == bool && v is bool) await _prefs.setBool(k, v);
      if (type == int && v is int) {
        final isLimitKey =
            k == _cacheLimitKey || _categoryLimitKeys.values.contains(k);
        if (!isLimitKey || allCacheLimits.containsKey(v)) {
          await _prefs.setInt(k, v);
        }
      }
      if (type == String && v is String) await _prefs.setString(k, v);
      if (type == List && v is List) {
        final values = v.whereType<String>().toSet();
        if (k == _keyHiddenAlbums) values.addAll(loadHiddenAlbums());
        await _prefs.setStringList(
          k,
          k == _keyEqBands ? v.whereType<String>().toList() : values.toList(),
        );
      }
    }
    final legacyLimit = data[_cacheLimitKey];
    if (legacyLimit is int && allCacheLimits.containsKey(legacyLimit)) {
      for (final key in _categoryLimitKeys.values) {
        if (!data.containsKey(key)) {
          await _prefs.setInt(key, legacyLimit);
        }
      }
    }
  }

  bool motionRemoved(String key) =>
      _prefs.getBool('removed_motion_$key') ?? false;

  Future<void> setMotionRemoved(String key, bool removed) async {
    if (removed) {
      await _prefs.setBool('removed_motion_$key', true);
    } else {
      await _prefs.remove('removed_motion_$key');
    }
  }

  final Directory _appDocDir;

  static const _keyThemeDark = 'kazu_amoled_dark';
  static const _keyFavorites = 'kazu_favorites';
  static const _keyFolders = 'kazu_watched_folders';
  static const _keySortField = 'kazu_sort_field';
  static const _keySortAsc = 'kazu_sort_asc';
  static const _keyEqEnabled = 'kazu_eq_enabled';
  static const _keyEqPreset = 'kazu_eq_preset';
  static const _keyEqBands = 'kazu_eq_bands';
  static const _keyAutoFetchLyrics = 'kazu_auto_fetch_lyrics';
  static const _keyAnimatedCanvas = 'kazu_animated_canvas';
  static const _keyArtistVideoProfile = 'kazu_artist_video_profile';
  static const defaultAnimatedArtworkQuality = 1080;
  static const _keyCanvasPrefix = 'kazu_canvas_';
  static const _keyLyricsOffset = 'kazu_lyrics_offset_ms';
  static const _keyArtistPhotoPrefix = 'kazu_artist_photo_';
  static const _keyArtistGenrePrefix = 'kazu_artist_genre_';
  static const _keyAlbumReleaseTypePrefix = 'kazu_album_release_type_';
  static const _keyAlbumReleaseYearPrefix = 'kazu_album_release_year_';
  static const _keyPlayerBgStyle = 'kazu_player_bg_style';
  static const _keyColorMiniPlayer = 'kazu_album_color_mini_player';
  static const _keyShowPlayerSpecs = 'kazu_show_player_specs';
  static const _keyCollectionViewPrefix = 'kazu_collection_view_';
  static const _keyCollectionSortPrefix = 'kazu_collection_sort_';
  static const _keyRecentPlays = 'kazu_recent_plays';
  static const _keyLastBackupAt = 'kazu_history_last_backup_at';
  static const _keyPersistentQueue = 'kazu_persistent_queue';
  static const _keySavedQueueState = 'kazu_saved_queue_state';
  static const _keyActivePlaySession = 'kazu_active_play_session';
  static const _keyRecentSearches = 'kazu_recent_searches';
  static const _keyHiddenAlbums = 'kazu_hidden_albums';
  static const _keyShuffledContexts = 'kazu_shuffled_contexts';
  static const _keyUserName = 'kazu_user_name';
  static const _keyUserBio = 'kazu_user_bio';
  static const _keyUserAvatarPath = 'kazu_user_avatar_path';
  static const _keyUserBannerPath = 'kazu_user_banner_path';
  static const _keyOnboardingCompleted = 'kazu_onboarding_completed';
  static const _keyTagSchemaVersion = 'kazu_tag_schema_version';
  static const int currentTagSchemaVersion = 7;

  static Future<StorageService> create() async {
    final prefs = await SharedPreferences.getInstance();
    final dir = await getApplicationDocumentsDirectory();
    return StorageService(prefs, dir);
  }

  Map<String, dynamic>? loadMetadataDefaults(String trackId) {
    final raw = _prefs.getString('kazu_metadata_defaults_$trackId');
    if (raw == null) return null;
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  Future<void> saveMetadataDefaults(
    String trackId,
    Map<String, dynamic> defaults,
  ) async {
    if (!await _prefs.setString(
      'kazu_metadata_defaults_$trackId',
      jsonEncode(defaults),
    )) {
      throw const FileSystemException('Could not save original metadata');
    }
  }

  Future<String?> preserveMetadataArtwork(String? artworkPath) async {
    if (artworkPath == null) return null;
    final original = File(artworkPath);
    final directory = await Directory(
      p.join(_appDocDir.path, 'metadata_original_artwork'),
    ).create(recursive: true);
    final retained = File(p.join(directory.path, p.basename(artworkPath)));
    if (!await retained.exists()) await original.copy(retained.path);
    return retained.path;
  }

  File get _tracksFile => File(p.join(_appDocDir.path, 'kazu_tracks.json'));
  File get _playlistsFile =>
      File(p.join(_appDocDir.path, 'kazu_playlists.json'));
  File get _catalogScanFile =>
      File(p.join(_appDocDir.path, 'kazu_catalog_scan.json'));
  File get _lyricsScanFile =>
      File(p.join(_appDocDir.path, 'kazu_lyrics_scan.json'));
  File get _historyFile =>
      File(p.join(_appDocDir.path, 'kazu_listening_history.json'));

  Future<Directory> get artworkCacheDir async {
    final dir = Directory(p.join(_appDocDir.path, 'artwork_cache'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<Directory> get lyricsCacheDir async {
    final dir = Directory(p.join(_appDocDir.path, 'lyrics_cache'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<Directory> get canvasCacheDir async {
    final dir = Directory(p.join(_appDocDir.path, 'canvas_cache'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<Directory> get artistCacheDir async {
    final dir = Directory(p.join(_appDocDir.path, 'artist_cache'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<List<AudioTrack>> loadTracks() async {
    try {
      if (!await _tracksFile.exists()) return [];
      final raw = await _tracksFile.readAsString();
      if (raw.trim().isEmpty) return [];
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .map((e) => AudioTrack.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> _trackSaveTail = Future.value();

  Future<void> saveTracks(List<AudioTrack> tracks) {
    final snapshot = List<AudioTrack>.of(tracks);
    final save = _trackSaveTail.then(
      (_) => _saveTracksSnapshot(_tracksFile.path, snapshot),
    );
    _trackSaveTail = save.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return save;
  }

  Future<List<Playlist>> loadPlaylists() async {
    try {
      if (!await _playlistsFile.exists()) return [];
      final raw = await _playlistsFile.readAsString();
      if (raw.trim().isEmpty) return [];
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .map((e) => Playlist.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> savePlaylists(List<Playlist> playlists) async {
    final encoded = jsonEncode(playlists.map((pl) => pl.toJson()).toList());
    await _playlistsFile.writeAsString(encoded);
  }

  bool loadIsAmoledDark() => _prefs.getBool(_keyThemeDark) ?? true;
  Future<void> saveIsAmoledDark(bool value) =>
      _prefs.setBool(_keyThemeDark, value);

  Set<String> loadFavorites() =>
      (_prefs.getStringList(_keyFavorites) ?? const <String>[]).toSet();

  Future<void> saveFavorites(Set<String> ids) =>
      _prefs.setStringList(_keyFavorites, ids.toList());

  List<String> loadWatchedFolders() =>
      _prefs.getStringList(_keyFolders) ?? const <String>[];

  Future<void> saveWatchedFolders(List<String> folders) =>
      _prefs.setStringList(_keyFolders, folders);

  List<String> loadCustomLibraryOrder(String section) =>
      _prefs.getStringList('kazu_library_custom_order_$section') ?? const [];

  Future<void> saveCustomLibraryOrder(String section, List<String> ids) =>
      _prefs.setStringList('kazu_library_custom_order_$section', ids);

  LibrarySortField loadSortField() {
    final raw = _prefs.getString(_keySortField);
    return LibrarySortField.values.firstWhere(
      (f) => f.name == raw,
      orElse: () => LibrarySortField.title,
    );
  }

  Future<void> saveSortField(LibrarySortField field) =>
      _prefs.setString(_keySortField, field.name);

  bool loadSortAscending() => _prefs.getBool(_keySortAsc) ?? true;
  Future<void> saveSortAscending(bool asc) => _prefs.setBool(_keySortAsc, asc);

  bool loadEqEnabled() => _prefs.getBool(_keyEqEnabled) ?? false;
  Future<void> saveEqEnabled(bool enabled) =>
      _prefs.setBool(_keyEqEnabled, enabled);

  String loadEqPresetName() => _prefs.getString(_keyEqPreset) ?? 'Flat';
  Future<void> saveEqPresetName(String name) =>
      _prefs.setString(_keyEqPreset, name);

  List<double> loadEqBands() {
    final raw = _prefs.getStringList(_keyEqBands);
    if (raw == null || raw.length != 5) {
      return [0.0, 0.0, 0.0, 0.0, 0.0];
    }
    return raw.map((e) => double.tryParse(e) ?? 0.0).toList();
  }

  Future<void> saveEqBands(List<double> gains) => _prefs.setStringList(
    _keyEqBands,
    gains.map((e) => e.toStringAsFixed(2)).toList(),
  );

  bool loadAutoFetchLyrics() => _prefs.getBool(_keyAutoFetchLyrics) ?? true;
  Future<void> saveAutoFetchLyrics(bool enabled) =>
      _prefs.setBool(_keyAutoFetchLyrics, enabled);

  int loadLyricsOffsetMs() => _prefs.getInt(_keyLyricsOffset) ?? 0;
  Future<void> saveLyricsOffsetMs(int ms) =>
      _prefs.setInt(_keyLyricsOffset, ms);

  int loadTrackLyricsOffsetMs(String trackId) =>
      _prefs.getInt('$_keyLyricsOffset.$trackId') ?? 0;
  Future<void> saveTrackLyricsOffsetMs(String trackId, int ms) => ms == 0
      ? _prefs.remove('$_keyLyricsOffset.$trackId')
      : _prefs.setInt('$_keyLyricsOffset.$trackId', ms);

  bool loadAnimatedCanvasEnabled() =>
      _prefs.getBool(_keyAnimatedCanvas) ?? true;
  Future<void> saveAnimatedCanvasEnabled(bool enabled) =>
      _prefs.setBool(_keyAnimatedCanvas, enabled);

  bool loadArtistVideoProfileEnabled() =>
      _prefs.getBool(_keyArtistVideoProfile) ?? true;
  Future<void> saveArtistVideoProfileEnabled(bool enabled) =>
      _prefs.setBool(_keyArtistVideoProfile, enabled);

  bool loadTallArtwork() => _prefs.getBool('kmusic_tall_artwork') ?? false;

  Future<void> saveTallArtwork(bool enabled) =>
      _prefs.setBool('kmusic_tall_artwork', enabled);

  PlayerBackgroundStyle loadPlayerBackgroundStyle() {
    final raw = _prefs.getString(_keyPlayerBgStyle);
    return PlayerBackgroundStyle.values.firstWhere(
      (s) => s.name == raw,
      orElse: () => PlayerBackgroundStyle.gradient,
    );
  }

  Future<void> savePlayerBackgroundStyle(PlayerBackgroundStyle style) =>
      _prefs.setString(_keyPlayerBgStyle, style.name);

  bool loadColorMiniPlayer() => _prefs.getBool(_keyColorMiniPlayer) ?? true;
  Future<void> saveColorMiniPlayer(bool enabled) =>
      _prefs.setBool(_keyColorMiniPlayer, enabled);

  bool loadShowPlayerAudioSpecs() =>
      _prefs.getBool(_keyShowPlayerSpecs) ?? true;
  Future<void> saveShowPlayerAudioSpecs(bool enabled) =>
      _prefs.setBool(_keyShowPlayerSpecs, enabled);

  CollectionViewMode loadCollectionViewMode(String section) {
    final raw = _prefs.getString('$_keyCollectionViewPrefix$section');
    return CollectionViewMode.values.firstWhere(
      (m) => m.name == raw,
      orElse: () => CollectionViewMode.list,
    );
  }

  Future<void> saveCollectionViewMode(
    String section,
    CollectionViewMode mode,
  ) => _prefs.setString('$_keyCollectionViewPrefix$section', mode.name);

  CollectionSortField loadCollectionSortField(String section) {
    final raw = _prefs.getString('$_keyCollectionSortPrefix$section');
    return CollectionSortField.values.firstWhere(
      (s) => s.name == raw,
      orElse: () => CollectionSortField.recents,
    );
  }

  bool loadCollectionSortReversed(String section) =>
      _prefs.getBool('$_keyCollectionSortPrefix${section}_reversed') ?? false;

  Future<void> saveCollectionSortReversed(String section, bool reversed) =>
      _prefs.setBool('$_keyCollectionSortPrefix${section}_reversed', reversed);

  Future<void> saveCollectionSortField(
    String section,
    CollectionSortField field,
  ) => _prefs.setString('$_keyCollectionSortPrefix$section', field.name);

  Map<String, int> loadRecentPlayTimestamps() {
    final raw = _prefs.getString(_keyRecentPlays);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return decoded.map(
          (k, v) => MapEntry(k.toString(), (v as num?)?.toInt() ?? 0),
        );
      }
    } catch (_) {}
    return {};
  }

  Future<void> saveRecentPlayTimestamps(Map<String, int> timestamps) =>
      _prefs.setString(_keyRecentPlays, jsonEncode(timestamps));

  bool loadPersistentQueue() => _prefs.getBool(_keyPersistentQueue) ?? true;

  Future<void> savePersistentQueue(bool value) =>
      _prefs.setBool(_keyPersistentQueue, value);

  ({
    List<String> trackIds,
    int index,
    int positionMs,
    String? sourceLabel,
    String? sourceTitle,
    String? sourceContextKey,
  })?
  loadSavedQueueState() {
    final raw = _prefs.getString(_keySavedQueueState);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final idsRaw = decoded['trackIds'];
      if (idsRaw is! List) return null;
      final trackIds = idsRaw.whereType<String>().toList();
      if (trackIds.isEmpty) return null;
      final index = (decoded['index'] as num?)?.toInt() ?? 0;
      final positionMs = (decoded['positionMs'] as num?)?.toInt() ?? 0;
      final sourceLabel = (decoded['sourceLabel'] as String?)?.trim();
      final sourceTitle = (decoded['sourceTitle'] as String?)?.trim();
      final sourceContextKey = (decoded['sourceContextKey'] as String?)?.trim();
      return (
        trackIds: trackIds,
        index: index.clamp(0, trackIds.length - 1),
        positionMs: positionMs < 0 ? 0 : positionMs,
        sourceLabel: sourceLabel != null && sourceLabel.isNotEmpty
            ? sourceLabel
            : null,
        sourceTitle: sourceTitle != null && sourceTitle.isNotEmpty
            ? sourceTitle
            : null,
        sourceContextKey:
            sourceContextKey != null && sourceContextKey.isNotEmpty
            ? sourceContextKey
            : null,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> saveQueueState({
    required List<String> trackIds,
    required int index,
    required int positionMs,
    String? sourceLabel,
    String? sourceTitle,
    String? sourceContextKey,
  }) async {
    if (trackIds.isEmpty) {
      await clearSavedQueueState();
      return;
    }
    await _prefs.setString(
      _keySavedQueueState,
      jsonEncode({
        'trackIds': trackIds,
        'index': index.clamp(0, trackIds.length - 1),
        'positionMs': positionMs < 0 ? 0 : positionMs,
        if (sourceLabel != null && sourceLabel.isNotEmpty)
          'sourceLabel': sourceLabel,
        if (sourceTitle != null && sourceTitle.isNotEmpty)
          'sourceTitle': sourceTitle,
        if (sourceContextKey != null && sourceContextKey.isNotEmpty)
          'sourceContextKey': sourceContextKey,
      }),
    );
  }

  Future<void> clearSavedQueueState() => _prefs.remove(_keySavedQueueState);

  ({
    String trackId,
    int startedAtMs,
    int listenedMs,
    int lastPosMs,
    bool committed,
  })?
  loadActivePlaySession() {
    final raw = _prefs.getString(_keyActivePlaySession);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final trackId = (decoded['trackId'] as String?)?.trim() ?? '';
      if (trackId.isEmpty) return null;
      final startedAtMs = (decoded['startedAtMs'] as num?)?.toInt() ?? 0;
      final listenedMs = (decoded['listenedMs'] as num?)?.toInt() ?? 0;
      final lastPosMs = (decoded['lastPosMs'] as num?)?.toInt() ?? 0;
      final committed = decoded['committed'] == true;
      if (startedAtMs <= 0 || listenedMs < 0) return null;
      return (
        trackId: trackId,
        startedAtMs: startedAtMs,
        listenedMs: listenedMs,
        lastPosMs: lastPosMs < 0 ? 0 : lastPosMs,
        committed: committed,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> saveActivePlaySession({
    required String trackId,
    required int startedAtMs,
    required int listenedMs,
    required int lastPosMs,
    required bool committed,
  }) => _prefs.setString(
    _keyActivePlaySession,
    jsonEncode({
      'trackId': trackId,
      'startedAtMs': startedAtMs,
      'listenedMs': listenedMs,
      'lastPosMs': lastPosMs,
      'committed': committed,
    }),
  );

  Future<void> clearActivePlaySession() => _prefs.remove(_keyActivePlaySession);

  List<RecentSearchItem> loadRecentSearches() {
    final raw = _prefs.getString(_keyRecentSearches);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded
          .whereType<Map>()
          .map((m) => RecentSearchItem.fromJson(Map<String, dynamic>.from(m)))
          .where(
            (item) =>
                item.title.trim().isNotEmpty &&
                item.type != RecentSearchType.query,
          )
          .take(recentSearchLimit)
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveRecentSearches(List<RecentSearchItem> items) =>
      _prefs.setString(
        _keyRecentSearches,
        jsonEncode(
          items.take(recentSearchLimit).map((e) => e.toJson()).toList(),
        ),
      );

  Set<String> loadHiddenAlbums() =>
      (_prefs.getStringList(_keyHiddenAlbums) ?? const []).toSet();

  Future<void> saveHiddenAlbums(Set<String> keys) =>
      _prefs.setStringList(_keyHiddenAlbums, keys.toList());

  Set<String> loadShuffledContexts() =>
      (_prefs.getStringList(_keyShuffledContexts) ?? const []).toSet();

  Future<void> saveShuffledContexts(Set<String> keys) =>
      _prefs.setStringList(_keyShuffledContexts, keys.toList());

  String loadUserName() => (_prefs.getString(_keyUserName) ?? '').trim();

  Future<void> saveUserName(String name) =>
      _prefs.setString(_keyUserName, name.trim());

  String loadUserBio() => (_prefs.getString(_keyUserBio) ?? '').trim();

  Future<void> saveUserBio(String bio) =>
      _prefs.setString(_keyUserBio, bio.trim());

  String? loadUserAvatarPath() {
    final path = _prefs.getString(_keyUserAvatarPath);
    return (path == null || path.trim().isEmpty) ? null : path;
  }

  Future<void> saveUserAvatarPath(String? path) async {
    if (path == null || path.trim().isEmpty) {
      await _prefs.remove(_keyUserAvatarPath);
    } else {
      await _prefs.setString(_keyUserAvatarPath, path);
    }
  }

  String? loadUserBannerPath() {
    final path = _prefs.getString(_keyUserBannerPath);
    return (path == null || path.trim().isEmpty) ? null : path;
  }

  Future<void> saveUserBannerPath(String? path) async {
    if (path == null || path.trim().isEmpty) {
      await _prefs.remove(_keyUserBannerPath);
    } else {
      await _prefs.setString(_keyUserBannerPath, path);
    }
  }

  bool loadOnboardingCompleted() =>
      _prefs.getBool(_keyOnboardingCompleted) ?? false;

  Future<void> saveOnboardingCompleted(bool value) =>
      _prefs.setBool(_keyOnboardingCompleted, value);

  String? loadCustomCanvasPath(String trackId) =>
      _prefs.getString('$_keyCanvasPrefix$trackId');

  Future<void> saveCustomCanvasPath(String trackId, String? filePath) async {
    final key = '$_keyCanvasPrefix$trackId';
    if (filePath == null || filePath.isEmpty) {
      await _prefs.remove(key);
    } else {
      await _prefs.setString(key, filePath);
    }
  }

  String? loadCustomArtistPhoto(String artistKey) =>
      _prefs.getString('$_keyArtistPhotoPrefix$artistKey');

  Future<void> saveCustomArtistPhoto(String artistKey, String? filePath) async {
    final key = '$_keyArtistPhotoPrefix$artistKey';
    if (filePath == null || filePath.isEmpty) {
      await _prefs.remove(key);
    } else {
      await _prefs.setString(key, filePath);
    }
  }

  String? loadCustomArtistGenre(String artistKey) =>
      _prefs.getString('$_keyArtistGenrePrefix$artistKey');

  Future<void> saveCustomArtistGenre(String artistKey, String? genre) async {
    final key = '$_keyArtistGenrePrefix$artistKey';
    if (genre == null || genre.trim().isEmpty) {
      await _prefs.remove(key);
    } else {
      await _prefs.setString(key, genre.trim());
    }
  }

  String? loadCustomAlbumReleaseType(String albumKey) => normalizeReleaseType(
    _prefs.getString('$_keyAlbumReleaseTypePrefix$albumKey'),
  );

  Future<void> saveCustomAlbumReleaseType(
    String albumKey,
    String? releaseType,
  ) async {
    final key = '$_keyAlbumReleaseTypePrefix$albumKey';
    if (releaseType == null || releaseType.trim().isEmpty) {
      await _prefs.remove(key);
    } else {
      await _prefs.setString(key, releaseType.trim());
    }
  }

  int? loadCustomAlbumReleaseYear(String albumKey) {
    final y = _prefs.getInt('$_keyAlbumReleaseYearPrefix$albumKey');
    if (y == null || y < 1900 || y > 2100) return null;
    return y;
  }

  Future<void> saveCustomAlbumReleaseYear(String albumKey, int? year) async {
    final key = '$_keyAlbumReleaseYearPrefix$albumKey';
    if (year == null || year < 1900 || year > 2100) {
      await _prefs.remove(key);
    } else {
      await _prefs.setInt(key, year);
    }
  }

  bool get hasCatalogScanCache => _catalogScanFile.existsSync();

  Future<Map<String, dynamic>> loadCatalogScanCache() async {
    try {
      if (!_catalogScanFile.existsSync()) return {};
      final raw = await _catalogScanFile.readAsString();
      if (raw.trim().isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
      return {};
    } catch (_) {
      return {};
    }
  }

  Future<void> _catalogSaveTail = Future.value();

  Future<void> saveCatalogScanCache(Map<String, dynamic> data) {
    final path = _catalogScanFile.path;
    final save = _catalogSaveTail.then((_) => _saveCatalogSnapshot(path, data));
    _catalogSaveTail = save.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return save;
  }

  Future<void> _lyricsScanSaveTail = Future.value();

  Future<Map<String, int>> loadLyricsMissCache() async {
    await _lyricsScanSaveTail;
    try {
      if (!await _lyricsScanFile.exists()) return {};
      final raw = await _lyricsScanFile.readAsString();
      if (raw.trim().isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final out = <String, int>{};
      for (final entry in decoded.entries) {
        final key = entry.key;
        final value = entry.value;
        if (key is String && value is int) {
          out[key] = value;
        }
      }
      return out;
    } catch (_) {
      return {};
    }
  }

  Future<void> saveLyricsMissCache(Map<String, int> data) {
    final snapshot = Map<String, dynamic>.from(data);
    final path = _lyricsScanFile.path;
    final save = _lyricsScanSaveTail.then(
      (_) => _saveCatalogSnapshot(path, snapshot),
    );
    _lyricsScanSaveTail = save.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return save;
  }

  Future<void> clearLyricsMissCache() async {
    await _lyricsScanSaveTail;
    try {
      if (_lyricsScanFile.existsSync()) {
        _lyricsScanFile.deleteSync();
      }
    } catch (_) {}
  }

  int loadTagSchemaVersion() => _prefs.getInt(_keyTagSchemaVersion) ?? 1;
  Future<void> saveTagSchemaVersion(int version) =>
      _prefs.setInt(_keyTagSchemaVersion, version);

  Future<void> _historySaveTail = Future.value();

  Future<List<PlayEvent>> loadPlayHistory() async {
    await _historySaveTail;
    final path = _historyFile.path;
    return Isolate.run(() async {
      try {
        final file = File(path);
        if (!await file.exists()) return <PlayEvent>[];
        final bytes = await file.readAsBytes();
        final compressed =
            bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b;
        final decoded = jsonDecode(
          utf8.decode(compressed ? gzip.decode(bytes) : bytes),
        );
        if (decoded is! List) return <PlayEvent>[];
        return decoded
            .whereType<Map>()
            .map((e) => PlayEvent.fromJson(Map<String, dynamic>.from(e)))
            .toList();
      } catch (_) {
        return <PlayEvent>[];
      }
    });
  }

  Future<void> savePlayHistory(List<PlayEvent> events) {
    final snapshot = List<PlayEvent>.of(events);
    final path = _historyFile.path;
    final save = _historySaveTail.then(
      (_) => _saveHistorySnapshot(path, snapshot),
    );
    _historySaveTail = save.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return save;
  }

  DateTime? loadLastBackupAt() {
    final raw = _prefs.getString(_keyLastBackupAt);
    return raw == null ? null : DateTime.tryParse(raw);
  }

  Future<void> saveLastBackupAt(DateTime dt) =>
      _prefs.setString(_keyLastBackupAt, dt.toIso8601String());

  static const String backupFileName = 'kmusic_rewind_backup.json';

  static String encodeBackupPayload({
    required List<PlayEvent> history,
    required List<Playlist> playlists,
    required Set<String> favoriteIds,
    Map<String, Object?>? extras,
  }) {
    return const JsonEncoder.withIndent('  ').convert({
      'version': 1,
      if (extras != null) 'extras': extras,
      'exportedAt': DateTime.now().toIso8601String(),
      'listeningHistory': history.map((e) => e.toJson()).toList(),
      'playlists': playlists.map((p) => p.toJson()).toList(),
      'favoriteIds': favoriteIds.toList(),
    });
  }

  static ({
    List<PlayEvent> history,
    List<Playlist> playlists,
    Set<String> favoriteIds,
  })?
  parseBackupPayload(String rawJson) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map) return null;
      final rawHistory = decoded['listeningHistory'];
      final rawPlaylists = decoded['playlists'];
      final rawFavorites = decoded['favoriteIds'];

      final history = rawHistory is List
          ? rawHistory
                .whereType<Map>()
                .map((e) => PlayEvent.fromJson(Map<String, dynamic>.from(e)))
                .where((e) => e.title.isNotEmpty)
                .toList()
          : <PlayEvent>[];

      final playlists = rawPlaylists is List
          ? rawPlaylists
                .whereType<Map>()
                .map((e) => Playlist.fromJson(Map<String, dynamic>.from(e)))
                .toList()
          : <Playlist>[];

      final favoriteIds = rawFavorites is List
          ? rawFavorites
                .map((e) => e.toString())
                .where((e) => e.isNotEmpty)
                .toSet()
          : <String>{};

      if (rawHistory == null && rawPlaylists == null && rawFavorites == null) {
        return null;
      }
      return (history: history, playlists: playlists, favoriteIds: favoriteIds);
    } catch (_) {
      return null;
    }
  }
}

// Only generated downloads are disposable. Keep HLS manifests with their videos.
bool trimMediaCache(String root, int budget, Set<String> protected) =>
    _trimMediaCache(root, budget, protected).removed;

({bool removed, int bytes, MediaCacheBreakdown breakdown}) _trimMediaCache(
  String root,
  int budget,
  Set<String> protected, {
  Set<String> active = const {},
  bool includeTemporary = false,
  bool pruneLegacySquare = false,
  Map<MediaCacheCategory, int>? categoryBudgets,
}) {
  final tallMotion = RegExp(r'^am_tall_[0-9a-f-]+(?:_\d+)?\.(mp4|m3u8)$');
  final legacySquareMotion = RegExp(
    r'^am_(?!tall_)[0-9a-f-]+(?:_\d+)?\.(mp4|m3u8)$',
  );
  final portraits = RegExp(r'^[0-9a-f-]+(?:_v\d+)?\.(jpg|png)$');
  final normalizedProtected = protected.map(p.normalize).toSet();
  final groups = <String, List<({File file, int size})>>{};
  final groupCategories = <String, MediaCacheCategory>{};
  final dates = <String, DateTime>{};
  final categoryTotals = <MediaCacheCategory, int>{
    MediaCacheCategory.animatedCovers: 0,
    MediaCacheCategory.lyrics: 0,
    MediaCacheCategory.artistPhotos: 0,
  };
  var removed = false;
  for (final folder in [
    'canvas_cache',
    'artist_cache',
    'lyrics_cache',
    if (includeTemporary) 'kmusic_portraits',
  ]) {
    final category = switch (folder) {
      'canvas_cache' => MediaCacheCategory.animatedCovers,
      'lyrics_cache' => MediaCacheCategory.lyrics,
      _ => MediaCacheCategory.artistPhotos,
    };
    final dir = Directory(
      p.join(
        folder == 'kmusic_portraits' ? Directory.systemTemp.path : root,
        folder,
      ),
    );
    if (!dir.existsSync()) continue;
    for (final file in dir.listSync(followLinks: false).whereType<File>()) {
      final name = p.basename(file.path);
      if (folder == 'canvas_cache') {
        if (legacySquareMotion.hasMatch(name)) {
          if (pruneLegacySquare &&
              !normalizedProtected.contains(p.normalize(file.path))) {
            try {
              file.deleteSync();
              removed = true;
            } on FileSystemException {
              // Ignore concurrent removal.
            }
            continue;
          }
        } else if (!tallMotion.hasMatch(name)) {
          continue;
        }
      }
      if ((folder == 'artist_cache' || folder == 'kmusic_portraits') &&
          !portraits.hasMatch(name)) {
        continue;
      }
      if (folder == 'lyrics_cache' &&
          (name.contains('.user.') ||
              !['.ttml', '.lrc', '.txt'].contains(p.extension(name)))) {
        continue;
      }
      final stat = file.statSync();
      if (stat.type != FileSystemEntityType.file) continue;
      final key = folder == 'canvas_cache'
          ? p.withoutExtension(file.path)
          : file.path;
      (groups[key] ??= []).add((file: file, size: stat.size));
      groupCategories[key] = category;
      if (!normalizedProtected.contains(p.normalize(file.path))) {
        categoryTotals[category] = categoryTotals[category]! + stat.size;
      }
      if (dates[key] == null || dates[key]!.isBefore(stat.modified)) {
        dates[key] = stat.modified;
      }
    }
  }
  MediaCacheBreakdown buildBreakdown() => MediaCacheBreakdown(
    animatedCovers: categoryTotals[MediaCacheCategory.animatedCovers]!,
    lyrics: categoryTotals[MediaCacheCategory.lyrics]!,
    artistPhotos: categoryTotals[MediaCacheCategory.artistPhotos]!,
  );

  final preserved = {...normalizedProtected, ...active.map(p.normalize)};

  if (categoryBudgets != null) {
    for (final budgetEntry in categoryBudgets.entries) {
      final cat = budgetEntry.key;
      final catBudget = budgetEntry.value;
      if (categoryTotals[cat]! <= catBudget) continue;
      final oldest = [
        for (final key in groups.keys)
          if (groupCategories[key] == cat) key,
      ]..sort((a, b) => dates[a]!.compareTo(dates[b]!));
      for (final key in oldest) {
        if (categoryTotals[cat]! <= catBudget) break;
        final files = groups[key]!;
        if (files.any(
          (item) => preserved.contains(p.normalize(item.file.path)),
        )) {
          continue;
        }
        var deletedSize = 0;
        for (final item in files) {
          try {
            item.file.deleteSync();
            removed = true;
            deletedSize += item.size;
          } on FileSystemException {
            // A download may have been replaced or removed during cleanup.
          }
        }
        if (deletedSize > 0) {
          categoryTotals[cat] = (categoryTotals[cat]! - deletedSize).clamp(
            0,
            0x7fffffffffffffff,
          );
        }
      }
    }
    final breakdown = buildBreakdown();
    return (removed: removed, bytes: breakdown.total, breakdown: breakdown);
  }

  var total =
      categoryTotals[MediaCacheCategory.animatedCovers]! +
      categoryTotals[MediaCacheCategory.lyrics]! +
      categoryTotals[MediaCacheCategory.artistPhotos]!;
  if (total <= budget) {
    final breakdown = buildBreakdown();
    return (removed: removed, bytes: breakdown.total, breakdown: breakdown);
  }

  final oldest = groups.keys.toList()
    ..sort((a, b) {
      // Free large videos before evicting hundreds of small photos and lyrics.
      final aVideo = groupCategories[a] == MediaCacheCategory.animatedCovers;
      final bVideo = groupCategories[b] == MediaCacheCategory.animatedCovers;
      if (aVideo != bVideo) return aVideo ? -1 : 1;
      return dates[a]!.compareTo(dates[b]!);
    });
  for (final key in oldest) {
    if (total <= budget) break;
    final files = groups[key]!;
    if (files.any(
      (item) => preserved.contains(p.normalize(item.file.path)),
    )) {
      continue;
    }
    var deletedSize = 0;
    for (final item in files) {
      try {
        item.file.deleteSync();
        removed = true;
        deletedSize += item.size;
      } on FileSystemException {
        // A download may have been replaced or removed during cleanup.
      }
    }
    if (deletedSize > 0) {
      final cat = groupCategories[key]!;
      categoryTotals[cat] = (categoryTotals[cat]! - deletedSize).clamp(
        0,
        0x7fffffffffffffff,
      );
      total = (total - deletedSize).clamp(0, 0x7fffffffffffffff);
    }
  }
  final breakdown = buildBreakdown();
  return (removed: removed, bytes: breakdown.total, breakdown: breakdown);
}
