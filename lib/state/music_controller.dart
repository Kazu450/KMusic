import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:audio_service/audio_service.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';

import '../models/audio_track.dart';
import '../models/eq_preset.dart';
import '../models/listening_history.dart';
import '../models/personal_mix.dart';
import '../models/lyrics.dart';
import '../models/playlist.dart';
import '../services/artwork_palette_service.dart';
import '../services/audio_handler.dart';
import '../services/player_options.dart';
import '../services/playlist_exchange.dart';
import '../services/audio_tag_writer.dart';
import '../services/catalog_scan_service.dart';
import '../services/embedded_lyrics.dart';
import '../services/library_scanner.dart';
import '../services/lyrics_service.dart';
import '../services/storage_service.dart';
import '../theme/app_tokens.dart';
import '../widgets/animated_artwork_canvas.dart';
import '../widgets/synced_lyrics_view.dart';

enum LibraryViewState { loading, empty, error, data }

class PlaybackSource {
  const PlaybackSource({required this.label, this.title, this.contextKey});

  final String label;
  final String? title;
  final String? contextKey;

  static const String songsKey = 'library::songs';

  static String albumKey(String albumName, String artistName) =>
      'album::${albumName.trim().toLowerCase()}::${artistName.trim().toLowerCase()}';

  static String playlistKey(String playlistId) =>
      'playlist::${playlistId.trim().toLowerCase()}';

  static String artistKey(String artistName) =>
      'artist::${artistName.trim().toLowerCase()}';

  static String folderKey(String folderTitle) =>
      'folder::${folderTitle.trim().toLowerCase()}';
}

class MusicController extends ChangeNotifier {
  MusicController({
    required this._storage,
    required this._scanner,
    required this._audioHandler,
    LyricsService? lyricsService,
    ArtworkPaletteService? paletteService,
    CatalogScanService? catalogScanService,
    Duration lyricsAutoDownloadDelay = const Duration(milliseconds: 120),
    Duration? startupScanDelay,
  }) : _lyricsService = lyricsService ?? LyricsService(_storage),
       _paletteService = paletteService ?? ArtworkPaletteService(),
       _catalogScanService =
           catalogScanService ?? CatalogScanService(_storage),
       _lyricsAutoDownloadDelay = lyricsAutoDownloadDelay,
       _startupScanDelay =
           startupScanDelay ??
           (Platform.isAndroid
               ? const Duration(milliseconds: 1200)
               : Duration.zero) {
    _storage.activePathsProvider = () => {
      ...AnimatedCanvasCache.protectedPaths,
      ?_tallCanvasPath,
    };
    _storage.onCategoryEvicted = (category) {
      if (_disposed) return;
      _existingFileCache.clear();
      if (category == MediaCacheCategory.animatedCovers) {
        AnimatedCanvasCache.invalidateFilePath(null);
      }
    };
    _bindStreams();
  }

  final StorageService _storage;
  final Duration _lyricsAutoDownloadDelay;
  final Duration _startupScanDelay;
  Timer? _startupScanTimer;
  bool _pendingStartupScan = false;
  Future<int>? _activeSilentStartupScan;
  int _libraryResetToken = 0;

  @visibleForTesting
  Future<void> waitForStartupScan() async {
    final active = _activeSilentStartupScan;
    if (active != null) await active;
  }
  PlayerOptions get options => _storage.options;
  List<AudioTrack> _filteredOut = [];
  List<AudioTrack> get _indexedTracks => [..._tracks, ..._filteredOut];

  void _applyFilters(List<AudioTrack> source) {
    final folders = options.excluded;
    final seconds = options.number('minimum');
    _tracks = [];
    _filteredOut = [];
    for (final t in source) {
      (PlayerOptions.hidden(t.filePath, t.durationMs, folders, seconds)
              ? _filteredOut
              : _tracks)
          .add(t);
    }
    _invalidateLibraryCache();
  }

  void _networkChanged() {
    if (_disposed) return;
    if (!options.online) {
      AnimatedCanvasCache.clearAll();
      _lyricsDownloadToken++;
      _mediaDownloadToken++;
    }
    _syncCurrentTrackCanvasState();
    notifyListeners();
    if (options.online && _isAppForeground) {
      unawaited(autoScanCatalog());
      unawaited(autoDownloadLyrics());
    }
  }

  Future<void> setOption(String key, Object value) async {
    if (key == 'private' && options.flag('private') != value) {
      _flushActivePlaySession(reset: true);
    }
    await options.set(key, value);
    if ({'mono', 'disconnect', 'resume', 'fade'}.contains(key))
      _audioHandler.configureOutput(options);
    if (key == 'wifi') _networkChanged();
    if (key == 'startup' && value == false) {
      _startupScanTimer?.cancel();
      _startupScanTimer = null;
      _pendingStartupScan = false;
    }
    if (key == 'minimum' || key == 'excluded') {
      _applyFilters(_indexedTracks);
      _viewState = _tracks.isEmpty
          ? LibraryViewState.empty
          : LibraryViewState.data;
    }
    notifyListeners();
  }

  Future<void> excludeFolder() async {
    final path = await _scanner.pickFolder();
    if (path != null) await setOption('excluded', [...options.excluded, path]);
  }

  Future<String?> importPlaylistFile() async {
    final file = await FilePicker.pickFile(type: FileType.any);
    if (file?.path == null) return null;
    if (!['.m3u', '.m3u8'].contains(p.extension(file!.name).toLowerCase()))
      return 'Choose an M3U or M3U8 playlist';
    final bytes = await File(file.path!).readAsBytes();
    String raw;
    try {
      raw = utf8.decode(bytes);
    } on FormatException {
      raw = latin1.decode(bytes);
    }
    final ids = PlaylistExchange.decode(raw, _tracks, p.dirname(file.path!));
    if (ids.isEmpty) return 'No matching tracks. Scan your music first.';
    await createPlaylist(
      p.basenameWithoutExtension(file.name),
      initialTrackIds: ids,
    );
    return 'Imported ${ids.length} tracks';
  }

  Future<String?> exportPlaylistFile(Playlist playlist, String format) async {
    final byId = {for (final t in _indexedTracks) t.id: t};
    final raw = PlaylistExchange.encode(
      playlist.trackIds.map((id) => byId[id]).whereType<AudioTrack>().toList(),
    );
    final name = playlist.name.replaceAll(RegExp(r'[^\w .-]'), '_');
    final saved = await FilePicker.saveFile(
      dialogTitle: 'Save playlist',
      fileName: '$name.$format',
      bytes: Uint8List.fromList(utf8.encode(raw)),
    );
    return saved == null ? null : 'Playlist exported';
  }

  Future<Map<String, Object?>> _extraBackup() async {
    final lyrics = <String, String>{};
    final dir = await _storage.lyricsCacheDir;
    final ids = _indexedTracks.map((t) => t.id).toSet();
    await for (final file in dir.list(followLinks: false)) {
      if (file is! File) continue;
      final match = RegExp(r'^(.+)\.user\.(lrc|ttml|txt)$')
          .firstMatch(p.basename(file.path));
      if (match != null && ids.contains(match[1]))
        lyrics[match[1]!] = await file.readAsString();
    }
    return {
      'lyrics': lyrics,
      'preferences': _storage.portableSettings(),
      'tags': {
        for (final t in _indexedTracks)
          if (_storage.loadMetadataDefaults(t.id) != null)
            t.id: {
              'title': t.title,
              'artist': t.artist,
              'album': t.album,
              'genre': t.genre,
              'year': t.year,
              'track': t.trackNumber,
              'performers': t.performers,
              'albumArtists': t.albumArtists,
              'release': t.releaseType,
            },
      },
    };
  }

  void _reloadLibraryPreferences() {
    _isAmoledDark = _storage.loadIsAmoledDark();
    _sortField = _storage.loadSortField();
    for (final section in const ['songs', 'playlists', 'albums', 'artists']) {
      _customLibraryOrders[section] = _storage.loadCustomLibraryOrder(section);
    }
    _sortAscending = _storage.loadSortAscending();
    for (final section in const ['playlists', 'albums', 'artists']) {
      _collectionViewModes[section] = _storage.loadCollectionViewMode(section);
      _collectionSortReversed[section] = _storage.loadCollectionSortReversed(
        section,
      );
      _collectionSortFields[section] = _storage.loadCollectionSortField(
        section,
      );
    }
  }

  Future<void> _restoreExtras(Map extras) async {
    final settings = extras['preferences'];
    _flushActivePlaySession(reset: true);
    if (settings is Map) await _storage.restoreSettings(settings);
    _reloadLibraryPreferences();
    _showPlayerAudioSpecs = _storage.loadShowPlayerAudioSpecs();
    _colorMiniPlayer = _storage.loadColorMiniPlayer();
    _persistentQueue = _storage.loadPersistentQueue();
    _autoFetchLyrics = _storage.loadAutoFetchLyrics();
    _animatedCanvasEnabled = _storage.loadAnimatedCanvasEnabled();
    _artistVideoProfileEnabled = _storage.loadArtistVideoProfileEnabled();
    _lyricsOffsetMs = _storage.loadLyricsOffsetMs();
    _eqEnabled = _storage.loadEqEnabled();
    _eqPresetName = _storage.loadEqPresetName();
    _eqBands = _storage.loadEqBands();
    _hiddenAlbumKeys = _storage.loadHiddenAlbums();
    _audioHandler.configureOutput(options);
    await _audioHandler.configureEqualizer(
      enabled: _eqEnabled,
      gainsDb: _eqBands,
    );
    final tags = extras['tags'];
    final updates = <String, AudioTrack>{};
    for (final t in _indexedTracks) {
      final custom = extras['lyrics'];
      if (custom is Map && custom[t.id] is String)
        await _lyricsService.saveCustomLyricsForTrack(t, custom[t.id]);
      final tag = tags is Map ? tags[t.id] : null;
      if (tag is! Map ||
          tag['title'] is! String ||
          tag['artist'] is! String ||
          tag['album'] is! String)
        continue;
      await _rememberMetadataDefaults(t, changingArtwork: false);
      updates[t.id] = t.copyWith(
        title: tag['title'],
        artist: tag['artist'],
        album: tag['album'],
        genre: tag['genre'],
        clearGenre: tag['genre'] == null,
        year: tag['year'],
        clearYear: tag['year'] == null,
        trackNumber: tag['track'],
        clearTrackNumber: tag['track'] == null,
        releaseType: tag['release'],
        clearReleaseType: tag['release'] == null,
        performers: (tag['performers'] as List?)?.whereType<String>().toList(),
        albumArtists: (tag['albumArtists'] as List?)
            ?.whereType<String>()
            .toList(),
      );
    }
    _applyFilters(_indexedTracks.map((t) => updates[t.id] ?? t).toList());
    _viewState = _tracks.isEmpty
        ? LibraryViewState.empty
        : LibraryViewState.data;
    _audioHandler.updateTracksMetadata(updates);
    _currentTrack = updates[_currentTrack?.id] ?? _currentTrack;
    await _storage.saveTracks(_indexedTracks);
    _networkChanged();
  }

  final LibraryScanner _scanner;
  final KazuAudioHandler _audioHandler;
  final LyricsService _lyricsService;
  final ArtworkPaletteService _paletteService;
  final CatalogScanService _catalogScanService;

  final List<StreamSubscription<dynamic>> _subs = [];

  LibraryViewState _viewState = LibraryViewState.loading;
  String? _errorMessage;
  bool _isScanning = false;
  bool _isDeletingTrack = false;
  bool _isImporting = false;
  bool _isPlaybackLoading = false;
  bool _isScanningCatalog = false;
  bool _catalogScanRunning = false;
  bool _pendingForegroundCatalogScan = false;
  bool? _pendingCatalogRefresh;
  Set<String>? _pendingCatalogPaths;
  bool _isPruningMissing = false;

  List<AudioTrack> _tracks = [];
  List<Playlist> _playlists = [];
  Set<String> _favoriteIds = {};
  List<String> _watchedFolders = [];

  bool _isAmoledDark = true;
  bool _showPlayerAudioSpecs = true;
  bool _colorMiniPlayer = true;
  String? _miniPlayerTintTrackId;
  int _miniPlayerTintRequest = 0;
  Color? _miniPlayerAlbumTint;
  bool _persistentQueue = true;
  int _lastQueuePosSavedMs = 0;
  bool _restoringQueue = false;
  Future<void>? _queueRestoration;
  bool _playPendingAfterRestore = false;
  bool _isInitialized = false;
  bool _autoFetchLyrics = true;
  bool _animatedCanvasEnabled = true;
  bool _artistVideoProfileEnabled = true;
  int _lyricsOffsetMs = 0;
  int _trackLyricsOffsetMs = 0;
  LibrarySortField _sortField = LibrarySortField.title;
  bool _sortAscending = true;
  String _searchQuery = '';
  final Map<String, CollectionViewMode> _collectionViewModes = {};
  final Map<String, CollectionSortField> _collectionSortFields = {};
  final Map<String, List<String>> _customLibraryOrders = {};
  final Map<String, bool> _collectionSortReversed = {};
  Map<String, int> _recentPlayTimestamps = {};
  List<RecentSearchItem> _recentSearches = [];
  Set<String> _hiddenAlbumKeys = {};
  Set<String> _shuffledContextKeys = {};
  String _userName = '';
  String _userBio = '';
  String? _userAvatarPath;
  String? _userBannerPath;
  bool _onboardingCompleted = false;

  List<PlayEvent> _playHistory = [];
  DateTime? _lastHistoryBackupAt;
  AudioTrack? _trackedSessionTrack;
  DateTime? _trackedSessionStartedAt;
  int _trackedSessionListenedMs = 0;
  int? _lastSessionSamplePosMs;
  int? _sessionResumeWatermarkMs;
  bool _trackedSessionCommitted = false;
  int _trackedSessionEventIndex = -1;
  int _checkpointMs = 0;
  final _sampleClock = Stopwatch();
  bool _historySeeking = false;
  final rewindProgress = ValueNotifier<int>(0);
  Future<void> _historyWrite = Future.value();
  Future<void> _sessionWrite = Future.value();

  bool _eqEnabled = false;
  String _eqPresetName = 'Flat';
  List<double> _eqBands = [0.0, 0.0, 0.0, 0.0, 0.0];

  AudioTrack? _currentTrack;
  PlaybackSource? _playbackSource;
  bool _isPlaying = false;
  final ValueNotifier<Duration> positionNotifier = ValueNotifier(Duration.zero);
  final ValueNotifier<Duration> durationNotifier = ValueNotifier(Duration.zero);
  AudioServiceRepeatMode _repeatMode = AudioServiceRepeatMode.none;
  bool _shuffleEnabled = false;
  Duration? _sleepRemaining;

  List<AudioTrack>? _cachedFilteredSortedTracks;
  Map<String, List<AudioTrack>>? _genreTracks;
  Map<String, List<AudioTrack>> get genreTracks {
    final cached = _genreTracks;
    if (cached != null) return cached;
    final labels = <String, String>{};
    final groups = <String, List<AudioTrack>>{};
    for (final track in _tracks) {
      var tags = track.parsedGenres;
      // Only use scanned metadata for untagged files, never another song's genre.
      if (tags.isEmpty) {
        final scanned = _catalogScanService
            .getCachedAlbum(track.album, track.artist)
            ?.genre;
        if (scanned == null || scanned.trim().isEmpty) continue;
        tags = track.copyWith(genre: scanned).parsedGenres;
      }
      for (final tag in tags) {
        final label = tag.replaceAll(RegExp(r'\s+'), ' ');
        final name = labels.putIfAbsent(label.toLowerCase(), () => label);
        final songs = groups.putIfAbsent(name, () => []);
        if (songs.isEmpty || songs.last.id != track.id) songs.add(track);
      }
    }
    return _genreTracks = groups;
  }

  List<AlbumGroup>? _cachedAlbums;
  List<ArtistGroup>? _cachedArtists;
  Map<String, Set<String>>? _cachedAlbumIdsByName;
  List<FolderGroup>? _cachedFolders;
  List<Playlist>? _cachedSortedPlaylists;
  List<AlbumGroup>? _cachedSortedAlbums;
  List<AlbumGroup>? _cachedVisibleSortedAlbums;
  List<ArtistGroup>? _cachedSortedArtists;
  List<AudioTrack>? _cachedRecentlyAddedTracks;

  void _invalidateLibraryCache() {
    _cachedFilteredSortedTracks = null;
    _genreTracks = null;
    _cachedAlbums = null;
    _cachedArtists = null;
    _cachedAlbumIdsByName = null;
    _cachedFolders = null;
    _cachedRecentlyAddedTracks = null;
    _invalidateCollectionSortCaches();
  }

  void _invalidateCatalogViews() {
    _genreTracks = null;
    _cachedAlbums = null;
    _cachedArtists = null;
    _cachedSortedAlbums = null;
    _cachedVisibleSortedAlbums = null;
    _cachedSortedArtists = null;
  }

  void _invalidateCollectionSortCaches() {
    _cachedSortedPlaylists = null;
    _cachedSortedAlbums = null;
    _cachedVisibleSortedAlbums = null;
    _cachedSortedArtists = null;
  }

  Future<List<Color>> extractPalette(String? artworkPath) =>
      _paletteService.extractPalette(artworkPath);
  Future<Color> extractEdgeBlendColor(String? artworkPath) =>
      _paletteService.extractEdgeBlendColor(artworkPath);

  LyricsLoadState _lyricsState = LyricsLoadState.empty;
  LyricsDocument? _currentLyrics;
  String? _lyricsError;
  String? _lyricsTrackId;
  int _lyricsRequest = 0;
  List<Color> _currentArtworkColors = ArtworkPaletteService.defaultPalette;
  Color? _currentArtworkEdgeColor;
  EdgeBlendPalette? _currentEdgeBlendPalette;
  String? _currentEdgeBlendSourceKey;
  (String, String?, String?)? _pendingBlend;

  bool get currentMotionColorsReady =>
      _currentEdgeBlendPalette != null &&
      _currentEdgeBlendSourceKey == currentTallCanvasPath;
  String? _tallCanvasPath;
  String? _tallCanvasFallbackUrl;
  Color? _tallCanvasBgColor;
  final Set<String> _priorityMotionInFlight = <String>{};
  final Set<String> _artistPhotoInFlight = <String>{};
  final Set<String> _artistVideoInFlight = <String>{};
  Timer? _activationDebounceTimer;
  int _activationToken = 0;
  Timer? _audioDispatchTimer;
  final _selectionClock = Stopwatch();
  int _audioDispatchToken = 0;
  Future<void>? _audioDispatchInFlight;
  List<AudioTrack>? _pendingPlaybackQueue;
  int? _pendingPlaybackIndex;
  Future<void> Function(int)? _pendingPlaybackDispatch;

  LibraryViewState get viewState => _viewState;
  String? get errorMessage => _errorMessage;
  bool get isScanning => _isScanning;
  bool get isImporting => _isImporting;
  bool get isPlaybackLoading => _isPlaybackLoading;
  bool get isScanningCatalog => _isScanningCatalog;
  bool get isAmoledDark => _isAmoledDark;
  PlayerBackgroundStyle get playerBackgroundStyle =>
      PlayerBackgroundStyle.gradient;
  bool get showPlayerAudioSpecs => _showPlayerAudioSpecs;
  bool get colorMiniPlayer => _colorMiniPlayer;
  Color? get miniPlayerAlbumTint {
    if (!_colorMiniPlayer) return null;
    return (_miniPlayerTintTrackId == _currentTrack?.id
            ? _miniPlayerAlbumTint
            : null) ??
        ArtworkPaletteService.defaultPalette.first;
  }

  bool get persistentQueue => _persistentQueue;
  String get userName => _userName;
  String get userBio => _userBio;
  String? get userAvatarPath => _userAvatarPath;
  String? get userBannerPath => _userBannerPath;
  bool get onboardingCompleted => _onboardingCompleted;
  bool get autoFetchLyrics => _autoFetchLyrics;
  bool get animatedCanvasEnabled => _animatedCanvasEnabled;
  bool get artistVideoProfileEnabled => _artistVideoProfileEnabled;

  int get cacheLimitMb => _storage.cacheLimitMb;
  int cacheLimitFor(MediaCacheCategory category) =>
      _storage.cacheLimitMbFor(category);
  bool isCacheCategoryDisabled(MediaCacheCategory category) =>
      _storage.isCategoryDisabled(category);
  bool isCacheCategoryFull(MediaCacheCategory category) =>
      _storage.isCategoryFull(category);
  bool canDownloadCategory(MediaCacheCategory category) =>
      !isCacheCategoryDisabled(category) && !isCacheCategoryFull(category);
  bool get allDownloadsDisabled => _storage.downloadsDisabled;
  ValueNotifier<int?> get cacheUsage => _storage.downloadBytes;
  ValueNotifier<MediaCacheBreakdown?> get cacheBreakdown =>
      _storage.cacheBreakdown;
  bool get cacheFull => _storage.cacheFull;
  bool _cleaningCache = false;
  bool get cleaningCache => _cleaningCache;
  MediaCacheCategory? _cleaningCacheCategory;
  MediaCacheCategory? get cleaningCacheCategory => _cleaningCacheCategory;
  bool _measuringCache = false;

  Future<void> setCacheLimit(int value) => _updateCache(limit: value);
  Future<void> setCategoryCacheLimit(MediaCacheCategory category, int value) =>
      _updateCache(limit: value, category: category);
  Future<void> clearCache() => _updateCache(clear: true);
  Future<void> clearCacheCategory(MediaCacheCategory category) =>
      _updateCache(clear: true, category: category);

  Future<void> refreshCacheUsage() async {
    if (_measuringCache || _cleaningCache || _storage.isCleaning) return;
    _measuringCache = true;
    try {
      await _storage.measureDownloads();
    } on FileSystemException {
      // Measurement is best-effort.
    } finally {
      _measuringCache = false;
    }
  }

  Future<void> _updateCache({
    int? limit,
    bool clear = false,
    MediaCacheCategory? category,
  }) async {
    if (_cleaningCache) return;
    if (limit != null) {
      final current = category != null
          ? _storage.cacheLimitMbFor(category)
          : cacheLimitMb;
      if (limit == current) return;
    }
    _cleaningCache = true;
    _cleaningCacheCategory = category;
    notifyListeners();
    final clearsMotion =
        (clear || limit == -1) &&
        (category == null || category == MediaCacheCategory.animatedCovers);
    final clearsLyrics =
        (clear || limit == -1) &&
        (category == null || category == MediaCacheCategory.lyrics);
    try {
      if (limit != null) {
        final wasDisabled = _storage.isCategoryDisabled(
          MediaCacheCategory.animatedCovers,
        );
        if (category != null) {
          await _storage.saveCategoryCacheLimit(category, limit);
        } else {
          await _storage.saveCacheLimit(limit);
        }
        if (wasDisabled !=
                _storage.isCategoryDisabled(
                  MediaCacheCategory.animatedCovers,
                ) &&
            currentTallCanvasPath?.startsWith('https://') == true) {
          _pendingBlend = null;
          _currentEdgeBlendSourceKey = null;
        }
      }
      // Persist any pending album credits, release types and genres first.
      await _catalogScanService.flushChanges();
      if (clearsMotion) {
        _mediaDownloadToken++;
        AnimatedCanvasCache.clearAll();
      }
      if (category == null || category == MediaCacheCategory.artistPhotos) {
        if (clear || limit == -1) _mediaDownloadToken++;
      }
      if (clearsLyrics) {
        _lyricsDownloadToken++;
        _lyricsMissCheckedAt?.clear();
        _localOnlyLyricsTrackIds.clear();
        await _storage.clearLyricsMissCache();
      }
      await _storage.trimDownloads({}, clear: clear, category: category);
      if (clear &&
          (category == null || category == MediaCacheCategory.artistPhotos)) {
        await _catalogScanService.clearCachedArtistPhotoPaths();
      }
      if (limit != null && limit != -1) {
        if (category == null || category == MediaCacheCategory.animatedCovers) {
          _catalogScanService.clearRetryAfter(prefix: 'motion:');
        }
        if (category == null || category == MediaCacheCategory.artistPhotos) {
          _catalogScanService.clearRetryAfter(prefix: 'photo:');
          _catalogScanService.clearRetryAfter(prefix: 'video:');
        }
      }
    } finally {
      _cleaningCache = false;
      _cleaningCacheCategory = null;
      if (!_disposed) {
        _existingFileCache.clear();
        if (category == null || category == MediaCacheCategory.animatedCovers) {
          AnimatedCanvasCache.invalidateFilePath(null);
          _syncCurrentTrackCanvasState();
        }
        if (category == null ||
            category == MediaCacheCategory.animatedCovers ||
            category == MediaCacheCategory.artistPhotos) {
          _invalidateCatalogViews();
        }
        if (clearsLyrics && _currentTrack != null) {
          unawaited(_loadLyrics(_currentTrack!, allowOnline: false));
        }
        notifyListeners();
      }
    }
    if (limit != null && category != MediaCacheCategory.lyrics && !_disposed) {
      unawaited(autoScanCatalog());
    }
    if (limit != null &&
        limit != -1 &&
        (category == null || category == MediaCacheCategory.lyrics) &&
        !_disposed) {
      unawaited(autoDownloadLyrics());
    }
  }

  Future<void> _prepareDownloads() async {
    try {
      await _storage.trimDownloads({
        ...AnimatedCanvasCache.protectedPaths,
        ?_tallCanvasPath,
      });
    } on FileSystemException {
      // Catalog lookups do not depend on the media directory.
    }
    if (!_disposed) {
      unawaited(autoDownloadLyrics());
      if (_isAppForeground) {
        await autoScanCatalog();
      } else {
        _pendingForegroundCatalogScan = true;
      }
    }
  }

  int get animatedArtworkQuality =>
      StorageService.defaultAnimatedArtworkQuality;
  int get lyricsOffsetMs => _lyricsOffsetMs;
  LibrarySortField get sortField => _sortField;
  bool get sortAscending => _sortAscending;
  String get searchQuery => _searchQuery;

  LyricsLoadState get lyricsState => _lyricsState;
  LyricsDocument? get currentLyrics => _currentLyrics;
  String? get lyricsError => _lyricsError;
  List<Color> get currentArtworkColors => _currentArtworkColors;
  Color? get currentArtworkEdgeColor => _currentArtworkEdgeColor;
  EdgeBlendPalette? get currentEdgeBlendPalette => _currentEdgeBlendPalette;
  String? get currentTallCanvasPath => _tallCanvasPath;
  String? get currentTallCanvasFallbackUrl => _tallCanvasFallbackUrl;
  String? get currentPreferredCanvasPath => currentTallCanvasPath;
  Color? get currentTallCanvasBgColor => _tallCanvasBgColor;

  /// Returns the local cached official tall animated artwork path for the next
  /// track in the queue so Immersive mode skips instantaneously.
  String? get nextTrackTallCanvasPath {
    final path = _nextMotionPath();
    if (path == null ||
        path.startsWith('http://') ||
        path.startsWith('https://'))
      return null;
    return path;
  }

  String? _nextMotionPath() {
    if (!_animatedCanvasEnabled) return null;
    final current = _currentTrack;
    if (current == null) return null;
    final list = queueTracks;
    if (list.length < 2) return null;
    final idx = currentQueueIndex;
    if (idx < 0) return null;
    final nextIdx = idx + 1 < list.length
        ? idx + 1
        : (_repeatMode == AudioServiceRepeatMode.all ? 0 : -1);
    if (nextIdx < 0 || nextIdx == idx) return null;
    final nextPath = _resolveTallCanvasPath(list[nextIdx]);
    final active = currentTallCanvasPath;
    if (nextPath == null || nextPath.isEmpty || nextPath == active) {
      return null;
    }
    return nextPath;
  }

  bool get eqEnabled => _eqEnabled;
  String get eqPresetName => _eqPresetName;
  List<double> get eqBands => List.unmodifiable(_eqBands);
  bool get isEqualizerSupported => _audioHandler.isEqualizerSupported;

  AudioTrack? get currentTrack => _currentTrack;
  PlaybackSource? get playbackSource => _playbackSource;
  bool get isPlaying => _isPlaying;
  Duration get position => positionNotifier.value;
  Duration get duration => durationNotifier.value;
  AudioServiceRepeatMode get repeatMode => _repeatMode;
  bool get shuffleEnabled => _shuffleEnabled;
  bool isContextShuffled(String contextKey) =>
      _shuffledContextKeys.contains(contextKey);
  SleepTimerMode get sleepMode => _audioHandler.sleepMode;
  Duration? get sleepRemaining => _sleepRemaining;

  List<AudioTrack> get queueTracks =>
      _pendingPlaybackQueue ?? _audioHandler.currentTracks;
  int get currentQueueIndex =>
      _pendingPlaybackIndex ?? _audioHandler.currentIndex ?? 0;
  bool get canEditQueue =>
      _pendingPlaybackQueue == null && !_audioHandler.isMutatingQueue;
  List<AudioTrack>? _trackSnapshotSource;
  List<AudioTrack> _trackSnapshot = const [];

  List<AudioTrack> get allTracks {
    if (!identical(_trackSnapshotSource, _tracks)) {
      _trackSnapshot = List.unmodifiable(_tracks);
      _trackSnapshotSource = _tracks;
    }
    return _trackSnapshot;
  }

  List<Playlist> get playlists => List.unmodifiable(_playlists);
  List<String> get watchedFolders => List.unmodifiable(_watchedFolders);
  static String albumVisibilityKey(AlbumGroup album) => album.identityKey;

  bool isAlbumHidden(AlbumGroup album) =>
      _hiddenAlbumKeys.contains(albumVisibilityKey(album));

  List<AlbumGroup> get visibleSortedAlbums => _cachedVisibleSortedAlbums ??=
      sortedAlbums.where((a) => !isAlbumHidden(a)).toList();

  List<AudioTrack> get recentlyAddedTracks {
    final cached = _cachedRecentlyAddedTracks;
    if (cached != null) return cached;
    final list = List<AudioTrack>.from(_tracks)
      ..sort(AudioTrack.compareRecentlyAdded);
    _cachedRecentlyAddedTracks = list;
    return list;
  }

  List<AlbumGroup> get hiddenAlbums => albums.where(isAlbumHidden).toList();

  Future<void> hideAlbumFromLibrary(AlbumGroup album) async {
    _hiddenAlbumKeys.add(albumVisibilityKey(album));
    _invalidateCollectionSortCaches();
    await _storage.saveHiddenAlbums(_hiddenAlbumKeys);
    notifyListeners();
  }

  Future<void> unhideAlbumFromLibrary(AlbumGroup album) async {
    _hiddenAlbumKeys.remove(albumVisibilityKey(album));
    _invalidateCollectionSortCaches();
    await _storage.saveHiddenAlbums(_hiddenAlbumKeys);
    notifyListeners();
  }

  Future<void> unhideAllAlbums() async {
    if (_hiddenAlbumKeys.isEmpty) return;
    _hiddenAlbumKeys.clear();
    _invalidateCollectionSortCaches();
    await _storage.saveHiddenAlbums(_hiddenAlbumKeys);
    notifyListeners();
  }

