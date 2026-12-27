import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p_path;
import 'package:video_player/video_player.dart';

import '../services/artwork_palette_service.dart';
import '../theme/app_tokens.dart';

/// Shared route observer scoped to full-screen [PageRoute]s so animated
/// artwork pauses/releases when covered by another full page (e.g. Now Playing
/// opening over Album Detail), but stays playing smoothly behind translucent
/// bottom sheets and three-dots option menus.
final RouteObserver<PageRoute<void>> appRouteObserver =
    RouteObserver<PageRoute<void>>();

bool _isRemoteUrl(String path) =>
    path.startsWith('http://') || path.startsWith('https://');

bool _isVideoPath(String path) {
  final clean = path.split('?').first;
  final ext = p_path.extension(clean).toLowerCase();
  if (const ['.gif', '.webp', '.png', '.jpg', '.jpeg'].contains(ext)) {
    return false;
  }
  if (_isRemoteUrl(path)) return true;
  return const ['.mp4', '.m4v', '.mov', '.webm', '.m3u8'].contains(ext);
}

String _resolvePreferredVideoSource(String rawPath) {
  if (!_isRemoteUrl(rawPath) &&
      rawPath.toLowerCase().endsWith('.mp4') &&
      p_path.basename(rawPath).startsWith('am_')) {
    final siblingM3u8 = p_path.setExtension(rawPath, '.m3u8');
    if (File(siblingM3u8).existsSync()) {
      return siblingM3u8;
    }
  }
  return rawPath;
}

VideoPlayerController _createCanvasVideoController(String source) {
  final options = VideoPlayerOptions(mixWithOthers: true);
  if (_isRemoteUrl(source)) {
    return VideoPlayerController.networkUrl(
      Uri.parse(source),
      formatHint: source.toLowerCase().contains('.m3u8')
          ? VideoFormat.hls
          : null,
      videoPlayerOptions: options,
    );
  }
  if (source.toLowerCase().endsWith('.m3u8')) {
    return VideoPlayerController.networkUrl(
      Uri.file(source),
      formatHint: VideoFormat.hls,
      videoPlayerOptions: options,
    );
  }
  return VideoPlayerController.file(
    File(source),
    videoPlayerOptions: options,
  );
}

/// Strictly bounded paused video controller cache (never plays in the
/// background):
/// - Parked slot: keeps the recently closed Now Playing cover paused for up to
///   12 seconds so reopening the Mini Player resumes instantly, then disposes
///   itself automatically when idle or when the app backgrounds.
/// - Prewarm slot: while Now Playing is actively open, pre-initializes ONLY the
///   next queued local cover paused at frame 0 so skipping tracks feels
///   instant; immediately disposed as soon as Now Playing closes.
class AnimatedCanvasCache {
  static String? _parkedSource;
  static VideoPlayerController? _parkedController;
  static Timer? _parkedIdleTimer;

  static String? _prewarmSource;
  static VideoPlayerController? _prewarmController;
  static String? _prewarmingSource;
  static Future<void>? _prewarmFuture;
  static Timer? _prewarmIdleTimer;
  static int _prewarmToken = 0;

  static bool _nowPlayingOpen = false;
  static final Set<String> _activeSources = <String>{};
  static final Set<String> _verifiedExistingFiles = <String>{};

  static bool get isNowPlayingOpen => _nowPlayingOpen;

  static void setNowPlayingOpen(bool open) {
    _nowPlayingOpen = open;
    if (open) {
      _prewarmIdleTimer?.cancel();
      _prewarmIdleTimer = null;
    }
  }

  static void markActiveSource(String? source) {
    if (source != null && source.isNotEmpty) {
      _activeSources.add(source);
    }
  }

  static void unmarkActiveSource(String? source) {
    if (source != null && source.isNotEmpty) {
      _activeSources.remove(source);
    }
  }

  static bool hasLocalFile(String path) {
    if (_verifiedExistingFiles.contains(path)) return true;
    final exists = File(path).existsSync();
    if (exists) _verifiedExistingFiles.add(path);
    return exists;
  }

  static void invalidateFilePath(String? path) {
    if (path == null) {
      _verifiedExistingFiles.clear();
    } else {
      _verifiedExistingFiles.remove(path);
    }
  }

  static VideoPlayerController? take(String source) {
    if (_parkedSource == source && _parkedController != null) {
      _parkedIdleTimer?.cancel();
      _parkedIdleTimer = null;
      final c = _parkedController!;
      _parkedSource = null;
      _parkedController = null;
      if (c.value.isInitialized && !c.value.hasError) {
        return c;
      }
      unawaited(c.dispose());
    }
    if (_prewarmSource == source && _prewarmController != null) {
      _prewarmIdleTimer?.cancel();
      _prewarmIdleTimer = null;
      final c = _prewarmController!;
      _prewarmSource = null;
      _prewarmController = null;
      if (c.value.isInitialized && !c.value.hasError) {
        return c;
      }
      unawaited(c.dispose());
    }
    return null;
  }

  static Future<VideoPlayerController?> takeOrAwaitPrewarm(
    String source,
  ) async {
    final immediate = take(source);
    if (immediate != null) return immediate;
    if (_prewarmingSource == source && _prewarmFuture != null) {
      await _prewarmFuture;
      return take(source);
    }
    return null;
  }

  static void park(String source, VideoPlayerController controller) {
    if (!controller.value.isInitialized || controller.value.hasError) {
      unawaited(controller.dispose());
      return;
    }
    _parkedIdleTimer?.cancel();
    _parkedIdleTimer = null;
    final old = _parkedController;
    _parkedSource = source;
    _parkedController = controller;
    if (old != null && !identical(old, controller)) {
      unawaited(old.dispose());
    }
    unawaited(controller.pause());
  }

  /// Pre-initializes ONLY the active track's local animated cover paused at
  /// frame 0 while Now Playing is closed (0% CPU while paused), so opening
  /// Now Playing after an automatic track advance or song tap is instant.
  /// Automatically cleared when the app backgrounds.
  static void prewarmForClosedPlayer(String? rawPath) {
    if (_nowPlayingOpen) return;
    if (rawPath == null || rawPath.isEmpty) return;
    prewarmLocal(rawPath);
  }

