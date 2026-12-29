import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:provider/provider.dart';

import '../app_brand.dart';
import '../models/listening_history.dart';
import '../services/artwork_palette_service.dart';
import '../state/music_controller.dart';
import '../theme/app_tokens.dart';
import '../widgets/artwork_box.dart';
import '../widgets/rewind_details.dart';
import '../widgets/clean_toast.dart';
import '../widgets/loading_status.dart';

class ReplayStoryScreen extends StatefulWidget {
  const ReplayStoryScreen({super.key, required this.stats});

  final ReplayStats stats;

  @override
  State<ReplayStoryScreen> createState() => _ReplayStoryScreenState();
}

class _ReplayStoryScreenState extends State<ReplayStoryScreen>
    with SingleTickerProviderStateMixin {
  final PageController _pageController = PageController();
  late final AnimationController _bgMotionController;

  int _currentIndex = 0;
  bool _isSavingImage = false;
  final GlobalKey _captureKey = GlobalKey();
  List<Color> _artistPalette = ArtworkPaletteService.defaultPalette;
  List<Color> _trackPalette = ArtworkPaletteService.defaultPalette;
  List<Color> _albumPalette = ArtworkPaletteService.defaultPalette;

  late final List<_StorySlideSpec> _slides;

  @override
  void initState() {
    super.initState();
    _slides = _buildSlideSpecs(widget.stats);

    _bgMotionController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 14),
    )..repeat();

    _loadPalettes();
  }

  Future<void> _loadPalettes() async {
    final controller = context.read<MusicController>();
    final artistArt = widget.stats.topArtists.firstOrNull?.artworkPath;
    final trackArt = widget.stats.topTracks.firstOrNull?.artworkPath;
    final albumArt = widget.stats.topAlbums.firstOrNull?.artworkPath;

    final results = await Future.wait([
      controller.extractPalette(artistArt),
      controller.extractPalette(trackArt),
      controller.extractPalette(albumArt),
    ]);
    if (!mounted) return;
    setState(() {
      if (results[0].isNotEmpty) _artistPalette = results[0];
      if (results[1].isNotEmpty) _trackPalette = results[1];
      if (results[2].isNotEmpty) _albumPalette = results[2];
    });
  }

  Future<void> _downloadCurrentSlideImage() async {
    if (_isSavingImage) return;
    setState(() => _isSavingImage = true);
    try {
      final renderObject = _captureKey.currentContext?.findRenderObject();
      if (renderObject is! RenderRepaintBoundary) {
        if (mounted) showCleanToast(context, 'Could not capture Rewind image');
        return;
      }
      final image = await renderObject.toImage(pixelRatio: 3.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (byteData == null) {
        if (mounted) showCleanToast(context, 'Could not encode Rewind image');
        return;
      }
      final pngBytes = byteData.buffer.asUint8List();
      final slug = widget.stats.periodTitle
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
          .replaceAll(RegExp(r'^_|_$'), '');
      final slideId = _slides[_currentIndex].id;
      final saved = await FilePicker.saveFile(
        dialogTitle: 'Save Rewind Image',
        fileName: '${slug.isEmpty ? 'rewind' : slug}_$slideId.png',
        bytes: pngBytes,
      );
      if (mounted && saved != null) {
        showCleanToast(context, 'Rewind image saved');
      }
    } catch (_) {
      if (mounted) showCleanToast(context, 'Could not save Rewind image');
    } finally {
      if (mounted) {
        setState(() => _isSavingImage = false);
      }
    }
  }

  @override
  void dispose() {
    _bgMotionController.dispose();
    _pageController.dispose();
    super.dispose();
  }

  List<_StorySlideSpec> _buildSlideSpecs(ReplayStats stats) {
    final specs = <_StorySlideSpec>[
      _StorySlideSpec(
        id: 'time',
        paletteSource: _PaletteSource.artist,
        builder: () =>
            _TotalTimeSlide(key: const ValueKey('slide_time'), stats: stats),
      ),
    ];

    if (stats.topArtists.isNotEmpty) {
      specs.add(
        _StorySlideSpec(
          id: 'top_artist',
          paletteSource: _PaletteSource.artist,
          builder: () => _TopArtistSlide(
            key: const ValueKey('slide_top_artist'),
            artist: stats.topArtists.first,
          ),
        ),
      );
    }

    if (stats.topTracks.isNotEmpty) {
      specs.add(
        _StorySlideSpec(
          id: 'top_track',
          paletteSource: _PaletteSource.track,
          builder: () => _TopTrackSlide(
            key: const ValueKey('slide_top_track'),
            track: stats.topTracks.first,
          ),
        ),
      );
    }

    if (stats.topAlbums.isNotEmpty) {
      specs.add(
        _StorySlideSpec(
          id: 'top_album',
          paletteSource: _PaletteSource.album,
          builder: () => _TopAlbumSlide(
            key: const ValueKey('slide_top_album'),
            album: stats.topAlbums.first,
          ),
        ),
      );
    }

    if (stats.topTracks.length > 1) {
      specs.add(
        _StorySlideSpec(
          id: 'top_songs',
          paletteSource: _PaletteSource.track,
          builder: () => _TopTracksListSlide(
            key: const ValueKey('slide_top_tracks'),
            stats: stats,
          ),
        ),
      );
    }

    if (stats.topAlbums.length > 1) {
      specs.add(
        _StorySlideSpec(
          id: 'top_albums',
          paletteSource: _PaletteSource.album,
          builder: () => _TopAlbumsListSlide(
            key: const ValueKey('slide_top_albums'),
            stats: stats,
          ),
        ),
      );
    }

    if (stats.topArtists.length > 1 || stats.topGenres.isNotEmpty) {
      specs.add(
        _StorySlideSpec(
          id: 'top_artists',
          paletteSource: _PaletteSource.artist,
          builder: () => _TopArtistsGenresSlide(
            key: const ValueKey('slide_artists_genres'),
            stats: stats,
          ),
        ),
      );
    }

    specs.add(
      _StorySlideSpec(
        id: 'summary',
        paletteSource: _PaletteSource.artist,
        builder: () => _FullScreenSummarySlide(
          key: const ValueKey('slide_summary'),
          stats: stats,
        ),
      ),
    );

    return specs;
  }

  List<Color> get _activePalette {
    final spec = _slides[_currentIndex];
    switch (spec.paletteSource) {
      case _PaletteSource.track:
        return _trackPalette;
      case _PaletteSource.album:
        return _albumPalette;
      case _PaletteSource.artist:
        return _artistPalette;
    }
  }

  void _goTo(int next) {
    if (next < 0 || next >= _slides.length) return;
    _pageController.animateToPage(
      next,
      duration: const Duration(milliseconds: 340),
      curve: Curves.easeOutCubic,
    );
  }

  void _onPageChanged(int idx) {
    setState(() => _currentIndex = idx);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final colors = _activePalette;

    return Scaffold(
      backgroundColor: p.canvas,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Clean capture boundary: full-screen ambient backdrop + active slide
          // + subtle Rewind branding footer (excludes progress bars & buttons).
          RepaintBoundary(
            key: _captureKey,
            child: Stack(
              fit: StackFit.expand,
              children: [
                _AnimatedRewindBackdrop(
                  motion: _bgMotionController,
                  colors: colors,
                  slideIndex: _currentIndex,
                ),
                SafeArea(
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTapUp: (details) {
                      final width = MediaQuery.sizeOf(context).width;
                      if (details.globalPosition.dx < width * 0.3) {
                        _goTo(_currentIndex - 1);
                      } else {
                        _goTo(_currentIndex + 1);
                      }
                    },
                    child: PageView.builder(
                      controller: _pageController,
                      physics: const BouncingScrollPhysics(),
                      itemCount: _slides.length,
                      onPageChanged: _onPageChanged,
                      itemBuilder: (_, idx) => _slides[idx].builder(),
                    ),
                  ),
                ),
                Positioned(
                  left: 24,
                  right: 24,
                  bottom: 18,
                  child: SafeArea(
                    top: false,
                    child: Row(
                      children: [
                        Text(
                          widget.stats.periodTitle,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: p.textMuted.withValues(alpha: 0.8),
                          ),
                        ),
                        const Spacer(),
                        AppWordmark(
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: p.textMuted.withValues(alpha: 0.8),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Interactive overlay chrome (excluded from saved PNG).
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: List.generate(_slides.length, (i) {
                        final isReached = i <= _currentIndex;
                        return Expanded(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => _goTo(i),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 220),
                                curve: Curves.easeOutCubic,
                                height: 3,
                                margin: EdgeInsets.only(
                                  right: i == _slides.length - 1 ? 0 : 4,
                                ),
                                decoration: BoxDecoration(
                                  color: isReached
                                      ? p.textPrimary
                                      : p.textPrimary.withValues(alpha: 0.22),
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            ),
                          ),
                        );
                      }),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Text(
                          widget.stats.periodTitle,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: p.textPrimary,
                            letterSpacing: -0.1,
                          ),
                        ),
                        const Spacer(),
                        IconButton(
                          onPressed: _isSavingImage
                              ? null
                              : _downloadCurrentSlideImage,
                          icon: _isSavingImage
                              ? const BusyIndicator(label: 'Saving slide image')
                              : Icon(
                                  Icons.download_rounded,
                                  color: p.textPrimary,
                                  size: 21,
                                ),
                          tooltip: _isSavingImage
                              ? 'Saving slide image'
                              : 'Save slide image',
                          constraints: const BoxConstraints(
                            minWidth: 36,
                            minHeight: 36,
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(context),
                          icon: Icon(Icons.close_rounded, color: p.textPrimary),
                          tooltip: 'Close',
                          constraints: const BoxConstraints(
                            minWidth: 36,
                            minHeight: 36,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

enum _PaletteSource { artist, track, album }

class _StorySlideSpec {
  const _StorySlideSpec({
    required this.id,
    required this.paletteSource,
    required this.builder,
  });

  final String id;
  final _PaletteSource paletteSource;
  final Widget Function() builder;
}

class _AnimatedRewindBackdrop extends StatelessWidget {
  const _AnimatedRewindBackdrop({
    required this.motion,
    required this.colors,
    required this.slideIndex,
  });

  final Animation<double> motion;
  final List<Color> colors;
  final int slideIndex;

  @override
  Widget build(BuildContext context) {
    final c1 = colors.isNotEmpty ? colors[0] : const Color(0xFF27272A);
    final c2 = colors.length > 1 ? colors[1] : const Color(0xFF18181B);

    return AnimatedBuilder(
      animation: motion,
      builder: (_, _) {
        final angle = (motion.value * math.pi * 2) + (slideIndex * 0.9);
        final dx1 = math.cos(angle) * 0.35;
        final dy1 = math.sin(angle) * 0.25 - 0.3;
        final dx2 = -math.sin(angle * 0.8) * 0.35;
        final dy2 = math.cos(angle * 0.8) * 0.28 + 0.35;

        return Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: Color(0xFF000000)),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment(dx1, dy1),
                  radius: 1.05,
                  colors: [
                    c1.withValues(alpha: 0.42),
                    c1.withValues(alpha: 0.10),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment(dx2, dy2),
                  radius: 1.0,
                  colors: [c2.withValues(alpha: 0.34), Colors.transparent],
                ),
              ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.35),
                    Colors.black.withValues(alpha: 0.18),
                    Colors.black.withValues(alpha: 0.72),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _StaggerReveal extends StatefulWidget {
  const _StaggerReveal({
    required this.child,
    this.delayMs = 0,
    this.offsetY = 22,
    this.scaleFrom = 1.0,
  });

  final Widget child;
  final int delayMs;
  final double offsetY;
  final double scaleFrom;

  @override
  State<_StaggerReveal> createState() => _StaggerRevealState();
}

class _StaggerRevealState extends State<_StaggerReveal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _curved;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
    );
    _curved = CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic);
    if (widget.delayMs == 0) {
      _controller.forward();
    } else {
      Future<void>.delayed(Duration(milliseconds: widget.delayMs), () {
        if (mounted) _controller.forward();
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _curved,
      child: widget.child,
      builder: (_, child) {
        final t = _curved.value;
        final dy = (1 - t) * widget.offsetY;
        final scale = widget.scaleFrom + (1 - widget.scaleFrom) * t;
        return Opacity(
          opacity: t.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, dy),
            child: scale == 1.0
                ? child
                : Transform.scale(scale: scale, child: child),
          ),
        );
      },
    );
  }
}

class _TotalTimeSlide extends StatelessWidget {
  const _TotalTimeSlide({super.key, required this.stats});
  final ReplayStats stats;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 92, 28, 56),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _StaggerReveal(
            delayMs: 60,
            child: Text(
              'TIME LISTENED',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.8,
                color: p.textMuted,
              ),
            ),
          ),
          const SizedBox(height: 14),
          _StaggerReveal(
            delayMs: 140,
            scaleFrom: 0.92,
            child: TweenAnimationBuilder<int>(
              tween: IntTween(begin: 0, end: stats.totalMinutes),
              duration: const Duration(milliseconds: 1100),
              curve: Curves.easeOutExpo,
              builder: (_, value, _) => Text(
                '$value',
                style: TextStyle(
                  fontSize: 74,
                  fontWeight: FontWeight.w800,
                  color: p.textPrimary,
                  height: 0.95,
                  letterSpacing: -2.4,
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          _StaggerReveal(
            delayMs: 320,
            child: Text(
              'minutes listened',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w600,
                color: p.textBody,
              ),
            ),
          ),
          const SizedBox(height: 40),
          _StaggerReveal(
            delayMs: 480,
            child: Row(
              children: [
                _StoryMetric(label: 'SONGS', value: '${stats.uniqueSongs}'),
                const SizedBox(width: 28),
                _StoryMetric(label: 'ARTISTS', value: '${stats.uniqueArtists}'),
                const SizedBox(width: 28),
                _StoryMetric(label: 'ALBUMS', value: '${stats.uniqueAlbums}'),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TopArtistSlide extends StatelessWidget {
  const _TopArtistSlide({super.key, required this.artist});
  final RankedArtistStat artist;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 92, 28, 56),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _StaggerReveal(
            delayMs: 60,
            child: Text(
              'YOUR #1 ARTIST',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.8,
                color: p.textMuted,
              ),
            ),
          ),
          const SizedBox(height: 26),
          _StaggerReveal(
            delayMs: 160,
            scaleFrom: 0.82,
            offsetY: 16,
            child: Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.55),
                    blurRadius: 32,
                    offset: const Offset(0, 14),
                  ),
                ],
              ),
              child: RewindArtistAvatar(
                artworkPath: artist.artworkPath,
                size: 236,
                iconSize: 58,
              ),
            ),
          ),
          const SizedBox(height: 26),
          _StaggerReveal(
            delayMs: 340,
            child: Text(
              artist.name,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 32,
                fontWeight: FontWeight.w800,
                color: p.textPrimary,
                letterSpacing: -0.6,
              ),
            ),
          ),
          const SizedBox(height: 10),
          _StaggerReveal(
            delayMs: 460,
            child: Text(
              '${artist.minutes} min listened',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: p.textBody,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TopTrackSlide extends StatelessWidget {
  const _TopTrackSlide({super.key, required this.track});
  final RankedTrackStat track;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 92, 28, 56),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _StaggerReveal(
            delayMs: 60,
            child: Text(
              'YOUR #1 SONG',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.8,
                color: p.textMuted,
              ),
            ),
          ),
          const SizedBox(height: 26),
          _StaggerReveal(
            delayMs: 160,
            scaleFrom: 0.82,
            offsetY: 16,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(KazuPalette.radiusCard),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.55),
                    blurRadius: 32,
                    offset: const Offset(0, 14),
                  ),
                ],
              ),
              child: ArtworkBox(
                artworkPath: track.artworkPath,
                size: 236,
                radius: KazuPalette.radiusCard,
                iconSize: 58,
              ),
            ),
          ),
          const SizedBox(height: 26),
          _StaggerReveal(
            delayMs: 340,
            child: Text(
              track.title,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w800,
                color: p.textPrimary,
                letterSpacing: -0.5,
              ),
            ),
          ),
          const SizedBox(height: 6),
          _StaggerReveal(
            delayMs: 420,
            child: Text(
              track.artist,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: p.textBody,
              ),
            ),
          ),
          const SizedBox(height: 12),
          _StaggerReveal(
            delayMs: 520,
            child: TweenAnimationBuilder<int>(
              tween: IntTween(begin: 0, end: track.minutes),
              duration: const Duration(milliseconds: 900),
              curve: Curves.easeOutCubic,
              builder: (_, val, _) => Text(
                '${songPlayLabel(track.playCount)} · $val min listened',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: p.textMuted,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SongTotals extends StatelessWidget {
  const _SongTotals({required this.track, this.compact = false});
  final RankedTrackStat track;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          songPlayLabel(track.playCount),
          style: TextStyle(
            fontSize: compact ? 12 : 13,
            fontWeight: FontWeight.w700,
            color: p.textBody,
          ),
        ),
        Text(
          '${track.minutes} min',
          style: TextStyle(
            fontSize: compact ? 11 : 12,
            fontWeight: FontWeight.w500,
            color: p.textMuted,
          ),
        ),
      ],
    );
  }
}