  (List<AudioTrack>, int, int, String)? _mixKey;
  List<PersonalMix> _mixes = const [];
  List<PersonalMix> get madeForYou {
    final now = DateTime.now();
    final key = (
      allTracks,
      _playHistory.length,
      now.year * 10000 + now.month * 100 + now.day,
      dayPart(now.hour),
    );
    if (key != _mixKey) {
      _mixes = personalMixes(allTracks, _playHistory, now);
      _mixKey = key;
    }
    return _mixes;
  }

  List<PlayEvent> get playHistory => List.unmodifiable(_playHistory);
  List<RecentSearchItem> get recentSearches =>
      List.unmodifiable(_recentSearches);
  DateTime? get lastHistoryBackupAt => _lastHistoryBackupAt;

  ReplayStats replayStatsFor(ReplayPeriod period, {DateTime? date}) {
    final trackArt = ReplayStats.buildTrackArtMap(_tracks);
    final trackArtists = <String, List<String>>{
      for (final t in _tracks) t.id: t.allArtists,
    };

    // Build artist art map across all credited artists (including features),
    // independent of any active Library search filter.
    final artistArt = {
      for (final group in _allArtistGroups) group.id: group.artworkPath,
    };

    // Group tracks into canonical collab-aware albums so collab albums stay
    // merged in Rewind and show all collaborating album artists.
    final grouped = groupTracksIntoAlbums(_tracks);
    final albumArt = <String, String?>{};
    final trackAlbumById = <String, ReplayAlbumInfo>{};
    for (var i = 0; i < grouped.length; i++) {
      final list = grouped[i];
      if (list.isEmpty) continue;
      final albumName = list.first.album;
      final art = list
          .map((t) => t.artworkPath)
          .whereType<String>()
          .firstOrNull;
      final artistCounts = <String, int>{};
      for (final t in list) {
        artistCounts[t.artist] = (artistCounts[t.artist] ?? 0) + 1;
      }
      final primaryArtist = artistCounts.entries
          .reduce((a, b) => b.value > a.value ? b : a)
          .key;
      final replayScan = _canUseAlbumNameCatalog(albumName, primaryArtist)
          ? _catalogScanService.getCachedAlbum(albumName, primaryArtist)
          : null;
      final group = AlbumGroup(
        name: albumName,
        artist: primaryArtist,
        tracks: list,
        artworkPath: art,
        detectedAlbumArtists: replayScan?.albumArtists ?? const [],
      );
      final info = ReplayAlbumInfo(
        key: 'album::$i::${albumName.toLowerCase()}',
        name: group.name,
        artist: group.displayArtist,
        artists: group.albumArtists,
        artworkPath: art,
      );
      albumArt['${group.name.toLowerCase()}::${group.displayArtist.toLowerCase()}'] =
          art;
      albumArt['${group.name.toLowerCase()}::${group.artist.toLowerCase()}'] =
          art;
      for (final t in list) {
        trackAlbumById[t.id] = info;
      }
    }

    final trackGenre = <String, String?>{
      for (final t in _tracks)
        t.id: t.parsedGenres.isNotEmpty
            ? t.parsedGenres.first
            : _catalogScanService.getCachedAlbum(t.album, t.artist)?.genre,
    };
    return ReplayStats.compute(
      _playHistory,
      period: period,
      now: date,
      trackArtById: trackArt,
      artistArtByKey: artistArt,
      albumArtByKey: albumArt,
      trackGenreById: trackGenre,
      trackArtistsById: trackArtists,
      trackArtistCreditsById: {
        for (final track in _tracks) track.id: track.artistCredits.toList(),
      },
      trackAlbumById: trackAlbumById,
    );
  }

  Future<String?> exportHistoryBackup() async {
    final payload = StorageService.encodeBackupPayload(
      extras: options.flag('extras') ? await _extraBackup() : null,
      history: _playHistory,
      playlists: _playlists,
      favoriteIds: _favoriteIds,
    );
    final bytes = Uint8List.fromList(utf8.encode(payload));
    final saved = await FilePicker.saveFile(
      dialogTitle: 'Export Rewind Backup',
      fileName: StorageService.backupFileName,
      bytes: bytes,
    );
    if (saved == null) return null;
    await _storage.saveLastBackupAt(DateTime.now());
    _lastHistoryBackupAt = _storage.loadLastBackupAt();
    notifyListeners();
    return saved.toString();
  }