  static void prewarmLocal(
    String? rawPath, {
    String? activeSource,
    Duration? autoReleaseAfter,
  }) {
    if (rawPath == null ||
        rawPath.isEmpty ||
        _isRemoteUrl(rawPath) ||
        !_isVideoPath(rawPath)) {
      releasePrewarm();
      return;
    }
    final source = _resolvePreferredVideoSource(rawPath);
    if (source == activeSource ||
        _activeSources.contains(source) ||
        source == _parkedSource ||
        source == _prewarmSource ||
        source == _prewarmingSource) {
      return;
    }
    if (!hasLocalFile(source)) {
      releasePrewarm();
      return;
    }
    releasePrewarm();
    final token = ++_prewarmToken;
    _prewarmingSource = source;
    final controller = _createCanvasVideoController(source);
    final future = () async {
      try {
        await controller.initialize();
        if (token != _prewarmToken) {
          await controller.dispose();
          return;
        }
        final val = controller.value;
        if (!val.isInitialized ||
            val.hasError ||
            val.size.width <= 0 ||
            val.size.height <= 0) {
          await controller.dispose();
          return;
        }
        await Future.wait([
          controller.setLooping(true),
          controller.setVolume(0),
        ]);
        if (token != _prewarmToken) {
          await controller.dispose();
          return;
        }
        _prewarmSource = source;
        _prewarmController = controller;
        if (autoReleaseAfter != null && !_nowPlayingOpen) {
          _prewarmIdleTimer?.cancel();
          _prewarmIdleTimer = Timer(autoReleaseAfter, releasePrewarm);
        }
      } catch (_) {
        await controller.dispose();
      } finally {
        if (_prewarmingSource == source) {
          _prewarmingSource = null;
          _prewarmFuture = null;
        }
      }
    }();
    _prewarmFuture = future;
    unawaited(future);
  }

  static void releaseParked() {
    _parkedIdleTimer?.cancel();
    _parkedIdleTimer = null;
    final old = _parkedController;
    _parkedSource = null;
    _parkedController = null;
    if (old != null) {
      unawaited(old.dispose());
    }
  }

  static void releasePrewarm() {
    _prewarmIdleTimer?.cancel();
    _prewarmIdleTimer = null;
    _prewarmToken++;
    _prewarmingSource = null;
    _prewarmFuture = null;
    final old = _prewarmController;
    _prewarmSource = null;
    _prewarmController = null;
    if (old != null) {
      unawaited(old.dispose());
    }
  }

  static void clearAll() {
    releaseParked();
    releasePrewarm();
    _verifiedExistingFiles.clear();
  }
}

/// Looping, muted video canvas (Apple Music motion artwork style).
class _VideoCanvas extends StatefulWidget {
  const _VideoCanvas({
    required this.path,
    required this.frameBuilder,
    required this.isPlaying,
    this.fallbackUrl,
    this.keepWarmOnDispose = false,
    this.releaseWhenCovered = false,
    this.prewarmNextPath,
    this.alignment = Alignment.center,
  });

  final Widget Function(Widget?) frameBuilder;
  final String path;
  final bool isPlaying;
  final String? fallbackUrl;
  final bool keepWarmOnDispose;
  final bool releaseWhenCovered;
  final String? prewarmNextPath;
  final AlignmentGeometry alignment;

  @override
  State<_VideoCanvas> createState() => _VideoCanvasState();
}

