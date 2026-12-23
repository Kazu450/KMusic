import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p_path;
import 'package:video_player/video_player.dart';

import '../services/artwork_palette_service.dart';
import '../theme/app_tokens.dart';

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

/// Looping, muted video canvas (Apple Music motion artwork style).
class _VideoCanvas extends StatefulWidget {
  const _VideoCanvas({
    super.key,
    required this.path,
    required this.isPlaying,
    this.fallbackUrl,
  });

  final String path;
  final bool isPlaying;
  final String? fallbackUrl;

  @override
  State<_VideoCanvas> createState() => _VideoCanvasState();
}

class _VideoCanvasState extends State<_VideoCanvas>
    with WidgetsBindingObserver {
  VideoPlayerController? _controller;
  bool _failed = false;
  int _initToken = 0;
  List<String> _candidates = const [];
  int _candidateIndex = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _startInitialization();
  }

  List<String> _buildCandidates() {
    final list = <String>[];
    void addUnique(String? value) {
      if (value != null && value.isNotEmpty && !list.contains(value)) {
        list.add(value);
      }
    }

    // If an older Apple Music fragmented .mp4 cache path is passed and a
    // sibling .m3u8 playlist exists, prefer the .m3u8 so Media3 uses HLS
    // timing & looping cleanly.
    if (!_isRemoteUrl(widget.path) &&
        widget.path.toLowerCase().endsWith('.mp4') &&
        p_path.basename(widget.path).startsWith('am_')) {
      final siblingM3u8 = p_path.setExtension(widget.path, '.m3u8');
      if (File(siblingM3u8).existsSync()) {
        addUnique(siblingM3u8);
      }
    }
    addUnique(widget.path);
    addUnique(widget.fallbackUrl);
    return list;
  }

  VideoPlayerController _createController(String source) {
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

  Future<void> _startInitialization() async {
    _candidates = _buildCandidates();
    _candidateIndex = 0;
    await _tryCandidate(0);
  }

  Future<void> _tryCandidate(int index) async {
    final token = ++_initToken;
    await _disposeActiveController();
    if (!mounted || token != _initToken) return;

    if (index >= _candidates.length) {
      setState(() => _failed = true);
      return;
    }

    _candidateIndex = index;
    final source = _candidates[index];
    final controller = _createController(source);
    try {
      await controller.initialize();
      if (!mounted || token != _initToken) {
        await controller.dispose();
        return;
      }
      final val = controller.value;
      if (!val.isInitialized ||
          val.hasError ||
          val.size.width <= 0 ||
          val.size.height <= 0) {
        await controller.dispose();
        await _tryCandidate(index + 1);
        return;
      }
      await controller.setLooping(true);
      await controller.setVolume(0);
      controller.addListener(_onControllerTick);
      if (!mounted || token != _initToken) {
        controller.removeListener(_onControllerTick);
        await controller.dispose();
        return;
      }
      setState(() {
        _failed = false;
        _controller = controller;
      });
      if (widget.isPlaying) {
        await controller.play();
      }
    } catch (_) {
      await controller.dispose();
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
    if (widget.isPlaying &&
        val.isInitialized &&
        !val.isPlaying &&
        val.duration > Duration.zero &&
        val.position >= val.duration - const Duration(milliseconds: 120)) {
      c.seekTo(Duration.zero).then((_) {
        if (mounted && _controller == c && widget.isPlaying) {
          c.play();
        }
      });
    }
  }

  Future<void> _disposeActiveController() async {
    final old = _controller;
    _controller = null;
    if (old != null) {
      old.removeListener(_onControllerTick);
      await old.dispose();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final c = _controller;
    if (state == AppLifecycleState.resumed &&
        mounted &&
        c != null &&
        c.value.isInitialized &&
        widget.isPlaying &&
        !c.value.isPlaying) {
      c.play();
    }
  }

  @override
  void didUpdateWidget(covariant _VideoCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path ||
        oldWidget.fallbackUrl != widget.fallbackUrl) {
      setState(() => _failed = false);
      _startInitialization();
      return;
    }
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    if (widget.isPlaying && !c.value.isPlaying) {
      c.play();
    } else if (!widget.isPlaying && c.value.isPlaying) {
      c.pause();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _initToken++;
    final old = _controller;
    _controller = null;
    old?.removeListener(_onControllerTick);
    old?.dispose();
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
    if (!ready) {
      return const SizedBox.shrink();
    }
    return FittedBox(
      fit: BoxFit.cover,
      clipBehavior: Clip.hardEdge,
      child: SizedBox(
        width: c.value.size.width,
        height: c.value.size.height,
        child: VideoPlayer(c),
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
    1.26, -0.18, -0.08, 0, 0,
    -0.08, 1.26, -0.18, 0, 0,
    -0.08, -0.18, 1.26, 0, 0,
    0, 0, 0, 1, 0,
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
    final playing = widget.style == PlayerBackgroundStyle.ambientBlur &&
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
    if (animate && !_reduceMotion && widget.style == PlayerBackgroundStyle.ambientBlur) {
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

      final pixels = await source.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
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
        setState(() => _setScene(blurred, accents.isEmpty ? _coverTints : accents));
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
    final position = (progress + index / 3) * colors.length;
    final step = position.floor();
    final blend = Curves.easeInOutSine.transform(
      ((position - step - 0.18) / 0.82).clamp(0.0, 1.0),
    );
    return Color.lerp(
      colors[step % colors.length],
      colors[(step + 1) % colors.length],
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
    final artRect = Rect.fromCenter(center: artCenter, width: span, height: span);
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
      final color = colors[index];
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
      Paint()..color = canvasColor.withValues(alpha: isDark ? 0.49 : 0.60),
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
  });

  final String? artworkPath;
  final String? customCanvasPath;
  final bool isPlaying;
  final double size;
  final double radius;
  final String? fallbackCanvasUrl;
  final bool deferVideo;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    final path = customCanvasPath;
    final hasCustom = !deferVideo &&
        path != null &&
        path.isNotEmpty &&
        (_isRemoteUrl(path) || File(path).existsSync());
    final hasArt = artworkPath != null && artworkPath!.isNotEmpty;

    return RepaintBoundary(
      child: Container(
        width: size,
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
            if (hasCustom)
              _isVideoPath(path)
                  ? _VideoCanvas(
                      key: ValueKey('$path|${fallbackCanvasUrl ?? ''}'),
                      path: path,
                      isPlaying: isPlaying,
                      fallbackUrl: fallbackCanvasUrl,
                    )
                  : Image.file(
                      File(path),
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
          ],
        ),
      ),
    );
  }

  Widget _staticArtwork(BuildContext context, KazuPalette p, bool hasArt) {
    if (!hasArt) {
      return Center(
        child: Icon(
          Icons.music_note_rounded,
          size: 56,
          color: p.iconIdle,
        ),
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
        child: Icon(
          Icons.music_note_rounded,
          size: 56,
          color: p.iconIdle,
        ),
      ),
    );
  }
}