  /// Imports and merges a Replay backup `.json` file. Returns the number of
  /// newly added listening events, or `-1` if the file was invalid.
  Future<int> importHistoryBackup() async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['json'],
    );
    if (picked == null || picked.path == null) return 0;
    try {
      final raw = await File(picked.path!).readAsString();
      final parsed = StorageService.parseBackupPayload(raw);
      if (parsed == null) return -1;

      final extras = (jsonDecode(raw) as Map)['extras'];
      if (extras is Map && options.flag('extras')) await _restoreExtras(extras);
      _flushActivePlaySession(reset: true);
      final beforeCount = _playHistory.length;
      _playHistory = ReplayStats.mergeEvents(_playHistory, parsed.history);
      await _storage.savePlayHistory(_playHistory);

      if (parsed.favoriteIds.isNotEmpty) {
        _favoriteIds.addAll(parsed.favoriteIds);
        await _storage.saveFavorites(_favoriteIds);
      }

      if (parsed.playlists.isNotEmpty) {
        final existingIds = _playlists.map((p) => p.id).toSet();
        var playlistsChanged = false;
        for (final pl in parsed.playlists) {
          if (!existingIds.contains(pl.id)) {
            _playlists.add(pl);
            playlistsChanged = true;
          }
        }
        if (playlistsChanged) {
          await _storage.savePlaylists(_playlists);
        }
      }

      _invalidateLibraryCache();
      notifyListeners();
      return _playHistory.length - beforeCount;
    } catch (_) {
      return -1;
    }
  }

  void _startPlaySession(AudioTrack track, int initialPosMs) {
    if (options.flag('private')) return;
    _trackedSessionTrack = track;
    _trackedSessionStartedAt = DateTime.now();
    _trackedSessionListenedMs = 0;
    _lastSessionSamplePosMs = initialPosMs;
    _sessionResumeWatermarkMs = null;
    _trackedSessionCommitted = false;
    _trackedSessionEventIndex = -1;
    unawaited(_storage.clearActivePlaySession());
  }

  void _restoreActivePlaySession(AudioTrack track, int initialPosMs) {
    if (options.flag('private') || _trackedSessionTrack != null) return;
    final saved = _storage.loadActivePlaySession();
    if (saved == null || saved.trackId != track.id) {
      if (saved != null) unawaited(_storage.clearActivePlaySession());
      return;
    }
    var matchedIndex = -1;
    if (saved.committed) {
      for (var i = _playHistory.length - 1; i >= 0; i--) {
        final event = _playHistory[i];
        if (event.trackId == saved.trackId &&
            event.playedAt.millisecondsSinceEpoch == saved.startedAtMs) {
          matchedIndex = i;
          break;
        }
      }
    }
    _trackedSessionTrack = track;
    _trackedSessionStartedAt = DateTime.fromMillisecondsSinceEpoch(
      saved.startedAtMs,
    );
    _lastSessionSamplePosMs = initialPosMs;
    _sessionResumeWatermarkMs = saved.lastPosMs > initialPosMs
        ? saved.lastPosMs
        : null;
    if (matchedIndex >= 0) {
      final existing = _playHistory[matchedIndex];
      final restoredMs = max(existing.listenedMs, saved.listenedMs);
      if (restoredMs != existing.listenedMs) {
        _playHistory[matchedIndex] = existing.copyWith(listenedMs: restoredMs);
      }
      _trackedSessionEventIndex = matchedIndex;
      _trackedSessionCommitted = true;
      _trackedSessionListenedMs = restoredMs;
      _checkpointMs = existing.listenedMs;
    } else {
      _trackedSessionEventIndex = -1;
      _trackedSessionCommitted = false;
      _trackedSessionListenedMs = saved.listenedMs;
      _checkpointMs = 0;
    }
  }

  void _persistActivePlaySession() {
    final track = _trackedSessionTrack;
    final startedAt = _trackedSessionStartedAt;
    if (track == null || startedAt == null || options.flag('private')) return;
    if (_trackedSessionListenedMs <= 0 && !_trackedSessionCommitted) return;
    final posMs =
        _lastSessionSamplePosMs ?? positionNotifier.value.inMilliseconds;
    _sessionWrite = _storage
        .saveActivePlaySession(
          trackId: track.id,
          startedAtMs: startedAt.millisecondsSinceEpoch,
          listenedMs: _trackedSessionListenedMs,
          lastPosMs: posMs < 0 ? 0 : posMs,
          committed: _trackedSessionCommitted,
        )
        .catchError((Object _) {});
  }

  void _handlePositionForHistory(Duration pos) {
    if (options.flag('private')) return;
    final track = _currentTrack;
    if (track == null || _historySeeking || _audioHandler.isMutatingQueue)
      return;
    final posMs = pos.inMilliseconds;
    if (!_isPlaying) {
      if (_trackedSessionTrack?.id == track.id) _lastSessionSamplePosMs = posMs;
      return;
    }
    if (_trackedSessionTrack?.id != track.id) {
      _flushActivePlaySession(reset: true);
      // A restored queue can begin well into the song.
      _startPlaySession(track, posMs <= 1000 ? 0 : posMs);
    }
    final elapsed = _sampleClock.elapsedMilliseconds;
    _sampleClock
      ..reset()
      ..start();
    final prevPosMs = _lastSessionSamplePosMs ?? posMs;
    final delta = posMs - prevPosMs;
    _lastSessionSamplePosMs = posMs;
    // Delayed callbacks during background playback can span several seconds.
    // A discontinuity alone is never evidence of another play.
    if (delta <= 0 || (delta > 4000 && delta > elapsed + 500)) return;
    var effectiveDelta = delta;
    final watermark = _sessionResumeWatermarkMs;
    if (watermark != null) {
      if (posMs <= watermark) return;
      if (prevPosMs < watermark) {
        effectiveDelta = posMs - watermark;
      }
      _sessionResumeWatermarkMs = null;
    }
    if (effectiveDelta <= 0) return;
    _addListeningTime(track, effectiveDelta);
  }

  void _addListeningTime(AudioTrack track, int delta) {
    _trackedSessionListenedMs += delta;
    if (_trackedSessionCommitted) {
      final event = _playHistory[_trackedSessionEventIndex];
      _playHistory[_trackedSessionEventIndex] = event.copyWith(
        listenedMs: _trackedSessionListenedMs,
      );
      if (_trackedSessionListenedMs ~/ 5000 != event.listenedMs ~/ 5000) {
        rewindProgress.value++;
      }
      if (_trackedSessionListenedMs - _checkpointMs >= 30000)
        _checkpointHistory();
      return;
    }
    final durMs = track.durationMs > 0
        ? track.durationMs
        : durationNotifier.value.inMilliseconds;
    const thresholdMs = 30000;
    if (durMs > 0 && durMs < thresholdMs) return;
    if (_trackedSessionListenedMs >= thresholdMs) {
      _trackedSessionCommitted = true;
      final genre = track.parsedGenres.isNotEmpty
          ? track.parsedGenres.first
          : _catalogScanService
                .getCachedAlbum(track.album, track.artist)
                ?.genre;
      final event = PlayEvent(
        trackId: track.id,
        title: track.title,
        artist: track.artist,
        album: track.album,
        genre: genre,
        artists: track.allArtists,
        durationMs: durMs,
        listenedMs: _trackedSessionListenedMs,
        playedAt: _trackedSessionStartedAt ?? DateTime.now(),
      );
      _playHistory.add(event);
      _trackedSessionEventIndex = _playHistory.length - 1;
      _checkpointHistory();
      notifyListeners();
    }
  }

  void _finishListening(String trackId, Duration? duration) {
    final track = _trackedSessionTrack;
    if (track == null || track.id != trackId) return;
    // The position stream may end just before the actual last frame.
    final endMs = duration?.inMilliseconds ?? track.durationMs;
    final remaining = endMs - (_lastSessionSamplePosMs ?? endMs);
    if (!_historySeeking &&
        !options.flag('private') &&
        remaining > 0 &&
        remaining <= 1000) {
      _addListeningTime(track, remaining);
    }
    _flushActivePlaySession(reset: true);
  }

  void _checkpointHistory() {
    _persistActivePlaySession();
    if (!_trackedSessionCommitted || _checkpointMs == _trackedSessionListenedMs)
      return;
    _checkpointMs = _trackedSessionListenedMs;
    _historyWrite = _storage.savePlayHistory(_playHistory).catchError((
      Object error,
    ) {
      debugPrint('Rewind save failed: $error');
      if (!_disposed) _checkpointMs = 0;
    });
  }

  void _flushActivePlaySession({
    required bool reset,
    bool clearSavedSession = true,
  }) {
    _checkpointHistory();
    _sampleClock
      ..stop()
      ..reset();
    if (reset) {
      _checkpointMs = 0;
      _trackedSessionTrack = null;
      _trackedSessionStartedAt = null;
      _trackedSessionListenedMs = 0;
      _lastSessionSamplePosMs = null;
      _sessionResumeWatermarkMs = null;
      _trackedSessionCommitted = false;
      _trackedSessionEventIndex = -1;
      if (clearSavedSession) {
        _sessionWrite = _storage.clearActivePlaySession().catchError(
          (Object _) {},
        );
      }
    }
  }

  Future<void> saveCustomLibraryOrder(
    String section,
    Iterable<String> ids,
  ) async {
    final ordered = ids.toSet();
    ordered.addAll(_customLibraryOrders[section] ?? const []);
    final snapshot = ordered.toList();
    _customLibraryOrders[section] = snapshot;
    _cachedFilteredSortedTracks = null;
    _invalidateCollectionSortCaches();
    notifyListeners();
    await _storage.saveCustomLibraryOrder(section, snapshot);
  }

  List<T> _applyCustomLibraryOrder<T>(
    String section,
    List<T> items,
    String Function(T) keyOf,
  ) {
    final byKey = {for (final item in items) keyOf(item): item};
    return [
      for (final key in _customLibraryOrders[section] ?? const <String>[])
        ?byKey.remove(key),
      ...byKey.values,
    ];
  }

  CollectionViewMode collectionViewMode(String section) =>
      _collectionViewModes[section] ?? CollectionViewMode.list;

  CollectionSortField collectionSortField(String section) =>
      _collectionSortFields[section] ?? CollectionSortField.recents;

  bool collectionSortAscending(String section) {
    final field = collectionSortField(section);
    final defaultAscending =
        field == CollectionSortField.alphabetical ||
        field == CollectionSortField.artist;
    return defaultAscending != (_collectionSortReversed[section] ?? false);
  }

  Future<void> toggleCollectionSortDirection(String section) async {
    final reversed = !(_collectionSortReversed[section] ?? false);
    _collectionSortReversed[section] = reversed;
    _invalidateCollectionSortCaches();
    notifyListeners();
    await _storage.saveCollectionSortReversed(section, reversed);
  }

  Future<void> toggleCollectionViewMode(String section) async {
    final next = collectionViewMode(section) == CollectionViewMode.list
        ? CollectionViewMode.grid
        : CollectionViewMode.list;
    _collectionViewModes[section] = next;
    await _storage.saveCollectionViewMode(section, next);
    notifyListeners();
  }

  Future<void> setCollectionSortField(
    String section,
    CollectionSortField field,
  ) async {
    if (field == CollectionSortField.custom &&
        (_customLibraryOrders[section]?.isNotEmpty != true)) {
      final keys = switch (section) {
        'playlists' => sortedPlaylists.map((item) => item.id),
        'albums' => sortedAlbums.map((item) => item.identityKey),
        'artists' => sortedArtists.map((item) => item.id),
        _ => const <String>[],
      };
      await saveCustomLibraryOrder(section, keys);
    }
    _collectionSortFields[section] = field;
    _invalidateCollectionSortCaches();
    await _storage.saveCollectionSortField(section, field);
    notifyListeners();
  }

  Future<void> markPlaylistPlayed(String playlistId) async {
    await _recordRecentPlay(['playlist:$playlistId']);
  }

  Future<void> _recordRecentPlay(List<String> keys) async {
    if (options.flag('private')) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final k in keys) {
      if (k.isNotEmpty) _recentPlayTimestamps[k] = now;
    }
    if (_recentPlayTimestamps.length > 300) {
      final sorted = _recentPlayTimestamps.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      _recentPlayTimestamps = Map.fromEntries(sorted.take(250));
    }
    _invalidateCollectionSortCaches();
    await _storage.saveRecentPlayTimestamps(_recentPlayTimestamps);
  }

  List<Playlist> get sortedPlaylists {
    final cached = _cachedSortedPlaylists;
    if (cached != null) return cached;
    final list = List<Playlist>.from(_playlists);
    final field = collectionSortField('playlists');
    if (field == CollectionSortField.custom) {
      return _cachedSortedPlaylists = _applyCustomLibraryOrder(
        'playlists',
        list,
        (item) => item.id,
      );
    }
    list.sort((a, b) {
      switch (field) {
        case CollectionSortField.custom:
          return 0;
        case CollectionSortField.recents:
          final ra =
              _recentPlayTimestamps['playlist:${a.id}'] ??
              a.updatedAt.millisecondsSinceEpoch;
          final rb =
              _recentPlayTimestamps['playlist:${b.id}'] ??
              b.updatedAt.millisecondsSinceEpoch;
          final cmp = rb.compareTo(ra);
          return cmp != 0
              ? cmp
              : a.name.toLowerCase().compareTo(b.name.toLowerCase());
        case CollectionSortField.recentlyAdded:
          final cmp = b.createdAt.compareTo(a.createdAt);
          return cmp != 0
              ? cmp
              : a.name.toLowerCase().compareTo(b.name.toLowerCase());
        case CollectionSortField.mostTracks:
          final cmp = tracksForPlaylist(b).length
              .compareTo(tracksForPlaylist(a).length);
          return cmp != 0
              ? cmp
              : a.name.toLowerCase().compareTo(b.name.toLowerCase());
        case CollectionSortField.alphabetical:
        case CollectionSortField.artist:
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      }
    });
    return _cachedSortedPlaylists =
        (_collectionSortReversed['playlists'] ?? false)
        ? list.reversed.toList()
        : list;
  }

  int _newestTrackMs(List<AudioTrack> tracks) {
    var newest = 0;
    for (final t in tracks) {
      final ms = t.dateAdded.millisecondsSinceEpoch;
      if (ms > newest) newest = ms;
    }
    return newest;
  }

  List<AlbumGroup> get sortedAlbums {
    final cached = _cachedSortedAlbums;
    if (cached != null) return cached;
    final list = List<AlbumGroup>.from(albums);
    final field = collectionSortField('albums');
    if (field == CollectionSortField.custom) {
      return _cachedSortedAlbums = _applyCustomLibraryOrder(
        'albums',
        list,
        (item) => item.identityKey,
      );
    }
    list.sort((a, b) {
      switch (field) {
        case CollectionSortField.custom:
          return 0;
        case CollectionSortField.recents:
          final ra =
              _recentPlayTimestamps['album:${CatalogScanService.albumKey(a.name, a.artist)}'] ??
              0;
          final rb =
              _recentPlayTimestamps['album:${CatalogScanService.albumKey(b.name, b.artist)}'] ??
              0;
          if (ra != rb) return rb.compareTo(ra);
          final na = _newestTrackMs(a.tracks);
          final nb = _newestTrackMs(b.tracks);
          if (na != nb) return nb.compareTo(na);
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        case CollectionSortField.recentlyAdded:
          final cmp = _newestTrackMs(b.tracks)
              .compareTo(_newestTrackMs(a.tracks));
          return cmp != 0
              ? cmp
              : a.name.toLowerCase().compareTo(b.name.toLowerCase());
        case CollectionSortField.mostTracks:
          final cmp = b.tracks.length.compareTo(a.tracks.length);
          return cmp != 0
              ? cmp
              : a.name.toLowerCase().compareTo(b.name.toLowerCase());
        case CollectionSortField.artist:
          final cmp = a.artist.toLowerCase().compareTo(b.artist.toLowerCase());
          return cmp != 0
              ? cmp
              : a.name.toLowerCase().compareTo(b.name.toLowerCase());
        case CollectionSortField.alphabetical:
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      }
    });
    return _cachedSortedAlbums = (_collectionSortReversed['albums'] ?? false)
        ? list.reversed.toList()
        : list;
  }

  List<ArtistGroup> get sortedArtists {
    final cached = _cachedSortedArtists;
    if (cached != null) return cached;
    final list = List<ArtistGroup>.from(artists);
    final field = collectionSortField('artists');
    if (field == CollectionSortField.custom) {
      return _cachedSortedArtists = _applyCustomLibraryOrder(
        'artists',
        list,
        (item) => item.id,
      );
    }
    list.sort((a, b) {
      switch (field) {
        case CollectionSortField.custom:
          return 0;
        case CollectionSortField.recents:
          final ra = _recentPlayTimestamps[_recentArtistKey(a.name, a.id)] ?? 0;
          final rb = _recentPlayTimestamps[_recentArtistKey(b.name, b.id)] ?? 0;
          if (ra != rb) return rb.compareTo(ra);
          final na = _newestTrackMs(a.tracks);
          final nb = _newestTrackMs(b.tracks);
          if (na != nb) return nb.compareTo(na);
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        case CollectionSortField.recentlyAdded:
          final cmp = _newestTrackMs(b.tracks)
              .compareTo(_newestTrackMs(a.tracks));
          return cmp != 0
              ? cmp
              : a.name.toLowerCase().compareTo(b.name.toLowerCase());
        case CollectionSortField.mostTracks:
          final cmp = b.tracks.length.compareTo(a.tracks.length);
          return cmp != 0
              ? cmp
              : a.name.toLowerCase().compareTo(b.name.toLowerCase());
        case CollectionSortField.alphabetical:
        case CollectionSortField.artist:
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      }
    });
    return _cachedSortedArtists = (_collectionSortReversed['artists'] ?? false)
        ? list.reversed.toList()
        : list;
  }

  List<AudioTrack> get favoriteTracks =>
      _tracks.where((t) => _favoriteIds.contains(t.id)).toList();

  bool isFavorite(String trackId) => _favoriteIds.contains(trackId);

  List<AudioTrack> get filteredSortedTracks {
    final cached = _cachedFilteredSortedTracks;
    if (cached != null) return cached;

    final query = _searchQuery.trim().toLowerCase();
    final filtered = query.isEmpty
        ? List<AudioTrack>.from(_tracks)
        : _tracks.where((t) {
            return t.title.toLowerCase().contains(query) ||
                t.artist.toLowerCase().contains(query) ||
                t.album.toLowerCase().contains(query) ||
                t.format.toLowerCase().contains(query);
          }).toList();

    if (_sortField == LibrarySortField.custom) {
      return _cachedFilteredSortedTracks = _applyCustomLibraryOrder(
        'songs',
        filtered,
        (track) => track.id,
      );
    }
    filtered.sort((a, b) {
      int cmp;
      switch (_sortField) {
        case LibrarySortField.custom:
          return 0;
        case LibrarySortField.title:
          cmp = a.title.toLowerCase().compareTo(b.title.toLowerCase());
        case LibrarySortField.artist:
          cmp = a.artist.toLowerCase().compareTo(b.artist.toLowerCase());
        case LibrarySortField.album:
          cmp = a.album.toLowerCase().compareTo(b.album.toLowerCase());
        case LibrarySortField.dateAdded:
          cmp = -AudioTrack.compareRecentlyAdded(a, b);
        case LibrarySortField.format:
          cmp = a.format.compareTo(b.format);
        case LibrarySortField.duration:
          cmp = a.durationMs.compareTo(b.durationMs);
      }
      return _sortAscending ? cmp : -cmp;
    });
    _cachedFilteredSortedTracks = filtered;
    return filtered;
  }

  /// Groups tracks into albums, merging collaboration/multi-artist tracks that
  /// belong to the same album (same folder or overlapping artists) while keeping
  /// unrelated same-titled albums in different folders separate.
  static List<List<AudioTrack>> groupTracksIntoAlbums(List<AudioTrack> tracks) {
    final byTitle = <String, List<AudioTrack>>{};
    for (final track in tracks) {
      final normTitle = track.album.trim().toLowerCase();
      if (normTitle.isEmpty || normTitle == 'unknown album') {
        final key = 'unknown::${track.primaryArtistId}';
        byTitle.putIfAbsent(key, () => []).add(track);
      } else {
        byTitle.putIfAbsent(normTitle, () => []).add(track);
      }
    }

    final mergedGroups = <List<AudioTrack>>[];
    for (final bucket in byTitle.values) {
      if (bucket.length <= 1) {
        mergedGroups.add(bucket);
        continue;
      }

      // Cluster tracks within the same album title: merge if same folder OR
      // if they share any artist in `allArtists`.
      final clusters = <List<AudioTrack>>[];
      final clusterFolders = <Set<String>>[];
      final clusterArtists = <Set<String>>[];
      final clusterIdentities = <Map<String, String>>[];

      for (final track in bucket) {
        final folder = track.folderPath.trim().toLowerCase();
        final identities = {
          for (final credit in track.artistCredits)
            if (credit.name.toLowerCase() != 'unknown artist')
              AudioTrack.normalizeArtistName(credit.name): credit.id,
        };
        final artists = identities.values.toSet();
        bool conflicts(Map<String, String> a, Map<String, String> b) =>
            a.entries.any(
              (entry) =>
                  b.containsKey(entry.key) && b[entry.key] != entry.value,
            );

        final matchingIndices = <int>[];
        final matchingIdentities = Map<String, String>.of(identities);
        for (var i = 0; i < clusters.length; i++) {
          final sameFolder =
              folder.isNotEmpty && clusterFolders[i].contains(folder);
          final sharedArtist = artists.any(
            (a) => clusterArtists[i].contains(a),
          );
          if ((sameFolder || sharedArtist) &&
              !conflicts(matchingIdentities, clusterIdentities[i])) {
            matchingIndices.add(i);
            matchingIdentities.addAll(clusterIdentities[i]);
          }
        }

        if (matchingIndices.isEmpty) {
          clusters.add([track]);
          clusterFolders.add({if (folder.isNotEmpty) folder});
          clusterArtists.add(Set<String>.from(artists));
          clusterIdentities.add(identities);
        } else {
          final primary = matchingIndices.first;
          clusters[primary].add(track);
          if (folder.isNotEmpty) clusterFolders[primary].add(folder);
          clusterArtists[primary].addAll(artists);
          clusterIdentities[primary].addAll(identities);

          // Merge any additional clusters bridged by this track.
          for (var j = matchingIndices.length - 1; j >= 1; j--) {
            final other = matchingIndices[j];
            clusters[primary].addAll(clusters[other]);
            clusterFolders[primary].addAll(clusterFolders[other]);
            clusterArtists[primary].addAll(clusterArtists[other]);
            clusterIdentities[primary].addAll(clusterIdentities[other]);
            clusters.removeAt(other);
            clusterFolders.removeAt(other);
            clusterArtists.removeAt(other);
            clusterIdentities.removeAt(other);
          }
        }
      }

      mergedGroups.addAll(clusters);
    }

    return mergedGroups;
  }

  List<AlbumGroup> get albums {
    final cached = _cachedAlbums;
    if (cached != null) return cached;

    final query = _searchQuery.trim().toLowerCase();
    final grouped = groupTracksIntoAlbums(_tracks);

    final result = <AlbumGroup>[];
    for (final list in grouped) {
      list.sort(
        (a, b) => (a.trackNumber ?? 999).compareTo(b.trackNumber ?? 999),
      );
      final art = list
          .map((t) => t.artworkPath)
          .whereType<String>()
          .firstOrNull;
      final albumName = list.first.album;

      // Pick the most frequent primary track.artist as canonical album artist.
      final artistCounts = <String, int>{};
      for (final t in list) {
        artistCounts[t.artist] = (artistCounts[t.artist] ?? 0) + 1;
      }
      final artistName = artistCounts.entries
          .reduce((a, b) => b.value > a.value ? b : a)
          .key;

      final artistId = list
          .firstWhere((track) => track.artist == artistName)
          .primaryArtistId;
      final scan = _canUseAlbumNameCatalog(albumName, artistName)
          ? _catalogScanService.getCachedAlbum(albumName, artistName)
          : null;
      final customRelease =
          _storage.loadCustomAlbumReleaseType(
            _albumMetadataKey(albumName, artistName, artistId),
          ) ??
          list
              .map((track) => track.releaseType)
              .whereType<String>()
              .firstOrNull;
      final customYear = customAlbumReleaseYearFor(
        albumName,
        artistName,
        artistId: artistId,
      );
      final localGenre = _mostFrequentGenre(list);
      final group = AlbumGroup(
        name: albumName,
        artist: artistName,
        tracks: list,
        artworkPath: art,
        genre: localGenre ?? scan?.genre,
        detectedReleaseType: scan?.effectiveReleaseType,
        customReleaseType: customRelease,
        customReleaseYear: customYear,
        detectedTrackCount: scan?.trackCount,
        releaseDate: scan?.releaseDate,
        detectedAlbumArtists: scan?.albumArtists ?? const [],
      );

      if (query.isNotEmpty &&
          !group.name.toLowerCase().contains(query) &&
          !group.displayArtist.toLowerCase().contains(query)) {
        continue;
      }
      result.add(group);
    }

    result.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    _cachedAlbums = result;
    return result;
  }

  List<ArtistGroup> get artists {
    final query = _searchQuery.trim().toLowerCase();
    final groups = _allArtistGroups;
    return query.isEmpty
        ? groups
        : groups
              .where((group) => group.name.toLowerCase().contains(query))
              .toList();
  }

  static Map<String, ({String name, List<AudioTrack> tracks})>
  groupTracksByArtistId(List<AudioTrack> tracks) {
    final groups = <String, ({String name, List<AudioTrack> tracks})>{};
    for (final track in tracks) {
      for (final credit in track.artistCredits) {
        groups
            .putIfAbsent(credit.id, () => (name: credit.name, tracks: []))
            .tracks
            .add(track);
      }
    }
    return groups;
  }

  List<ArtistGroup> get _allArtistGroups {
    final cached = _cachedArtists;
    if (cached != null) return cached;

    final groups = groupTracksByArtistId(_tracks);
    final idsByName = <String, Set<String>>{};
    for (final entry in groups.entries) {
      idsByName
          .putIfAbsent(
            AudioTrack.normalizeArtistName(entry.value.name),
            () => {},
          )
          .add(entry.key);
    }
    final result = groups.entries.map((entry) {
      final id = entry.key;
      final artistName = entry.value.name;
      final allowNameLookup =
          AudioTrack.isLegacyArtistId(id) &&
          idsByName[AudioTrack.normalizeArtistName(artistName)]!.length == 1;
      final list = entry.value.tracks
        ..sort(
          (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
        );
      final albumCount = list.map((t) => t.album).toSet().length;
      final customPhoto = customArtistPhotoFor(artistName, artistId: id);
      final fetchedPhoto = allowNameLookup
          ? _cachedArtistPhoto(artistName)
          : null;
      final art =
          customPhoto ??
          fetchedPhoto ??
          list.map((t) => t.artworkPath).whereType<String>().firstOrNull;
      final genres = _collectArtistGenres(
        artistName,
        list,
        artistId: id,
        allowNameLookup: allowNameLookup,
      );
      return ArtistGroup(
        name: artistName,
        identityId: id,
        tracks: list,
        albumCount: albumCount,
        artworkPath: art,
        genres: genres,
      );
    }).toList();

    result.sort((a, b) {
      final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      return byName == 0 ? a.id.compareTo(b.id) : byName;
    });
    _cachedArtists = result;
    return result;
  }

  ArtistGroup? artistById(String id) =>
      _allArtistGroups.where((artist) => artist.id == id).firstOrNull;

  ArtistGroup? uniqueArtistNamed(String name) {
    final key = AudioTrack.normalizeArtistName(name);
    final matches = _allArtistGroups
        .where((artist) => AudioTrack.normalizeArtistName(artist.name) == key)
        .take(2)
        .toList();
    return matches.length == 1 ? matches.single : null;
  }

  String? _mostFrequentGenre(List<AudioTrack> tracks) {
    final counts = <String, int>{};
    final display = <String, String>{};
    for (final t in tracks) {
      for (final g in t.parsedGenres) {
        final lower = g.toLowerCase();
        counts[lower] = (counts[lower] ?? 0) + 1;
        display.putIfAbsent(lower, () => g);
      }
    }
    if (counts.isEmpty) return null;
    final top = counts.entries.reduce((a, b) => b.value > a.value ? b : a);
    return display[top.key];
  }

  String _artistStorageKey(String artistName, String? artistId) =>
      artistId == null || AudioTrack.isLegacyArtistId(artistId)
      ? CatalogScanService.artistKey(artistName)
      : artistId;

  final Set<String> _existingFileCache = <String>{};
  final Map<String, String?> _sidecarCanvasCache = <String, String?>{};
  final Map<String, String?> _folderCanvasCache = <String, String?>{};
  List<AudioTrack>? _albumCandidateArtistsSource;
  Map<String, Set<String>> _albumCandidateArtistsIndex = const {};

  bool _cachedFileExists(String path) {
    if (_existingFileCache.contains(path)) return true;
    final exists = File(path).existsSync();
    if (exists) _existingFileCache.add(path);
    return exists;
  }

  void _invalidateFileCaches() {
    _existingFileCache.clear();
    _sidecarCanvasCache.clear();
    _folderCanvasCache.clear();
    AnimatedCanvasCache.invalidateFilePath(null);
  }

  Set<String> _candidateArtistsForAlbum(String albumName) {
    if (!identical(_albumCandidateArtistsSource, _tracks)) {
      final index = <String, Set<String>>{};
      for (final track in _tracks) {
        final key = CatalogScanService.normalizeKey(track.album);
        index.putIfAbsent(key, () => <String>{}).add(track.artist);
      }
      _albumCandidateArtistsIndex = index;
      _albumCandidateArtistsSource = _tracks;
    }
    return _albumCandidateArtistsIndex[CatalogScanService.normalizeKey(
          albumName,
        )] ??
        const <String>{};
  }

  String _recentArtistKey(String name, String id) =>
      'artist:${_artistStorageKey(name, id)}';

  String? customArtistPhotoFor(String artistName, {String? artistId}) {
    final id = artistId ?? uniqueArtistNamed(artistName)?.id;
    if (id == null) return null;
    final path = _storage.loadCustomArtistPhoto(
      _artistStorageKey(artistName, id),
    );
    if (path == null || path.isEmpty || !_cachedFileExists(path)) {
      return null;
    }
    return path;
  }

  String? autoFetchedArtistPhotoFor(String artistName, {String? artistId}) {
    if (!_canUseNameCatalog(artistName, artistId)) return null;
    return _cachedArtistPhoto(artistName);
  }

  /// Returns a stream-only Apple Music HTTPS HLS URL for the artist's video
  /// profile when enabled, online, and not overridden by a custom artist photo.
  /// Never returns local file paths.
  String? artistVideoStreamUrlFor(
    String artistName, {
    String? artistId,
    bool preferWide = false,
  }) {
    if (!_artistVideoProfileEnabled || !options.online) return null;
    if (!_canUseNameCatalog(artistName, artistId)) return null;
    if (customArtistPhotoFor(artistName, artistId: artistId) != null) {
      return null;
    }
    final cached = _catalogScanService.getCachedArtist(artistName);
    if (cached == null) return null;
    final url = preferWide
        ? (cached.videoProfileWideStreamUrl ?? cached.videoProfileStreamUrl)
        : (cached.videoProfileStreamUrl ?? cached.videoProfileWideStreamUrl);
    if (url == null || !url.startsWith('https://')) return null;
    return url;
  }

  /// Secondary stream URL candidate (alternate aspect) if primary fails.
  String? artistVideoFallbackUrlFor(
    String artistName, {
    String? artistId,
    bool preferWide = false,
  }) {
    final primary = artistVideoStreamUrlFor(
      artistName,
      artistId: artistId,
      preferWide: preferWide,
    );
    if (primary == null) return null;
    final cached = _catalogScanService.getCachedArtist(artistName);
    if (cached == null) return null;
    final alt = preferWide
        ? cached.videoProfileStreamUrl
        : cached.videoProfileWideStreamUrl;
    if (alt == null || alt == primary || !alt.startsWith('https://')) {
      return null;
    }
    return alt;
  }

  String? _cachedArtistPhoto(String artistName) {
    final cached = _catalogScanService.getCachedArtist(artistName);
    final path = cached?.imagePath;
    if (path == null || path.isEmpty || !_cachedFileExists(path)) {
      return null;
    }
    _storage.touchDownload(path);
    return path;
  }

  bool _canUseNameCatalog(String artistName, String? artistId) {
    final artist = uniqueArtistNamed(artistName);
    return artist != null &&
        AudioTrack.isLegacyArtistId(artist.id) &&
        (artistId == null || artistId == artist.id);
  }

  String? customArtistGenreFor(String artistName, {String? artistId}) {
    final id = artistId ?? uniqueArtistNamed(artistName)?.id;
    if (id == null) return null;
    final genre = _storage.loadCustomArtistGenre(
      _artistStorageKey(artistName, id),
    );
    if (genre == null || genre.trim().isEmpty) return null;
    return genre.trim();
  }

  List<String> _collectArtistGenres(
    String artistName,
    List<AudioTrack> tracks, {
    required String artistId,
    required bool allowNameLookup,
  }) {
    final customGenre = customArtistGenreFor(artistName, artistId: artistId);
    if (customGenre != null) {
      final seen = <String>{};
      final customList = <String>[];
      for (final part in customGenre.split(RegExp(r'[;/,|]'))) {
        final cleaned = part.trim();
        if (cleaned.isEmpty) continue;
        if (seen.add(cleaned.toLowerCase())) {
          customList.add(cleaned);
        }
      }
      if (customList.isNotEmpty) return customList;
    }

    final localCounts = <String, int>{};
    final localDisplay = <String, String>{};

    void addTo(
      Map<String, int> counts,
      Map<String, String> display,
      String raw,
      int weight,
    ) {
      final cleaned = raw.trim();
      if (cleaned.isEmpty) return;
      final lower = cleaned.toLowerCase();
      if (lower == 'music' || lower == 'unknown' || lower == 'other') return;
      counts[lower] = (counts[lower] ?? 0) + weight;
      display.putIfAbsent(lower, () => cleaned);
    }

    // Embedded track genres from the audio files always take priority over
    // online auto-scan genres so clearing app data or re-scanning never
    // overrides user-edited genre tags.
    for (final t in tracks) {
      for (final g in t.parsedGenres) {
        addTo(localCounts, localDisplay, g, 1);
      }
    }
    if (localCounts.isNotEmpty) {
      final sortedKeys = localCounts.keys.toList()
        ..sort((a, b) => (localCounts[b] ?? 0).compareTo(localCounts[a] ?? 0));
      return sortedKeys.map((k) => localDisplay[k]!).toList();
    }

    final counts = <String, int>{};
    final display = <String, String>{};
    final seenAlbums = <String>{};
    for (final t in tracks) {
      if (allowNameLookup && seenAlbums.add(t.album)) {
        final albumScan = _catalogScanService.getCachedAlbum(
          t.album,
          artistName,
        );
        if (albumScan?.genre != null) {
          addTo(counts, display, albumScan!.genre!, 3);
        }
      }
    }

    final artistScan = allowNameLookup
        ? _catalogScanService.getCachedArtist(artistName)
        : null;
    if (artistScan != null) {
      for (final g in artistScan.genres) {
        addTo(counts, display, g, 4);
      }
    }

    final sortedKeys = counts.keys.toList()
      ..sort((a, b) => (counts[b] ?? 0).compareTo(counts[a] ?? 0));
    return sortedKeys.map((k) => display[k]!).toList();
  }

  /// Finds albums by other primary artists where [artistName] appears as a
  /// collaborator or featured artist in track artist or title tags.
  static List<AlbumGroup> findAppearsOnAlbums(
    List<AudioTrack> allTracks,
    List<AlbumGroup> allAlbums,
    String artistName,
  ) {
    final clean = artistName.trim();
    if (clean.isEmpty || clean == 'Unknown Artist') return const [];

    final pattern = RegExp(
      r'(?:^|[\s,&;/(\[\-])' + RegExp.escape(clean) + r'(?:$|[\s,&;/\)\]\-])',
      caseSensitive: false,
    );
    final lowerSelf = clean.toLowerCase();

    final albumKeys = <String>{};
    for (final track in allTracks) {
      if (track.artist.trim().toLowerCase() == lowerSelf) continue;
      final matchedCollaborator = track.allArtists.any(
        (a) => a.toLowerCase() == lowerSelf,
      );
      if (matchedCollaborator ||
          pattern.hasMatch(track.artist) ||
          pattern.hasMatch(track.title)) {
        albumKeys.add('${track.album}::${track.artist}');
      }
    }
    if (albumKeys.isEmpty) return const [];

    return allAlbums.where((album) {
      if (album.artist.trim().toLowerCase() == lowerSelf) return false;
      return albumKeys.contains('${album.name}::${album.artist}');
    }).toList();
  }

  List<FolderGroup> get folders {
    final cached = _cachedFolders;
    if (cached != null) return cached;

    final map = <String, List<AudioTrack>>{};
    for (final track in _tracks) {
      map.putIfAbsent(track.folderPath, () => []).add(track);
    }
    final result = map.entries.map((entry) {
      final list = List<AudioTrack>.from(
        entry.value,
      )..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
      return FolderGroup(
        path: entry.key,
        name: p.basename(entry.key).isEmpty ? entry.key : p.basename(entry.key),
        tracks: list,
      );
    }).toList();

    result.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    _cachedFolders = result;
    return result;
  }

  void _bindStreams() {
    _audioHandler.onNaturalEnd = _finishListening;
    _audioHandler.onHistorySeek = (position) {
      _historySeeking = position == null;
      _lastSessionSamplePosMs = position?.inMilliseconds;
      _sessionResumeWatermarkMs = null;
      _sampleClock.reset();
    };
    _audioHandler.onBeforeTaskRemoved = () async {
      _flushActivePlaySession(reset: false);
      await Future.wait([_historyWrite, _sessionWrite, _persistQueueState()]);
    };

    _subs.add(
      _audioHandler.playingStream.listen((playing) {
        if (_isPlaying == playing) return;
        _isPlaying = playing;
        if (!playing) AnimatedCanvasCache.setPlayingSource(null);
        if (playing) loadDeferredTrack();
        if (!playing) {
          _flushActivePlaySession(reset: false);
          unawaited(_persistQueueState());
        } else {
          prewarmCurrentCanvasIfClosed();
        }
        notifyListeners();
      }),
    );

    _subs.add(
      _audioHandler.positionStream.listen((pos) {
        if (_pendingPlaybackQueue != null) return;
        positionNotifier.value = pos;
        _handlePositionForHistory(pos);
        if (_isInitialized &&
            _isPlaying &&
            _persistentQueue &&
            !_restoringQueue) {
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          if (nowMs - _lastQueuePosSavedMs >= 30000) {
            _lastQueuePosSavedMs = nowMs;
            unawaited(_persistQueueState());
          }
        }
      }),
    );

    _subs.add(
      _audioHandler.durationStream.listen((dur) {
        if (_pendingPlaybackQueue != null) return;
        if (dur != null) {
          durationNotifier.value = dur;
        }
      }),
    );

    _subs.add(
      _audioHandler.currentIndexStream.listen((_) {
        if (_pendingPlaybackQueue != null || _audioHandler.isMutatingQueue)
          return;
        final nextTrack = _audioHandler.currentTrack;
        final changed = nextTrack?.id != _currentTrack?.id;
        _currentTrack = nextTrack;
        if (_currentTrack != null && _currentTrack!.durationMs > 0) {
          durationNotifier.value = Duration(
            milliseconds: _currentTrack!.durationMs,
          );
        }
        if (changed && _currentTrack != null) {
          unawaited(_onTrackActivated(_currentTrack!));
        }
        if (changed) {
          if (_isInitialized && !_restoringQueue && _currentTrack != null) {
            unawaited(_persistQueueState());
          }
          notifyListeners();
        }
      }),
    );

    _subs.add(
      _audioHandler.playbackState.listen((state) {
        final nextShuffle = state.shuffleMode == AudioServiceShuffleMode.all;
        final loading =
            state.processingState == AudioProcessingState.loading ||
            state.processingState == AudioProcessingState.buffering;
        final stopped =
            (state.processingState == AudioProcessingState.idle ||
                state.processingState == AudioProcessingState.completed) &&
            !state.playing &&
            _isPlaying;
        if (_repeatMode != state.repeatMode ||
            _shuffleEnabled != nextShuffle ||
            _isPlaybackLoading != loading ||
            stopped) {
          if (stopped) {
            _isPlaying = false;
            _flushActivePlaySession(reset: false);
          }
          _isPlaybackLoading = loading;
          _repeatMode = state.repeatMode;
          _shuffleEnabled = nextShuffle;
          notifyListeners();
        }
      }),
    );

    _subs.add(
      _audioHandler.shuffleModeEnabledStream.listen((enabled) {
        if (_shuffleEnabled != enabled) {
          _shuffleEnabled = enabled;
          notifyListeners();
        }
      }),
    );

    _subs.add(
      _audioHandler.loopModeStream.listen((mode) {
        final nextRepeat = switch (mode.name) {
          'one' => AudioServiceRepeatMode.one,
          'all' => AudioServiceRepeatMode.all,
          _ => AudioServiceRepeatMode.none,
        };
        if (_repeatMode != nextRepeat) {
          _repeatMode = nextRepeat;
          notifyListeners();
        }
      }),
    );

    _subs.add(
      _audioHandler.sleepRemainingStream.listen((remaining) {
        if (_sleepRemaining?.inSeconds != remaining?.inSeconds ||
            (_sleepRemaining == null) != (remaining == null)) {
          _sleepRemaining = remaining;
          notifyListeners();
        }
      }),
    );
  }

  Future<void> initialize() async {
    _viewState = LibraryViewState.loading;
    _errorMessage = null;
    notifyListeners();

    try {
      _showPlayerAudioSpecs = _storage.loadShowPlayerAudioSpecs();
      _colorMiniPlayer = _storage.loadColorMiniPlayer();
      _persistentQueue = _storage.loadPersistentQueue();
      _autoFetchLyrics = _storage.loadAutoFetchLyrics();
      _animatedCanvasEnabled = _storage.loadAnimatedCanvasEnabled();
      _artistVideoProfileEnabled = _storage.loadArtistVideoProfileEnabled();
      _lyricsOffsetMs = _storage.loadLyricsOffsetMs();
      _favoriteIds = _storage.loadFavorites();
      _watchedFolders = _storage.loadWatchedFolders();
      _reloadLibraryPreferences();
      _recentPlayTimestamps = _storage.loadRecentPlayTimestamps();
      _recentSearches = _storage.loadRecentSearches();
      if (_recentSearches.length == StorageService.recentSearchLimit) {
        await _storage.saveRecentSearches(_recentSearches);
      }
      _hiddenAlbumKeys = _storage.loadHiddenAlbums();
      _shuffledContextKeys = _storage.loadShuffledContexts();
      _userName = _storage.loadUserName();
      _userBio = _storage.loadUserBio();
      final savedAvatar = _storage.loadUserAvatarPath();
      _userAvatarPath = (savedAvatar != null && File(savedAvatar).existsSync())
          ? savedAvatar
          : null;
      final savedBanner = _storage.loadUserBannerPath();
      _userBannerPath = (savedBanner != null && File(savedBanner).existsSync())
          ? savedBanner
          : null;
      _onboardingCompleted = _storage.loadOnboardingCompleted();
      _lastHistoryBackupAt = _storage.loadLastBackupAt();
      _eqEnabled = _storage.loadEqEnabled();
      _eqPresetName = _storage.loadEqPresetName();
      _eqBands = _storage.loadEqBands();

      await _catalogScanService.loadCache();
      _audioHandler.configureOutput(options);
      await options.monitor(_networkChanged);
      _applyFilters(await _storage.loadTracks());
      _invalidateLibraryCache();
      _playlists = await _storage.loadPlaylists();
      _playHistory = await _storage.loadPlayHistory();

      await pruneMissingTracks();

      await _audioHandler.configureEqualizer(
        enabled: _eqEnabled,
        gainsDb: _eqBands,
      );

      if (_persistentQueue && _tracks.isNotEmpty) {
        final restoration = _restorePersistentQueue();
        _queueRestoration = restoration;
        try {
          await restoration;
        } finally {
          _queueRestoration = null;
        }
      }
      _isInitialized = true;

      _viewState = _tracks.isEmpty
          ? LibraryViewState.empty
          : LibraryViewState.data;
    } catch (e) {
      _isInitialized = true;
      _errorMessage = 'Could not load your local music library.';
      _viewState = LibraryViewState.error;
    }
    notifyListeners();
    if (_tracks.isEmpty) {
      unawaited(
        _storage.saveTagSchemaVersion(StorageService.currentTagSchemaVersion),
      );
    } else {
      if (_storage.loadTagSchemaVersion() <
          StorageService.currentTagSchemaVersion) {
        unawaited(_migrateLibraryTrackTags());
      }
    }
    unawaited(_prepareDownloads());
    _scheduleStartupScan();
  }

  void _scheduleStartupScan() {
    if (_disposed || !_onboardingCompleted || !options.flag('startup')) return;
    if (!_isAppForeground) {
      _pendingStartupScan = true;
      return;
    }
    _pendingStartupScan = false;
    if (_activeSilentStartupScan != null || _isScanning || _isDeletingTrack) {
      return;
    }
    _startupScanTimer?.cancel();
    _startupScanTimer = null;
    if (_startupScanDelay > Duration.zero) {
      _startupScanTimer = Timer(_startupScanDelay, () {
        _startupScanTimer = null;
        if (_disposed || !_isAppForeground || !options.flag('startup')) return;
        unawaited(scanDeviceMusic(onlyNew: true, silent: true));
      });
    } else {
      unawaited(scanDeviceMusic(onlyNew: true, silent: true));
    }
  }

  /// Re-reads local metadata tags once after parser upgrades (preserving track IDs,
  /// favorites, playlists, and custom artwork) so existing files get multi-artist
  /// `performers`, `genre`, and `trackTotal` tags automatically.
  Future<void> _migrateLibraryTrackTags() async {
    try {
      final snapshot = List<AudioTrack>.from(_tracks);
      final originalById = {for (final track in snapshot) track.id: track};
      final refreshedByPath = {
        for (final track in await _scanner.refreshLibraryTags(snapshot))
          track.filePath: track,
      };
      _tracks = _tracks
          .map(
            (t) => identical(t, originalById[t.id])
                ? refreshedByPath[t.filePath] ?? t
                : t,
          )
          .toList();
      final updatedById = {for (final track in _tracks) track.id: track};
      if (_currentTrack != null) {
        _currentTrack = updatedById[_currentTrack!.id] ?? _currentTrack;
      }
      _audioHandler.updateTracksMetadata(updatedById);
      _invalidateLibraryCache();
      await _migrateArtistOverrides();
      await _storage.saveTracks(_indexedTracks);
      await _storage.saveTagSchemaVersion(
        StorageService.currentTagSchemaVersion,
      );
      notifyListeners();
    } catch (_) {
      // Keep existing library intact if migration fails transiently.
    }
  }

  Future<void> _migrateArtistOverrides() async {
    final groups = groupTracksByArtistId(_tracks);
    final idsByName = <String, List<String>>{};
    for (final entry in groups.entries) {
      final key = CatalogScanService.artistKey(entry.value.name);
      idsByName.putIfAbsent(key, () => []).add(entry.key);
    }
    for (final entry in idsByName.entries) {
      if (entry.value.length != 1) continue;
      final id = entry.value.single;
      if (AudioTrack.isLegacyArtistId(id)) continue;
      final photo = _storage.loadCustomArtistPhoto(entry.key);
      final genre = _storage.loadCustomArtistGenre(entry.key);
      if (photo != null && _storage.loadCustomArtistPhoto(id) == null) {
        await _storage.saveCustomArtistPhoto(id, photo);
      }
      if (genre != null && _storage.loadCustomArtistGenre(id) == null) {
        await _storage.saveCustomArtistGenre(id, genre);
      }
    }
    _invalidateLibraryCache();
  }

  Future<int> scanDeviceMusic({bool onlyNew = false, bool silent = false}) async {
    if (silent) {
      if (_disposed ||
          !_isAppForeground ||
          _isScanning ||
          _isDeletingTrack ||
          !options.flag('startup')) {
        return 0;
      }
      final existing = _activeSilentStartupScan;
      if (existing != null) return existing;
      final run = _runSilentStartupScan();
      _activeSilentStartupScan = run;
      return run;
    }
    final activeStartup = _activeSilentStartupScan;
    if (activeStartup != null) {
      await activeStartup;
    }
    if (_isScanning || _isDeletingTrack) return 0;
    _isScanning = true;
    _errorMessage = null;
    if (_tracks.isEmpty) {
      _viewState = LibraryViewState.loading;
    }
    notifyListeners();

    try {
      final granted = await _scanner.ensureAudioPermission();
      if (!granted) {
        _isScanning = false;
        _errorMessage = 'Audio storage permission is required to scan folders.';
        _viewState = _tracks.isEmpty
            ? LibraryViewState.error
            : LibraryViewState.data;
        notifyListeners();
        return -1;
      }

      final selectedFolders = List<String>.of(_watchedFolders);
      final dirs = selectedFolders.isNotEmpty
          ? selectedFolders
          : await _scanner.existingDefaultDirectories();

      if (dirs.isEmpty) {
        _isScanning = false;
        _viewState = _tracks.isEmpty
            ? LibraryViewState.empty
            : LibraryViewState.data;
        notifyListeners();
        return 0;
      }

      final List<AudioTrack> scanned;
      Set<String>? unchanged;
      if (onlyNew) {
        final result = await _scanner.scanNewFilesWithPresence(
          dirs,
          _indexedTracks.map((t) => t.filePath).toSet(),
        );
        scanned = result.added;
        unchanged = result.present;
      } else if (_indexedTracks.isEmpty) {
        scanned = await _scanner.scanDirectories(dirs);
      } else {
        final delta = await _scanner.scanChanges(dirs, _indexedTracks);
        scanned = delta.changed;
        unchanged = delta.unchanged;
      }
      final addedCount = scanned.isEmpty ? 0 : _mergeTracks(scanned);
      if (scanned.isNotEmpty) {
        await _storage.saveTracks(_indexedTracks);
        await _storage.saveTagSchemaVersion(
          StorageService.currentTagSchemaVersion,
        );
      }
      await pruneMissingTracks(withinFolders: dirs, knownPresent: unchanged);

      _isScanning = false;
      _viewState = _tracks.isEmpty
          ? LibraryViewState.empty
          : LibraryViewState.data;
      notifyListeners();
      if (scanned.isNotEmpty && _tracks.isNotEmpty) {
        final visiblePaths = {for (final t in _tracks) t.filePath};
        final imported = {
          for (final t in scanned)
            if (visiblePaths.contains(t.filePath)) t.filePath,
        };
        if (imported.isNotEmpty) {
          unawaited(autoScanCatalog(importedPaths: imported));
          unawaited(autoDownloadLyrics(importedPaths: imported));
        }
      }
      return addedCount;
    } catch (_) {
      _isScanning = false;
      _errorMessage = 'Failed while scanning audio directories.';
      _viewState = _tracks.isEmpty
          ? LibraryViewState.error
          : LibraryViewState.data;
      notifyListeners();
      return -1;
    }
  }

  Future<int> _runSilentStartupScan() async {
    final token = _libraryResetToken;
    bool aborted() =>
        _disposed ||
        _isScanning ||
        _isDeletingTrack ||
        token != _libraryResetToken ||
        !options.flag('startup');

    try {
      if (aborted() || !_isAppForeground) return 0;
      if (!await _scanner.hasAudioPermission()) return 0;
      if (aborted() || !_isAppForeground) return 0;

      final selectedFolders = List<String>.of(_watchedFolders);
      final dirs = selectedFolders.isNotEmpty
          ? selectedFolders
          : await _scanner.existingDefaultDirectories();
      if (dirs.isEmpty || aborted() || !_isAppForeground) return 0;

      final known = {for (final t in _indexedTracks) t.filePath};
      final result = await _scanner.scanNewFilesWithPresence(dirs, known);
      if (aborted()) return 0;

      final scanned = result.added;
      var addedCount = 0;
      if (scanned.isNotEmpty) {
        addedCount = _mergeTracks(scanned);
        await _storage.saveTracks(_indexedTracks);
        await _storage.saveTagSchemaVersion(
          StorageService.currentTagSchemaVersion,
        );
      }

      if (aborted()) return addedCount;
      final pruned = await pruneMissingTracks(
        withinFolders: dirs,
        knownPresent: result.present,
      );

      if (aborted()) return addedCount;
      if (scanned.isNotEmpty || pruned > 0) {
        _viewState = _tracks.isEmpty
            ? LibraryViewState.empty
            : LibraryViewState.data;
        notifyListeners();
      }
      if (scanned.isNotEmpty && _tracks.isNotEmpty && _isAppForeground) {
        final visiblePaths = {for (final t in _tracks) t.filePath};
        final imported = {
          for (final t in scanned)
            if (visiblePaths.contains(t.filePath)) t.filePath,
        };
        if (imported.isNotEmpty) {
          unawaited(autoScanCatalog(importedPaths: imported));
          unawaited(autoDownloadLyrics(importedPaths: imported));
        }
      }
      return addedCount;
    } catch (_) {
      return 0;
    } finally {
      _activeSilentStartupScan = null;
    }
  }

  Future<int> importAudioFiles() async {
    if (_isImporting || _isDeletingTrack) return 0;
    _isImporting = true;
    notifyListeners();
    try {
      final imported = await _scanner.importFiles();
      if (imported.isEmpty) return 0;
      final paths = <String>{};
      final addedCount = _mergeTracks(imported, newPaths: paths);
      await _storage.saveTracks(_indexedTracks);
      _viewState = _tracks.isEmpty
          ? LibraryViewState.empty
          : LibraryViewState.data;
      notifyListeners();
      if (paths.isNotEmpty) {
        unawaited(autoScanCatalog(importedPaths: paths));
        unawaited(autoDownloadLyrics(importedPaths: paths));
      }
      return addedCount;
    } catch (_) {
      return -1;
    } finally {
      _isImporting = false;
      notifyListeners();
    }
  }

  Future<int> addAndScanFolder() async {
    final folder = await _scanner.pickFolder();
    if (folder == null || folder.isEmpty || _isScanning || _isDeletingTrack)
      return 0;

    if (!_watchedFolders.contains(folder)) {
      _watchedFolders = [..._watchedFolders, folder];
      await _storage.saveWatchedFolders(_watchedFolders);
    }

    _isScanning = true;
    notifyListeners();
    try {
      final indexed = _indexedTracks;
      final scanned = indexed.isEmpty
          ? await _scanner.scanDirectories([folder])
          : (await _scanner.scanChanges([folder], indexed)).changed;
      final paths = scanned.map((track) => track.filePath).toSet();
      final addedCount = scanned.isEmpty ? 0 : _mergeTracks(scanned);
      if (scanned.isNotEmpty) await _storage.saveTracks(_indexedTracks);
      _isScanning = false;
      _viewState = _tracks.isEmpty
          ? LibraryViewState.empty
          : LibraryViewState.data;
      notifyListeners();
      if (paths.isNotEmpty) {
        unawaited(autoScanCatalog(importedPaths: paths));
        unawaited(autoDownloadLyrics(importedPaths: paths));
      }
      return addedCount;
    } catch (_) {
      _isScanning = false;
      notifyListeners();
      return -1;
    }
  }

  int _mergeTracks(List<AudioTrack> incoming, {Set<String>? newPaths}) {
    final byPath = {for (final t in _indexedTracks) t.filePath: t};
    var added = 0;
    for (final track in incoming) {
      final existing = byPath[track.filePath];
      if (existing == null) {
        added++;
        newPaths?.add(track.filePath);
        byPath[track.filePath] = track;
      } else {
        byPath[track.filePath] = track.copyWith(
          id: existing.id,
          dateAdded: existing.dateAdded,
          artworkPath: existing.artworkPath ?? track.artworkPath,
          localArtistId: existing.localArtistId,
          embeddedArtistIds:
              track.embeddedArtistIds.isEmpty && track.artist == existing.artist
              ? existing.embeddedArtistIds
              : track.embeddedArtistIds,
        );
      }
    }
    _applyFilters(byPath.values.toList());
    _invalidateLibraryCache();
    return added;
  }

  Future<({bool deleted, String? error})> deleteTrackFromDevice(
    AudioTrack confirmedTrack,
  ) async {
    if (_isScanning || _isImporting || _isPruningMissing || _isDeletingTrack) {
      return (
        deleted: false,
        error: 'Wait for the current library operation to finish.',
      );
    }
    final track = _tracks
        .where((item) => item.id == confirmedTrack.id)
        .firstOrNull;
    if (track == null || track.filePath != confirmedTrack.filePath) {
      return (
        deleted: false,
        error: 'The original file is no longer in the library.',
      );
    }
    final path = p.normalize(track.filePath);
    final extension = p.extension(path).toLowerCase();
    if (!p.isAbsolute(path) ||
        !kSupportedAudioExtensions.any((ext) => extension == '.$ext') ||
        (Platform.isAndroid && path.startsWith('/data/'))) {
      return (
        deleted: false,
        error: 'Choose the original audio file from its device folder before deleting it.',
      );
    }

    _isDeletingTrack = true;
    var fileDeleted = false;
    try {
      if (!await _ensureTagWritePermission()) {
        return (
          deleted: false,
          error: 'Allow file access in Android Settings, then try again.',
        );
      }
      await _deleteAudioFile(path);
      fileDeleted = true;
      unawaited(_notifyMediaScanner([path]));
      final removedIds = {
        for (final item in _tracks)
          if (p.equals(p.normalize(item.filePath), path)) item.id,
      };
      await _removeTracksFromLibrary(removedIds);
      return (deleted: true, error: null);
    } on FileSystemException catch (error) {
      return (
        deleted: fileDeleted,
        error: fileDeleted
            ? 'The file was deleted. Some library entries could not be refreshed.'
            : error.message,
      );
    } catch (_) {
      return (
        deleted: fileDeleted,
        error: fileDeleted
            ? 'The file was deleted. Some library entries could not be refreshed.'
            : 'Could not delete the audio file.',
      );
    } finally {
      _isDeletingTrack = false;
    }
  }

  static Future<void> _deleteAudioFile(String path) =>
      runAudioFileEdit(() async {
        final type = await FileSystemEntity.type(path, followLinks: false);
        if (type != FileSystemEntityType.file) {
          throw const FileSystemException(
            'The original audio file could not be found.',
          );
        }
        await File(path).delete();
      });

  Future<void> removeTrack(String trackId) async {
    _tracks = _tracks.where((t) => t.id != trackId).toList();
    _invalidateLibraryCache();
    _favoriteIds.remove(trackId);
    _playlists = _playlists
        .map(
          (pl) => pl.copyWith(
            trackIds: pl.trackIds.where((id) => id != trackId).toList(),
          ),
        )
        .toList();
    await _storage.saveTracks(_indexedTracks);
    await _storage.saveFavorites(_favoriteIds);
    await _storage.savePlaylists(_playlists);
    _viewState = _tracks.isEmpty
        ? LibraryViewState.empty
        : LibraryViewState.data;
    notifyListeners();
  }

  Future<void> clearLibrary() async {
    _libraryResetToken++;
    _startupScanTimer?.cancel();
    _startupScanTimer = null;
    _pendingStartupScan = false;
    _filteredOut = [];
    _tracks = [];
    _invalidateLibraryCache();
    _watchedFolders = [];
    await _storage.saveTracks(_indexedTracks);
    await _storage.saveWatchedFolders(_watchedFolders);
    await _audioHandler.stop();
    _currentTrack = null;
    _viewState = LibraryViewState.empty;
    notifyListeners();
  }

  void setSearchQuery(String value) {
    if (_searchQuery == value) return;
    _searchQuery = value;
    _invalidateLibraryCache();
    notifyListeners();
  }

  Future<void> setSort(LibrarySortField field, {bool? ascending}) async {
    if (field == LibrarySortField.custom &&
        (_customLibraryOrders['songs']?.isNotEmpty != true)) {
      await saveCustomLibraryOrder(
        'songs',
        filteredSortedTracks.map((track) => track.id),
      );
    }
    _sortField = field;
    _sortAscending = ascending ?? _sortAscending;
    _cachedFilteredSortedTracks = null;
    await _storage.saveSortField(_sortField);
    await _storage.saveSortAscending(_sortAscending);
    notifyListeners();
  }

  Future<void> toggleThemeMode() async {
    _isAmoledDark = !_isAmoledDark;
    await _storage.saveIsAmoledDark(_isAmoledDark);
    notifyListeners();
  }

  Future<void> setAmoledDark(bool value) async {
    _isAmoledDark = value;
    await _storage.saveIsAmoledDark(_isAmoledDark);
    notifyListeners();
  }

  Future<void> toggleFavorite(String trackId) async {
    if (_favoriteIds.contains(trackId)) {
      _favoriteIds.remove(trackId);
    } else {
      _favoriteIds.add(trackId);
    }
    await _storage.saveFavorites(_favoriteIds);
    notifyListeners();
  }

  Future<void> setFavoritesForTracks(
    Iterable<String> trackIds,
    bool favorite,
  ) async {
    var changed = false;
    for (final id in trackIds) {
      if (favorite) {
        if (_favoriteIds.add(id)) changed = true;
      } else {
        if (_favoriteIds.remove(id)) changed = true;
      }
    }
    if (!changed) return;
    await _storage.saveFavorites(_favoriteIds);
    notifyListeners();
  }

  // Playlist CRUD
  Future<Playlist> createPlaylist(
    String name, {
    List<String>? initialTrackIds,
  }) async {
    final now = DateTime.now();
    final playlist = Playlist(
      id: now.microsecondsSinceEpoch.toString(),
      name: name.trim(),
      trackIds: initialTrackIds ?? [],
      createdAt: now,
      updatedAt: now,
    );
    _playlists = [..._playlists, playlist];
    _invalidateCollectionSortCaches();
    await _storage.savePlaylists(_playlists);
    notifyListeners();
    return playlist;
  }

  Future<void> renamePlaylist(String playlistId, String newName) async {
    _playlists = _playlists.map((pl) {
      if (pl.id == playlistId) {
        return pl.copyWith(name: newName.trim(), updatedAt: DateTime.now());
      }
      return pl;
    }).toList();
    _invalidateCollectionSortCaches();
    await _storage.savePlaylists(_playlists);
    notifyListeners();
  }

  Future<void> updatePlaylistImage(
    String playlistId,
    String? artworkPath,
  ) async {
    final cleaned = artworkPath?.trim();
    _playlists = _playlists.map((pl) {
      if (pl.id == playlistId) {
        return pl.copyWith(
          artworkPath: (cleaned == null || cleaned.isEmpty) ? null : cleaned,
          clearArtwork: cleaned == null || cleaned.isEmpty,
          updatedAt: DateTime.now(),
        );
      }
      return pl;
    }).toList();
    _invalidateCollectionSortCaches();
    await _storage.savePlaylists(_playlists);
    notifyListeners();
  }

  Future<void> deletePlaylist(String playlistId) async {
    _playlists = _playlists.where((pl) => pl.id != playlistId).toList();
    _invalidateCollectionSortCaches();
    await _storage.savePlaylists(_playlists);
    notifyListeners();
  }

  Future<void> addTrackToPlaylist(String playlistId, String trackId) async {
    await addTracksToPlaylist(playlistId, [trackId]);
  }

  Future<int> addTracksToPlaylist(
    String playlistId,
    Iterable<String> trackIds,
  ) async {
    var addedCount = 0;
    _playlists = _playlists.map((pl) {
      if (pl.id == playlistId) {
        final existing = pl.trackIds.toSet();
        final toAdd = <String>[];
        for (final id in trackIds) {
          if (existing.add(id)) {
            toAdd.add(id);
          }
        }
        if (toAdd.isEmpty) return pl;
        addedCount = toAdd.length;
        return pl.copyWith(
          trackIds: [...pl.trackIds, ...toAdd],
          updatedAt: DateTime.now(),
        );
      }
      return pl;
    }).toList();
    if (addedCount > 0) {
      _invalidateCollectionSortCaches();
      await _storage.savePlaylists(_playlists);
      notifyListeners();
    }
    return addedCount;
  }

  Future<void> removeTrackFromPlaylist(
    String playlistId,
    String trackId,
  ) async {
    await removeTracksFromPlaylist(playlistId, [trackId]);
  }

  Future<void> removeTracksFromPlaylist(
    String playlistId,
    Iterable<String> trackIds,
  ) async {
    final removeSet = trackIds.toSet();
    if (removeSet.isEmpty) return;
    _playlists = _playlists.map((pl) {
      if (pl.id == playlistId) {
        return pl.copyWith(
          trackIds: pl.trackIds.where((id) => !removeSet.contains(id)).toList(),
          updatedAt: DateTime.now(),
        );
      }
      return pl;
    }).toList();
    _invalidateCollectionSortCaches();
    await _storage.savePlaylists(_playlists);
    notifyListeners();
  }

  List<AudioTrack> tracksForPlaylist(Playlist playlist) {
    final byId = {for (final t in _tracks) t.id: t};
    return playlist.trackIds
        .map((id) => byId[id])
        .whereType<AudioTrack>()
        .toList();
  }

  // Playback controls
  /// Removes any indexed tracks whose underlying audio files were deleted from
  /// device storage, keeping favorites, playlists, and the active queue in sync.
  Future<int> pruneMissingTracks({
    List<String>? withinFolders,
    Set<String>? knownPresent,
  }) async {
    if (_isPruningMissing || _isDeletingTrack || _tracks.isEmpty) return 0;
    _isPruningMissing = true;
    try {
      final snapshot = withinFolders == null
          ? List<AudioTrack>.of(_tracks)
          : _tracks
                .where(
                  (track) => withinFolders.any(
                    (folder) => p.isWithin(
                      p.normalize(folder),
                      p.normalize(track.filePath),
                    ),
                  ),
                )
                .toList();
      final normalizedPresent = knownPresent == null
          ? null
          : {for (final path in knownPresent) p.normalize(path)};
      final toCheck = <({String id, String path})>[];
      var anyExisting = false;

      for (final track in snapshot) {
        if (normalizedPresent?.contains(p.normalize(track.filePath)) == true) {
          anyExisting = true;
          continue;
        }
        toCheck.add((id: track.id, path: track.filePath));
      }

      if (toCheck.isEmpty) return 0;

      final confirmedIds = await Isolate.run(
        () => _findMissingTrackIds(toCheck, anyExisting),
      );
      if (_disposed || confirmedIds.isEmpty) return 0;

      await _removeTracksFromLibrary(confirmedIds);
      return confirmedIds.length;
    } catch (_) {
      return 0;
    } finally {
      _isPruningMissing = false;
    }
  }

  static Set<String> _findMissingTrackIds(
    List<({String id, String path})> toCheck,
    bool initialAnyExisting,
  ) {
    final missing = <({String id, String path})>[];
    var anyExisting = initialAnyExisting;

    for (final entry in toCheck) {
      if (entry.path.isNotEmpty && File(entry.path).existsSync()) {
        anyExisting = true;
      } else {
        missing.add(entry);
      }
    }

    if (missing.isEmpty) return const {};

    // Guard against transient unmounted storage or revoked permissions: only
    // remove a missing track if storage is clearly accessible.
    final confirmedIds = <String>{};
    for (final entry in missing) {
      if (anyExisting || entry.path.isEmpty) {
        confirmedIds.add(entry.id);
        continue;
      }
      final parent = File(entry.path).parent;
      if (parent.existsSync() || parent.parent.existsSync()) {
        confirmedIds.add(entry.id);
      }
    }
    return confirmedIds;
  }

  Future<void> _removeTracksFromLibrary(Set<String> confirmedIds) async {
    if (confirmedIds.isEmpty) return;
    _tracks = _tracks.where((t) => !confirmedIds.contains(t.id)).toList();
    _invalidateLibraryCache();
    await _storage.saveTracks(_indexedTracks);

    final prevFavLen = _favoriteIds.length;
    _favoriteIds.removeWhere(confirmedIds.contains);
    if (_favoriteIds.length != prevFavLen) {
      await _storage.saveFavorites(_favoriteIds);
    }

    var playlistsChanged = false;
    _playlists = _playlists.map((pl) {
      final filtered = pl.trackIds
          .where((id) => !confirmedIds.contains(id))
          .toList();
      if (filtered.length == pl.trackIds.length) return pl;
      playlistsChanged = true;
      return pl.copyWith(trackIds: filtered, updatedAt: DateTime.now());
    }).toList();
    if (playlistsChanged) {
      await _storage.savePlaylists(_playlists);
    }

    final prevSearchLen = _recentSearches.length;
    _recentSearches.removeWhere(
      (item) =>
          item.type == RecentSearchType.track && confirmedIds.contains(item.id),
    );
    if (_recentSearches.length != prevSearchLen) {
      await _storage.saveRecentSearches(_recentSearches);
    }

    final queueSnapshot = _audioHandler.currentTracks;
    if (queueSnapshot.isNotEmpty) {
      var queueChanged = false;
      for (var i = queueSnapshot.length - 1; i >= 0; i--) {
        if (confirmedIds.contains(queueSnapshot[i].id)) {
          await _audioHandler.removeQueueItemAt(i);
          queueChanged = true;
        }
      }
      if (queueChanged) {
        _currentTrack = _audioHandler.currentTrack;
        unawaited(_persistQueueState());
      }
    } else if (_currentTrack != null &&
        confirmedIds.contains(_currentTrack!.id)) {
      _currentTrack = null;
    }

    if (_tracks.isEmpty) {
      _viewState = LibraryViewState.empty;
    }
    notifyListeners();
  }

  Future<void> playTracks(
    List<AudioTrack> tracks, {
    int initialIndex = 0,
    bool shuffle = false,
    bool respectShuffle = true,
    bool pickRandomStartWhenShuffled = false,
    PlaybackSource? source,
  }) async {
    if (tracks.isEmpty) return;
    _playbackSource = source;

    // Zero synchronous disk I/O on tap; missing files are handled safely on
    // dispatch error via pruneMissingTracks().
    final safeIdx = initialIndex.clamp(0, tracks.length - 1);
    final tappedId = tracks[safeIdx].id;
    final existing = tracks.where((t) => t.filePath.isNotEmpty).toList();
    if (existing.isEmpty) return;
    final resolved = existing.indexWhere((t) => t.id == tappedId);
    final clampedInitial = resolved >= 0 ? resolved : 0;

    final contextKey = source?.contextKey;
    final contextShuffled =
        contextKey != null && _shuffledContextKeys.contains(contextKey);
    final shouldShuffle = shuffle || (respectShuffle && contextShuffled);
    _shuffleEnabled = shouldShuffle;
    List<AudioTrack> queuedTracks;
    int startIndex;
    if (shouldShuffle && existing.length > 1) {
      final rng = Random();
      final chosenIndex = pickRandomStartWhenShuffled
          ? rng.nextInt(existing.length)
          : clampedInitial;
      final chosen = existing[chosenIndex];
      final rest = <AudioTrack>[
        for (var i = 0; i < existing.length; i++)
          if (i != chosenIndex) existing[i],
      ]..shuffle(rng);
      queuedTracks = [chosen, ...rest];
      startIndex = 0;
    } else {
      queuedTracks = existing;
      startIndex = clampedInitial;
    }

    _scheduleTrackSwitch(queuedTracks, startIndex, (index) async {
      _audioHandler.setShuffleFlagOnly(shouldShuffle);
      await _audioHandler.playTrackList(
        queuedTracks,
        initialIndex: index,
        unshuffledSource: existing,
      );
    }, directSelection: true);
  }

  void _scheduleTrackSwitch(
    List<AudioTrack> queue,
    int index,
    Future<void> Function(int) dispatch, {
    bool activate = true,
    bool directSelection = false,
  }) {
    final firstTap =
        _pendingPlaybackQueue == null &&
        (!_selectionClock.isRunning ||
            _selectionClock.elapsedMilliseconds >= 230);
    _selectionClock
      ..reset()
      ..start();
    _audioDispatchTimer?.cancel();
    if (activate) {
      _activationDebounceTimer?.cancel();
      _activationToken++;
    }
    final token = ++_audioDispatchToken;
    _pendingPlaybackQueue = queue;
    _pendingPlaybackIndex = index;
    _pendingPlaybackDispatch = dispatch;
    final target = queue[index];
    if (activate && _trackedSessionTrack != null)
      _flushActivePlaySession(reset: true);
    if (_currentTrack?.id != target.id) {
      _currentTrack = target;
      _streamWarmTimer?.cancel();
      _streamWarmTimer = null;
      _nextColorTimer?.cancel();
      _nextColorTimer = null;
      _edgeBlendToken++;
      _pendingBlend = null;
      final cachedPalette = _paletteService.getCachedPalette(
        target.artworkPath,
      );
      if (cachedPalette != null) {
        _currentArtworkColors = cachedPalette;
      } else if (target.artworkPath == null || target.artworkPath!.isEmpty) {
        _currentArtworkColors = ArtworkPaletteService.defaultPalette;
      }
      final cachedEdge = _paletteService.getCachedEdgeBlendColor(
        target.artworkPath,
      );
      _currentArtworkEdgeColor = cachedEdge;
      _currentEdgeBlendSourceKey = null;
      _syncTrackCanvasState(target, allowAsyncWork: false);
      _currentEdgeBlendPalette =
          _paletteService.getCachedEdgeBlendPalette(currentTallCanvasPath) ??
          _paletteService.getCachedEdgeBlendPalette(target.artworkPath);
    }
    _currentTrack = target;
    positionNotifier.value = Duration.zero;
    durationNotifier.value = Duration(milliseconds: target.durationMs);
    notifyListeners();

    // Direct picks get a head start. Next/Previous and burst taps share
    // the normal prewarm delay unless the user explicitly opens Now Playing.
    if (activate && _isAppForeground && _animatedCanvasEnabled) {
      final source = currentPreferredCanvasPath;
      AnimatedCanvasCache.selectSource(source, playing: _isPlaying);
      if (directSelection && firstTap) {
        scheduleMicrotask(() {
          if (!_disposed && token == _audioDispatchToken)
            _prepareSelectedArtwork();
        });
      }
    }
    _audioDispatchTimer = Timer(const Duration(milliseconds: 90), () {
      unawaited(
        _dispatchTrackSwitch(
          token,
          activate
              ? () => dispatch(index)
              : () => _audioHandler.seek(Duration.zero),
          activate: activate,
        ),
      );
    });
  }

  Future<void> _dispatchTrackSwitch(
    int token,
    Future<void> Function() dispatch, {
    required bool activate,
  }) async {
    await _queueRestoration;
    try {
      await _audioDispatchInFlight;
    } catch (_) {
      // A newer request can proceed after an older switch fails.
    }
    if (token != _audioDispatchToken) return;

    final operation = Future<void>.sync(dispatch);
    _audioDispatchInFlight = operation;
    var completed = false;
    try {
      await operation;
      completed = true;
    } catch (_) {
      if (token == _audioDispatchToken) unawaited(pruneMissingTracks());
    } finally {
      if (_audioDispatchInFlight == operation) _audioDispatchInFlight = null;
      if (token == _audioDispatchToken) {
        _pendingPlaybackQueue = null;
        _pendingPlaybackIndex = null;
        _pendingPlaybackDispatch = null;
        final live = _audioHandler.currentTrack;
        if (completed && live != null) {
          final changed = live.id != _currentTrack?.id;
          _currentTrack = live;
          positionNotifier.value = _audioHandler.livePosition;
          durationNotifier.value =
              _audioHandler.liveDuration ??
              Duration(milliseconds: live.durationMs);
          if (activate || changed) unawaited(_onTrackActivated(live));
          notifyListeners();
        }
      }
    }
  }

  /// Maximum number of songs included in a randomized radio queue (Quick Play,
  /// Search, Recent Search, etc.).
  static const int maxRandomQueueLength = 75;

  /// Plays the selected song first, followed by up to [maxRandomQueueLength] - 1
  /// remaining playable tracks in [pool] (or the full library when omitted) in
  /// pure random order.
  Future<void> playSmartRadio(
    AudioTrack seed, {
    PlaybackSource? source,
    List<AudioTrack>? pool,
    int maxTracks = maxRandomQueueLength,
  }) async {
    final queue = buildRandomQueue(
      seed,
      pool ?? _tracks,
      maxTracks: maxTracks,
    );
    await playTracks(
      queue,
      initialIndex: 0,
      respectShuffle: false,
      source: source,
    );
  }

  /// Builds a randomized queue starting with [seed] followed by up to
  /// [maxTracks] - 1 unique playable tracks from [pool] in shuffled order.
  static List<AudioTrack> buildRandomQueue(
    AudioTrack seed,
    List<AudioTrack> pool, {
    Random? random,
    int maxTracks = maxRandomQueueLength,
  }) {
    final seen = <String>{seed.id};
    final rest = <AudioTrack>[];
    for (final track in pool) {
      if (track.filePath.isEmpty) continue;
      if (seen.add(track.id)) {
        rest.add(track);
      }
    }
    rest.shuffle(random ?? Random());
    final maxAdditional = maxTracks <= 1 ? 0 : maxTracks - 1;
    final capped = rest.length > maxAdditional
        ? rest.sublist(0, maxAdditional)
        : rest;
    return <AudioTrack>[seed, ...capped];
  }

  static String? _genreFamily(String rawGenre) {
    final g = rawGenre.trim().toLowerCase();
    if (g.isEmpty) return null;
    if (g.contains('r&b') ||
        g.contains('rnb') ||
        g.contains('soul') ||
        g.contains('funk') ||
        g.contains('motown')) {
      return 'rnb_soul';
    }
    if (g.contains('hip-hop') ||
        g.contains('hip hop') ||
        g.contains('rap') ||
        g.contains('trap') ||
        g.contains('drill')) {
      return 'hiphop';
    }
    if (g.contains('pop') || g.contains('disco')) {
      return 'pop';
    }
    if (g.contains('rock') ||
        g.contains('metal') ||
        g.contains('punk') ||
        g.contains('alternative') ||
        g.contains('indie') ||
        g.contains('grunge')) {
      return 'rock_alt';
    }
    if (g.contains('electronic') ||
        g.contains('edm') ||
        g.contains('house') ||
        g.contains('techno') ||
        g.contains('dance') ||
        g.contains('ambient') ||
        g.contains('lo-fi') ||
        g.contains('lofi')) {
      return 'electronic';
    }
    if (g.contains('jazz') || g.contains('blues') || g.contains('bossa')) {
      return 'jazz_blues';
    }
    if (g.contains('country') ||
        g.contains('folk') ||
        g.contains('acoustic') ||
        g.contains('americana')) {
      return 'folk_country';
    }
    if (g.contains('classical') ||
        g.contains('soundtrack') ||
        g.contains('orchestral') ||
        g.contains('score')) {
      return 'classical';
    }
    if (g.contains('latin') ||
        g.contains('reggaeton') ||
        g.contains('salsa') ||
        g.contains('afrobeat')) {
      return 'latin_afro';
    }
    return null;
  }

  static List<AudioTrack> _spaceArtists(
    List<AudioTrack> tracks, {
    required String seedArtistId,
  }) {
    final byArtist = <String, ListQueue<int>>{};
    for (final (index, track) in tracks.indexed) {
      byArtist
          .putIfAbsent(track.primaryArtistId, ListQueue<int>.new)
          .add(index);
    }

    // Track each artist's highest-ranked remaining song.
    final heads = SplayTreeMap<int, String>.of({
      for (final entry in byArtist.entries) entry.value.first: entry.key,
    });
    final spaced = <AudioTrack>[];
    var lastArtist = seedArtistId;
    while (heads.isNotEmpty) {
      final first = heads.firstKey()!;
      final pick = heads[first] == lastArtist
          ? heads.firstKeyAfter(first) ?? first
          : first;
      final artist = heads.remove(pick)!;
      final remaining = byArtist[artist]!..removeFirst();
      if (remaining.isNotEmpty) heads[remaining.first] = artist;
      spaced.add(tracks[pick]);
      lastArtist = artist;
    }
    return spaced;
  }

  /// Ranks a local queue for Smart Mix while keeping the selected seed first.
  static List<AudioTrack> buildSmartRadioQueue(
    AudioTrack seed,
    List<AudioTrack> library, {
    Map<String, Set<String>> genresByTrackId = const {},
    Map<String, int> playCounts = const {},
    Set<String> favoriteIds = const {},
    Set<String> recentlyPlayedIds = const {},
    Random? random,
  }) {
    final rng = random ?? Random();

    Set<String> genresOf(AudioTrack t) {
      final explicit = genresByTrackId[t.id];
      if (explicit != null && explicit.isNotEmpty) return explicit;
      return {for (final g in t.parsedGenres) g.toLowerCase()};
    }

    Set<String> familiesOf(Set<String> genres) {
      final out = <String>{};
      for (final g in genres) {
        final f = _genreFamily(g);
        if (f != null) out.add(f);
      }
      return out;
    }

    final seedGenres = genresOf(seed);
    final seedFamilies = familiesOf(seedGenres);
    final seedArtists = {
      for (final credit in seed.artistCredits)
        if (credit.name.trim().toLowerCase() != 'unknown artist') credit.id,
    };
    final seen = {seed.id};

    final tier1 =
        <AudioTrack>[]; // Exact genre match (or family + related artist)
    final tier2 =
        <AudioTrack>[]; // Same genre family or related/featured artist
    final tier3 = <AudioTrack>[]; // Remaining library fallback

    for (final t in library) {
      if (t.filePath.isEmpty || !seen.add(t.id)) continue;
      final tGenres = genresOf(t);
      final tFamilies = familiesOf(tGenres);

      final exactGenre =
          seedGenres.isNotEmpty && tGenres.any(seedGenres.contains);
      final familyMatch =
          seedFamilies.isNotEmpty && tFamilies.any(seedFamilies.contains);
      final artistOverlap = t.artistCredits.any(
        (credit) => seedArtists.contains(credit.id),
      );

      if (exactGenre || (familyMatch && artistOverlap)) {
        tier1.add(t);
      } else if (familyMatch || artistOverlap) {
        tier2.add(t);
      } else {
        tier3.add(t);
      }
    }

    void rankWithinTier(List<AudioTrack> tracks) {
      final scores = {
        for (final track in tracks)
          track.id:
              min(playCounts[track.id] ?? 0, 4) * 2 +
              (favoriteIds.contains(track.id) ? 2 : 0) -
              (recentlyPlayedIds.contains(track.id) ? 3 : 0) +
              rng.nextDouble(),
      };
      tracks.sort((a, b) => scores[b.id]!.compareTo(scores[a.id]!));
    }

    rankWithinTier(tier1);
    rankWithinTier(tier2);
    rankWithinTier(tier3);

    final prioritized = _spaceArtists([
      ...tier1,
      ...tier2,
    ], seedArtistId: seed.primaryArtistId);
    final fallback = _spaceArtists(
      tier3,
      seedArtistId:
          prioritized.lastOrNull?.primaryArtistId ?? seed.primaryArtistId,
    );

    return [seed, ...prioritized, ...fallback];
  }

  bool _deferredRestore = false;
  bool _isAppBackgrounded = false;
  String? _deferredForegroundTrackId;
  int _edgeBlendToken = 0;

  bool get _isAppForeground {
    if (_isAppBackgrounded) return false;
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null || state == AppLifecycleState.resumed;
  }

  void loadDeferredTrack() {
    final track = _currentTrack;
    if (track == null) return;
    if (_deferredRestore) {
      unawaited(_onTrackActivated(track));
      return;
    }
    if (_deferredForegroundTrackId == track.id && _isAppForeground) {
      _resumeDeferredForegroundPrep();
    }
  }

  void onAppBackgrounded() {
    _isAppBackgrounded = true;
    if (_startupScanTimer != null) {
      _startupScanTimer?.cancel();
      _startupScanTimer = null;
      _pendingStartupScan = true;
    }
    _lyricsDownloadToken++;
    _mediaDownloadToken++;
    _streamWarmTimer?.cancel();
    _streamWarmTimer = null;
    _nextColorTimer?.cancel();
    _nextColorTimer = null;
    _edgeBlendToken++;
    _pendingBlend = null;
    if (_lyricsState == LyricsLoadState.loading && _currentTrack != null) {
      _lyricsRequest++;
      _deferredForegroundTrackId = _currentTrack!.id;
    }
    _flushActivePlaySession(reset: false);
    unawaited(_persistQueueState());
    AnimatedCanvasCache.clearAll();
  }

  void _resumeDeferredForegroundPrep() {
    if (_disposed || !_isAppForeground) return;
    final track = _currentTrack;
    if (track == null) return;
    if (_deferredRestore) {
      if (_isPlaying || AnimatedCanvasCache.isNowPlayingOpen) {
        loadDeferredTrack();
      }
      return;
    }
    final hadDeferred = _deferredForegroundTrackId == track.id;
    if (hadDeferred) {
      _deferredForegroundTrackId = null;
      _syncTrackCanvasState(track, immediatePrewarm: true);
      _primeCover(track);
      unawaited(_loadArtworkPalette(track));
      unawaited(ensureArtistPhotosFetched(track.allArtists));
      if (_animatedCanvasEnabled && track.album != 'Unknown Album') {
        unawaited(
          ensureAlbumAnimatedArtwork(
            track.album,
            track.artist,
            sampleTrackTitle: track.title,
          ),
        );
      }
      if (_lyricsTrackId != track.id ||
          _lyricsState == LyricsLoadState.loading) {
        unawaited(_loadLyrics(track, allowOnline: _autoFetchLyrics));
      }
      notifyListeners();
      return;
    }
    _syncTrackCanvasState(track, immediatePrewarm: true);
  }

  void prepareNowPlayingOpen() {
    if (_disposed || !_isAppForeground) return;
    _streamWarmTimer?.cancel();
    _streamWarmTimer = null;
    loadDeferredTrack();
    _prepareSelectedArtwork();
  }

  void _prepareSelectedArtwork() {
    final track = _currentTrack;
    if (_disposed ||
        !_isAppForeground ||
        !_animatedCanvasEnabled ||
        track == null)
      return;
    final source = currentPreferredCanvasPath;
    if (source == null || source.isEmpty) return;
    AnimatedCanvasCache.prewarmForClosedPlayer(source);
    if (!currentMotionColorsReady) {
      unawaited(_loadEdgeBlendPalette(track));
    }
  }

  Future<void> _onTrackActivated(AudioTrack track) async {
    _deferredRestore =
        _storage.isCategoryDisabled(MediaCacheCategory.animatedCovers) &&
        _restoringQueue &&
        !_isPlaying &&
        !AnimatedCanvasCache.isNowPlayingOpen;
    if (_deferredRestore) return;
    final foreground = _isAppForeground;
    // Immediate cheap in-memory updates so artwork colors and canvas stay snappy.
    _syncTrackCanvasState(track, allowAsyncWork: foreground);
    _trackLyricsOffsetMs = _storage.loadTrackLyricsOffsetMs(track.id);
    if (foreground) {
      _deferredForegroundTrackId = null;
      _primeCover(track);
    } else {
      _deferredForegroundTrackId = track.id;
      final cachedPalette = _paletteService.getCachedPalette(track.artworkPath);
      if (cachedPalette != null) {
        _currentArtworkColors = cachedPalette;
      } else if (track.artworkPath == null || track.artworkPath!.isEmpty) {
        _currentArtworkColors = ArtworkPaletteService.defaultPalette;
      }
    }
    final cachedEdge = _paletteService.getCachedEdgeBlendColor(
      track.artworkPath,
    );
    if (cachedEdge != null) {
      _currentArtworkEdgeColor = cachedEdge;
    }
    final cachedBlend =
        _paletteService.getCachedEdgeBlendPalette(currentTallCanvasPath) ??
        _paletteService.getCachedEdgeBlendPalette(track.artworkPath);
    if (cachedBlend != null && !currentMotionColorsReady) {
      _currentEdgeBlendPalette = cachedBlend;
    }

    // Debounce heavy disk, network, palette extraction, and lyrics fetches so
    // rapidly spamming Next/Prev or tapping through songs never lags.
    _activationDebounceTimer?.cancel();
    final token = ++_activationToken;
    _activationDebounceTimer = Timer(
      const Duration(milliseconds: 220),
      () => unawaited(_runDeferredTrackActivation(track, token)),
    );
  }

  Future<void> _runDeferredTrackActivation(AudioTrack track, int token) async {
    if (token != _activationToken || _currentTrack?.id != track.id) return;

    unawaited(
      _recordRecentPlay([
        if (track.album != 'Unknown Album')
          'album:${CatalogScanService.albumKey(track.album, track.artist)}',
        if (track.artist != 'Unknown Artist')
          _recentArtistKey(track.artist, track.primaryArtistId),
      ]),
    );
    unawaited(_persistQueueState());

    if (!_isAppForeground) {
      _deferredForegroundTrackId = track.id;
      return;
    }

    _deferredForegroundTrackId = null;
    unawaited(_loadArtworkPalette(track));
    unawaited(ensureArtistPhotosFetched(track.allArtists));
    if (_animatedCanvasEnabled && track.album != 'Unknown Album') {
      unawaited(
        ensureAlbumAnimatedArtwork(
          track.album,
          track.artist,
          sampleTrackTitle: track.title,
        ),
      );
    }
    await _loadLyrics(track, allowOnline: _autoFetchLyrics);
  }

  void _syncCurrentTrackCanvasState([AudioTrack? track]) =>
      _syncTrackCanvasState(track);

  void _syncTrackCanvasState(
    AudioTrack? track, {
    bool allowAsyncWork = true,
    bool immediatePrewarm = false,
  }) {
    final active = track ?? _currentTrack;
    if (active == null) {
      AnimatedCanvasCache.setPlayingSource(null);
      _tallCanvasPath = null;
      _tallCanvasFallbackUrl = null;
      _tallCanvasBgColor = null;
      return;
    }
    _paletteService.rememberStreamBlend(
      currentTallCanvasPath,
      currentTallCanvasFallbackUrl,
    );
    final tall = _resolveTallMotionForTrack(active);
    _tallCanvasPath = tall.path;
    _tallCanvasFallbackUrl = tall.fallbackUrl;
    _tallCanvasBgColor = tall.bgColor;
    _storage.touchDownload(_tallCanvasPath);
    final nextCanvas = currentTallCanvasPath;
    final foreground = _isAppForeground;
    if (nextCanvas != null &&
        nextCanvas.isNotEmpty &&
        !currentMotionColorsReady &&
        active.id == _currentTrack?.id) {
      final cachedBlend = _paletteService.getCachedEdgeBlendPalette(nextCanvas);
      if (cachedBlend != null) {
        _currentEdgeBlendPalette = cachedBlend;
        _currentEdgeBlendSourceKey = nextCanvas;
      } else if (allowAsyncWork &&
          foreground &&
          (!_needsStreamBlend(nextCanvas) ||
              AnimatedCanvasCache.isNowPlayingOpen)) {
        unawaited(_loadEdgeBlendPalette(active));
      } else if (!foreground) {
        _deferredForegroundTrackId = active.id;
      }
    }
    if (active.id == _currentTrack?.id) {
      if (allowAsyncWork && foreground) {
        prewarmCurrentCanvasIfClosed(immediate: immediatePrewarm);
      } else if (!foreground) {
        _streamWarmTimer?.cancel();
        _streamWarmTimer = null;
        _nextColorTimer?.cancel();
        _nextColorTimer = null;
        AnimatedCanvasCache.setPlayingSource(null);
        _deferredForegroundTrackId = active.id;
      }
    }
  }

  Timer? _streamWarmTimer;
  Timer? _nextColorTimer;

  void _scheduleNextColor() {
    _nextColorTimer?.cancel();
    _nextColorTimer = null;
    if (!_isPlaying || !_isAppForeground) return;
    final id = _currentTrack?.id;
    _nextColorTimer = Timer(const Duration(milliseconds: 550), () {
      if (_disposed ||
          !_isPlaying ||
          id != _currentTrack?.id ||
          !_isAppForeground)
        return;
      final list = queueTracks;
      final idx = currentQueueIndex;
      if (list.length < 2 || idx < 0 || idx >= list.length) return;
      final next = list[(idx + 1) % list.length];
      unawaited(_paletteService.extractPalette(next.artworkPath));
      if (!_animatedCanvasEnabled) return;
      final path = _nextMotionPath();
      if (path == null || path == currentPreferredCanvasPath) return;
      final remote = path.startsWith('https://');
      if (remote && AnimatedCanvasCache.isNowPlayingOpen) {
        AnimatedCanvasCache.prewarmLocal(path, allowStream: true);
      }
      if (_needsStreamBlend(path)) {
        unawaited(_readStreamBlend(path));
      } else if (!remote) {
        unawaited(
          _paletteService.extractEdgeBlendPalette(
            canvasPath: path,
            artworkPath: next.artworkPath,
          ),
        );
      }
    });
  }

  /// Keeps the current track's preferred animated artwork prewarmed
  /// paused at frame 0 while Now Playing is closed so opening it is instant.
  void prewarmCurrentCanvasIfClosed({bool immediate = false}) {
    if (!_isAppForeground) {
      _streamWarmTimer?.cancel();
      _streamWarmTimer = null;
      _nextColorTimer?.cancel();
      _nextColorTimer = null;
      AnimatedCanvasCache.setPlayingSource(null);
      return;
    }
    AnimatedCanvasCache.setPlayingSource(
      _animatedCanvasEnabled && _isPlaying ? currentPreferredCanvasPath : null,
    );
    _scheduleNextColor();
    _streamWarmTimer?.cancel();
    _streamWarmTimer = null;
    if (!_animatedCanvasEnabled) {
      AnimatedCanvasCache.releasePrewarm();
      return;
    }
    if (_canPrepareStream && !currentMotionColorsReady) {
      prepareStreamBlend();
    }
    if (AnimatedCanvasCache.isNowPlayingOpen) return;
    final preferred = currentPreferredCanvasPath;
    if (preferred == null || preferred.isEmpty) {
      AnimatedCanvasCache.releasePrewarm();
      return;
    }
    final isRemote = preferred.startsWith('https://');
    // Only the playing song may stream over the network while closed.
    if (isRemote && !_isPlaying) return;
    if (immediate) {
      AnimatedCanvasCache.prewarmForClosedPlayer(preferred);
      return;
    }
    // Debounce both local and remote prewarming so rapid skips settle first.
    _streamWarmTimer = Timer(const Duration(milliseconds: 140), () {
      _streamWarmTimer = null;
      if (_disposed ||
          !_isAppForeground ||
          !_animatedCanvasEnabled ||
          AnimatedCanvasCache.isNowPlayingOpen ||
          (isRemote && !_isPlaying) ||
          currentPreferredCanvasPath != preferred) {
        return;
      }
      AnimatedCanvasCache.prewarmForClosedPlayer(preferred);
    });
  }

  ({
    List<String> allArtists,
    String? releaseType,
    int? releaseYear,
    int? localTrackCount,
    int? expectedTrackTotal,
    String? sampleTrackTitle,
    List<String> trackTitles,
  })
  _albumScanContext(
    String albumName,
    String artistName, {
    String? sampleTrackTitle,
  }) {
    final normAlbum = CatalogScanService.normalizeKey(albumName);
    final normArtist = CatalogScanService.normalizeKey(artistName);
    final matchingGroup = albums.where((g) {
      if (CatalogScanService.normalizeKey(g.name) != normAlbum) return false;
      if (CatalogScanService.normalizeKey(g.artist) == normArtist) return true;
      return g.albumArtists.any(
        (a) => CatalogScanService.normalizeKey(a) == normArtist,
      );
    }).firstOrNull;
    if (matchingGroup == null) {
      return (
        allArtists: const [],
        releaseType: null,
        releaseYear: null,
        localTrackCount: null,
        expectedTrackTotal: null,
        sampleTrackTitle: sampleTrackTitle,
        trackTitles: sampleTrackTitle != null ? [sampleTrackTitle] : const [],
      );
    }

    var maxTotal = 0;
    for (final t in matchingGroup.tracks) {
      final total = t.trackTotal;
      if (total != null && total > maxTotal) maxTotal = total;
    }

    final lowerName = matchingGroup.name.trim().toLowerCase();
    final hasExplicitMarker =
        lowerName.endsWith(' - single') ||
        lowerName.contains('(single)') ||
        lowerName.contains('[single]') ||
        lowerName.endsWith(' - ep') ||
        lowerName.contains('(ep)') ||
        lowerName.contains('[ep]');
    final hasCustomType =
        matchingGroup.customReleaseType?.trim().isNotEmpty ?? false;
    final hasDetectedType =
        matchingGroup.detectedReleaseType?.trim().isNotEmpty ?? false;
    final hasReliableType =
        hasCustomType ||
        hasExplicitMarker ||
        matchingGroup.tracks.length >= 7 ||
        maxTotal >= 4 ||
        hasDetectedType;

    // Avoid forcing 'Single' on a partial album download (e.g. 1 song whose
    // title differs from the album name and whose downloader wrote trackTotal=1
    // or whose older scan guessed Single).
    var resolvedType = hasReliableType ? matchingGroup.releaseType : null;
    if (resolvedType == 'Single' &&
        !hasCustomType &&
        !hasExplicitMarker &&
        matchingGroup.tracks.length <= 3) {
      final normAlbumKey = CatalogScanService.normalizeKey(matchingGroup.name);
      final anyTitleMatchesAlbum = matchingGroup.tracks.any(
        (t) => CatalogScanService.normalizeKey(t.title) == normAlbumKey,
      );
      if (!anyTitleMatchesAlbum) {
        resolvedType = null;
      }
    }

    final effectiveExpectedTotal = maxTotal >= 4
        ? max(maxTotal, matchingGroup.tracks.length)
        : (matchingGroup.tracks.length >= 4
              ? matchingGroup.tracks.length
              : null);

    return (
      allArtists: matchingGroup.albumArtists,
      releaseType: resolvedType,
      releaseYear: matchingGroup.releaseYear,
      localTrackCount: matchingGroup.tracks.length,
      expectedTrackTotal: effectiveExpectedTotal,
      sampleTrackTitle:
          sampleTrackTitle ?? matchingGroup.tracks.firstOrNull?.title,
      trackTitles: [for (final t in matchingGroup.tracks) t.title],
    );
  }

  /// Prioritizes Apple Music animated artwork scanning for a specific album
  /// when needed, avoiding duplicate requests for the same album.
  Future<void> ensureAlbumAnimatedArtwork(
    String albumName,
    String artistName, {
    String? sampleTrackTitle,
  }) async {
    if (_storage.motionRemoved(
          CatalogScanService.albumKey(albumName, artistName),
        ) ||
        !_canUseAlbumNameCatalog(albumName, artistName) ||
        albumName.trim().isEmpty ||
        albumName.trim().toLowerCase() == 'unknown album') {
      return;
    }

    final cached = _catalogScanService.findCachedAlbumForMotion(
      albumName,
      artistName,
      candidateArtists: _tracks
          .where(
            (track) =>
                CatalogScanService.normalizeKey(track.album) ==
                CatalogScanService.normalizeKey(albumName),
          )
          .map((track) => track.artist)
          .toSet(),
    );
    final directCached = _catalogScanService.getCachedAlbum(
      albumName,
      artistName,
    );
    final needsCatalogMetadata =
        directCached == null ||
        directCached.albumArtists.isEmpty ||
        directCached.releaseTypeScanVersion <
            CatalogScanService.currentReleaseTypeScanVersion;
    final quality = animatedArtworkQuality;
    final needsMotion =
        _animatedCanvasEnabled &&
        CatalogScanService.needsAnimatedArtworkRefresh(
          cached,
          quality: quality,
        );
    if (!needsMotion && !needsCatalogMetadata) {
      return;
    }

    final key =
        '${CatalogScanService.albumKey(albumName, artistName)}::$quality';
    if (!_priorityMotionInFlight.add(key)) return;
    try {
      final ctx = _albumScanContext(
        albumName,
        artistName,
        sampleTrackTitle: sampleTrackTitle,
      );
      var catalogUpdated = false;
      if (needsCatalogMetadata) {
        final scanned = await _catalogScanService.scanAlbum(
          album: albumName,
          artist: artistName,
          allArtists: ctx.allArtists,
          releaseType: ctx.releaseType,
          releaseYear: ctx.releaseYear,
          localTrackCount: ctx.localTrackCount,
          expectedTrackTotal: ctx.expectedTrackTotal,
          sampleTrackTitle: ctx.sampleTrackTitle,
          forceRefresh: directCached != null,
        );
        if (scanned != null) {
          catalogUpdated = true;
          _invalidateCatalogViews();
          if (scanned.albumArtists.isNotEmpty) {
            unawaited(ensureArtistPhotosFetched(scanned.albumArtists));
          }
        }
      }

      String? motion;
      final hadMotionBefore =
          (cached?.tallAnimatedArtworkPath?.isNotEmpty ?? false) ||
          (cached?.tallAnimatedArtworkStreamUrl?.isNotEmpty ?? false);
      if (needsMotion) {
        final refreshedCtx = catalogUpdated
            ? _albumScanContext(
                albumName,
                artistName,
                sampleTrackTitle: sampleTrackTitle,
              )
            : ctx;
        motion = await _catalogScanService.scanAppleMusicAnimatedArtwork(
          album: albumName,
          artist: artistName,
          allArtists: refreshedCtx.allArtists,
          releaseType: refreshedCtx.releaseType,
          releaseYear: refreshedCtx.releaseYear,
          localTrackCount: refreshedCtx.localTrackCount,
          expectedTrackTotal: refreshedCtx.expectedTrackTotal,
          sampleTrackTitle: refreshedCtx.sampleTrackTitle,
          trackTitles: refreshedCtx.trackTitles,
          forceRefresh: true,
        );
      }
      if (_currentTrack != null &&
          _currentTrack!.album == albumName &&
          _currentTrack!.artist == artistName) {
        _syncCurrentTrackCanvasState(_currentTrack);
        notifyListeners();
      } else if (catalogUpdated || motion != null || hadMotionBefore) {
        notifyListeners();
      }
    } finally {
      _priorityMotionInFlight.remove(key);
    }
  }

  String _canvasKey(AudioTrack track) {
    // Animated artwork belongs to the album, like Apple Music motion covers.
    if (track.album == 'Unknown Album') return track.id;
    return _canvasKeyForAlbum(
      track.album,
      track.artist,
      artistId: track.primaryArtistId,
    );
  }

  static const List<String> _canvasExtensions = [
    'mp4',
    'm4v',
    'mov',
    'webm',
    'gif',
    'webp',
  ];

  String? _resolveSidecarCanvasPath(AudioTrack track) {
    if (_storage.motionRemoved(
      CatalogScanService.albumKey(track.album, track.artist),
    ))
      return null;
    final filePath = track.filePath;
    if (filePath.isEmpty) return null;
    if (_sidecarCanvasCache.containsKey(filePath)) {
      final hit = _sidecarCanvasCache[filePath];
      if (hit != null) return hit;
    } else {
      final baseNoExt = p.join(
        p.dirname(filePath),
        p.basenameWithoutExtension(filePath),
      );
      String? found;
      for (final ext in _canvasExtensions) {
        final candidate = '$baseNoExt.$ext';
        if (File(candidate).existsSync()) {
          found = candidate;
          _existingFileCache.add(candidate);
          break;
        }
      }
      _sidecarCanvasCache[filePath] = found;
      if (found != null) return found;
    }

    final dir = p.dirname(filePath);
    if (_folderCanvasCache.containsKey(dir)) {
      return _folderCanvasCache[dir];
    }
    String? folderFound;
    for (final name in const ['canvas', 'animated', 'cover', 'motion']) {
      for (final ext in _canvasExtensions) {
        final candidate = p.join(dir, '$name.$ext');
        if (File(candidate).existsSync()) {
          folderFound = candidate;
          _existingFileCache.add(candidate);
          break;
        }
      }
      if (folderFound != null) break;
    }
    _folderCanvasCache[dir] = folderFound;
    return folderFound;
  }

  String? _resolveTallCanvasPath(AudioTrack track) =>
      _resolveTallMotionForTrack(track).path;

  ({String? path, String? fallbackUrl, Color? bgColor})
  _resolveTallMotionForTrack(AudioTrack track) {
    // Respect explicit user-uploaded custom canvases and local sidecars first.
    final saved = _storage.loadCustomCanvasPath(_canvasKey(track));
    if (saved != null && saved.isNotEmpty && _cachedFileExists(saved)) {
      return (path: saved, fallbackUrl: null, bgColor: null);
    }
    final sidecar = _resolveSidecarCanvasPath(track);
    if (sidecar != null) {
      return (path: sidecar, fallbackUrl: null, bgColor: null);
    }
    if (track.album == 'Unknown Album') {
      return (path: null, fallbackUrl: null, bgColor: null);
    }
    return _resolveAppleTallMotionAsset(track.album, track.artist);
  }

  static Color? _parseHexColor(String? hex) {
    if (hex == null || hex.trim().isEmpty) return null;
    final clean = hex.trim().replaceFirst('#', '');
    if (clean.length != 6) return null;
    final value = int.tryParse(clean, radix: 16);
    if (value == null) return null;
    return Color(0xFF000000 | value);
  }

  ({String? path, String? fallbackUrl, Color? bgColor})
  _resolveAppleTallMotionAsset(String albumName, String artistName) {
    if (!_canUseAlbumNameCatalog(albumName, artistName)) {
      return (path: null, fallbackUrl: null, bgColor: null);
    }

    final cached = _catalogScanService.findCachedAlbumForMotion(
      albumName,
      artistName,
      candidateArtists: _candidateArtistsForAlbum(albumName),
    );
    if (cached == null ||
        cached.animatedArtworkVersion <
            CatalogScanService.currentAnimatedArtworkVersion ||
        cached.animatedArtworkQuality != animatedArtworkQuality) {
      return (path: null, fallbackUrl: null, bgColor: null);
    }

    final bgColor = _parseHexColor(cached.tallAnimatedArtworkBgColor);
    final localPath = cached.tallAnimatedArtworkPath;
    final streamUrl = cached.tallAnimatedArtworkStreamUrl;
    final validStream =
        options.online && streamUrl != null && streamUrl.isNotEmpty
        ? streamUrl
        : null;

    if (localPath != null && localPath.isNotEmpty) {
      if (_cachedFileExists(localPath)) {
        if (localPath.toLowerCase().endsWith('.mp4') &&
            p.basename(localPath).startsWith('am_')) {
          final siblingM3u8 = p.setExtension(localPath, '.m3u8');
          if (_cachedFileExists(siblingM3u8)) {
            return (
              path: siblingM3u8,
              fallbackUrl: validStream,
              bgColor: bgColor,
            );
          }
        }
        return (path: localPath, fallbackUrl: validStream, bgColor: bgColor);
      }
    }
    if (validStream != null) {
      return (path: validStream, fallbackUrl: null, bgColor: bgColor);
    }
    return (path: null, fallbackUrl: null, bgColor: bgColor);
  }

  Future<void> _loadMiniPlayerAlbumTint(AudioTrack track) async {
    if (!_colorMiniPlayer) return;
    final request = ++_miniPlayerTintRequest;
    final title = track.album.trim().toLowerCase();
    final candidates = _tracks
        .where((item) => item.album.trim().toLowerCase() == title)
        .toList();
    final album = groupTracksIntoAlbums(candidates)
        .where((group) => group.any((item) => item.id == track.id))
        .firstOrNull;
    album?.sort(
      (a, b) => (a.trackNumber ?? 999).compareTo(b.trackNumber ?? 999),
    );
    final artwork =
        album
            ?.map((item) => item.artworkPath)
            .whereType<String>()
            .firstOrNull ??
        track.artworkPath;
    final colors = await _paletteService.extractPalette(artwork);
    if (_currentTrack?.id != track.id ||
        !_colorMiniPlayer ||
        request != _miniPlayerTintRequest)
      return;
    _miniPlayerTintTrackId = track.id;
    _miniPlayerAlbumTint = colors.first;
    notifyListeners();
  }

  bool _needsStreamBlend(String? path) =>
      (_storage.isCategoryDisabled(MediaCacheCategory.animatedCovers) ||
          _storage.isCategoryFull(MediaCacheCategory.animatedCovers)) &&
      path != null &&
      path.startsWith('https://');

  bool get _canPrepareStream =>
      _isAppForeground &&
      (AnimatedCanvasCache.isNowPlayingOpen ||
          _isPlaying ||
          _pendingPlaybackQueue != null);

  void prepareStreamBlend() {
    if (!_isAppForeground) return;
    if (AnimatedCanvasCache.isNowPlayingOpen) _scheduleNextColor();
    final track = _currentTrack;
    if (track != null && _needsStreamBlend(currentTallCanvasPath)) {
      // Keep the existing blend on reopen, even after a failed network sample.
      if (currentMotionColorsReady) return;
      unawaited(_loadEdgeBlendPalette(track));
    }
  }

  Future<EdgeBlendPalette?> _readStreamBlend(String source) =>
      _paletteService.prepareSample(source, () async {
        final asset = await _catalogScanService.motionFrameSource(source);
        if (_disposed ||
            !_animatedCanvasEnabled ||
            !_canPrepareStream ||
            (currentTallCanvasPath != source &&
                (!_isPlaying || _nextMotionPath() != source)))
          return null;
        return asset;
      });

  Future<void> _loadEdgeBlendPalette(AudioTrack track) async {
    if (_disposed) return;
    if (!_isAppForeground) {
      if (_currentTrack?.id == track.id) {
        _deferredForegroundTrackId = track.id;
      }
      return;
    }
    final canvasPath = currentTallCanvasPath;
    final streaming = _needsStreamBlend(canvasPath);
    if (streaming && (!_animatedCanvasEnabled || !_canPrepareStream)) return;
    final sourceKey = canvasPath ?? track.artworkPath ?? track.id;
    if (_currentEdgeBlendSourceKey == sourceKey &&
        _currentEdgeBlendPalette != null) {
      return;
    }
    final request = (track.id, track.artworkPath, canvasPath);
    if (_pendingBlend == request) return;
    _pendingBlend = request;
    final token = ++_edgeBlendToken;
    try {
      final fallback =
          _tallCanvasBgColor ??
          _currentArtworkEdgeColor ??
          ArtworkPaletteService.defaultPalette.last;
      final sampled = streaming
          ? await _readStreamBlend(canvasPath!)
                .timeout(const Duration(seconds: 6), onTimeout: () => null)
          : null;
      if (_disposed || token != _edgeBlendToken || !_isAppForeground) {
        if (!_isAppForeground && _currentTrack?.id == track.id) {
          _deferredForegroundTrackId = track.id;
        }
        return;
      }
      final blend =
          sampled ??
          await _paletteService
              .extractEdgeBlendPalette(
                canvasPath: canvasPath,
                artworkPath: track.artworkPath,
                fallbackColor: fallback,
              )
              .timeout(
                const Duration(seconds: 2),
                onTimeout: () => EdgeBlendPalette.fromSingleColor(fallback),
              );
      if (!_disposed &&
          token == _edgeBlendToken &&
          _pendingBlend == request &&
          _isAppForeground &&
          _currentTrack?.id == track.id &&
          _currentTrack?.artworkPath == track.artworkPath &&
          currentTallCanvasPath == canvasPath) {
        _currentEdgeBlendPalette = blend;
        _currentEdgeBlendSourceKey = sourceKey;
        _paletteService.rememberStreamBlend(
          canvasPath,
          currentTallCanvasFallbackUrl,
        );
        notifyListeners();
      }
    } finally {
      if (token == _edgeBlendToken && _pendingBlend == request)
        _pendingBlend = null;
    }
  }

  void _primeCover(AudioTrack track) {
    final path = track.artworkPath;
    if (path == null || path.isEmpty) {
      _currentArtworkColors = ArtworkPaletteService.defaultPalette;
      return;
    }
    final cached = _paletteService.getCachedPalette(path);
    if (cached != null) {
      _currentArtworkColors = cached;
      return;
    }
    if (!_isAppForeground) {
      if (_currentTrack?.id == track.id) {
        _deferredForegroundTrackId = track.id;
      }
      return;
    }
    unawaited(
      _paletteService.extractPalette(path).then((colors) {
        if (!_disposed &&
            _isAppForeground &&
            _currentTrack?.artworkPath == path &&
            !identical(colors, _currentArtworkColors)) {
          _currentArtworkColors = colors;
          notifyListeners();
        }
      }),
    );
  }

  Future<void> _loadArtworkPalette(AudioTrack track) async {
    if (_disposed) return;
    if (!_isAppForeground) {
      if (_currentTrack?.id == track.id) {
        _deferredForegroundTrackId = track.id;
      }
      return;
    }
    // Video frame extraction can take longer than decoding the static cover.
    final colors = await _paletteService.extractPalette(track.artworkPath);
    if (_disposed ||
        !_isAppForeground ||
        _currentTrack?.id != track.id ||
        _currentTrack?.artworkPath != track.artworkPath) {
      if (!_isAppForeground && _currentTrack?.id == track.id) {
        _deferredForegroundTrackId = track.id;
      }
      return;
    }
    _currentArtworkColors = colors;
    notifyListeners();
    unawaited(_loadMiniPlayerAlbumTint(track));

    final edgeColor = await _paletteService.extractEdgeBlendColor(
      track.artworkPath,
    );
    if (_disposed ||
        !_isAppForeground ||
        _currentTrack?.id != track.id ||
        _currentTrack?.artworkPath != track.artworkPath) {
      if (!_isAppForeground && _currentTrack?.id == track.id) {
        _deferredForegroundTrackId = track.id;
      }
      return;
    }
    _currentArtworkEdgeColor = edgeColor;
    notifyListeners();
    await _loadEdgeBlendPalette(track);
  }

  Future<void> _loadLyrics(
    AudioTrack track, {
    required bool allowOnline,
    bool forceRefresh = false,
  }) async {
    final request = ++_lyricsRequest;
    _lyricsTrackId = track.id;
    _lyricsState = LyricsLoadState.loading;
    _lyricsError = null;
    _currentLyrics = null;
    notifyListeners();

    try {
      final doc = await _lyricsService.loadLyricsForTrack(
        track,
        allowOnline: allowOnline,
        forceRefresh: forceRefresh,
      );
      if (request != _lyricsRequest || _currentTrack?.id != track.id) return;
      if (doc == null || doc.isEmpty) {
        _lyricsState = LyricsLoadState.empty;
        _currentLyrics = null;
      } else {
        _lyricsState = LyricsLoadState.data;
        _currentLyrics = doc;
      }
    } catch (_) {
      if (request != _lyricsRequest || _currentTrack?.id != track.id) return;
      _lyricsState = LyricsLoadState.error;
      _lyricsError = 'Could not load lyrics for this track.';
    }
    notifyListeners();
  }

  Future<void> fetchLyricsOnline() async {
    final track = _currentTrack;
    if (track == null) return;
    _localOnlyLyricsTrackIds.remove(track.id);
    if (_lyricsMissCheckedAt?.remove(track.id) != null) {
      unawaited(_storage.saveLyricsMissCache(_lyricsMissCheckedAt!));
    }
    await _loadLyrics(track, allowOnline: true, forceRefresh: true);
  }

  Future<String?> _embedLyricsInAudioFile(
    AudioTrack track,
    String? lyrics,
  ) async {
    try {
      final file = File(track.filePath);
      if (!await file.exists()) return 'The original audio file is missing.';
      if (lyrics == null) {
        final embedded = await readEmbeddedLyrics(file);
        if (embedded == null || embedded.trim().isEmpty) return null;
      }
      final hasPermission = await _ensureTagWritePermission();
      if (!hasPermission)
        return 'Allow All files access to write lyrics to the audio file.';
      await writeEmbeddedLyrics(
        file,
        dateAdded: track.dateAdded,
        lyrics: lyrics,
      );
      unawaited(_notifyMediaScanner([file.path]));
      return null;
    } catch (error) {
      return _tagWriteError(error);
    }
  }

  Future<bool> importLyricsForCurrentTrack() async {
    final track = _currentTrack;
    if (track == null) return false;
    final doc = await _lyricsService.importLyricsForTrack(track);
    if (doc == null) return false;
    final raw = await _lyricsService.loadRawLyricsForEditing(
      track,
      currentDoc: doc,
    );
    if (raw.trim().isNotEmpty) {
      await _embedLyricsInAudioFile(track, raw);
    }
    if (_currentTrack?.id == track.id) {
      ++_lyricsRequest;
      _lyricsTrackId = track.id;
      _currentLyrics = doc;
      _lyricsState = LyricsLoadState.data;
      _lyricsError = null;
      notifyListeners();
    }
    return true;
  }

  Future<String> loadRawLyricsForEditing(AudioTrack track) async {
    return _lyricsService.loadRawLyricsForEditing(
      track,
      currentDoc: _lyricsTrackId == track.id ? _currentLyrics : null,
    );
  }

  Future<bool> hasCustomLyrics(AudioTrack track) =>
      _lyricsService.hasCustomLyricsForTrack(track);

  Future<({bool saved, bool wroteFile, String? error})> saveCustomLyrics(
    AudioTrack track,
    String rawText,
  ) async {
    final text = rawText.trim();
    if (text.isEmpty) {
      final error = await clearCustomLyrics(track);
      return (saved: false, wroteFile: error == null, error: error);
    }
    final doc = LyricsService.parseAuto(text, source: 'Custom')!;
    final error = await _embedLyricsInAudioFile(track, text);
    try {
      await _lyricsService.saveCustomLyricsForTrack(track, text);
    } catch (_) {
      if (error != null) {
        return (
          saved: false,
          wroteFile: false,
          error: 'Could not save lyrics. $error',
        );
      }
    }
    if (_currentTrack?.id == track.id) {
      ++_lyricsRequest;
      _lyricsTrackId = track.id;
      _currentLyrics = doc;
      _lyricsState = LyricsLoadState.data;
      _lyricsError = null;
      notifyListeners();
    }
    return (saved: true, wroteFile: error == null, error: error);
  }

  Future<String?> clearCustomLyrics(AudioTrack track) async {
    final error = await _embedLyricsInAudioFile(track, null);
    if (error != null) return error;
    try {
      await _lyricsService.clearCustomLyricsForTrack(track);
    } catch (_) {
      return 'Could not clear the app’s lyrics copy.';
    }
    if (_currentTrack?.id == track.id) {
      await _loadLyrics(track, allowOnline: _autoFetchLyrics);
    }
    return null;
  }

  String _canvasKeyForAlbum(
    String albumName,
    String artistName, {
    String? artistId,
  }) =>
      '$albumName::${artistId == null || AudioTrack.isLegacyArtistId(artistId) ? artistName : artistId}';

  String? tallCanvasPathForAlbum(
    String albumName,
    String artistName, {
    String? artistId,
  }) {
    final saved = _storage.loadCustomCanvasPath(
      _canvasKeyForAlbum(albumName, artistName, artistId: artistId),
    );
    if (saved != null && saved.isNotEmpty && _cachedFileExists(saved)) {
      return saved;
    }
    final tall = _resolveAppleTallMotionAsset(albumName, artistName).path;
    if (tall != null) return tall;
    for (final track in _tracks) {
      if (track.album == albumName &&
          track.artist == artistName &&
          (artistId == null || artistId == track.primaryArtistId)) {
        final resolved = _resolveSidecarCanvasPath(track);
        if (resolved != null) return resolved;
      }
    }
    return null;
  }

  String? tallCanvasFallbackUrlForAlbum(
    String albumName,
    String artistName, {
    String? artistId,
  }) {
    final saved = _storage.loadCustomCanvasPath(
      _canvasKeyForAlbum(albumName, artistName, artistId: artistId),
    );
    if (saved != null && saved.isNotEmpty && _cachedFileExists(saved)) {
      return null;
    }
    return _resolveAppleTallMotionAsset(albumName, artistName).fallbackUrl;
  }

  Color? tallCanvasBgColorForAlbum(String albumName, String artistName) {
    return _resolveAppleTallMotionAsset(albumName, artistName).bgColor;
  }

  Future<String?> pickCustomCanvasForAlbum(
    String albumName,
    String artistName, {
    String? artistId,
  }) async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const [
        'mp4',
        'm4v',
        'mov',
        'webm',
        'gif',
        'webp',
        'png',
        'jpg',
        'jpeg',
      ],
    );
    if (picked == null || picked.path == null) return null;
    final src = File(picked.path!);
    if (!await src.exists()) return null;

    final dir = await _storage.canvasCacheDir;
    final ext = p.extension(src.path).toLowerCase();
    final key = _canvasKeyForAlbum(albumName, artistName, artistId: artistId);
    final safeKey = key.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_');
    final dest = File(
      p.join(
        dir.path,
        '${safeKey}_${DateTime.now().millisecondsSinceEpoch}$ext',
      ),
    );
    await src.copy(dest.path);
    await _storage.saveCustomCanvasPath(key, dest.path);
    _invalidateFileCaches();

    if (_currentTrack != null && _canvasKey(_currentTrack!) == key) {
      _syncCurrentTrackCanvasState(_currentTrack);
    }
    notifyListeners();
    return dest.path;
  }

  Future<void> clearCustomCanvasForAlbum(
    String albumName,
    String artistName, {
    String? artistId,
  }) async {
    final key = _canvasKeyForAlbum(albumName, artistName, artistId: artistId);
    await _storage.saveCustomCanvasPath(key, null);
    if (_canUseAlbumNameCatalog(albumName, artistName)) {
      await _catalogScanService.clearAlbumAnimatedArtwork(
        albumName,
        artistName,
      );
    }
    _invalidateFileCaches();
    if (_currentTrack != null && _canvasKey(_currentTrack!) == key) {
      _syncCurrentTrackCanvasState(_currentTrack);
    }
    notifyListeners();
  }

  Future<String?> pickCoverImageFile() async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['png', 'jpg', 'jpeg', 'webp'],
    );
    if (picked == null || picked.path == null) return null;
    final src = File(picked.path!);
    if (!await src.exists()) return null;

    final dir = await _storage.artworkCacheDir;
    final ext = p.extension(src.path).toLowerCase();
    final dest = File(
      p.join(dir.path, 'cover_${DateTime.now().millisecondsSinceEpoch}$ext'),
    );
    await src.copy(dest.path);
    return dest.path;
  }

  static const MethodChannel _mediaScannerChannel = MethodChannel(
    'com.kazu.music/media_scanner',
  );

  Future<void> _notifyMediaScanner(List<String> paths) async {
    if (!Platform.isAndroid || paths.isEmpty) return;
    try {
      await _mediaScannerChannel.invokeMethod<void>('scanFiles', {
        'paths': paths,
      });
    } catch (_) {}
  }

  Future<bool> _ensureTagWritePermission() async {
    if (!Platform.isAndroid) return true;
    try {
      if (await Permission.manageExternalStorage.isGranted) return true;
      final status = await Permission.manageExternalStorage.request();
      if (status.isGranted) return true;
      return await Permission.storage.isGranted;
    } catch (_) {
      return false;
    }
  }

  String _albumMetadataKey(String album, String artist, String? artistId) =>
      CatalogScanService.albumKey(
        album,
        artistId == null || AudioTrack.isLegacyArtistId(artistId)
            ? artist
            : artistId,
      );

  bool _canUseAlbumNameCatalog(String album, String artist) {
    final key = CatalogScanService.albumKey(album, artist);
    return (_albumIdsByName[key]?.length ?? 0) < 2;
  }

  Map<String, Set<String>> get _albumIdsByName {
    final cached = _cachedAlbumIdsByName;
    if (cached != null) return cached;
    final ids = <String, Set<String>>{};
    for (final track in _tracks) {
      ids
          .putIfAbsent(
            CatalogScanService.albumKey(track.album, track.artist),
            () => {},
          )
          .add(track.primaryArtistId);
    }
    return _cachedAlbumIdsByName = ids;
  }

  String? customAlbumReleaseTypeFor(
    String albumName,
    String artistName, {
    String? artistId,
  }) {
    final key = _albumMetadataKey(albumName, artistName, artistId);
    final saved = _storage.loadCustomAlbumReleaseType(key);
    if (saved != null && saved.isNotEmpty) return saved;
    return _tracks
        .where(
          (track) =>
              track.album == albumName &&
              (artistId == null || track.primaryArtistId == artistId) &&
              (track.artist == artistName ||
                  track.displayArtists == artistName),
        )
        .map((track) => track.releaseType)
        .whereType<String>()
        .firstOrNull;
  }

  int? customAlbumReleaseYearFor(
    String albumName,
    String artistName, {
    String? artistId,
  }) {
    final key = _albumMetadataKey(albumName, artistName, artistId);
    return _storage.loadCustomAlbumReleaseYear(key);
  }

  Future<void> setCustomAlbumReleaseType(
    String albumName,
    String artistName,
    String? releaseType,
  ) async {
    final key = CatalogScanService.albumKey(albumName, artistName);
    await _storage.saveCustomAlbumReleaseType(key, releaseType);
    _invalidateLibraryCache();
    notifyListeners();
  }

  AudioTrack? originalMetadata(String trackId) {
    final snapshot = _storage.loadMetadataDefaults(trackId);
    if (snapshot == null) return null;
    return AudioTrack.fromJson(snapshot);
  }

  AudioTrack? originalGroupMetadata(Set<String> trackIds) {
    for (final track in _tracks) {
      if (!trackIds.contains(track.id)) continue;
      final original = originalMetadata(track.id);
      if (original != null) return original;
    }
    return null;
  }

  String? defaultAlbumArtwork(AudioTrack? original, String? currentArtwork) {
    if (original == null ||
        _storage.loadMetadataDefaults(original.id)?['coverCaptured'] != true) {
      return currentArtwork;
    }
    return original.artworkPath;
  }

  Set<String> primaryArtistTrackIds(String artistId) => {
    for (final track in _tracks)
      if (track.primaryArtistId == artistId) track.id,
  };

  Future<void> _rememberMetadataDefaults(
    AudioTrack track, {
    bool changingArtwork = false,
  }) async {
    final previous = _storage.loadMetadataDefaults(track.id);
    if (previous != null &&
        (!changingArtwork || previous['coverCaptured'] == true)) {
      return;
    }

    final defaults = previous ?? track.toJson();
    if (previous == null) {
      defaults['originalTextTags'] = await readEditableTagDefaults(
        track.filePath,
      );
    }
    if (changingArtwork) {
      defaults['artworkPath'] = await _storage.preserveMetadataArtwork(
        track.artworkPath,
      );
      defaults['coverCaptured'] = true;
    }
    await _storage.saveMetadataDefaults(track.id, defaults);
  }

  Future<({AudioTrack? track, String? error})> restoreMetadataDefaults(
    String scope,
    Set<String> trackIds, {
    String? artistName,
    String? artistId,
    String? albumName,
  }) async {
    final targets = _tracks
        .where((track) => trackIds.contains(track.id))
        .toList();
    if (targets.isEmpty) {
      if (scope == 'artist' && artistId != null && artistName != null) {
        final representative = artistById(artistId)?.tracks.firstOrNull;
        if (representative != null) {
          final key = _artistStorageKey(artistName, artistId);
          await _storage.saveCustomArtistPhoto(key, null);
          await _storage.saveCustomArtistGenre(key, null);
          _invalidateCatalogViews();
          notifyListeners();
          _rescanRestoredArtist(artistName, artistId);
          return (track: representative, error: null);
        }
      }
      return (track: null, error: 'No matching audio files found');
    }
    final originals = <String, AudioTrack>{};
    final originalCovers = <String, Picture>{};
    final edits = <({AudioTagTarget file, AudioTagChanges changes})>[];
    for (final track in targets) {
      final snapshot = _storage.loadMetadataDefaults(track.id);
      if (snapshot == null) continue;
      final original = AudioTrack.fromJson(snapshot);
      originals[track.id] = original;
      final coverCaptured =
          scope == 'album' && snapshot['coverCaptured'] == true;
      final coverPath = coverCaptured ? original.artworkPath : null;
      final coverChanged = coverCaptured && coverPath != track.artworkPath;
      Picture? artwork = coverChanged ? originalCovers[coverPath] : null;
      if (coverChanged && coverPath != null && artwork == null) {
        try {
          final bytes = await File(coverPath).readAsBytes();
          final mime = p.extension(coverPath).toLowerCase() == '.png'
              ? 'image/png'
              : 'image/jpeg';
          artwork = Picture(bytes, mime, PictureType.coverFront);
          originalCovers[coverPath] = artwork;
        } catch (_) {
          return (track: null, error: 'The original cover is unavailable');
        }
      }
      final song = scope == 'track';
      final album = scope == 'album';
      final titleChanged = song && track.title != original.title;
      final albumChanged = (song || album) && track.album != original.album;
      final artistChanged =
          track.nowPlayingArtistCredit != original.nowPlayingArtistCredit;
      final originalTags =
          snapshot['originalTextTags'] as Map<String, dynamic>?;
      edits.add((
        file: (path: track.filePath, dateAdded: track.dateAdded),
        changes: AudioTagChanges(
          title: titleChanged && originalTags == null ? original.title : null,
          artist: artistChanged && originalTags == null
              ? original.nowPlayingArtistCredit
              : null,
          album: albumChanged && originalTags == null ? original.album : null,
          originalTextTags: {
            if (originalTags != null) ...{
              if (titleChanged) 'title': originalTags['title'],
              if (artistChanged) 'artist': originalTags['artist'],
              if (albumChanged) 'album': originalTags['album'],
            },
          },
          trackNumber: song && track.trackNumber != original.trackNumber
              ? (value: original.trackNumber)
              : null,
          year: (song || album) && track.year != original.year
              ? (value: original.year)
              : null,
          genre: song && track.genre != original.genre
              ? (value: original.genre)
              : null,
          releaseType: album && track.releaseType != original.releaseType
              ? (value: original.releaseType)
              : null,
          artwork: artwork,
          clearArtwork: coverChanged && coverPath == null,
        ),
      ));
    }

    if (edits.any((edit) => edit.changes.hasChanges) &&
        !await _ensureTagWritePermission()) {
      return (
        track: null,
        error: 'Allow "All files access" in Settings, then tap Save again',
      );
    }

    final restored = <AudioTrack>[];
    final writtenPaths = <String>[];
    String? error;
    final results = edits.isEmpty
        ? <AudioTagResult>[]
        : await writeAudioTagEdits(edits);
    var index = 0;
    for (final track in targets) {
      final original = originals[track.id];
      if (original == null) {
        restored.add(track);
        continue;
      }
      final edit = edits[index];
      final result = results[index++];
      if (result.bytes == null) {
        error ??= '${p.basename(track.filePath)}: ${result.error}';
        continue;
      }
      final restoreCover =
          scope == 'album' &&
          _storage.loadMetadataDefaults(track.id)?['coverCaptured'] == true;
      restored.add(
        track.copyWith(
          artworkPath: restoreCover ? original.artworkPath : null,
          clearArtwork: restoreCover && original.artworkPath == null,
          localArtistId: scope == 'artist' ? original.localArtistId : null,
          clearLocalArtistId:
              scope == 'artist' && original.localArtistId == null,
          fileSizeBytes: result.bytes,
        ),
      );
      if (edit.changes.hasChanges) writtenPaths.add(track.filePath);
    }
    unawaited(_notifyMediaScanner(writtenPaths));

    final rescanned = await _scanner.refreshLibraryTags(restored);
    final updatedById = {for (final track in rescanned) track.id: track};
    _tracks = _tracks.map((track) => updatedById[track.id] ?? track).toList();
    if (_currentTrack case final current?) {
      _currentTrack = updatedById[current.id] ?? current;
    }
    _audioHandler.updateTracksMetadata(updatedById);
    if (error == null && artistName != null && artistId != null) {
      if (scope == 'artist') {
        final key = _artistStorageKey(artistName, artistId);
        await _storage.saveCustomArtistPhoto(key, null);
        await _storage.saveCustomArtistGenre(key, null);
      } else if (scope == 'album' && albumName != null) {
        final key = _albumMetadataKey(albumName, artistName, artistId);
        await _storage.saveCustomAlbumReleaseType(key, null);
        await _storage.saveCustomAlbumReleaseYear(key, null);
      }
    }
    await _storage.saveTracks(_indexedTracks);
    _invalidateLibraryCache();
    if (_currentTrack case final current?) {
      if (updatedById.containsKey(current.id)) {
        _syncCurrentTrackCanvasState(current);
        unawaited(_loadArtworkPalette(current));
      }
    }
    notifyListeners();

    final restoredTrack = rescanned.firstOrNull;
    if (restoredTrack != null) {
      if (scope == 'artist') {
        _rescanRestoredArtist(
          restoredTrack.artist,
          restoredTrack.primaryArtistId,
        );
      } else {
        unawaited(_rescanRestoredAlbums(rescanned));
      }
    }
    return (track: restoredTrack, error: error);
  }

  void _rescanRestoredArtist(String artist, String artistId) {
    unawaited(
      fetchArtistProfilePhoto(
        artist,
        artistId: artistId,
      ).then<void>((_) {}, onError: (Object _, StackTrace _) {}),
    );
  }

  Future<void> _rescanRestoredAlbums(List<AudioTrack> tracks) async {
    final seen = <(String, String)>{};
    for (final track in tracks) {
      if (!seen.add((track.album, track.artist))) continue;
      try {
        await scanSingleAlbumCatalog(
          track.album,
          track.artist,
          sampleTrackTitle: track.title,
        );
      } catch (_) {
        // The local tag rescan has already finished. An online lookup can be retried.
      }
    }
  }

  Future<({bool wroteFile, String? error})> updateAlbumMetadata({
    required String oldAlbum,
    required String oldArtist,
    required String newAlbum,
    required String newArtist,
    required Set<String> targetIds,
    required String artistId,
    String? newArtworkPath,
    bool updateReleaseType = false,
    String? customReleaseType,
    bool updateReleaseYear = false,
    int? customReleaseYear,
  }) async {
    final trimmedAlbum = newAlbum.trim().isEmpty ? oldAlbum : newAlbum.trim();
    final trimmedArtist = newArtist.trim().isEmpty
        ? oldArtist
        : newArtist.trim();
    final albumChanged = trimmedAlbum != oldAlbum;
    final artistChanged = trimmedArtist != oldArtist;
    final artworkChanged = newArtworkPath != null && newArtworkPath.isNotEmpty;

    final oldReleaseKey = _albumMetadataKey(oldAlbum, oldArtist, artistId);
    final newReleaseKey = _albumMetadataKey(
      trimmedAlbum,
      trimmedArtist,
      artistId,
    );
    if (!albumChanged &&
        !artistChanged &&
        !artworkChanged &&
        !updateReleaseYear &&
        !updateReleaseType) {
      _invalidateLibraryCache();
      notifyListeners();
      return (wroteFile: true, error: null);
    }

    final hasWritePermission = await _ensureTagWritePermission();

    Picture? pictureToEmbed;
    if (artworkChanged) {
      try {
        final bytes = await File(newArtworkPath).readAsBytes();
        final extension = p.extension(newArtworkPath).toLowerCase();
        if (extension == '.webp') {
          final codec = await ui.instantiateImageCodec(bytes);
          try {
            final frame = await codec.getNextFrame();
            try {
              final png = await frame.image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              if (png == null) throw const FormatException('Invalid cover');
              pictureToEmbed = Picture(
                png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
                'image/png',
                PictureType.coverFront,
              );
            } finally {
              frame.image.dispose();
            }
          } finally {
            codec.dispose();
          }
        } else {
          final mime = extension == '.png' ? 'image/png' : 'image/jpeg';
          pictureToEmbed = Picture(bytes, mime, PictureType.coverFront);
        }
      } catch (_) {
        return (
          wroteFile: false,
          error: 'Could not read the selected cover art',
        );
      }
    }

    final updatedById = <String, AudioTrack>{};
    var anyFileWritten = false;
    var allFilesWritten = true;
    String? lastError;

    final targets = _tracks
        .where((track) => targetIds.contains(track.id))
        .toList();
    if (!hasWritePermission) {
      return (
        wroteFile: false,
        error: 'Allow "All files access" in Settings, then tap Save again',
      );
    }
    if (targets.isEmpty) {
      return (wroteFile: false, error: 'No album audio files found');
    }

    final List<AudioTagResult> results;
    try {
      for (final track in targets) {
        await _rememberMetadataDefaults(track, changingArtwork: artworkChanged);
      }
      results = await writeEditedAudioTags(
        [
          for (final track in targets)
            (path: track.filePath, dateAdded: track.dateAdded),
        ],
        AudioTagChanges(
          album: albumChanged ? trimmedAlbum : null,
          artist: artistChanged ? trimmedArtist : null,
          artwork: pictureToEmbed,
          year: updateReleaseYear ? (value: customReleaseYear) : null,
          releaseType: updateReleaseType ? (value: customReleaseType) : null,
        ),
      );
    } catch (error) {
      return (wroteFile: false, error: _tagWriteError(error));
    }

    final writtenPaths = <String>[];
    for (final (index, track) in targets.indexed) {
      final result = results[index];
      final bytes = result.bytes;
      if (bytes == null) {
        allFilesWritten = false;
        lastError ??= '${p.basename(track.filePath)}: ${result.error}';
        continue;
      }
      anyFileWritten = true;
      final savedTrack = track.copyWith(
        album: trimmedAlbum,
        artist: artistChanged ? trimmedArtist : track.artist,
        performers: artistChanged ? const [] : track.performers,
        albumArtists: artistChanged
            ? AudioTrack.extractAllArtists(artist: trimmedArtist, title: '')
            : track.albumArtists,
        artworkPath: newArtworkPath ?? track.artworkPath,
        releaseType: updateReleaseType ? customReleaseType : track.releaseType,
        clearReleaseType: updateReleaseType && customReleaseType == null,
        year: updateReleaseYear ? customReleaseYear : track.year,
        clearYear: updateReleaseYear && customReleaseYear == null,
        fileSizeBytes: bytes,
      );
      updatedById[savedTrack.id] = savedTrack;
      if (_currentTrack?.id == savedTrack.id) _currentTrack = savedTrack;
      writtenPaths.add(track.filePath);
    }
    unawaited(_notifyMediaScanner(writtenPaths));

    if (anyFileWritten && allFilesWritten) {
      if (updateReleaseType || oldReleaseKey != newReleaseKey) {
        final priorType = _storage.loadCustomAlbumReleaseType(oldReleaseKey);
        await _storage.saveCustomAlbumReleaseType(oldReleaseKey, null);
        await _storage.saveCustomAlbumReleaseType(
          newReleaseKey,
          updateReleaseType ? null : priorType,
        );
      }
      if (updateReleaseYear || oldReleaseKey != newReleaseKey) {
        final priorYear = _storage.loadCustomAlbumReleaseYear(oldReleaseKey);
        await _storage.saveCustomAlbumReleaseYear(oldReleaseKey, null);
        await _storage.saveCustomAlbumReleaseYear(
          newReleaseKey,
          updateReleaseYear ? null : priorYear,
        );
      }
    }
    _tracks = _tracks.map((track) => updatedById[track.id] ?? track).toList();
    _invalidateLibraryCache();
    _audioHandler.updateTracksMetadata(updatedById);
    await _storage.saveTracks(_indexedTracks);
    if (albumChanged || artistChanged) {
      await _catalogScanService.invalidateAlbum(oldAlbum, oldArtist);
      await _catalogScanService.invalidateAlbum(trimmedAlbum, trimmedArtist);
    }

    final oldKey = _canvasKeyForAlbum(oldAlbum, oldArtist, artistId: artistId);
    final newKey = _canvasKeyForAlbum(
      trimmedAlbum,
      trimmedArtist,
      artistId: artistId,
    );
    if (anyFileWritten && allFilesWritten && oldKey != newKey) {
      final oldCanvas = _storage.loadCustomCanvasPath(oldKey);
      if (oldCanvas != null && oldCanvas.isNotEmpty) {
        await _storage.saveCustomCanvasPath(newKey, oldCanvas);
        await _storage.saveCustomCanvasPath(oldKey, null);
      }
    }

    if (_currentTrack != null && _currentTrack!.album == trimmedAlbum) {
      _syncCurrentTrackCanvasState(_currentTrack);
      unawaited(_loadArtworkPalette(_currentTrack!));
    }
    notifyListeners();
    if (albumChanged || artistChanged) {
      unawaited(scanSingleAlbumCatalog(trimmedAlbum, trimmedArtist));
    }
    return (
      wroteFile: anyFileWritten && allFilesWritten,
      error: lastError == null
          ? (anyFileWritten ? null : 'No album audio files found')
          : anyFileWritten
          ? 'Saved ${updatedById.length} of ${targetIds.length} tracks. $lastError'
          : lastError,
    );
  }

  Future<({bool wroteFile, bool needsPermission, String? error})>
  updateTrackMetadata({
    required String trackId,
    required String title,
    required String artist,
    required String album,
    int? trackNumber,
    bool clearTrackNumber = false,
    int? year,
    bool clearYear = false,
    String? genre,
  }) async {
    final trimmedTitle = title.trim();
    final trimmedArtist = artist.trim();
    final trimmedAlbum = album.trim();
    final trimmedGenre = genre?.trim();

    final hasWritePermission = await _ensureTagWritePermission();
    if (!hasWritePermission) {
      return (
        wroteFile: false,
        needsPermission: true,
        error: 'Allow "All files access" in Settings, then tap Save again',
      );
    }

    final updatedById = <String, AudioTrack>{};
    var fileWritten = false;
    String? writeError;

    for (final track in _tracks) {
      if (track.id == trackId) {
        final nextTitle = trimmedTitle.isEmpty ? track.title : trimmedTitle;
        final artistChanged =
            trimmedArtist.isNotEmpty && trimmedArtist != track.displayArtists;
        final nextArtist = artistChanged ? trimmedArtist : track.artist;
        final nextAlbum = trimmedAlbum.isEmpty ? track.album : trimmedAlbum;
        final clearingGenre = trimmedGenre != null && trimmedGenre.isEmpty;
        final nextGenre = trimmedGenre == null
            ? track.genre
            : (trimmedGenre.isEmpty ? null : trimmedGenre);
        final nextTrack = track.copyWith(
          title: nextTitle,
          artist: nextArtist,
          performers: artistChanged ? const [] : track.performers,
          album: nextAlbum,
          trackNumber: clearTrackNumber
              ? null
              : (trackNumber ?? track.trackNumber),
          clearTrackNumber: clearTrackNumber,
          year: clearYear ? null : (year ?? track.year),
          clearYear: clearYear,
          genre: nextGenre,
          clearGenre: clearingGenre,
        );
        final titleChanged = nextTitle != track.title;
        final albumChanged = nextAlbum != track.album;
        final numberChanged = nextTrack.trackNumber != track.trackNumber;
        final yearChanged = nextTrack.year != track.year;
        final genreChanged = nextTrack.genre != track.genre;
        var savedTrack = track;
        try {
          if (!titleChanged &&
              !artistChanged &&
              !albumChanged &&
              !numberChanged &&
              !yearChanged &&
              !genreChanged) {
            fileWritten = true;
            break;
          }
          await _rememberMetadataDefaults(track);
          final result = (await writeEditedAudioTags(
            [(path: track.filePath, dateAdded: track.dateAdded)],
            AudioTagChanges(
              title: titleChanged ? nextTitle : null,
              album: albumChanged ? nextAlbum : null,
              artist: artistChanged ? nextArtist : null,
              trackNumber: numberChanged
                  ? (value: nextTrack.trackNumber)
                  : null,
              year: yearChanged ? (value: nextTrack.year) : null,
              genre: genreChanged ? (value: nextGenre) : null,
            ),
          )).single;
          final bytes = result.bytes;
          if (bytes == null) {
            writeError = result.error;
            break;
          }
          savedTrack = nextTrack.copyWith(fileSizeBytes: bytes);
          unawaited(_notifyMediaScanner([track.filePath]));
          fileWritten = true;
        } catch (e) {
          fileWritten = false;
          writeError = _tagWriteError(e);
        }
        if (savedTrack != track) {
          updatedById[savedTrack.id] = savedTrack;
          if (_currentTrack?.id == savedTrack.id) _currentTrack = savedTrack;
        }
        break;
      }
    }

    _tracks = _tracks.map((track) => updatedById[track.id] ?? track).toList();
    _invalidateLibraryCache();
    _audioHandler.updateTracksMetadata(updatedById);
    await _storage.saveTracks(_indexedTracks);
    if (updatedById.isNotEmpty) {
      var missChanged = false;
      for (final id in updatedById.keys) {
        _localOnlyLyricsTrackIds.remove(id);
        if (_lyricsMissCheckedAt?.remove(id) != null) missChanged = true;
      }
      if (missChanged && _lyricsMissCheckedAt != null) {
        unawaited(_storage.saveLyricsMissCache(_lyricsMissCheckedAt!));
      }
      unawaited(
        autoDownloadLyrics(
          importedPaths: updatedById.values.map((t) => t.filePath).toSet(),
        ),
      );
    }
    notifyListeners();
    return (
      wroteFile: fileWritten,
      needsPermission: false,
      error:
          writeError ??
          (fileWritten ? null : 'Audio file no longer in library'),
    );
  }

  String _tagWriteError(Object error) => switch (error) {
    FormatException() => error.message,
    FileSystemException() => error.message,
    _ => 'Could not write the audio file',
  };

  Future<String> updateArtistMetadata({
    required String oldArtist,
    required String newArtist,
    required String artistId,
    String? newGenre,
    String? newArtworkPath,
    bool clearCustomPhoto = false,
  }) async {
    final trimmedArtist = newArtist.trim().isEmpty
        ? oldArtist
        : newArtist.trim();
    final legacy = AudioTrack.isLegacyArtistId(artistId);
    final collides =
        legacy &&
        trimmedArtist != oldArtist &&
        _allArtistGroups.any(
          (artist) =>
              artist.id != artistId &&
              AudioTrack.normalizeArtistName(artist.name) ==
                  AudioTrack.normalizeArtistName(trimmedArtist),
        );
    final nextId = !legacy
        ? artistId
        : collides
        ? _newLocalArtistId()
        : AudioTrack.legacyArtistId(trimmedArtist);
    final oldKey = _artistStorageKey(oldArtist, artistId);
    final newKey = _artistStorageKey(trimmedArtist, nextId);

    if (trimmedArtist != oldArtist) {
      final hasPermission = await _ensureTagWritePermission();
      final targets = _tracks
          .where((track) => track.primaryArtistId == artistId)
          .toList();
      for (final track in targets) {
        await _rememberMetadataDefaults(track);
      }
      final results = hasPermission && targets.isNotEmpty
          ? await writeEditedAudioTags([
              for (final track in targets)
                (path: track.filePath, dateAdded: track.dateAdded),
            ], AudioTagChanges(artist: trimmedArtist))
          : const <AudioTagResult>[];

      final updatedById = <String, AudioTrack>{};
      final writtenPaths = <String>[];
      for (final (index, track) in targets.indexed) {
        final ids = Map<String, String>.of(track.embeddedArtistIds);
        if (ids.remove(track.artist) case final String embeddedId) {
          ids[trimmedArtist] = embeddedId;
        }
        final bytes = index < results.length ? results[index].bytes : null;
        final nextTrack = track.copyWith(
          artist: trimmedArtist,
          embeddedArtistIds: ids,
          localArtistId: AudioTrack.isLegacyArtistId(nextId) ? null : nextId,
          fileSizeBytes: bytes,
        );
        updatedById[nextTrack.id] = nextTrack;
        if (bytes != null) writtenPaths.add(track.filePath);
      }
      unawaited(_notifyMediaScanner(writtenPaths));
      _tracks = _tracks.map((track) => updatedById[track.id] ?? track).toList();
      if (_currentTrack case final current?) {
        _currentTrack = updatedById[current.id] ?? current;
      }
      _invalidateLibraryCache();
      _audioHandler.updateTracksMetadata(updatedById);
      await _storage.saveTracks(_indexedTracks);

      if (oldKey != newKey) {
        final oldPhoto = _storage.loadCustomArtistPhoto(oldKey);
        if (oldPhoto != null && oldPhoto.isNotEmpty) {
          await _storage.saveCustomArtistPhoto(newKey, oldPhoto);
          await _storage.saveCustomArtistPhoto(oldKey, null);
        }
        final oldGenre = _storage.loadCustomArtistGenre(oldKey);
        if (oldGenre != null && oldGenre.isNotEmpty) {
          await _storage.saveCustomArtistGenre(newKey, oldGenre);
          await _storage.saveCustomArtistGenre(oldKey, null);
        }
      }
    }

    if (clearCustomPhoto) {
      await _storage.saveCustomArtistPhoto(newKey, null);
    } else if (newArtworkPath != null && newArtworkPath.isNotEmpty) {
      await _storage.saveCustomArtistPhoto(newKey, newArtworkPath);
    }

    if (newGenre != null) {
      final trimmedGenre = newGenre.trim();
      await _storage.saveCustomArtistGenre(
        newKey,
        trimmedGenre.isEmpty ? null : trimmedGenre,
      );
    }

    _invalidateLibraryCache();
    notifyListeners();

    if (trimmedArtist != oldArtist && _canUseNameCatalog(trimmedArtist, null)) {
      unawaited(
        _catalogScanService
            .scanArtistGenre(artist: trimmedArtist, forceRefresh: true)
            .then((_) {
              _invalidateLibraryCache();
              notifyListeners();
            }),
      );
    }
    return nextId;
  }

  String _newLocalArtistId() {
    final random = Random.secure();
    final bytes = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    );
    return 'local:${bytes.join()}';
  }

  Future<String?> assignArtistIdentity({
    required ArtistGroup source,
    required Set<String> trackIds,
    ArtistGroup? destination,
  }) async {
    if (destination != null &&
        (source.id == destination.id ||
            AudioTrack.normalizeArtistName(source.name) !=
                AudioTrack.normalizeArtistName(destination.name))) {
      return null;
    }
    final id = destination?.id ?? _newLocalArtistId();
    final selected = _tracks
        .where(
          (track) =>
              trackIds.contains(track.id) && track.primaryArtistId == source.id,
        )
        .toList();
    final artByTrack = <String, String?>{};
    for (final track in selected) {
      artByTrack[track.id] = await _scanner.artworkForArtistAssignment(
        track,
        id,
      );
    }
    final updates = <String, AudioTrack>{
      for (final track in _tracks)
        if (artByTrack.containsKey(track.id) &&
            track.primaryArtistId == source.id)
          track.id: track.copyWith(
            localArtistId: id,
            artworkPath: artByTrack[track.id],
          ),
    };
    if (updates.isEmpty) return null;
    final tracks = _tracks.map((track) => updates[track.id] ?? track).toList();
    _tracks = tracks;
    final active = _currentTrack;
    if (active != null) _currentTrack = updates[active.id] ?? active;
    _audioHandler.updateTracksMetadata(updates);
    _invalidateLibraryCache();
    _syncCurrentTrackCanvasState();
    await _storage.saveTracks(_indexedTracks);
    notifyListeners();
    return id;
  }

  Future<bool> pickCustomCanvasForCurrentTrack() async {
    final track = _currentTrack;
    if (track == null) return false;
    final path = await pickCustomCanvasForAlbum(
      track.album,
      track.artist,
      artistId: track.primaryArtistId,
    );
    return path != null;
  }

  Future<void> clearCustomCanvasForCurrentTrack() async {
    final track = _currentTrack;
    if (track == null) return;
    await clearCustomCanvasForAlbum(
      track.album,
      track.artist,
      artistId: track.primaryArtistId,
    );
  }

  Future<void> setAutoFetchLyrics(bool value) async {
    _autoFetchLyrics = value;
    await _storage.saveAutoFetchLyrics(value);
    if (!value) {
      _lyricsDownloadToken++;
    }
    notifyListeners();
    if (value && !_disposed) {
      unawaited(autoDownloadLyrics());
    }
  }

  static const int _lyricsAutoDownloadConcurrency = 3;
  static const Duration _lyricsMissTtl = Duration(days: 7);
  Future<void>? _activeLyricsDownload;
  Set<String>? _activeLyricsPaths;
  bool _activeLyricsForceRetry = false;
  bool _pendingLyricsDownload = false;
  bool _pendingLyricsForceRetry = false;
  Set<String>? _pendingLyricsPaths;
  int _lyricsDownloadToken = 0;
  Map<String, int>? _lyricsMissCheckedAt;
  final Set<String> _localOnlyLyricsTrackIds = {};
  int _lyricsDownloadDone = 0;
  int _lyricsDownloadTotal = 0;
  int _mediaDownloadToken = 0;
  Future<void>? _activeMotionDownload;
  int _motionDownloadDone = 0;
  int _motionDownloadTotal = 0;
  Future<void>? _activeArtistPhotoDownload;
  int _artistPhotoDownloadDone = 0;
  int _artistPhotoDownloadTotal = 0;

  bool get isDownloadingLyrics => _activeLyricsDownload != null;
  bool get isDownloadingAnimatedCovers => _activeMotionDownload != null;
  bool get isDownloadingArtistPhotos => _activeArtistPhotoDownload != null;
  bool get isAnyMediaDownloadActive =>
      _isScanningCatalog ||
      isDownloadingLyrics ||
      isDownloadingAnimatedCovers ||
      isDownloadingArtistPhotos;
  int get lyricsDownloadDone => _lyricsDownloadDone;
  int get lyricsDownloadTotal => _lyricsDownloadTotal;
  int get motionDownloadDone => _motionDownloadDone;
  int get motionDownloadTotal => _motionDownloadTotal;
  int get artistPhotoDownloadDone => _artistPhotoDownloadDone;
  int get artistPhotoDownloadTotal => _artistPhotoDownloadTotal;

  bool isDownloadingCategory(MediaCacheCategory category) => switch (category) {
    MediaCacheCategory.animatedCovers => isDownloadingAnimatedCovers,
    MediaCacheCategory.lyrics => isDownloadingLyrics,
    MediaCacheCategory.artistPhotos => isDownloadingArtistPhotos,
  };

  String? categoryDownloadProgressLabel(MediaCacheCategory category) {
    if (!isDownloadingCategory(category)) return null;
    final (done, total) = switch (category) {
      MediaCacheCategory.animatedCovers => (
        _motionDownloadDone,
        _motionDownloadTotal,
      ),
      MediaCacheCategory.lyrics => (_lyricsDownloadDone, _lyricsDownloadTotal),
      MediaCacheCategory.artistPhotos => (
        _artistPhotoDownloadDone,
        _artistPhotoDownloadTotal,
      ),
    };
    if (total <= 0) return 'Checking…';
    return 'Downloading ($done / $total)…';
  }

  Future<void> downloadMissingCategory(MediaCacheCategory category) =>
      switch (category) {
        MediaCacheCategory.animatedCovers => downloadMissingAnimatedCovers(),
        MediaCacheCategory.lyrics => autoDownloadLyrics(forceRetryMisses: true),
        MediaCacheCategory.artistPhotos => downloadMissingArtistPhotos(),
      };

  /// Downloads missing animated covers only for albums in the library without
  /// re-scanning artist photos or lyrics.
  Future<void> downloadMissingAnimatedCovers() {
    if (_disposed ||
        !_isAppForeground ||
        _cleaningCache ||
        _tracks.isEmpty ||
        !_storage.canScanCategory(MediaCacheCategory.animatedCovers)) {
      return Future.value();
    }
    if (_activeMotionDownload != null) return _activeMotionDownload!;
    final run = _runDownloadMissingAnimatedCovers();
    _activeMotionDownload = run;
    return run;
  }

  Future<void> _runDownloadMissingAnimatedCovers() async {
    final token = _mediaDownloadToken;
    bool stopped() =>
        _disposed ||
        !_isAppForeground ||
        _cleaningCache ||
        token != _mediaDownloadToken ||
        !_storage.canScanCategory(MediaCacheCategory.animatedCovers);
    final clock = Stopwatch()..start();
    void notifyProgress({bool force = false}) {
      if (_disposed) return;
      if (!force && clock.elapsedMilliseconds < 400) return;
      clock.reset();
      notifyListeners();
    }

    try {
      await _catalogScanService.loadCache();
      if (stopped()) return;

      final quality = animatedArtworkQuality;
      final albumSeeds =
          <String, ({String album, String artist, String sampleTitle})>{};
      for (final track in _tracks) {
        if (track.album.trim().isEmpty ||
            track.album.trim().toLowerCase() == 'unknown album') {
          continue;
        }
        if (!_canUseAlbumNameCatalog(track.album, track.artist)) continue;
        final key = CatalogScanService.albumKey(track.album, track.artist);
        if (_storage.motionRemoved(key)) continue;
        albumSeeds.putIfAbsent(
          key,
          () => (
            album: track.album,
            artist: track.artist,
            sampleTitle: track.title,
          ),
        );
      }

      final pending = <({String album, String artist, String sampleTitle})>[];
      for (final seed in albumSeeds.values) {
        final cached = _catalogScanService.getCachedAlbum(
          seed.album,
          seed.artist,
        );
        final localPath = cached?.tallAnimatedArtworkPath;
        final hasLocal =
            localPath != null &&
            localPath.isNotEmpty &&
            File(localPath).existsSync();
        final needs =
            !hasLocal &&
            (CatalogScanService.needsAnimatedArtworkRefresh(
                  cached,
                  quality: quality,
                ) ||
                (cached?.tallAnimatedArtworkStreamUrl?.isNotEmpty ?? false));
        if (needs) pending.add(seed);
      }

      if (pending.isEmpty || stopped()) return;
      _motionDownloadDone = 0;
      _motionDownloadTotal = pending.length;
      notifyProgress(force: true);

      for (final seed in pending) {
        if (stopped()) break;
        final cached = _catalogScanService.getCachedAlbum(
          seed.album,
          seed.artist,
        );
        final ctx = _albumScanContext(
          seed.album,
          seed.artist,
          sampleTrackTitle: seed.sampleTitle,
        );
        final resultPath = await _storage.runDownloadScan(
          () => _catalogScanService.scanAppleMusicAnimatedArtwork(
            album: seed.album,
            artist: seed.artist,
            allArtists: ctx.allArtists,
            releaseType: ctx.releaseType ?? cached?.effectiveReleaseType,
            releaseYear: ctx.releaseYear ?? cached?.releaseDate?.year,
            localTrackCount: ctx.localTrackCount,
            expectedTrackTotal: ctx.expectedTrackTotal,
            sampleTrackTitle: ctx.sampleTrackTitle,
            trackTitles: ctx.trackTitles,
            forceRefresh: false,
          ),
          category: MediaCacheCategory.animatedCovers,
        );
        if (resultPath != null &&
            _currentTrack != null &&
            _currentTrack!.album == seed.album &&
            _currentTrack!.artist == seed.artist) {
          _syncCurrentTrackCanvasState(_currentTrack);
        }
        _motionDownloadDone++;
        notifyProgress();
      }
    } finally {
      await _catalogScanService.flushChanges();
      _activeMotionDownload = null;
      _motionDownloadDone = 0;
      _motionDownloadTotal = 0;
      if (!_disposed) {
        _invalidateCatalogViews();
        notifyListeners();
      }
    }
  }

  /// Downloads missing artist portraits only for artists in the library without
  /// scanning animated covers or lyrics.
  Future<void> downloadMissingArtistPhotos() {
    if (_disposed ||
        !_isAppForeground ||
        _cleaningCache ||
        _tracks.isEmpty ||
        !_storage.canScanCategory(MediaCacheCategory.artistPhotos)) {
      return Future.value();
    }
    if (_activeArtistPhotoDownload != null) return _activeArtistPhotoDownload!;
    final run = _runDownloadMissingArtistPhotos();
    _activeArtistPhotoDownload = run;
    return run;
  }

  Future<void> _runDownloadMissingArtistPhotos() async {
    final token = _mediaDownloadToken;
    bool stopped() =>
        _disposed ||
        !_isAppForeground ||
        _cleaningCache ||
        token != _mediaDownloadToken ||
        !_storage.canScanCategory(MediaCacheCategory.artistPhotos);
    final clock = Stopwatch()..start();
    void notifyProgress({bool force = false}) {
      if (_disposed) return;
      if (!force && clock.elapsedMilliseconds < 400) return;
      clock.reset();
      notifyListeners();
    }

    try {
      await _catalogScanService.loadCache();
      if (stopped()) return;

      final artistSeeds = <String, AudioTrack>{};
      for (final track in _tracks) {
        final credits = track.allArtists;
        final names = credits.isNotEmpty ? credits : [track.artist];
        for (final name in names) {
          final cleaned = name.trim();
          if (cleaned.isEmpty || cleaned.toLowerCase() == 'unknown artist') {
            continue;
          }
          if (!_canUseNameCatalog(cleaned, null)) continue;
          if (customArtistPhotoFor(cleaned) != null) continue;
          if (cleaned == track.artist || !artistSeeds.containsKey(cleaned)) {
            artistSeeds[cleaned] = track;
          }
        }
      }

      final pending = <MapEntry<String, AudioTrack>>[];
      for (final entry in artistSeeds.entries) {
        final cached = _catalogScanService.getCachedArtist(entry.key);
        final path = cached?.imagePath;
        final hasPhoto =
            path != null && path.isNotEmpty && File(path).existsSync();
        final needsUpgrade =
            cached != null &&
            cached.imageVersion < CatalogScanService.currentArtistImageVersion;
        if (!hasPhoto || needsUpgrade) {
          pending.add(entry);
        }
      }

      if (pending.isEmpty || stopped()) return;
      _artistPhotoDownloadDone = 0;
      _artistPhotoDownloadTotal = pending.length;
      notifyProgress(force: true);

      for (final entry in pending) {
        if (stopped()) break;
        final cached = _catalogScanService.getCachedArtist(entry.key);
        final needsUpgrade =
            cached != null &&
            cached.imageVersion < CatalogScanService.currentArtistImageVersion;
        await _storage.runDownloadScan(
          () => _catalogScanService.scanArtistProfile(
            artist: entry.key,
            sampleTrackTitle: entry.value.title,
            sampleAlbum: entry.value.album,
            forceRefresh: needsUpgrade,
            includeVideoProfile: _artistVideoProfileEnabled,
          ),
          category: MediaCacheCategory.artistPhotos,
        );
        _artistPhotoDownloadDone++;
        notifyProgress();
      }
    } finally {
      await _catalogScanService.flushChanges();
      _activeArtistPhotoDownload = null;
      _artistPhotoDownloadDone = 0;
      _artistPhotoDownloadTotal = 0;
      if (!_disposed) {
        _invalidateCatalogViews();
        notifyListeners();
      }
    }
  }

  bool get _canAutoDownloadLyrics =>
      !_disposed &&
      _isAppForeground &&
      _autoFetchLyrics &&
      !_cleaningCache &&
      _tracks.isNotEmpty &&
      _storage.canScanCategory(MediaCacheCategory.lyrics);

  bool get _canScheduleAutoDownloadLyrics =>
      !_disposed &&
      _isAppForeground &&
      _autoFetchLyrics &&
      !_cleaningCache &&
      _tracks.isNotEmpty &&
      options.online &&
      !_storage.isCategoryDisabled(MediaCacheCategory.lyrics) &&
      !_storage.isCategoryFull(MediaCacheCategory.lyrics);

  /// Quietly downloads and caches lyrics for library tracks in the foreground,
  /// prioritizing the current track and upcoming queue while skipping cached,
  /// local, and recently checked tracks with gentle concurrency and pacing.
  Future<void> autoDownloadLyrics({
    Set<String>? importedPaths,
    bool forceRetryMisses = false,
  }) {
    if (!_canScheduleAutoDownloadLyrics) return Future.value();
    if (_activeLyricsDownload != null) {
      final alreadyCovered =
          _activeLyricsPaths == null &&
          (!forceRetryMisses || _activeLyricsForceRetry);
      if (!alreadyCovered) {
        if (!_pendingLyricsDownload) {
          _pendingLyricsPaths = importedPaths?.toSet();
        } else if (importedPaths == null) {
          _pendingLyricsPaths = null;
        } else {
          _pendingLyricsPaths?.addAll(importedPaths);
        }
        _pendingLyricsForceRetry = _pendingLyricsForceRetry || forceRetryMisses;
        _pendingLyricsDownload = true;
      }
      return _activeLyricsDownload!;
    }
    _activeLyricsPaths = importedPaths?.toSet();
    _activeLyricsForceRetry = forceRetryMisses;
    final run = _runAutoDownloadLyrics(
      importedPaths: importedPaths,
      forceRetryMisses: forceRetryMisses,
    );
    _activeLyricsDownload = run;
    return run;
  }

  Future<void> _runAutoDownloadLyrics({
    Set<String>? importedPaths,
    bool forceRetryMisses = false,
  }) async {
    final token = _lyricsDownloadToken;
    var abortOnNetwork = false;
    bool stopped() =>
        abortOnNetwork ||
        !_canAutoDownloadLyrics ||
        token != _lyricsDownloadToken;
    var missDirty = false;
    var unsavedMisses = 0;
    final progressClock = Stopwatch()..start();

    void notifyProgress({bool force = false}) {
      if (_disposed) return;
      if (!force && progressClock.elapsedMilliseconds < 400) return;
      progressClock.reset();
      notifyListeners();
    }

    try {
      if (_storage.isCleaning) {
        await _storage.waitForCleanup();
      }
      if (stopped()) return;
      final cachedIds = await _lyricsService.cachedLyricsTrackIds();
      if (stopped()) return;

      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final cutoffMs = nowMs - _lyricsMissTtl.inMilliseconds;
      final liveIds = {for (final t in _tracks) t.id};
      final missMap =
          _lyricsMissCheckedAt ??= await _storage.loadLyricsMissCache();
      if (stopped()) return;
      final beforePrune = missMap.length;
      missMap.removeWhere(
        (id, checkedAt) => checkedAt < cutoffMs || !liveIds.contains(id),
      );
      if (missMap.length != beforePrune) missDirty = true;

      final prioritized = <AudioTrack>[];
      final seen = <String>{};
      void addCandidate(AudioTrack? track) {
        if (track == null || track.title.trim().isEmpty) return;
        if (importedPaths != null && !importedPaths.contains(track.filePath)) {
          return;
        }
        if (seen.add(track.id)) prioritized.add(track);
      }

      if (importedPaths == null) {
        addCandidate(_currentTrack);
        final queue = queueTracks;
        final startIdx = currentQueueIndex >= 0 ? currentQueueIndex : 0;
        for (var i = startIdx; i < queue.length; i++) {
          addCandidate(queue[i]);
        }
        final recent = List<AudioTrack>.of(_tracks)
          ..sort((a, b) => b.dateAdded.compareTo(a.dateAdded));
        for (final track in recent) {
          addCandidate(track);
        }
      } else {
        for (final track in _tracks) {
          addCandidate(track);
        }
      }

      final pending = <AudioTrack>[];
      for (var i = 0; i < prioritized.length; i++) {
        if (i > 0 && i % 48 == 0) {
          await Future<void>.delayed(Duration.zero);
          if (stopped()) return;
        }
        final track = prioritized[i];
        if (cachedIds.contains(track.id)) continue;
        if (_localOnlyLyricsTrackIds.contains(track.id)) continue;
        if (!forceRetryMisses) {
          final prevMiss = missMap[track.id];
          if (prevMiss != null && prevMiss >= cutoffMs) continue;
        }
        pending.add(track);
      }

      if (pending.isEmpty || stopped()) return;
      _lyricsDownloadDone = 0;
      _lyricsDownloadTotal = pending.length;
      notifyProgress(force: true);

      var nextIndex = 0;
      var consecutiveNetworkFailures = 0;

      Future<void> worker() async {
        while (!stopped()) {
          if (nextIndex >= pending.length) break;
          final track = pending[nextIndex++];
          if (_lyricsTrackId == track.id &&
              _lyricsState == LyricsLoadState.loading) {
            _lyricsDownloadDone++;
            notifyProgress();
            continue;
          }

          if (await _lyricsService.hasSidecarOrEmbeddedLyrics(track)) {
            _localOnlyLyricsTrackIds.add(track.id);
            _lyricsDownloadDone++;
            notifyProgress();
            continue;
          }
          if (stopped()) break;

          ({LyricsDocument? document, bool contacted}) result;
          try {
            result = await _storage.runDownloadScan(
              () => _lyricsService.downloadLyricsForLibrary(track),
              category: MediaCacheCategory.lyrics,
            );
          } catch (_) {
            if (++consecutiveNetworkFailures >= 6) {
              abortOnNetwork = true;
              break;
            }
            if (_lyricsAutoDownloadDelay > Duration.zero && !stopped()) {
              await Future<void>.delayed(const Duration(milliseconds: 1200));
            }
            continue;
          }

          final doc = result.document;
          if (doc != null && !doc.isEmpty) {
            consecutiveNetworkFailures = 0;
            cachedIds.add(track.id);
            if (missMap.remove(track.id) != null) missDirty = true;
            if (!_disposed &&
                _currentTrack?.id == track.id &&
                _currentLyrics == null &&
                _lyricsState == LyricsLoadState.empty) {
              _lyricsTrackId = track.id;
              _currentLyrics = doc;
              _lyricsState = LyricsLoadState.data;
              _lyricsError = null;
              notifyListeners();
            }
          } else if (!result.contacted) {
            // Offline, timeout, or upstream 429/5xx — back off and stop after
            // 6 consecutive failures so we never poison the 7-day miss cache.
            if (++consecutiveNetworkFailures >= 6) {
              abortOnNetwork = true;
              break;
            }
            if (_lyricsAutoDownloadDelay > Duration.zero && !stopped()) {
              await Future<void>.delayed(const Duration(milliseconds: 1200));
            }
          } else if (!stopped()) {
            consecutiveNetworkFailures = 0;
            missMap[track.id] = DateTime.now().millisecondsSinceEpoch;
            missDirty = true;
            if (++unsavedMisses >= 10) {
              unsavedMisses = 0;
              missDirty = false;
              await _storage.saveLyricsMissCache(missMap);
            }
          }

          _lyricsDownloadDone++;
          notifyProgress();
          if (_lyricsAutoDownloadDelay > Duration.zero && !stopped()) {
            await Future<void>.delayed(_lyricsAutoDownloadDelay);
          }
        }
      }

      final workerCount = pending.length < _lyricsAutoDownloadConcurrency
          ? pending.length
          : _lyricsAutoDownloadConcurrency;
      await Future.wait([for (var i = 0; i < workerCount; i++) worker()]);
    } finally {
      if (missDirty && _lyricsMissCheckedAt != null) {
        await _storage.saveLyricsMissCache(_lyricsMissCheckedAt!);
      }
      _activeLyricsDownload = null;
      _activeLyricsPaths = null;
      _activeLyricsForceRetry = false;
      _lyricsDownloadDone = 0;
      _lyricsDownloadTotal = 0;
      if (!_disposed) notifyListeners();
      final runPending = _pendingLyricsDownload && _canScheduleAutoDownloadLyrics;
      final nextPaths = _pendingLyricsPaths;
      final nextForceRetry = _pendingLyricsForceRetry;
      _pendingLyricsDownload = false;
      _pendingLyricsForceRetry = false;
      _pendingLyricsPaths = null;
      if (runPending) {
        unawaited(
          autoDownloadLyrics(
            importedPaths: nextPaths,
            forceRetryMisses: nextForceRetry,
          ),
        );
      }
    }
  }

  Future<void> setColorMiniPlayer(bool enabled) async {
    _colorMiniPlayer = enabled;
    notifyListeners();
    if (_currentTrack case final AudioTrack track when enabled) {
      unawaited(_loadMiniPlayerAlbumTint(track));
    }
    await _storage.saveColorMiniPlayer(enabled);
  }

  Future<void> setPlayerBackgroundStyle(PlayerBackgroundStyle style) async {
    await _storage.savePlayerBackgroundStyle(PlayerBackgroundStyle.gradient);
    notifyListeners();
  }

  /// Clears persisted retry cooldowns so an explicit user-triggered
  /// "Scan & download all" retries previously rate-limited or missed items.
  void clearCatalogCooldowns() {
    _catalogScanService.clearRetryAfter();
  }

  /// Automatically verifies release types and
  /// genres for albums and artists in the background, caching results to disk.
  Future<void> autoScanCatalog({
    bool forceRefresh = false,
    Set<String>? importedPaths,
  }) async {
    if (_tracks.isEmpty || _disposed || !options.online) return;
    if (_catalogScanRunning) {
      // Merge overlapping imports. A pending library-wide scan covers them all.
      if (_pendingCatalogRefresh == null) {
        _pendingCatalogPaths = importedPaths?.toSet();
      } else if (importedPaths == null) {
        _pendingCatalogPaths = null;
      } else {
        _pendingCatalogPaths?.addAll(importedPaths);
      }
      _pendingCatalogRefresh =
          forceRefresh || (_pendingCatalogRefresh ?? false);
      return;
    }

    _catalogScanRunning = true;
    try {
      await _storage.runCatalogScan(
        () => _scanCatalog(forceRefresh, importedPaths),
      );
    } finally {
      _catalogScanRunning = false;
      await _catalogScanService.flushChanges();
    }
  }

  Future<void> _scanCatalog(
    bool forceRefresh,
    Set<String>? importedPaths,
  ) async {
    bool stopped() => _disposed || !options.online;
    final now = DateTime.now();
    bool canRetry(String key) =>
        forceRefresh || _catalogScanService.canRetryCatalogKey(key, now: now);
    void recordResult(
      String key,
      bool complete, {
      Duration cooldown = const Duration(hours: 24),
    }) {
      if (stopped()) return;
      _catalogScanService.recordCatalogRetry(
        key,
        complete: complete,
        cooldown: cooldown,
      );
    }

    var notifiedScanning = false;
    void beginScanning() {
      if (notifiedScanning) return;
      notifiedScanning = true;
      _isScanningCatalog = true;
      notifyListeners();
    }

    var catalogChanged = false;
    try {
      if (!_catalogScanService.isCacheLoaded) {
        await _catalogScanService.loadCache();
      }

      final albumSeeds =
          <String, ({String album, String artist, String sampleTitle})>{};
      final artistSeeds = <String, AudioTrack>{};
      for (final track in _tracks) {
        if (importedPaths != null && !importedPaths.contains(track.filePath))
          continue;
        final albumKey = CatalogScanService.albumKey(track.album, track.artist);
        albumSeeds.putIfAbsent(
          albumKey,
          () => (
            album: track.album,
            artist: track.artist,
            sampleTitle: track.title,
          ),
        );
        final credits = track.allArtists;
        final names = credits.isNotEmpty ? credits : [track.artist];
        for (final name in names) {
          final cleaned = name.trim();
          if (cleaned.isNotEmpty && cleaned.toLowerCase() != 'unknown artist') {
            if (cleaned == track.artist || !artistSeeds.containsKey(cleaned)) {
              artistSeeds[cleaned] = track;
            }
          }
        }
      }

      final sinceCatalogUpdate = Stopwatch()..start();

      void publishCatalogUpdates() {
        if (!catalogChanged ||
            sinceCatalogUpdate.elapsed < const Duration(seconds: 2)) {
          return;
        }
        catalogChanged = false;
        sinceCatalogUpdate.reset();
        _invalidateCatalogViews();
        notifyListeners();
      }

      var visited = 0;
      for (final entry in albumSeeds.entries) {
        final seed = entry.value;
        final metaKey = 'album:${entry.key}';
        final motionKey = 'motion:${entry.key}';
        if (++visited % 32 == 0) await Future<void>.delayed(Duration.zero);
        if (stopped()) return;
        if (!_canUseAlbumNameCatalog(seed.album, seed.artist)) continue;
        var cached = _catalogScanService.getCachedAlbum(
          seed.album,
          seed.artist,
        );
        final needsMetadataRefresh =
            cached == null ||
            cached.releaseTypeScanVersion <
                CatalogScanService.currentReleaseTypeScanVersion;
        if ((forceRefresh || needsMetadataRefresh) && canRetry(metaKey)) {
          beginScanning();
          final metaCtx = _albumScanContext(
            seed.album,
            seed.artist,
            sampleTrackTitle: seed.sampleTitle,
          );
          final scanned = await _catalogScanService.scanAlbum(
            album: seed.album,
            artist: seed.artist,
            allArtists: metaCtx.allArtists,
            releaseType: metaCtx.releaseType,
            releaseYear: metaCtx.releaseYear,
            localTrackCount: metaCtx.localTrackCount,
            expectedTrackTotal: metaCtx.expectedTrackTotal,
            sampleTrackTitle: metaCtx.sampleTrackTitle,
            forceRefresh: cached != null,
          );
          cached =
              scanned ??
              _catalogScanService.getCachedAlbum(seed.album, seed.artist) ??
              cached;
          final complete =
              cached != null &&
              cached.releaseTypeScanVersion >=
                  CatalogScanService.currentReleaseTypeScanVersion;
          recordResult(
            metaKey,
            complete,
            cooldown: cached != null
                ? const Duration(days: 7)
                : const Duration(hours: 24),
          );
          if (scanned != null) {
            catalogChanged = true;
          }
        }

        if (stopped()) return;
        for (final name in cached?.albumArtists ?? const <String>[]) {
          final sample = artistSeeds[seed.artist];
          if (sample != null && name.trim().isNotEmpty) {
            artistSeeds.putIfAbsent(name.trim(), () => sample);
          }
        }
        if (!_storage.canScanMediaFor(MediaCacheCategory.animatedCovers)) {
          publishCatalogUpdates();
          continue;
        }
        final refreshMotion = CatalogScanService.needsAnimatedArtworkRefresh(
          cached,
          quality: animatedArtworkQuality,
        );
        if ((forceRefresh || refreshMotion) && canRetry(motionKey)) {
          beginScanning();
          final motionCtx = _albumScanContext(
            seed.album,
            seed.artist,
            sampleTrackTitle: seed.sampleTitle,
          );
          final hadMotionBefore =
              (cached?.tallAnimatedArtworkPath?.isNotEmpty ?? false) ||
              (cached?.tallAnimatedArtworkStreamUrl?.isNotEmpty ?? false);
          final motionPath = await _storage.runDownloadScan(
            () => _catalogScanService.scanAppleMusicAnimatedArtwork(
              album: seed.album,
              artist: seed.artist,
              allArtists: motionCtx.allArtists,
              releaseType:
                  motionCtx.releaseType ?? cached?.effectiveReleaseType,
              releaseYear: motionCtx.releaseYear ?? cached?.releaseDate?.year,
              localTrackCount: motionCtx.localTrackCount,
              expectedTrackTotal: motionCtx.expectedTrackTotal,
              sampleTrackTitle: motionCtx.sampleTrackTitle,
              trackTitles: motionCtx.trackTitles,
              forceRefresh: forceRefresh || (cached != null && refreshMotion),
            ),
            category: MediaCacheCategory.animatedCovers,
          );
          if (_storage.canScanMediaFor(MediaCacheCategory.animatedCovers)) {
            recordResult(
              motionKey,
              !CatalogScanService.needsAnimatedArtworkRefresh(
                _catalogScanService.getCachedAlbum(seed.album, seed.artist),
                quality: animatedArtworkQuality,
              ),
              cooldown: const Duration(days: 7),
            );
          }
          if (motionPath != null || hadMotionBefore) {
            catalogChanged = true;
            if (_currentTrack != null &&
                _currentTrack!.album == seed.album &&
                _currentTrack!.artist == seed.artist) {
              _syncCurrentTrackCanvasState(_currentTrack);
            }
          }
        }

        publishCatalogUpdates();
      }

      for (final artistName in artistSeeds.keys) {
        if (stopped()) return;
        // An album credit may have no corresponding track artist in this
        // library. Look up its genre, but never merge distinct local IDs.
        final hasLocalArtist = _canUseNameCatalog(artistName, null);
        if (!hasLocalArtist) {
          final name = AudioTrack.normalizeArtistName(artistName);
          if (_allArtistGroups.any(
            (a) => AudioTrack.normalizeArtistName(a.name) == name,
          ))
            continue;
        }
        final cached = _catalogScanService.getCachedArtist(artistName);
        final canScanArtistPhotos = _storage.canScanMediaFor(
          MediaCacheCategory.artistPhotos,
        );
        final cachedImagePath = cached?.imagePath;
        final hasPhoto =
            canScanArtistPhotos &&
            cachedImagePath != null &&
            cachedImagePath.isNotEmpty &&
            File(cachedImagePath).existsSync();
        final needsAppleMusicUpgrade =
            cached != null &&
            cached.imageVersion < CatalogScanService.currentArtistImageVersion;
        if (stopped()) return;
        final needsPhoto =
            hasLocalArtist &&
            canScanArtistPhotos &&
            (forceRefresh ||
                cached == null ||
                needsAppleMusicUpgrade ||
                (!hasPhoto && cachedImagePath?.isNotEmpty == true));
        final needsVideoUrl =
            hasLocalArtist &&
            canScanArtistPhotos &&
            _artistVideoProfileEnabled &&
            options.online &&
            customArtistPhotoFor(artistName) == null &&
            (forceRefresh ||
                cached == null ||
                !cached.videoProfileChecked ||
                cached.videoProfileVersion <
                    CatalogScanService.currentArtistVideoVersion);
        final hasGenreDecision =
            cached != null && (cached.genres.isNotEmpty || cached.genreChecked);
        if (!needsPhoto && !needsVideoUrl && !forceRefresh && hasGenreDecision) {
          continue;
        }
        final nameKey = CatalogScanService.artistKey(artistName);
        final artistKey = needsPhoto
            ? 'photo:$nameKey'
            : (needsVideoUrl ? 'video:$nameKey' : 'genre:$nameKey');
        if (!canRetry(artistKey)) continue;
        beginScanning();
        final sample = artistSeeds[artistName];
        final res = needsPhoto
            ? await _storage.runDownloadScan(
                () => _catalogScanService.scanArtistProfile(
                  artist: artistName,
                  sampleTrackTitle: sample?.title,
                  sampleAlbum: sample?.album,
                  forceRefresh: forceRefresh || needsAppleMusicUpgrade,
                  includeVideoProfile: _artistVideoProfileEnabled,
                ),
                category: MediaCacheCategory.artistPhotos,
              )
            : needsVideoUrl
            ? await _catalogScanService.scanArtistVideoProfile(
                artist: artistName,
                sampleTrackTitle: sample?.title,
                sampleAlbum: sample?.album,
                forceRefresh: forceRefresh,
              )
            : await _catalogScanService.scanArtistGenre(
                artist: artistName,
                forceRefresh: forceRefresh,
              );
        final latestArtist =
            res ?? _catalogScanService.getCachedArtist(artistName);
        if (!needsPhoto ||
            _storage.canScanMediaFor(MediaCacheCategory.artistPhotos)) {
          final isComplete =
              latestArtist != null &&
              (needsVideoUrl && !needsPhoto
                  ? latestArtist.videoProfileChecked
                  : (latestArtist.genres.isNotEmpty ||
                            latestArtist.genreChecked) &&
                        (!needsPhoto ||
                            latestArtist.imageVersion >=
                                CatalogScanService.currentArtistImageVersion));
          recordResult(
            artistKey,
            isComplete,
            cooldown: const Duration(days: 7),
          );
          if (needsPhoto &&
              (latestArtist == null ||
                  (latestArtist.genres.isEmpty && !latestArtist.genreChecked))) {
            recordResult('genre:$nameKey', false, cooldown: const Duration(days: 7));
          }
        }
        if (res != null) {
          catalogChanged = true;
          publishCatalogUpdates();
        }
      }
    } finally {
      _isScanningCatalog = false;
      final pendingRefresh = stopped() ? null : _pendingCatalogRefresh;
      final pendingPaths = _pendingCatalogPaths;
      _pendingCatalogPaths = null;
      _pendingCatalogRefresh = null;
      if (!_disposed) {
        if (notifiedScanning || catalogChanged) {
          _invalidateCatalogViews();
          notifyListeners();
        }
        if (pendingRefresh != null) {
          unawaited(
            autoScanCatalog(
              forceRefresh: pendingRefresh,
              importedPaths: pendingPaths,
            ),
          );
        }
      }
    }
  }

  AudioTrack? _sampleTrackForArtist(String artistName) {
    final norm = AudioTrack.normalizeArtistName(artistName);
    AudioTrack? fallback;
    for (final t in _tracks) {
      if (AudioTrack.normalizeArtistName(t.artist) == norm) {
        return t;
      }
      if (fallback == null &&
          t.allArtists.any((a) => AudioTrack.normalizeArtistName(a) == norm)) {
        fallback = t;
      }
    }
    return fallback;
  }

  /// Auto-searches and caches an artist's profile portrait & genre on demand.
  /// Pass [includeVideoProfile]: true only from the Artist page so artist
  /// video profile lookups never run from other screens.
  Future<ArtistGenreResult?> fetchArtistProfilePhoto(
    String artistName, {
    bool forceRefresh = true,
    String? artistId,
    bool includeVideoProfile = false,
  }) async {
    if (!_canUseNameCatalog(artistName, artistId)) return null;
    final sample = _sampleTrackForArtist(artistName);
    final result = await _catalogScanService.scanArtistProfile(
      artist: artistName,
      sampleTrackTitle: sample?.title,
      sampleAlbum: sample?.album,
      forceRefresh: forceRefresh,
      includeVideoProfile: includeVideoProfile && _artistVideoProfileEnabled,
    );
    _invalidateLibraryCache();
    notifyListeners();
    return result;
  }

  /// Lazily discovers an artist's Apple Music video profile stream URL on
  /// demand (stream-only — never downloads video media to device storage).
  Future<void> ensureArtistVideoProfile(
    String artistName, {
    String? artistId,
    bool forceRefresh = false,
  }) async {
    if (!_artistVideoProfileEnabled || !options.online || !_isAppForeground) {
      return;
    }
    final name = artistName.trim();
    if (name.isEmpty || name.toLowerCase() == 'unknown artist') return;
    if (!_canUseNameCatalog(name, artistId)) return;
    if (customArtistPhotoFor(name, artistId: artistId) != null) return;

    final cached = _catalogScanService.getCachedArtist(name);
    if (!forceRefresh &&
        cached != null &&
        cached.videoProfileChecked &&
        cached.videoProfileVersion >=
            CatalogScanService.currentArtistVideoVersion) {
      return;
    }

    final key = CatalogScanService.artistKey(name);
    if (!_artistVideoInFlight.add(key)) return;
    final sample = _sampleTrackForArtist(name);
    var notified = false;
    try {
      final result = await _catalogScanService.scanArtistVideoProfile(
        artist: name,
        sampleTrackTitle: sample?.title,
        sampleAlbum: sample?.album,
        forceRefresh: forceRefresh,
        onResolved: (resolved) {
          if (!_disposed &&
              (resolved.videoProfileStreamUrl != null ||
                  resolved.videoProfileWideStreamUrl != null)) {
            notified = true;
            notifyListeners();
          }
        },
      );
      if (!notified &&
          !_disposed &&
          (result?.videoProfileStreamUrl != null ||
              result?.videoProfileWideStreamUrl != null)) {
        notifyListeners();
      }
    } finally {
      _artistVideoInFlight.remove(key);
    }
  }

  /// Prioritizes fetching profile portraits (and stream-only video profile
  /// URLs when enabled) for a list of artists (e.g. the artists on the
  /// currently playing track) so opening their Artist page is ready fast.
  Future<void> ensureArtistPhotosFetched(List<String> artistNames) async {
    if (!_isAppForeground) return;
    for (final raw in artistNames) {
      final name = raw.trim();
      if (name.isEmpty || name.toLowerCase() == 'unknown artist') continue;
      if (!_canUseNameCatalog(name, null)) continue;
      if (customArtistPhotoFor(name) != null) continue;
      final cached = _catalogScanService.getCachedArtist(name);
      final needsAppleUpgrade =
          cached != null &&
          cached.imageVersion < CatalogScanService.currentArtistImageVersion;
      final hasPortrait =
          autoFetchedArtistPhotoFor(name) != null && !needsAppleUpgrade;
      if (hasPortrait) {
        if (_artistVideoProfileEnabled &&
            options.online &&
            (cached == null ||
                !cached.videoProfileChecked ||
                cached.videoProfileVersion <
                    CatalogScanService.currentArtistVideoVersion)) {
          unawaited(ensureArtistVideoProfile(name));
        }
        continue;
      }
      final key = CatalogScanService.artistKey(name);
      if (!_artistPhotoInFlight.add(key)) continue;
      final sample = _sampleTrackForArtist(name);
      unawaited(
        _catalogScanService
            .scanArtistProfile(
              artist: name,
              sampleTrackTitle: sample?.title,
              sampleAlbum: sample?.album,
              forceRefresh: needsAppleUpgrade,
              includeVideoProfile: _artistVideoProfileEnabled,
            )
            .then((res) {
              if (res?.imagePath != null ||
                  res?.videoProfileStreamUrl != null ||
                  res?.videoProfileWideStreamUrl != null) {
                _invalidateLibraryCache();
                notifyListeners();
              }
            })
            .whenComplete(() => _artistPhotoInFlight.remove(key)),
      );
    }
  }

  /// Scans Apple Music for an album's animated cover `.mp4` and applies it.
  Future<String?> scanAlbumAnimatedArtwork(
    String albumName,
    String artistName, {
    String? sampleTrackTitle,
  }) async {
    if (!_canUseAlbumNameCatalog(albumName, artistName)) return null;

    final ctx = _albumScanContext(
      albumName,
      artistName,
      sampleTrackTitle: sampleTrackTitle,
    );
    await _storage.setMotionRemoved(
      CatalogScanService.albumKey(albumName, artistName),
      false,
    );
    final path = await _catalogScanService.scanAppleMusicAnimatedArtwork(
      album: albumName,
      artist: artistName,
      allArtists: ctx.allArtists,
      releaseType: ctx.releaseType,
      releaseYear: ctx.releaseYear,
      localTrackCount: ctx.localTrackCount,
      expectedTrackTotal: ctx.expectedTrackTotal,
      sampleTrackTitle: ctx.sampleTrackTitle,
      trackTitles: ctx.trackTitles,
      forceRefresh: true,
    );
    if (_currentTrack != null &&
        _currentTrack!.album == albumName &&
        _currentTrack!.artist == artistName) {
      _syncCurrentTrackCanvasState(_currentTrack);
    }
    _invalidateLibraryCache();
    notifyListeners();
    return path;
  }

  /// Scans a single album (and its artist) immediately and updates cached views.
  Future<AlbumScanResult?> scanSingleAlbumCatalog(
    String albumName,
    String artistName, {
    String? sampleTrackTitle,
  }) async {
    if (!_canUseAlbumNameCatalog(albumName, artistName)) return null;
    final ctx = _albumScanContext(
      albumName,
      artistName,
      sampleTrackTitle: sampleTrackTitle,
    );
    final result = await _catalogScanService.scanAlbum(
      album: albumName,
      artist: artistName,
      allArtists: ctx.allArtists,
      releaseType: ctx.releaseType,
      releaseYear: ctx.releaseYear,
      localTrackCount: ctx.localTrackCount,
      expectedTrackTotal: ctx.expectedTrackTotal,
      sampleTrackTitle: ctx.sampleTrackTitle,
      forceRefresh: true,
    );

    await _catalogScanService.scanAppleMusicAnimatedArtwork(
      album: albumName,
      artist: artistName,
      allArtists: ctx.allArtists,
      releaseType: ctx.releaseType ?? result?.effectiveReleaseType,
      releaseYear: ctx.releaseYear ?? result?.releaseDate?.year,
      localTrackCount: ctx.localTrackCount,
      expectedTrackTotal: ctx.expectedTrackTotal,
      sampleTrackTitle: ctx.sampleTrackTitle,
      trackTitles: ctx.trackTitles,
      forceRefresh: true,
    );
    if (_canUseNameCatalog(artistName, null)) {
      await _catalogScanService.scanArtistProfile(
        artist: artistName,
        sampleTrackTitle: ctx.sampleTrackTitle,
        sampleAlbum: albumName,
        forceRefresh: true,
      );
    }
    if (_currentTrack != null &&
        _currentTrack!.album == albumName &&
        _currentTrack!.artist == artistName) {
      _syncCurrentTrackCanvasState(_currentTrack);
    }
    _invalidateLibraryCache();
    notifyListeners();
    return result;
  }

  /// Live playback position shifted by the global and per-track lyrics offsets.
  Duration get lyricsPosition {
    if (_pendingPlaybackQueue != null) return Duration.zero;
    final shifted =
        _audioHandler.livePosition.inMilliseconds +
        _lyricsOffsetMs +
        _trackLyricsOffsetMs;
    return Duration(milliseconds: shifted < 0 ? 0 : shifted);
  }

  int get trackLyricsOffsetMs => _trackLyricsOffsetMs;

  Future<void> setTrackLyricsOffsetMs(int ms) async {
    final track = _currentTrack;
    if (track == null) return;
    _trackLyricsOffsetMs = ms.clamp(-15000, 15000);
    await _storage.saveTrackLyricsOffsetMs(track.id, _trackLyricsOffsetMs);
    notifyListeners();
  }

  Future<void> setLyricsOffsetMs(int ms) async {
    _lyricsOffsetMs = ms;
    await _storage.saveLyricsOffsetMs(ms);
    notifyListeners();
  }

  Future<void> setUserName(String name) async {
    _userName = name.trim();
    await _storage.saveUserName(_userName);
    notifyListeners();
  }

  Future<void> setUserBio(String bio) async {
    _userBio = bio.trim();
    await _storage.saveUserBio(_userBio);
    notifyListeners();
  }

  Future<String?> pickAndSetUserAvatar() async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['png', 'jpg', 'jpeg', 'webp'],
    );
    if (picked == null || picked.path == null) return null;
    final src = File(picked.path!);
    if (!await src.exists()) return null;

    final dir = await _storage.artworkCacheDir;
    final ext = p.extension(src.path).toLowerCase();
    final dest = File(
      p.join(
        dir.path,
        'profile_avatar_${DateTime.now().millisecondsSinceEpoch}$ext',
      ),
    );
    await src.copy(dest.path);

    final old = _userAvatarPath;
    _userAvatarPath = dest.path;
    await _storage.saveUserAvatarPath(dest.path);
    notifyListeners();

    if (old != null && old != dest.path) {
      try {
        final f = File(old);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
    return dest.path;
  }

  Future<void> clearUserAvatar() async {
    final old = _userAvatarPath;
    _userAvatarPath = null;
    await _storage.saveUserAvatarPath(null);
    notifyListeners();
    if (old != null) {
      try {
        final f = File(old);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
  }

  Future<String?> pickAndSetUserBanner() async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['png', 'jpg', 'jpeg', 'webp'],
    );
    if (picked == null || picked.path == null) return null;
    final src = File(picked.path!);
    if (!await src.exists()) return null;

    final dir = await _storage.artworkCacheDir;
    final ext = p.extension(src.path).toLowerCase();
    final dest = File(
      p.join(
        dir.path,
        'profile_banner_${DateTime.now().millisecondsSinceEpoch}$ext',
      ),
    );
    await src.copy(dest.path);

    final old = _userBannerPath;
    _userBannerPath = dest.path;
    await _storage.saveUserBannerPath(dest.path);
    notifyListeners();

    if (old != null && old != dest.path) {
      try {
        final f = File(old);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
    return dest.path;
  }

  Future<void> clearUserBanner() async {
    final old = _userBannerPath;
    _userBannerPath = null;
    await _storage.saveUserBannerPath(null);
    notifyListeners();
    if (old != null) {
      try {
        final f = File(old);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
  }

  Future<void> completeOnboarding() async {
    _onboardingCompleted = true;
    await _storage.saveOnboardingCompleted(true);
    notifyListeners();
  }

  Future<void> setAnimatedCanvasEnabled(bool value) async {
    _animatedCanvasEnabled = value;
    if (!value) {
      _streamWarmTimer?.cancel();
      _streamWarmTimer = null;
      _nextColorTimer?.cancel();
      _nextColorTimer = null;
      AnimatedCanvasCache.clearAll();
    }
    await _storage.saveAnimatedCanvasEnabled(value);
    if (value) _refreshCurrentAnimatedArtwork();
    notifyListeners();
  }

  Future<void> setArtistVideoProfileEnabled(bool value) async {
    _artistVideoProfileEnabled = value;
    if (!value) {
      AnimatedCanvasCache.releaseNonPlayerParked();
    }
    await _storage.saveArtistVideoProfileEnabled(value);
    notifyListeners();
    if (value &&
        _isAppForeground &&
        _storage.canScanMediaFor(MediaCacheCategory.artistPhotos)) {
      unawaited(autoScanCatalog());
    }
  }

  void _refreshCurrentAnimatedArtwork() {
    _syncCurrentTrackCanvasState();
    final track = _currentTrack;
    if (track == null || !_animatedCanvasEnabled) return;
    unawaited(
      ensureAlbumAnimatedArtwork(
        track.album,
        track.artist,
        sampleTrackTitle: track.title,
      ),
    );
  }

  Future<void> addRecentSearch(RecentSearchItem item) async {
    if (item.title.trim().isEmpty) return;
    final key = item.dedupeKey;
    _recentSearches.removeWhere((e) => e.dedupeKey == key);
    _recentSearches.insert(0, item);
    if (_recentSearches.length > StorageService.recentSearchLimit) {
      _recentSearches.removeRange(
        StorageService.recentSearchLimit,
        _recentSearches.length,
      );
    }
    await _storage.saveRecentSearches(_recentSearches);
    notifyListeners();
  }

  Future<void> removeRecentSearch(RecentSearchItem item) async {
    final key = item.dedupeKey;
    _recentSearches.removeWhere((e) => e.dedupeKey == key);
    await _storage.saveRecentSearches(_recentSearches);
    notifyListeners();
  }

  Future<void> clearRecentSearches() async {
    if (_recentSearches.isEmpty) return;
    _recentSearches = [];
    await _storage.saveRecentSearches(_recentSearches);
    notifyListeners();
  }

  Future<void> setShowPlayerAudioSpecs(bool value) async {
    _showPlayerAudioSpecs = value;
    await _storage.saveShowPlayerAudioSpecs(value);
    notifyListeners();
  }

  Future<void> setPersistentQueue(bool value) async {
    _persistentQueue = value;
    await _storage.savePersistentQueue(value);
    if (value) {
      await _persistQueueState();
    } else {
      await _storage.clearSavedQueueState();
    }
    notifyListeners();
  }

  Future<void> _persistQueueState() async {
    if (!_isInitialized || !_persistentQueue || _restoringQueue) return;
    final tracks = _audioHandler.currentTracks;
    if (tracks.isEmpty) {
      await _storage.clearSavedQueueState();
      return;
    }
    final idx = (_audioHandler.currentIndex ?? 0).clamp(0, tracks.length - 1);
    await _storage.saveQueueState(
      trackIds: tracks.map((t) => t.id).toList(),
      index: idx,
      positionMs: positionNotifier.value.inMilliseconds,
      sourceLabel: _playbackSource?.label,
      sourceTitle: _playbackSource?.title,
      sourceContextKey: _playbackSource?.contextKey,
    );
  }

  Future<void> _restorePersistentQueue() async {
    // If the background audio service is already holding a live queue, sync to it.
    if (_audioHandler.currentTracks.isNotEmpty) {
      final live =
          _audioHandler.currentTrack ?? _audioHandler.currentTracks.first;
      _currentTrack = live;
      positionNotifier.value = _audioHandler.livePosition;
      if (live.durationMs > 0) {
        durationNotifier.value = Duration(milliseconds: live.durationMs);
      }
      _restoreActivePlaySession(live, positionNotifier.value.inMilliseconds);
      unawaited(_onTrackActivated(live));
      return;
    }

    final saved = _storage.loadSavedQueueState();
    if (saved == null || saved.trackIds.isEmpty) return;
    final byId = {for (final t in _tracks) t.id: t};
    final restored = <AudioTrack>[];
    var restoredIndex = 0;
    for (var i = 0; i < saved.trackIds.length; i++) {
      final track = byId[saved.trackIds[i]];
      if (track == null) continue;
      if (i == saved.index) {
        restoredIndex = restored.length;
      }
      restored.add(track);
    }
    if (restored.isEmpty) return;
    restoredIndex = restoredIndex.clamp(0, restored.length - 1);
    final activeTrack = restored[restoredIndex];
    final clampedPosMs = activeTrack.durationMs > 0
        ? (saved.positionMs >= activeTrack.durationMs
              ? 0
              : saved.positionMs.clamp(0, activeTrack.durationMs))
        : max(0, saved.positionMs);
    final initialPos = Duration(milliseconds: clampedPosMs);
    final dispatchToken = _audioDispatchToken;

    _restoringQueue = true;
    try {
      _currentTrack = activeTrack;
      // The restored player is visible even if audio preloading stalls or fails.
      _syncCurrentTrackCanvasState(activeTrack);
      unawaited(_loadArtworkPalette(activeTrack));
      if (saved.sourceLabel != null) {
        _playbackSource = PlaybackSource(
          label: saved.sourceLabel!,
          title: saved.sourceTitle,
          contextKey: saved.sourceContextKey,
        );
        if (saved.sourceContextKey != null) {
          _shuffleEnabled = _shuffledContextKeys.contains(
            saved.sourceContextKey,
          );
          _audioHandler.setShuffleFlagOnly(_shuffleEnabled);
        }
      }
      positionNotifier.value = initialPos;
      if (activeTrack.durationMs > 0) {
        durationNotifier.value = Duration(milliseconds: activeTrack.durationMs);
      }
      _restoreActivePlaySession(activeTrack, initialPos.inMilliseconds);
      notifyListeners();

      await _audioHandler.playTrackList(
        restored,
        initialIndex: restoredIndex,
        initialPosition: initialPos,
        autoPlay: false,
      );
      if (dispatchToken == _audioDispatchToken) {
        _currentTrack = _audioHandler.currentTrack ?? activeTrack;
        unawaited(_onTrackActivated(_currentTrack!));
      }
    } catch (_) {
      // Keep restored track visible even if audio source preloading fails.
    } finally {
      _restoringQueue = false;
    }
  }

  Future<void> playQueueIndex(int index) async {
    final queue = _pendingPlaybackQueue ?? _audioHandler.currentTracks;
    if (index < 0 || index >= queue.length) return;
    _scheduleTrackSwitch(
      queue,
      index,
      _pendingPlaybackDispatch ?? _audioHandler.playTrackAt,
      directSelection: true,
    );
  }

  Future<void> addToQueue(AudioTrack track) async {
    await _audioHandler.addTrackToQueue(track);
    _currentTrack ??= _audioHandler.currentTrack;
    unawaited(_persistQueueState());
    notifyListeners();
  }

  Future<void> addTracksToQueue(List<AudioTrack> tracks) async {
    for (final track in tracks) {
      await _audioHandler.addTrackToQueue(track);
    }
    _currentTrack ??= _audioHandler.currentTrack;
    unawaited(_persistQueueState());
    notifyListeners();
  }

  Future<void> playNext(AudioTrack track) async {
    await _audioHandler.insertNextInQueue(track);
    _currentTrack ??= _audioHandler.currentTrack;
    unawaited(_persistQueueState());
    notifyListeners();
  }

  Future<void> playTracksNext(List<AudioTrack> tracks) async {
    for (var i = tracks.length - 1; i >= 0; i--) {
      await _audioHandler.insertNextInQueue(tracks[i]);
    }
    _currentTrack ??= _audioHandler.currentTrack;
    unawaited(_persistQueueState());
    notifyListeners();
  }

  Future<void> reorderQueue(int oldIndex, int newIndex) async {
    await _audioHandler.reorderQueue(oldIndex, newIndex);
    unawaited(_persistQueueState());
    notifyListeners();
  }

  Future<void> removeFromQueue(int index) async {
    await _audioHandler.removeQueueItemAt(index);
    _currentTrack = _audioHandler.currentTrack;
    unawaited(_persistQueueState());
    notifyListeners();
  }

  Future<void> onAppResumed() {
    _isAppBackgrounded = false;
    _resumeDeferredForegroundPrep();
    if (_pendingStartupScan) {
      _scheduleStartupScan();
    }
    if (_pendingForegroundCatalogScan) {
      _pendingForegroundCatalogScan = false;
      unawaited(autoScanCatalog());
    }
    if (_canScheduleAutoDownloadLyrics) {
      unawaited(autoDownloadLyrics());
    }
    return _audioHandler.restoreFullVolumeAndFocus();
  }

  Future<void> togglePlayPause() async {
    final restoration = _queueRestoration;
    if (restoration != null) {
      if (_playPendingAfterRestore) return;
      _playPendingAfterRestore = true;
      final dispatchToken = _audioDispatchToken;
      try {
        await restoration;
      } finally {
        _playPendingAfterRestore = false;
      }
      if (dispatchToken != _audioDispatchToken ||
          _audioHandler.isPlaybackRunning)
        return;
    }
    if (_pendingPlaybackQueue != null) return;
    if (_audioHandler.isPlaybackRunning) {
      try {
        await _audioHandler.pause();
      } catch (_) {
        // The handler still records the pause intent and clears loading if stalled.
      }
      return;
    }
    if (!_audioHandler.hasLoadedAudio && !_audioHandler.isMutatingQueue) {
      final track = _currentTrack ?? _audioHandler.currentTrack;
      if (track == null) return;
      _currentTrack = track;
      final queue = _audioHandler.currentTracks;
      final index = queue.indexWhere((item) => item.id == track.id);
      final resumePos = positionNotifier.value > Duration.zero
          ? positionNotifier.value
          : _audioHandler.livePosition;
      try {
        await _audioHandler.playTrackList(
          index < 0 ? [track] : queue,
          initialIndex: index < 0 ? 0 : index,
          initialPosition: resumePos,
        );
      } catch (_) {
        unawaited(pruneMissingTracks());
      }
      return;
    }
    try {
      await _audioHandler.play();
    } catch (_) {
      unawaited(pruneMissingTracks());
    }
  }

  Future<void> seekTo(Duration position) async {
    await _audioHandler.seek(position);
    unawaited(_persistQueueState());
  }

  Future<void> skipNext() async {
    final queue = _pendingPlaybackQueue ?? _audioHandler.currentTracks;
    if (queue.isEmpty) {
      await _audioHandler.skipToNext();
      return;
    }
    final index = currentQueueIndex;
    final next = (max(0, index) + 1) % queue.length;
    _scheduleTrackSwitch(
      queue,
      next,
      _pendingPlaybackDispatch ?? _audioHandler.playTrackAt,
    );
  }

  Future<void> skipPrevious() async {
    final queue = _pendingPlaybackQueue ?? _audioHandler.currentTracks;
    if (queue.isEmpty) {
      await _audioHandler.skipToPrevious();
      return;
    }
    final index = max(0, currentQueueIndex);
    final restart = positionNotifier.value > const Duration(seconds: 3);
    final previous = restart ? index : max(0, index - 1);
    _scheduleTrackSwitch(
      queue,
      previous,
      _pendingPlaybackDispatch ?? _audioHandler.playTrackAt,
      activate: !restart,
    );
  }

  Future<void> toggleContextShuffle(String contextKey) async {
    final nextEnabled = !_shuffledContextKeys.contains(contextKey);
    if (nextEnabled) {
      _shuffledContextKeys.add(contextKey);
    } else {
      _shuffledContextKeys.remove(contextKey);
    }
    unawaited(_storage.saveShuffledContexts(_shuffledContextKeys));

    if (_playbackSource?.contextKey == contextKey) {
      _shuffleEnabled = nextEnabled;
      notifyListeners();
      await _audioHandler.setShuffleMode(
        nextEnabled
            ? AudioServiceShuffleMode.all
            : AudioServiceShuffleMode.none,
      );
      unawaited(_persistQueueState());
    }
    notifyListeners();
  }

  Future<void> toggleShuffle() async {
    final nextEnabled = !_shuffleEnabled;
    _shuffleEnabled = nextEnabled;
    final activeContextKey = _playbackSource?.contextKey;
    if (activeContextKey != null) {
      if (nextEnabled) {
        _shuffledContextKeys.add(activeContextKey);
      } else {
        _shuffledContextKeys.remove(activeContextKey);
      }
      unawaited(_storage.saveShuffledContexts(_shuffledContextKeys));
    }
    notifyListeners();
    await _audioHandler.setShuffleMode(
      nextEnabled ? AudioServiceShuffleMode.all : AudioServiceShuffleMode.none,
    );
    unawaited(_persistQueueState());
    notifyListeners();
  }

  Future<void> cycleRepeatMode() async {
    final next = switch (_repeatMode) {
      AudioServiceRepeatMode.none => AudioServiceRepeatMode.all,
      AudioServiceRepeatMode.all => AudioServiceRepeatMode.one,
      _ => AudioServiceRepeatMode.none,
    };
    _repeatMode = next;
    notifyListeners();
    await _audioHandler.setRepeatMode(next);
  }

  // Equalizer
  Future<void> setEqEnabled(bool enabled) async {
    _eqEnabled = enabled;
    await _storage.saveEqEnabled(enabled);
    await _audioHandler.configureEqualizer(
      enabled: _eqEnabled,
      gainsDb: _eqBands,
    );
    notifyListeners();
  }

  Future<void> applyEqPreset(EqPreset preset) async {
    _eqPresetName = preset.name;
    _eqBands = List<double>.from(preset.gainsDb);
    await _storage.saveEqPresetName(_eqPresetName);
    await _storage.saveEqBands(_eqBands);
    await _audioHandler.configureEqualizer(
      enabled: _eqEnabled,
      gainsDb: _eqBands,
    );
    notifyListeners();
  }

  Future<void> setEqBand(int index, double gainDb) async {
    if (index < 0 || index >= _eqBands.length) return;
    final next = List<double>.from(_eqBands);
    next[index] = gainDb;
    _eqBands = next;
    _eqPresetName = 'Custom';
    await _storage.saveEqPresetName(_eqPresetName);
    await _storage.saveEqBands(_eqBands);
    await _audioHandler.configureEqualizer(
      enabled: _eqEnabled,
      gainsDb: _eqBands,
    );
    notifyListeners();
  }

  // Sleep Timer
  void setSleepTimerMinutes(int minutes) {
    _audioHandler.setSleepTimerMinutes(minutes);
    notifyListeners();
  }

  void setSleepEndOfTrack() {
    _audioHandler.setSleepEndOfTrack();
    notifyListeners();
  }

  void cancelSleepTimer() {
    _audioHandler.cancelSleepTimer();
    notifyListeners();
  }

  bool _disposed = false;

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    AnimatedCanvasCache.clearAll();
    _flushActivePlaySession(reset: true, clearSavedSession: false);
    _audioHandler.onNaturalEnd = null;
    _audioHandler.onHistorySeek = null;
    _audioHandler.onBeforeTaskRemoved = null;
    _storage.activePathsProvider = null;
    _storage.onCategoryEvicted = null;
    rewindProgress.dispose();
    _disposed = true;
    _startupScanTimer?.cancel();
    _startupScanTimer = null;
    _streamWarmTimer?.cancel();
    _nextColorTimer?.cancel();
    _audioDispatchToken++;
    _activationToken++;
    _lyricsDownloadToken++;
    _mediaDownloadToken++;
    _audioDispatchTimer?.cancel();
    _activationDebounceTimer?.cancel();
    for (final sub in _subs) {
      sub.cancel();
    }
    positionNotifier.dispose();
    durationNotifier.dispose();
    super.dispose();
  }
}