class _VideoCanvasState extends State<_VideoCanvas>
    with WidgetsBindingObserver, RouteAware {
  VideoPlayerController? _controller;
  String? _activeSource;
  bool _failed = false;
  int _initToken = 0;
  List<String> _candidates = const [];
  int _candidateIndex = 0;
  PageRoute<void>? _subscribedRoute;
  bool _routeVisible = true;
  bool _appResumed = true;

  bool get _shouldPlay => widget.isPlaying && _routeVisible && _appResumed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final life = WidgetsBinding.instance.lifecycleState;
    _appResumed = life == null || life == AppLifecycleState.resumed;
    _startInitialization();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute<void> && route != _subscribedRoute) {
      if (_subscribedRoute != null) {
        appRouteObserver.unsubscribe(this);
      }
      _subscribedRoute = route;
      appRouteObserver.subscribe(this, route);
      _routeVisible = route.isCurrent;
      _syncPlaybackState();
    }
  }

  @override
  void didPushNext() {
    _routeVisible = false;
    if (widget.releaseWhenCovered) {
      _initToken++;
      // Park paused for instant handoff when Now Playing opens over Album
      // Detail for the same album; auto-disposes when replaced or after 12s.
      _releaseActiveControllerAsync(allowPark: _appResumed);
      if (mounted) setState(() {});
    } else {
      _syncPlaybackState();
    }
  }

  @override
  void didPopNext() {
    _routeVisible = true;
    if (widget.releaseWhenCovered && _controller == null) {
      _startInitialization();
    } else {
      _syncPlaybackState();
      _maybePrewarmNext();
    }
  }

  List<String> _buildCandidates() {
    final list = <String>[];
    void addUnique(String? value) {
      if (value != null && value.isNotEmpty && !list.contains(value)) {
        list.add(value);
      }
    }

    addUnique(_resolvePreferredVideoSource(widget.path));
    addUnique(widget.path);
    addUnique(widget.fallbackUrl);
    return list;
  }

  void _syncPlaybackState() {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    if (_shouldPlay) {
      if (!c.value.isPlaying) {
        unawaited(c.play());
      }
    } else {
      if (c.value.isPlaying) {
        unawaited(c.pause());
      }
    }
  }

  void _maybePrewarmNext() {
    if (!widget.keepWarmOnDispose || !_routeVisible || !_appResumed) return;
    final nextPath = widget.prewarmNextPath;
    if (nextPath != null && nextPath.isNotEmpty) {
      AnimatedCanvasCache.prewarmLocal(nextPath, activeSource: _activeSource);
    } else {
      AnimatedCanvasCache.releasePrewarm();
    }
  }

  void _releaseActiveControllerAsync({bool allowPark = false}) {
    final old = _controller;
    final oldSource = _activeSource;
    _controller = null;
    _activeSource = null;
    AnimatedCanvasCache.unmarkActiveSource(oldSource);
    if (old == null) return;
    old.removeListener(_onControllerTick);
    if (allowPark && oldSource != null) {
      AnimatedCanvasCache.park(oldSource, old);
    } else {
      unawaited(old.dispose());
    }
  }

  Future<void> _startInitialization() async {
    _candidates = _buildCandidates();
    _candidateIndex = 0;

    // 1. Synchronous 0ms fast path: grab already-initialized parked or
    //    prewarmed controller immediately without yielding a frame.
    final token = ++_initToken;
    for (var i = 0; i < _candidates.length; i++) {
      final candidate = _candidates[i];
      final immediate = AnimatedCanvasCache.take(candidate);
      if (immediate != null) {
        _releaseActiveControllerAsync(
          allowPark: widget.keepWarmOnDispose && _appResumed,
        );
        _candidateIndex = i;
        _activeSource = candidate;
        AnimatedCanvasCache.markActiveSource(candidate);
        _controller = immediate;
        _failed = false;
        immediate.addListener(_onControllerTick);
        _syncPlaybackState();
        _maybePrewarmNext();
        return;
      }
    }

    // Release previous track's controller immediately so stale video from an
    // earlier song never lingers while the new song is still loading.
    _releaseActiveControllerAsync(
      allowPark: widget.keepWarmOnDispose && _appResumed,
    );

    // 2. Join any in-flight prewarm if one is already initializing this source.
    for (var i = 0; i < _candidates.length; i++) {
      final candidate = _candidates[i];
      final cached = await AnimatedCanvasCache.takeOrAwaitPrewarm(candidate);
      if (!mounted || token != _initToken) {
        if (cached != null) unawaited(cached.dispose());
        return;
      }
      if (cached != null) {
        _candidateIndex = i;
        _activeSource = candidate;
        AnimatedCanvasCache.markActiveSource(candidate);
        _controller = cached;
        _failed = false;
        cached.addListener(_onControllerTick);
        if (mounted) setState(() {});
        _syncPlaybackState();
        _maybePrewarmNext();
        return;
      }
    }

    await _tryCandidate(0);
  }

  Future<void> _tryCandidate(int index) async {
    final token = ++_initToken;
    // Release old decoder without blocking startup of the next decoder.
    _releaseActiveControllerAsync(
      allowPark: index == 0 && widget.keepWarmOnDispose && _appResumed,
    );
    if (!mounted || token != _initToken) return;

    if (index >= _candidates.length) {
      setState(() => _failed = true);
      return;
    }

    _candidateIndex = index;
    final source = _candidates[index];
    final controller = _createCanvasVideoController(source);
    try {
      await controller.initialize();
      if (!mounted || token != _initToken) {
        unawaited(controller.dispose());
        return;
      }
      final val = controller.value;
      if (!val.isInitialized ||
          val.hasError ||
          val.size.width <= 0 ||
          val.size.height <= 0) {
        unawaited(controller.dispose());
        await _tryCandidate(index + 1);
        return;
      }
      await Future.wait([
        controller.setLooping(true),
        controller.setVolume(0),
      ]);
      if (!mounted || token != _initToken) {
        unawaited(controller.dispose());
        return;
      }
      controller.addListener(_onControllerTick);
      _activeSource = source;
      AnimatedCanvasCache.markActiveSource(source);
      setState(() {
        _failed = false;
        _controller = controller;
      });
      _syncPlaybackState();
      _maybePrewarmNext();
    } catch (_) {
      unawaited(controller.dispose());
      if (!mounted || token != _initToken) return;
      await _tryCandidate(index + 1);
    }
  }

  void _onControllerTick() {
    final c = _controller;
    if (!mounted || c == null) return;
    final val = c.value;
    if (val.hasError) {
      final nextIndex = _candidateIndex + 1;
      if (nextIndex < _candidates.length) {
        _tryCandidate(nextIndex);
      } else if (!_failed) {
        setState(() => _failed = true);
      }
      return;
    }
    if (_shouldPlay &&
        val.isInitialized &&
        !val.isPlaying &&
        val.duration > Duration.zero &&
        val.position >= val.duration - const Duration(milliseconds: 120)) {
      c.seekTo(Duration.zero).then((_) {
        if (mounted && _controller == c && _shouldPlay) {
          c.play();
        }
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _appResumed = true;
      _syncPlaybackState();
      _maybePrewarmNext();
    } else {
      _appResumed = false;
      _syncPlaybackState();
      AnimatedCanvasCache.clearAll();
    }
  }

  @override
  void didUpdateWidget(covariant _VideoCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path ||
        oldWidget.fallbackUrl != widget.fallbackUrl) {
      _failed = false;
      _startInitialization();
      return;
    }
    if (oldWidget.isPlaying != widget.isPlaying) {
      _syncPlaybackState();
    }
    if (oldWidget.prewarmNextPath != widget.prewarmNextPath) {
      _maybePrewarmNext();
    }
  }

  @override
  void dispose() {
    if (_subscribedRoute != null) {
      appRouteObserver.unsubscribe(this);
      _subscribedRoute = null;
    }
    WidgetsBinding.instance.removeObserver(this);
    _initToken++;
    _releaseActiveControllerAsync(
      allowPark: widget.keepWarmOnDispose && _appResumed,
    );
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    final ready =
        !_failed &&
        c != null &&
        c.value.isInitialized &&
        !c.value.hasError &&
        c.value.size.width > 0 &&
        c.value.size.height > 0;
    if (!ready) return widget.frameBuilder(null);
    return widget.frameBuilder(
      FittedBox(
        fit: BoxFit.cover,
        alignment: widget.alignment,
        clipBehavior: Clip.hardEdge,
        child: SizedBox(
          width: c.value.size.width,
          height: c.value.size.height,
          child: VideoPlayer(c),
        ),
      ),
    );
  }
}

/// A soft, slowly moving backdrop drawn from the current cover artwork.
class AmbientArtworkBackdrop extends StatefulWidget {
  const AmbientArtworkBackdrop({
    super.key,
    required this.colors,
    required this.isPlaying,
    this.artworkPath,
    this.style = PlayerBackgroundStyle.ambientBlur,
  });