class _TopAlbumSlide extends StatelessWidget {
  const _TopAlbumSlide({super.key, required this.album});
  final RankedAlbumStat album;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 92, 28, 56),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _StaggerReveal(
            delayMs: 60,
            child: Text(
              'YOUR #1 ALBUM',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.8,
                color: p.textMuted,
              ),
            ),
          ),
          const SizedBox(height: 26),
          _StaggerReveal(
            delayMs: 160,
            scaleFrom: 0.82,
            offsetY: 16,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(KazuPalette.radiusCard),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.55),
                    blurRadius: 32,
                    offset: const Offset(0, 14),
                  ),
                ],
              ),
              child: ArtworkBox(
                artworkPath: album.artworkPath,
                size: 236,
                radius: KazuPalette.radiusCard,
                iconSize: 58,
              ),
            ),
          ),
          const SizedBox(height: 26),
          _StaggerReveal(
            delayMs: 340,
            child: Text(
              album.name,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w800,
                color: p.textPrimary,
                letterSpacing: -0.5,
              ),
            ),
          ),
          const SizedBox(height: 6),
          _StaggerReveal(
            delayMs: 420,
            child: Text(
              album.artist,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: p.textBody,
              ),
            ),
          ),
          const SizedBox(height: 12),
          _StaggerReveal(
            delayMs: 520,
            child: TweenAnimationBuilder<int>(
              tween: IntTween(begin: 0, end: album.minutes),
              duration: const Duration(milliseconds: 900),
              curve: Curves.easeOutCubic,
              builder: (_, val, _) => Text(
                '$val min listened',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: p.textMuted,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TopTracksListSlide extends StatelessWidget {
  const _TopTracksListSlide({super.key, required this.stats});
  final ReplayStats stats;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final top5 = stats.topTracks.take(5).toList();
    final maxMs = top5.isEmpty ? 1 : math.max(1, top5.first.listenedMs);

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 92, 24, 56),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _StaggerReveal(
            delayMs: 40,
            child: Text(
              'YOUR TOP SONGS',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.8,
                color: p.textMuted,
              ),
            ),
          ),
          const SizedBox(height: 22),
          ...List.generate(top5.length, (i) {
            final t = top5[i];
            final ratio = (t.listenedMs / maxMs).clamp(0.08, 1.0);
            return _StaggerReveal(
              delayMs: 120 + (i * 95),
              offsetY: 18,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Column(
                  children: [
                    Row(
                      children: [
                        SizedBox(
                          width: 24,
                          child: Text(
                            '${i + 1}',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: i == 0 ? p.textPrimary : p.textMuted,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ArtworkBox(
                          artworkPath: t.artworkPath,
                          size: 46,
                          radius: KazuPalette.radiusControl,
                          iconSize: 18,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                t.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: p.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                t.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: p.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        _SongTotals(track: t),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Padding(
                      padding: const EdgeInsets.only(left: 32),
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0, end: ratio),
                        duration: Duration(milliseconds: 650 + (i * 110)),
                        curve: Curves.easeOutCubic,
                        builder: (_, v, _) => ClipRRect(
                          borderRadius: BorderRadius.circular(2),
                          child: LinearProgressIndicator(
                            value: v,
                            minHeight: 3,
                            backgroundColor: p.textPrimary.withValues(
                              alpha: 0.12,
                            ),
                            valueColor: AlwaysStoppedAnimation(
                              i == 0
                                  ? p.textPrimary
                                  : p.textPrimary.withValues(alpha: 0.55),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }),
        ],
      ),
    );
  }
}

class _TopAlbumsListSlide extends StatelessWidget {
  const _TopAlbumsListSlide({super.key, required this.stats});
  final ReplayStats stats;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final top5 = stats.topAlbums.take(5).toList();
    final maxMs = top5.isEmpty ? 1 : math.max(1, top5.first.listenedMs);

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 92, 24, 56),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _StaggerReveal(
            delayMs: 40,
            child: Text(
              'YOUR TOP ALBUMS',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.8,
                color: p.textMuted,
              ),
            ),
          ),
          const SizedBox(height: 22),
          ...List.generate(top5.length, (i) {
            final a = top5[i];
            final ratio = (a.listenedMs / maxMs).clamp(0.08, 1.0);
            return _StaggerReveal(
              delayMs: 120 + (i * 95),
              offsetY: 18,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Column(
                  children: [
                    Row(
                      children: [
                        SizedBox(
                          width: 24,
                          child: Text(
                            '${i + 1}',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: i == 0 ? p.textPrimary : p.textMuted,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ArtworkBox(
                          artworkPath: a.artworkPath,
                          size: 46,
                          radius: KazuPalette.radiusControl,
                          iconSize: 18,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                a.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: p.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                a.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: p.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${a.minutes} min',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: p.textBody,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Padding(
                      padding: const EdgeInsets.only(left: 32),
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0, end: ratio),
                        duration: Duration(milliseconds: 650 + (i * 110)),
                        curve: Curves.easeOutCubic,
                        builder: (_, v, _) => ClipRRect(
                          borderRadius: BorderRadius.circular(2),
                          child: LinearProgressIndicator(
                            value: v,
                            minHeight: 3,
                            backgroundColor: p.textPrimary.withValues(
                              alpha: 0.12,
                            ),
                            valueColor: AlwaysStoppedAnimation(
                              i == 0
                                  ? p.textPrimary
                                  : p.textPrimary.withValues(alpha: 0.55),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }),
        ],
      ),
    );
  }
}

class _TopArtistsGenresSlide extends StatelessWidget {
  const _TopArtistsGenresSlide({super.key, required this.stats});
  final ReplayStats stats;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final top5 = stats.topArtists.take(5).toList();
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 92, 24, 56),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _StaggerReveal(
            delayMs: 40,
            child: Text(
              'TOP ARTISTS',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.8,
                color: p.textMuted,
              ),
            ),
          ),
          const SizedBox(height: 18),
          ...List.generate(top5.length, (i) {
            final a = top5[i];
            return _StaggerReveal(
              delayMs: 120 + (i * 85),
              offsetY: 16,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  children: [
                    SizedBox(
                      width: 24,
                      child: Text(
                        '${i + 1}',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: i == 0 ? p.textPrimary : p.textMuted,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    RewindArtistAvatar(
                      artworkPath: a.artworkPath,
                      size: 44,
                      iconSize: 18,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        a.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: p.textPrimary,
                        ),
                      ),
                    ),
                    Text(
                      '${a.minutes} min',
                      style: TextStyle(fontSize: 12, color: p.textMuted),
                    ),
                  ],
                ),
              ),
            );
          }),
          if (stats.topGenres.isNotEmpty) ...[
            const SizedBox(height: 22),
            _StaggerReveal(
              delayMs: 560,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'TOP GENRE',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.4,
                      color: p.textMuted,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    stats.topGenres.first.name,
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: p.textPrimary,
                      letterSpacing: -0.2,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Full-screen Rewind recap poster listing Top 5 Songs, Top 5 Artists, and
/// Top 5 Albums for clean full-screen viewing and PNG export.
class _FullScreenSummarySlide extends StatelessWidget {
  const _FullScreenSummarySlide({super.key, required this.stats});
  final ReplayStats stats;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final top5Songs = stats.topTracks.take(5).toList();
    final top5Artists = stats.topArtists.take(5).toList();
    final top5Albums = stats.topAlbums.take(5).toList();

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(22, 74, 22, 48),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _StaggerReveal(
            delayMs: 40,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'MINUTES LISTENED',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.2,
                          color: p.textMuted,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${stats.totalMinutes}',
                        style: TextStyle(
                          fontSize: 38,
                          fontWeight: FontWeight.w800,
                          color: p.textPrimary,
                          height: 1.0,
                          letterSpacing: -1.2,
                        ),
                      ),
                    ],
                  ),
                ),
                if (stats.topGenres.isNotEmpty) ...[
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'TOP GENRE',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.2,
                            color: p.textMuted,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          stats.topGenres.first.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            color: p.textPrimary,
                            height: 1.1,
                            letterSpacing: -0.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 22),
          Divider(height: 1, color: p.textPrimary.withValues(alpha: 0.14)),
          if (top5Songs.isNotEmpty) ...[
            const SizedBox(height: 18),
            _StaggerReveal(
              delayMs: 120,
              child: Text(
                'TOP 5 SONGS',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.4,
                  color: p.textMuted,
                ),
              ),
            ),
            const SizedBox(height: 10),
            ...List.generate(top5Songs.length, (i) {
              final song = top5Songs[i];
              return _StaggerReveal(
                delayMs: 150 + (i * 55),
                offsetY: 12,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 9),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 20,
                        child: Text(
                          '${i + 1}',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: i == 0 ? p.textPrimary : p.textMuted,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ArtworkBox(
                        artworkPath: song.artworkPath,
                        size: 32,
                        radius: 6,
                        iconSize: 14,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              song.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: p.textPrimary,
                              ),
                            ),
                            Text(
                              song.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                color: p.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      _SongTotals(track: song, compact: true),
                    ],
                  ),
                ),
              );
            }),
          ],
          if (top5Artists.isNotEmpty || top5Albums.isNotEmpty) ...[
            const SizedBox(height: 16),
            Divider(height: 1, color: p.textPrimary.withValues(alpha: 0.14)),
            const SizedBox(height: 16),
            _StaggerReveal(
              delayMs: 420,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (top5Artists.isNotEmpty)
                    Expanded(
                      child: _CompactTopColumn(
                        header: 'TOP 5 ARTISTS',
                        items: top5Artists.map((a) => a.name).toList(),
                      ),
                    ),
                  if (top5Artists.isNotEmpty && top5Albums.isNotEmpty)
                    const SizedBox(width: 16),
                  if (top5Albums.isNotEmpty)
                    Expanded(
                      child: _CompactTopColumn(
                        header: 'TOP 5 ALBUMS',
                        items: top5Albums.map((a) => a.name).toList(),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _CompactTopColumn extends StatelessWidget {
  const _CompactTopColumn({required this.header, required this.items});

  final String header;
  final List<String> items;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          header,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.3,
            color: p.textMuted,
          ),
        ),
        const SizedBox(height: 10),
        ...List.generate(items.length, (i) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 7),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 18,
                  child: Text(
                    '${i + 1}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: i == 0 ? p.textPrimary : p.textMuted,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    items[i],
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: i == 0 ? FontWeight.w700 : FontWeight.w500,
                      color: i == 0 ? p.textPrimary : p.textBody,
                    ),
                  ),
                ),
              ],
            ),
          );
        }),
      ],
    );
  }
}

class _StoryMetric extends StatelessWidget {
  const _StoryMetric({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.1,
            color: p.textMuted,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: p.textPrimary,
          ),
        ),
      ],
    );
  }
}