  final List<Color> colors;
  final bool isPlaying;
  final String? artworkPath;
  final PlayerBackgroundStyle style;

  @override
  State<AmbientArtworkBackdrop> createState() => _AmbientArtworkBackdropState();
}

class _AmbientArtworkBackdropState extends State<AmbientArtworkBackdrop>
    with TickerProviderStateMixin {
  static final _blurredCache =
      <String, ({ui.Image image, List<Color> colors})>{};
  static const int _maxBlurredCacheEntries = 12;

  static const _saturationMatrix = <double>[
    1.26,
    -0.18,
    -0.08,
    0,
    0,
    -0.08,
    1.26,
    -0.18,
    0,
    0,
    -0.08,
    -0.18,
    1.26,
    0,
    0,
    0,
    0,
    0,
    1,
    0,
  ];

  late final AnimationController _drift;
  late final AnimationController _fade;
  late List<Color> _tints;
  List<Color>? _previousTints;
  ui.Image? _blurredImage;
  ui.Image? _previousImage;
  bool _reduceMotion = false;
  int _blurLoadToken = 0;

  List<Color> get _coverTints => widget.colors.isEmpty
      ? ArtworkPaletteService.defaultPalette
      : widget.colors.take(3).toList(growable: false);

  @override
  void initState() {
    super.initState();
    _drift = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 60),
    );
    _fade = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
      value: 1,
    );
    _tints = _coverTints;
    _loadBlurredArtwork(widget.artworkPath, animate: false);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_reduceMotion) _fade.value = 1;
    _updateMotion();
  }

  @override
  void didUpdateWidget(covariant AmbientArtworkBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    final tints = _coverTints;
    if (_blurredImage == null && !listEquals(_tints, tints)) {
      _setScene(null, tints);
    }
    if (oldWidget.artworkPath != widget.artworkPath ||
        oldWidget.style != widget.style) {
      _loadBlurredArtwork(widget.artworkPath);
    }
    _updateMotion();
  }

  void _updateMotion() {
    final playing =
        widget.style == PlayerBackgroundStyle.ambientBlur &&
        widget.isPlaying &&
        !_reduceMotion;
    if (playing && !_drift.isAnimating) {
      _drift.repeat();
    } else if (!playing && _drift.isAnimating) {
      _drift.stop(canceled: false);
    }
  }

  void _setScene(ui.Image? image, List<Color> tints, {bool animate = true}) {
    final progress = Curves.easeInOutCubic.transform(_fade.value);
    final current = _waveTintsAt(_tints, _drift.value);
    final previous = _previousTints ?? current;
    _previousTints = List.generate(
      current.length,
      (index) => Color.lerp(previous[index], current[index], progress)!,
      growable: false,
    );
    _previousImage = progress < 0.5 ? _previousImage : _blurredImage;
    _blurredImage = image;
    _tints = tints;
    final period = Duration(seconds: math.max(60, tints.length * 8));
    if (_drift.duration != period) {
      _drift.duration = period;
      if (_drift.isAnimating) _drift.repeat(period: period);
    }
    if (animate &&
        !_reduceMotion &&
        widget.style == PlayerBackgroundStyle.ambientBlur) {
      _fade.forward(from: 0);
    } else {
      _fade.value = 1;
    }
  }

  void _loadBlurredArtwork(String? path, {bool animate = true}) {
    final token = ++_blurLoadToken;
    if (widget.style != PlayerBackgroundStyle.ambientBlur ||
        path == null ||
        path.isEmpty) {
      if (_blurredImage != null) _setScene(null, _coverTints, animate: animate);
      return;
    }

    final cached = _blurredCache.remove(path);
    if (cached != null) {
      _blurredCache[path] = cached;
      _setScene(
        cached.image,
        cached.colors.isEmpty ? _coverTints : cached.colors,
        animate: animate,
      );
      return;
    }

    _decodeAndBlur(path, token);
  }

  Future<void> _decodeAndBlur(String path, int token) async {
    try {
      final file = File(path);
      final bytes = await file.readAsBytes();
      if (!mounted || token != _blurLoadToken) return;
      if (bytes.isEmpty) {
        setState(() => _setScene(null, _coverTints));
        return;
      }

      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: 144,
        targetHeight: 144,
      );
      final frame = await codec.getNextFrame();
      final source = frame.image;
      codec.dispose();

      if (!mounted || token != _blurLoadToken) {
        source.dispose();
        return;
      }

      final pixels = await source.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      if (!mounted || token != _blurLoadToken) {
        source.dispose();
        return;
      }
      final accents = pixels == null
          ? const <Color>[]
          : ArtworkPaletteService.softWaveColors(pixels.buffer.asUint8List());

      const size = 64.0;
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, size, size));
      final paint = Paint()
        ..colorFilter = const ColorFilter.matrix(_saturationMatrix)
        ..imageFilter = ui.ImageFilter.blur(
          sigmaX: 7,
          sigmaY: 7,
          tileMode: ui.TileMode.mirror,
        );
      canvas.drawImageRect(
        source,
        Rect.fromLTWH(0, 0, source.width.toDouble(), source.height.toDouble()),
        const Rect.fromLTWH(0, 0, size, size),
        paint,
      );
      final picture = recorder.endRecording();
      source.dispose();

      final blurred = await picture.toImage(64, 64);
      picture.dispose();

      if (!mounted || token != _blurLoadToken) {
        blurred.dispose();
        return;
      }
      _blurredCache.remove(path);
      _blurredCache[path] = (image: blurred, colors: accents);
      while (_blurredCache.length > _maxBlurredCacheEntries) {
        _blurredCache.remove(_blurredCache.keys.first);
      }

      if (mounted && token == _blurLoadToken) {
        setState(
          () => _setScene(blurred, accents.isEmpty ? _coverTints : accents),
        );
      }
    } catch (_) {
      if (mounted && token == _blurLoadToken) {
        setState(() => _setScene(null, _coverTints));
      }
    }
  }

  @override
  void dispose() {
    _blurLoadToken++;
    _drift.dispose();
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.colors.length >= 3
        ? widget.colors
        : ArtworkPaletteService.defaultPalette;
    final p = context.palette;

    if (widget.style == PlayerBackgroundStyle.solid) {
      return ColoredBox(color: p.canvas);
    }

    if (widget.style == PlayerBackgroundStyle.gradient) {
      final albumTint = palette[0];
      return RepaintBoundary(
        child: IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0.0, 0.42, 0.80, 1.0],
                colors: [
                  Color.lerp(p.canvas, albumTint, p.isDark ? 0.62 : 0.28)!,
                  Color.lerp(p.canvas, albumTint, p.isDark ? 0.30 : 0.14)!,
                  p.canvas.withValues(alpha: 0.96),
                  p.canvas,
                ],
              ),
            ),
          ),
        ),
      );
    }

    return RepaintBoundary(
      child: IgnorePointer(
        child: CustomPaint(
          painter: _AmbientBlurPainter(
            drift: _drift,
            fade: _fade,
            previousArt: _previousImage,
            blurredArt: _blurredImage,
            previousTints: _previousTints,
            tints: _tints,
            canvasColor: p.canvas,
            isDark: p.isDark,
          ),
          size: Size.infinite,
        ),
      ),
    );
  }
}

List<Color> _waveTintsAt(List<Color> colors, double progress) {
  if (colors.length <= 3) {
    return [
      ...colors,
      for (var index = colors.length; index < 3; index++) Colors.transparent,
    ];
  }
  return List.generate(3, (index) {
    // Keep the largest color group visible while the accents drift.
    if (index == 0) return colors.first;
    final position = (progress + (index - 1) / 2) * (colors.length - 1);
    final step = position.floor();
    final blend = Curves.easeInOutSine.transform(
      ((position - step - 0.18) / 0.82).clamp(0.0, 1.0),
    );
    return Color.lerp(
      colors[1 + step % (colors.length - 1)],
      colors[1 + (step + 1) % (colors.length - 1)],
      blend,
    )!;
  }, growable: false);
}

class _AmbientBlurPainter extends CustomPainter {
  _AmbientBlurPainter({
    required this.drift,
    required this.fade,
    required this.previousArt,
    required this.blurredArt,
    required this.previousTints,
    required this.tints,
    required this.canvasColor,
    required this.isDark,
  }) : super(repaint: Listenable.merge([drift, fade]));

  final Animation<double> drift;
  final Animation<double> fade;
  final ui.Image? previousArt;
  final ui.Image? blurredArt;
  final List<Color>? previousTints;
  final List<Color> tints;
  final Color canvasColor;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    canvas.clipRect(rect);
    final progress = Curves.easeInOutCubic.transform(fade.value);
    final waveTints = _waveTintsAt(tints, drift.value);
    final oldTints = previousTints ?? waveTints;
    final colors = List.generate(
      waveTints.length,
      (index) => Color.lerp(oldTints[index], waveTints[index], progress)!,
    );
    final phase = drift.value * 2 * math.pi;
    Color stopColor(Color tint, double strength) =>
        Color.lerp(canvasColor, tint, strength * tint.a)!;

    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(size.width * (0.22 + 0.21 * math.sin(phase)), 0),
          Offset(size.width * (0.78 - 0.21 * math.sin(phase)), size.height),
          [
            stopColor(colors[0], isDark ? 0.55 : 0.26),
            stopColor(colors[1], isDark ? 0.48 : 0.23),
            stopColor(colors[2], isDark ? 0.37 : 0.18),
          ],
          [0, 0.5 + 0.12 * math.cos(phase), 1],
        ),
    );

    // Offset each cycle so the cover drifts and breathes without spinning.
    final span = size.longestSide * (1.40 + 0.045 * math.cos(phase));
    final artCenter = Offset(
      size.width * (0.50 + 0.11 * math.sin(phase)),
      size.height * (0.37 + 0.045 * math.cos(phase + 0.55)),
    );
    final artRect = Rect.fromCenter(
      center: artCenter,
      width: span,
      height: span,
    );
    final strength = isDark ? 0.50 : 0.30;
    void drawBlur(ui.Image? image, double opacity) {
      if (image == null || opacity <= 0) return;
      canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        artRect,
        Paint()
          ..filterQuality = FilterQuality.low
          ..color = Colors.white.withValues(alpha: opacity),
      );
    }

    if (previousArt == blurredArt) {
      drawBlur(blurredArt, strength);
    } else {
      drawBlur(previousArt, strength * (1 - progress));
      drawBlur(blurredArt, strength * progress);
    }

    const anchors = [(0.23, 0.27), (0.78, 0.52), (0.33, 0.79)];
    for (var index = 0; index < anchors.length; index++) {
      final color = Color.lerp(colors[index], colors.first, 0.32)!;
      if (color.a == 0) continue;
      final (x, y) = anchors[index];
      final wave = phase + index * 2.1;
      final center = Offset(
        size.width * (x + 0.23 * math.sin(wave)),
        size.height * (y + 0.13 * math.cos(wave + 0.55)),
      );
      final radius = size.longestSide * (0.44 + 0.05 * math.cos(wave));
      canvas.drawRect(
        rect,
        Paint()
          ..shader = ui.Gradient.radial(
            center,
            radius,
            [
              color.withValues(alpha: color.a * (isDark ? 0.62 : 0.40)),
              color.withValues(alpha: color.a * (isDark ? 0.29 : 0.18)),
              color.withValues(alpha: 0),
            ],
            const [0, 0.48, 1],
          ),
      );
    }

    canvas.drawRect(
      rect,
      Paint()..color = colors.first.withValues(alpha: colors.first.a * 0.18),
    );
    if (!isDark) {
      canvas.drawRect(rect, Paint()..color = canvasColor.withValues(alpha: 0.52));
    }
    final brightness = colors.first.computeLuminance();
    canvas.drawRect(
      rect,
      Paint()
        ..color = Colors.black.withValues(
          alpha: isDark ? 0.44 + 0.16 * brightness : 0.12,
        ),
    );
  }

  @override
  bool shouldRepaint(covariant _AmbientBlurPainter oldDelegate) {
    return oldDelegate.previousArt != previousArt ||
        oldDelegate.blurredArt != blurredArt ||
        oldDelegate.canvasColor != canvasColor ||
        oldDelegate.isDark != isDark ||
        !listEquals(oldDelegate.previousTints, previousTints) ||
        !listEquals(oldDelegate.tints, tints);
  }
}

/// Album artwork canvas: loops user-uploaded video or animated GIF/WebP files,
/// or displays static album artwork without artificial motion.
class AnimatedAlbumCanvas extends StatelessWidget {
  const AnimatedAlbumCanvas({
    super.key,
    required this.artworkPath,
    required this.customCanvasPath,
    required this.isPlaying,
    required this.size,
    this.radius = KazuPalette.radiusCard,
    this.fallbackCanvasUrl,
    this.deferVideo = false,
    this.tall = false,
    this.keepWarmOnDispose = false,
    this.releaseWhenCovered = false,
    this.prewarmNextPath,
  });

  final String? artworkPath;
  final String? customCanvasPath;
  final bool isPlaying;
  final double size;
  final double radius;
  final String? fallbackCanvasUrl;
  final bool deferVideo;
  final bool tall;
  final bool keepWarmOnDispose;
  final bool releaseWhenCovered;
  final String? prewarmNextPath;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    final path = customCanvasPath;
    final hasCustom =
        !deferVideo &&
        path != null &&
        path.isNotEmpty &&
        (_isRemoteUrl(path) || AnimatedCanvasCache.hasLocalFile(path));
    final hasArt = artworkPath != null && artworkPath!.isNotEmpty;

    Widget frame(Widget? motion) {
      final portrait = tall && motion != null;
      return Center(
        widthFactor: 1,
        heightFactor: 1,
        child: RepaintBoundary(
          child: Container(
            width: portrait ? size * 0.8 : size,
            height: size,
            decoration: BoxDecoration(
              color: p.subtle,
              borderRadius: BorderRadius.circular(radius),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              fit: StackFit.expand,
              children: [
                _staticArtwork(context, p, hasArt),
                ?motion,
              ],
            ),
          ),
        ),
      );
    }

    if (!hasCustom) return frame(null);
    if (_isVideoPath(path)) {
      return _VideoCanvas(
        path: path,
        isPlaying: isPlaying,
        fallbackUrl: fallbackCanvasUrl,
        keepWarmOnDispose: keepWarmOnDispose,
        releaseWhenCovered: releaseWhenCovered,
        prewarmNextPath: prewarmNextPath,
        frameBuilder: frame,
      );
    }
    return Image.file(
      File(path),
      fit: BoxFit.cover,
      frameBuilder: (_, child, index, _) => frame(index == null ? null : child),
      errorBuilder: (_, _, _) => frame(null),
    );
  }

  Widget _staticArtwork(BuildContext context, KazuPalette p, bool hasArt) {
    if (!hasArt) {
      return Center(
        child: Icon(Icons.music_note_rounded, size: 56, color: p.iconIdle),
      );
    }

    final dpr = MediaQuery.devicePixelRatioOf(context);
    final decodePx = (size * dpr).round().clamp(128, 1200);

    return Image.file(
      File(artworkPath!),
      fit: BoxFit.cover,
      cacheWidth: decodePx,
      cacheHeight: decodePx,
      gaplessPlayback: true,
      filterQuality: FilterQuality.medium,
      errorBuilder: (_, _, _) => Center(
        child: Icon(Icons.music_note_rounded, size: 56, color: p.iconIdle),
      ),
    );
  }
}

/// Full-bleed edge-to-edge animated canvas for Apple Music official tall 3:4
/// motion artwork in the Full Art Now Playing layout.
class FullBleedAnimatedCanvas extends StatelessWidget {
  const FullBleedAnimatedCanvas({
    super.key,
    required this.artworkPath,
    required this.customCanvasPath,
    required this.isPlaying,
    this.fallbackCanvasUrl,
    this.keepWarmOnDispose = true,
    this.releaseWhenCovered = false,
    this.prewarmNextPath,
    this.alignment = Alignment.topCenter,
    this.builder,
  });

  final String? artworkPath;
  final String? customCanvasPath;
  final bool isPlaying;
  final String? fallbackCanvasUrl;
  final bool keepWarmOnDispose;
  final bool releaseWhenCovered;
  final String? prewarmNextPath;
  final AlignmentGeometry alignment;

  /// Optional custom layout builder receiving the live video/GIF [motion]
  /// widget once ready, or `null` while absent, downloading, or still loading.
  final Widget Function(Widget? motion)? builder;

  static bool hasPlayableCanvas(String? path) {
    if (path == null || path.isEmpty) return false;
    return _isRemoteUrl(path) || AnimatedCanvasCache.hasLocalFile(path);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final path = customCanvasPath;
    final hasCustom = hasPlayableCanvas(path);
    final hasArt = artworkPath != null && artworkPath!.isNotEmpty;

    Widget defaultFrame(Widget? motion) {
      return RepaintBoundary(
        child: SizedBox.expand(
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (hasArt)
                Image.file(
                  File(artworkPath!),
                  fit: BoxFit.cover,
                  alignment: alignment,
                  gaplessPlayback: true,
                  filterQuality: FilterQuality.medium,
                  errorBuilder: (_, _, _) => ColoredBox(color: p.subtle),
                )
              else
                ColoredBox(color: p.subtle),
              ?motion,
            ],
          ),
        ),
      );
    }

    final frame = builder ?? defaultFrame;

    if (!hasCustom) return frame(null);
    if (_isVideoPath(path!)) {
      return _VideoCanvas(
        path: path,
        isPlaying: isPlaying,
        fallbackUrl: fallbackCanvasUrl,
        keepWarmOnDispose: keepWarmOnDispose,
        releaseWhenCovered: releaseWhenCovered,
        prewarmNextPath: prewarmNextPath,
        alignment: alignment,
        frameBuilder: frame,
      );
    }
    return Image.file(
      File(path),
      fit: BoxFit.cover,
      alignment: alignment,
      frameBuilder: (_, child, index, _) => frame(index == null ? null : child),
      errorBuilder: (_, _, _) => frame(null),
    );
  }
}

/// Smooth, single-pass elliptical curved dissolve from the lower portion of a
/// tall artwork hero into [color]. Because every iso-opacity contour follows a
/// wide gentle ellipse rather than a flat horizontal strip, there is never a
/// visible straight cutoff line while the upper ~80% of the artwork remains
/// completely clear and unobstructed.
class CurvedArtworkBlendOverlay extends StatelessWidget {
  const CurvedArtworkBlendOverlay({
    super.key,
    required this.color,
    this.fadeStart = 0.77,
    this.curveTightness = 1.85,
  });

  final Color color;

  /// Vertical fraction of the hero height at the horizontal center where the
  /// curved dissolve gently begins (default `0.77` keeps ~80% of the cover
  /// visually untouched).
  final double fadeStart;

  /// Horizontal semi-axis multiplier of the elliptical dissolve relative to
  /// widget width (larger = flatter, subtler curve; smaller = stronger arch).
  final double curveTightness;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _CurvedArtworkBlendPainter(
            color: color,
            fadeStart: fadeStart,
            curveTightness: curveTightness,
          ),
          size: Size.infinite,
        ),
      ),
    );
  }
}

class _CurvedArtworkBlendPainter extends CustomPainter {
  const _CurvedArtworkBlendPainter({
    required this.color,
    required this.fadeStart,
    required this.curveTightness,
  });

  final Color color;
  final double fadeStart;
  final double curveTightness;

  /// Asymmetric ease curve: zero slope at both start and end (no edge seam)
  /// with a slightly delayed rise (`t^1.32`) so the transition spreads
  /// naturally across the full blend zone instead of forming a tight mid-band.
  static double _softBlend(double t) {
    final x = t.clamp(0.0, 1.0);
    final skewed = math.pow(x, 1.32).toDouble();
    return skewed * skewed * (3.0 - 2.0 * skewed);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    final clampedStart = fadeStart.clamp(0.55, 0.90);
    final cx = size.width * 0.5;
    final cy = size.height * 0.25;
    // Slightly shy of 1.0 so subpixel rounding along the bottom edge always
    // lands solidly on 100% [color] with zero 1px seam.
    final ry = size.height * 0.745;
    final rx = size.width * curveTightness.clamp(0.82, 2.50);

    // Ensure the top corners (0, 0) and (W, 0) stay strictly outside the fade
    // zone (0% darkening at the top of the cover).
    final topCornerDist = math.sqrt(
      math.pow(cx / rx, 2) + math.pow(cy / ry, 2),
    );
    final rawStopStart = ((clampedStart * size.height) - cy) / ry;
    final stopStart = rawStopStart
        .clamp(topCornerDist + 0.02, 0.94)
        .toDouble();

    const steps = 28;
    final colors = <Color>[
      color.withValues(alpha: 0.0),
      for (var i = 0; i <= steps; i++)
        color.withValues(alpha: _softBlend(i / steps)),
    ];
    final stops = <double>[
      0.0,
      for (var i = 0; i <= steps; i++)
        stopStart + (i / steps) * (1.0 - stopStart),
    ];

    final paint = Paint()
      ..shader = ui.Gradient.radial(
        Offset.zero,
        rx,
        colors,
        stops,
        TileMode.clamp,
      );

    canvas.save();
    canvas.translate(cx, cy);
    canvas.scale(1.0, ry / rx);
    canvas.drawRect(
      Rect.fromLTRB(
        -cx,
        -cy * (rx / ry),
        size.width - cx,
        (size.height - cy) * (rx / ry),
      ),
      paint,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _CurvedArtworkBlendPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.fadeStart != fadeStart ||
      oldDelegate.curveTightness != curveTightness;
}

/// Multi-color horizontal edge dissolve that matches the left, center, and
/// right bottom pixels of a tall animated cover and seamlessly hands off to
/// [FullArtMultiColorBackdrop] at the bottom edge with zero visible seam,
/// while keeping the top ~80% of the tall cover completely clear.
class MultiColorArtworkBlendOverlay extends StatelessWidget {
  const MultiColorArtworkBlendOverlay({
    super.key,
    required this.palette,
    this.fadeStart = 0.74,
    this.curveTightness = 1.85,
  });

  final EdgeBlendPalette palette;
  final double fadeStart;
  final double curveTightness;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _MultiColorArtworkBlendPainter(
            palette: palette,
            fadeStart: fadeStart,
            curveTightness: curveTightness,
          ),
          size: Size.infinite,
        ),
      ),
    );
  }
}

class _MultiColorArtworkBlendPainter extends CustomPainter {
  const _MultiColorArtworkBlendPainter({
    required this.palette,
    required this.fadeStart,
    required this.curveTightness,
  });

  final EdgeBlendPalette palette;
  final double fadeStart;
  final double curveTightness;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    final clampedStart = fadeStart.clamp(0.55, 0.90);
    final cx = size.width * 0.5;
    final cy = size.height * 0.25;
    final ry = size.height * 0.745;
    final rx = size.width * curveTightness.clamp(1.20, 2.50);

    final topCornerDist = math.sqrt(
      math.pow(cx / rx, 2) + math.pow(cy / ry, 2),
    );
    final rawStopStart = ((clampedStart * size.height) - cy) / ry;
    final stopStart = rawStopStart
        .clamp(topCornerDist + 0.02, 0.94)
        .toDouble();

    // Compute the highest vertical point touched by the gentle outer-edge arc
    // so saveLayer only allocates the lower ~28-32% strip.
    final edgeDxSq = math.pow(cx / rx, 2).toDouble();
    final minEdgeDy = stopStart * stopStart > edgeDxSq
        ? math.sqrt(stopStart * stopStart - edgeDxSq)
        : 0.0;
    final stripTop = (cy + minEdgeDy * ry - 2.0).clamp(0.0, size.height);
    final stripRect = Rect.fromLTRB(0, stripTop, size.width, size.height);

    canvas.saveLayer(stripRect, Paint());

    // 1. Horizontal 3-zone color field matching left, center, and right of
    //    the animated artwork's actual bottom pixels.
    canvas.drawRect(
      stripRect,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, stripTop),
          Offset(size.width, stripTop),
          [palette.leftEdge, palette.centerEdge, palette.rightEdge],
          const [0.0, 0.5, 1.0],
        ),
    );

    // 2. Vertical transition into the exact seam colors (42% toward midColor)
    //    so y == size.height matches FullArtMultiColorBackdrop identically.
    canvas.drawRect(
      stripRect,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, stripTop),
          Offset(0, size.height),
          [
            palette.midColor.withValues(alpha: 0.0),
            palette.midColor.withValues(alpha: 0.42),
          ],
          const [0.0, 1.0],
        ),
    );

    // 3. Soft 28-stop elliptical alpha mask (dstIn) — zero straight horizontal
    //    line, zero oversized dome curve, top ~80% untouched.
    const steps = 28;
    final maskColors = <Color>[
      Colors.white.withValues(alpha: 0.0),
      for (var i = 0; i <= steps; i++)
        Colors.white.withValues(
          alpha: _CurvedArtworkBlendPainter._softBlend(i / steps),
        ),
    ];
    final maskStops = <double>[
      0.0,
      for (var i = 0; i <= steps; i++)
        stopStart + (i / steps) * (1.0 - stopStart),
    ];

    final maskPaint = Paint()
      ..blendMode = BlendMode.dstIn
      ..shader = ui.Gradient.radial(
        Offset.zero,
        rx,
        maskColors,
        maskStops,
        TileMode.clamp,
      );

    canvas.save();
    canvas.translate(cx, cy);
    canvas.scale(1.0, ry / rx);
    canvas.drawRect(
      Rect.fromLTRB(
        -cx,
        (stripTop - cy) * (rx / ry),
        size.width - cx,
        (size.height - cy) * (rx / ry),
      ),
      maskPaint,
    );
    canvas.restore();

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _MultiColorArtworkBlendPainter oldDelegate) =>
      oldDelegate.palette != palette ||
      oldDelegate.fadeStart != fadeStart ||
      oldDelegate.curveTightness != curveTightness;
}

/// Full-screen lower backdrop for Full Art Now Playing that continues the
/// exact horizontal left/center/right seam colors from [heroHeight] and glides
/// smoothly down through [EdgeBlendPalette.midColor], [deepColor], and
/// [bottomColor].
class FullArtMultiColorBackdrop extends StatelessWidget {
  const FullArtMultiColorBackdrop({
    super.key,
    required this.palette,
    required this.heroHeight,
  });

  final EdgeBlendPalette palette;
  final double heroHeight;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _FullArtMultiColorBackdropPainter(
            palette: palette,
            heroHeight: heroHeight,
          ),
          size: Size.infinite,
        ),
      ),
    );
  }
}

class _FullArtMultiColorBackdropPainter extends CustomPainter {
  const _FullArtMultiColorBackdropPainter({
    required this.palette,
    required this.heroHeight,
  });

  final EdgeBlendPalette palette;
  final double heroHeight;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    final seamY = heroHeight.clamp(0.0, size.height);

    // Base fill behind the hero area so no black flash shows during resize.
    canvas.drawRect(
      Rect.fromLTRB(0, 0, size.width, seamY + 1),
      Paint()..color = palette.centerSeam,
    );

    if (seamY >= size.height) return;

    // 1px upward overlap eliminates any fractional-DPR seam line at seamY.
    final lowerRect = Rect.fromLTRB(0, seamY - 1, size.width, size.height);

    // 1. Horizontal seam continuation matching leftSeam -> centerSeam -> rightSeam.
    canvas.drawRect(
      lowerRect,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, seamY),
          Offset(size.width, seamY),
          [palette.leftSeam, palette.centerSeam, palette.rightSeam],
          const [0.0, 0.5, 1.0],
        ),
    );

    // 2. Multi-stop vertical cascade deepening smoothly behind title -> seek
    //    bar -> transport -> velvety tinted near-black at the bottom edge.
    final midToDeep = Color.lerp(palette.midColor, palette.deepColor, 0.5)!;
    final deepToBottom = Color.lerp(
      palette.deepColor,
      palette.bottomColor,
      0.5,
    )!;
    canvas.drawRect(
      lowerRect,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, seamY),
          Offset(0, size.height),
          [
            palette.midColor.withValues(alpha: 0.0),
            palette.midColor.withValues(alpha: 0.55),
            palette.midColor.withValues(alpha: 0.88),
            midToDeep.withValues(alpha: 0.96),
            palette.deepColor,
            deepToBottom,
            palette.bottomColor,
          ],
          const [0.0, 0.14, 0.28, 0.45, 0.62, 0.82, 1.0],
        ),
    );
  }

  @override
  bool shouldRepaint(covariant _FullArtMultiColorBackdropPainter oldDelegate) =>
      oldDelegate.palette != palette || oldDelegate.heroHeight != heroHeight;
}

/// Smoothly animates between [EdgeBlendPalette]s on track changes.
class AnimatedEdgeBlendPalette extends ImplicitlyAnimatedWidget {
  const AnimatedEdgeBlendPalette({
    super.key,
    required this.palette,
    required this.builder,
    super.duration = const Duration(milliseconds: 420),
    super.curve = Curves.easeOutCubic,
  });

  final EdgeBlendPalette palette;
  final Widget Function(BuildContext context, EdgeBlendPalette palette) builder;

  @override
  AnimatedWidgetBaseState<AnimatedEdgeBlendPalette> createState() =>
      _AnimatedEdgeBlendPaletteState();
}

class _EdgeBlendPaletteTween extends Tween<EdgeBlendPalette> {
  _EdgeBlendPaletteTween({super.begin});

  @override
  EdgeBlendPalette lerp(double t) =>
      EdgeBlendPalette.lerp(begin!, end!, t);
}

class _AnimatedEdgeBlendPaletteState
    extends AnimatedWidgetBaseState<AnimatedEdgeBlendPalette> {
  _EdgeBlendPaletteTween? _tween;

  @override
  void forEachTween(TweenVisitor<dynamic> visitor) {
    _tween =
        visitor(
              _tween,
              widget.palette,
              (dynamic value) =>
                  _EdgeBlendPaletteTween(begin: value as EdgeBlendPalette),
            )
            as _EdgeBlendPaletteTween?;
  }

  @override
  Widget build(BuildContext context) {
    final current = _tween?.evaluate(animation) ?? widget.palette;
    return widget.builder(context, current);
  }
}
