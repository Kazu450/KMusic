import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/audio_track.dart';
import '../state/music_controller.dart';
import '../theme/app_tokens.dart';
import '../widgets/animated_artwork_canvas.dart';
import '../widgets/artwork_box.dart';
import '../widgets/clean_toast.dart';
import '../widgets/edit_lyrics_sheet.dart';
import '../widgets/lyrics_timing_sheet.dart';
import '../widgets/loading_status.dart';
import '../widgets/queue_sheet.dart';
import '../widgets/synced_lyrics_view.dart';
import '../widgets/track_actions_sheet.dart';
import 'album_detail_screen.dart';

class NowPlayingScreen extends StatefulWidget {
  const NowPlayingScreen({super.key});

  /// Opens Now Playing with a smooth vertical slide-up transition and
  /// non-opaque route so swiping down reveals the underlying screen.
  static Route<void> route() {
    return PageRouteBuilder<void>(
      opaque: false,
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 240),
      reverseTransitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (_, _, _) => const NowPlayingScreen(),
      transitionsBuilder: (_, animation, _, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 1),
            end: Offset.zero,
          ).animate(curved),
          child: RepaintBoundary(child: child),
        );
      },
    );
  }

  @override
  State<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

class _NowPlayingScreenState extends State<NowPlayingScreen>
    with SingleTickerProviderStateMixin {
  double? _dragValueMs;
  bool _showLyrics = false;
  double _dragOffsetY = 0.0;
  late final AnimationController _snapBackController;
  Animation<double>? _snapBackAnim;
  bool _routeSettled = false;
  Animation<double>? _routeAnimation;

  @override
  void initState() {
    super.initState();
    _snapBackController =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 220),
        )..addListener(() {
          if (_snapBackAnim != null && mounted) {
            setState(() => _dragOffsetY = _snapBackAnim!.value);
          }
        });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextAnim = ModalRoute.of(context)?.animation;
    if (nextAnim != _routeAnimation) {
      _routeAnimation?.removeStatusListener(_onRouteAnimationStatus);
      _routeAnimation = nextAnim;
      if (nextAnim == null || nextAnim.status == AnimationStatus.completed) {
        _routeSettled = true;
      } else {
        _routeSettled = false;
        nextAnim.addStatusListener(_onRouteAnimationStatus);
      }
    }
  }

  void _onRouteAnimationStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && !_routeSettled && mounted) {
      setState(() => _routeSettled = true);
    }
  }

  @override
  void dispose() {
    _routeAnimation?.removeStatusListener(_onRouteAnimationStatus);
    _snapBackController.dispose();
    super.dispose();
  }

  void _handleVerticalDragStart(DragStartDetails _) {
    _snapBackController.stop();
  }

  void _handleVerticalDragUpdate(DragUpdateDetails details) {
    final next = (_dragOffsetY + details.delta.dy).clamp(0.0, 900.0);
    if (next != _dragOffsetY) {
      setState(() => _dragOffsetY = next);
    }
  }

  void _handleVerticalDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0.0;
    if (_dragOffsetY > 110 || velocity > 550) {
      Navigator.of(context).pop();
      return;
    }
    _snapBackAnim = Tween<double>(begin: _dragOffsetY, end: 0.0).animate(
      CurvedAnimation(parent: _snapBackController, curve: Curves.easeOutCubic),
    );
    _snapBackController.forward(from: 0.0);
  }

  String _formatDuration(Duration d) {
    final totalSeconds = d.inSeconds;
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    final mm = minutes.toString().padLeft(hours > 0 ? 2 : 1, '0');
    final ss = seconds.toString().padLeft(2, '0');
    if (hours > 0) return '$hours:$mm:$ss';
    return '$mm:$ss';
  }

  KazuPalette _playerControlsPalette(
    KazuPalette base,
    PlayerBackgroundStyle style,
    List<Color> coverColors,
  ) {
    if (style == PlayerBackgroundStyle.solid || coverColors.isEmpty)
      return base;

    final ambient = style == PlayerBackgroundStyle.ambientBlur;
    final backgrounds = coverColors
        .take(ambient ? 3 : 1)
        .map((tint) {
          if (!ambient) {
            return Color.lerp(base.canvas, tint, base.isDark ? 0.62 : 0.28)!;
          }
          final backing = Color.lerp(
            base.canvas,
            tint,
            base.isDark ? 0.76 : 0.38,
          )!;
          final cover = Color.lerp(
            backing,
            base.isDark ? Colors.white : Colors.black,
            base.isDark ? 0.68 : 0.41,
          )!;
          final overlay = Color.lerp(
            base.canvas,
            tint,
            base.isDark ? 0.32 : 0.23,
          )!;
          return Color.lerp(cover, overlay, base.isDark ? 0.49 : 0.60)!;
        })
        .map((color) => color.computeLuminance())
        .toList();

    double contrast(Color color) {
      final luminance = color.computeLuminance();
      return backgrounds
          .map((background) {
            final foreground = luminance + 0.05;
            final behind = background + 0.05;
            return foreground > behind
                ? foreground / behind
                : behind / foreground;
          })
          .reduce((a, b) => a < b ? a : b);
    }

    Color readable(Color color, double minimum) {
      if (contrast(color) >= minimum) return color;
      for (var step = 1; step <= 5; step++) {
        final adjusted = Color.lerp(color, base.textPrimary, step / 5)!;
        if (contrast(adjusted) >= minimum) return adjusted;
      }
      return base.textPrimary;
    }

    return KazuPalette(
      isDark: base.isDark,
      canvas: base.canvas,
      surface: base.surface,
      subtle: base.subtle,
      border: base.border,
      inputBorder: base.inputBorder,
      textPrimary: base.textPrimary,
      textBody: readable(base.textBody, 4.5),
      textMuted: readable(base.textMuted, 4.5),
      iconIdle: readable(base.iconIdle, 3.5),
      iconActive: readable(base.iconActive, 3.5),
      toastBg: base.toastBg,
      toastText: base.toastText,
      brandAccent: base.brandAccent,
      brandAccentPressed: base.brandAccentPressed,
      onAccent: base.onAccent,
    );
  }

  @override
  Widget build(BuildContext context) {
    final basePalette = context.palette;

    return Consumer<MusicController>(
      builder: (context, controller, _) {
        final track = controller.currentTrack;
        final screenSize = MediaQuery.sizeOf(context);
        final isWideScreen =
            (screenSize.width > screenSize.height && screenSize.width >= 560) ||
            screenSize.width >= 780;
        final canvasPath = controller.currentCustomCanvasPath;
        final isImmersive = controller.tallArtwork && !isWideScreen;
        final hasFullBleedTall =
            isImmersive &&
            controller.animatedCanvasEnabled &&
            AnimatedAlbumCanvas.hasPlayableCanvas(canvasPath);
        final showFullBleedTall = hasFullBleedTall && !_showLyrics;
        final effectiveBackgroundStyle = showFullBleedTall
            ? PlayerBackgroundStyle.ambientBlur
            : PlayerBackgroundStyle.gradient;
        final p = _playerControlsPalette(
          basePalette,
          effectiveBackgroundStyle,
          controller.currentArtworkColors,
        );
        if (track == null) {
          return Scaffold(
            backgroundColor: p.canvas,
            appBar: AppBar(title: const Text('Now Playing')),
            body: Center(
              child: Text(
                'No track is currently playing.',
                style: TextStyle(color: p.textMuted, fontSize: 14),
              ),
            ),
          );
        }

        final isDragging = _dragOffsetY > 0.5;
        final tallCoverMaxHeight = (screenSize.width * (4 / 3)).clamp(
          360.0,
          screenSize.height * 0.70,
        );

        final scaffold = Scaffold(
          backgroundColor: p.canvas,
          extendBody: true,
          extendBodyBehindAppBar: true,
          body: Stack(
            fit: StackFit.expand,
            children: [
              AmbientArtworkBackdrop(
                colors: controller.currentArtworkColors,
                isPlaying: _routeSettled && controller.isPlaying,
                artworkPath: track.artworkPath,
                style: effectiveBackgroundStyle,
                tallCover: showFullBleedTall,
              ),
              if (hasFullBleedTall)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: Offstage(
                    offstage: _showLyrics,
                    child: FullBleedAnimatedCover(
                      artworkPath: track.artworkPath,
                      customCanvasPath: canvasPath!,
                      fallbackCanvasUrl:
                          controller.currentCustomCanvasFallbackUrl,
                      isPlaying: controller.isPlaying && !_showLyrics,
                      maxHeight: tallCoverMaxHeight,
                      deferVideo: false,
                      fadeStart: 0.48,
                      topFade: 0.0,
                      topScrimOpacity: 0.24,
                    ),
                  ),
                ),
              if (showFullBleedTall &&
                  effectiveBackgroundStyle == PlayerBackgroundStyle.ambientBlur)
                Positioned.fill(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          stops: const [0.0, 0.48, 0.68, 0.86, 1.0],
                          colors: [
                            Colors.transparent,
                            Colors.transparent,
                            Colors.black.withValues(alpha: 0.28),
                            Colors.black.withValues(alpha: 0.46),
                            Colors.black.withValues(alpha: 0.58),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                  child: Column(
                    children: [
                      if (!isImmersive || _showLyrics) ...[
                        GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onVerticalDragStart: _showLyrics
                              ? _handleVerticalDragStart
                              : null,
                          onVerticalDragUpdate: _showLyrics
                              ? _handleVerticalDragUpdate
                              : null,
                          onVerticalDragEnd: _showLyrics
                              ? _handleVerticalDragEnd
                              : null,
                          child: _buildHeader(
                            context,
                            p,
                            track,
                            controller,
                            fullBleedTall: showFullBleedTall,
                          ),
                        ),
                        const SizedBox(height: 10),
                      ] else
                        const SizedBox(height: 6),
                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            if (isWideScreen) {
                              return _buildWideLayout(
                                context,
                                p,
                                track,
                                controller,
                                constraints,
                              );
                            }
                            return IndexedStack(
                              index: _showLyrics ? 1 : 0,
                              children: [
                                _buildArtworkOrCanvasLayout(
                                  context,
                                  p,
                                  track,
                                  controller,
                                  immersive: isImmersive,
                                  fullBleedTall: hasFullBleedTall,
                                ),
                                if (_showLyrics)
                                  _buildLyricsLayout(
                                    context,
                                    p,
                                    track,
                                    controller,
                                  )
                                else
                                  const SizedBox.shrink(),
                              ],
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
        // Keep ClipRRect permanently in the tree so starting/ending a vertical
        // drag never remounts the Scaffold or restarts the animated cover.
        final playerSurface = ClipRRect(
          borderRadius: isDragging
              ? const BorderRadius.vertical(top: Radius.circular(22))
              : BorderRadius.zero,
          clipBehavior: isDragging ? Clip.antiAlias : Clip.none,
          child: scaffold,
        );

        return PopScope<Object?>(
          canPop: !_showLyrics,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && _showLyrics) setState(() => _showLyrics = false);
          },
          child: AnnotatedRegion<SystemUiOverlayStyle>(
            value: const SystemUiOverlayStyle(
              statusBarColor: Colors.transparent,
              statusBarIconBrightness: Brightness.light,
              systemNavigationBarColor: Colors.transparent,
              systemNavigationBarDividerColor: Colors.transparent,
              systemNavigationBarIconBrightness: Brightness.light,
              systemNavigationBarContrastEnforced: false,
            ),
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onVerticalDragStart: _showLyrics
                  ? null
                  : _handleVerticalDragStart,
              onVerticalDragUpdate: _showLyrics
                  ? null
                  : _handleVerticalDragUpdate,
              onVerticalDragEnd: _showLyrics ? null : _handleVerticalDragEnd,
              child: Transform.translate(
                offset: Offset(0, _dragOffsetY),
                child: playerSurface,
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader(
    BuildContext context,
    KazuPalette p,
    AudioTrack track,
    MusicController controller, {
    bool fullBleedTall = false,
  }) {
    const tallShadows = [
      Shadow(color: Color(0xA6000000), blurRadius: 8, offset: Offset(0, 1)),
    ];
    final playbackSource = controller.playbackSource;
    final matchingAlbum = (!_showLyrics && playbackSource == null)
        ? controller.albums
              .where((a) => a.name == track.album && a.artist == track.artist)
              .firstOrNull
        : null;
    final headerTag = _showLyrics
        ? 'LYRICS'
        : (playbackSource?.label ??
              ((matchingAlbum?.isSingle ?? false)
                  ? 'PLAYING FROM SINGLE'
                  : 'PLAYING FROM ALBUM'));
    final headerTitle = _showLyrics
        ? track.title
        : (playbackSource?.title?.trim().isNotEmpty == true
              ? playbackSource!.title!
              : track.album);

    return Row(
      children: [
        IconButton(
          onPressed: () => Navigator.pop(context),
          icon: Icon(
            Icons.keyboard_arrow_down_rounded,
            size: 26,
            color: fullBleedTall ? Colors.white : p.iconActive,
            shadows: fullBleedTall ? tallShadows : null,
          ),
          tooltip: 'Close player',
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  headerTag,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.9,
                    color: fullBleedTall
                        ? Colors.white.withValues(alpha: 0.86)
                        : p.textMuted,
                    shadows: fullBleedTall ? tallShadows : null,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  headerTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: fullBleedTall ? Colors.white : p.textPrimary,
                    shadows: fullBleedTall ? tallShadows : null,
                  ),
                ),
              ],
            ),
          ),
        ),
        IconButton(
          onPressed: () =>
              showTrackActionsSheet(context, track, showSleepTimer: true),
          icon: Icon(
            Icons.more_horiz_rounded,
            size: 22,
            color: fullBleedTall ? Colors.white : p.iconActive,
            shadows: fullBleedTall ? tallShadows : null,
          ),
          tooltip: 'Track options',
        ),
      ],
    );
  }

  Widget _buildUtilityBar(
    BuildContext context,
    KazuPalette p,
    MusicController controller,
  ) {
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _UtilityButton(
            palette: p,
            icon: Icons.lyrics_outlined,
            label: 'Lyrics',
            active: _showLyrics,
            onTap: () => setState(() => _showLyrics = !_showLyrics),
          ),
          _UtilityButton(
            palette: p,
            icon: Icons.queue_music_rounded,
            label: 'Queue',
            onTap: () => showQueueSheet(context),
          ),
        ],
      ),
    );
  }

  Widget _buildArtworkOrCanvasLayout(
    BuildContext context,
    KazuPalette p,
    AudioTrack track,
    MusicController controller, {
    bool immersive = false,
    bool fullBleedTall = false,
  }) {
    final isFav = controller.isFavorite(track.id);

    return Column(
      children: [
        if (fullBleedTall)
          const Expanded(child: SizedBox.shrink())
        else ...[
          const Spacer(flex: 1),
          LayoutBuilder(
            builder: (context, constraints) {
              final maxByWidth =
                  constraints.maxWidth * (immersive ? 1.0 : 0.98);
              final maxByHeight =
                  (MediaQuery.sizeOf(context).height * (immersive ? 0.54 : 0.46))
                      .clamp(220.0, immersive ? 460.0 : 420.0);
              final artSize =
                  (maxByWidth < maxByHeight ? maxByWidth : maxByHeight).clamp(
                    220.0,
                    immersive ? 460.0 : 420.0,
                  );
              if (controller.animatedCanvasEnabled && !immersive) {
                return AnimatedAlbumCanvas(
                  artworkPath: track.artworkPath,
                  customCanvasPath: controller.currentCustomCanvasPath,
                  fallbackCanvasUrl: controller.currentCustomCanvasFallbackUrl,
                  isPlaying: controller.isPlaying && !_showLyrics,
                  size: artSize,
                  deferVideo: false,
                );
              }
              return ArtworkBox(
                artworkPath: track.artworkPath,
                size: artSize,
                radius: immersive ? 14 : KazuPalette.radiusCard,
                iconSize: 56,
              );
            },
          ),
          const Spacer(flex: 1),
        ],
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  InkWell(
                    onTap: () => _openAlbum(context, controller, track),
                    borderRadius: BorderRadius.circular(
                      KazuPalette.radiusCompact,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Text(
                        track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          color: fullBleedTall ? Colors.white : p.textPrimary,
                          shadows: fullBleedTall
                              ? const [
                                  Shadow(
                                    color: Color(0x99000000),
                                    blurRadius: 10,
                                    offset: Offset(0, 1),
                                  ),
                                ]
                              : null,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 2),
                  InkWell(
                    onTap: () => _openArtist(context, controller, track),
                    borderRadius: BorderRadius.circular(
                      KazuPalette.radiusCompact,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Text(
                        track.nowPlayingArtistCredit,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w400,
                          color: fullBleedTall
                              ? Colors.white.withValues(alpha: 0.88)
                              : p.textBody,
                          shadows: fullBleedTall
                              ? const [
                                  Shadow(
                                    color: Color(0x88000000),
                                    blurRadius: 8,
                                    offset: Offset(0, 1),
                                  ),
                                ]
                              : null,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (!immersive)
              IconButton(
                onPressed: () => pickPlaylistForTrack(context, track),
                icon: Icon(Icons.playlist_add_rounded, color: p.iconIdle),
                tooltip: 'Add to playlist',
              ),
            IconButton(
              onPressed: () async {
                await controller.toggleFavorite(track.id);
                if (context.mounted) {
                  showCleanToast(
                    context,
                    isFav ? 'Removed from favorites' : 'Added to favorites',
                  );
                }
              },
              icon: Icon(
                isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                color: isFav ? p.textPrimary : p.iconIdle,
              ),
              tooltip: 'Favorite',
            ),
            if (immersive)
              IconButton(
                onPressed: () => showTrackActionsSheet(
                  context,
                  track,
                  showSleepTimer: true,
                ),
                icon: Icon(Icons.more_horiz_rounded, color: p.iconIdle),
                tooltip: 'Track options',
              ),
          ],
        ),
        const SizedBox(height: 14),
        _buildSeekBar(p, controller, track),
        const SizedBox(height: 14),
        _buildTransportRow(p, controller, compact: false),
        const SizedBox(height: 14),
        _buildUtilityBar(context, p, controller),
      ],
    );
  }

  Widget _buildWideLayout(
    BuildContext context,
    KazuPalette p,
    AudioTrack track,
    MusicController controller,
    BoxConstraints constraints,
  ) {
    final isFav = controller.isFavorite(track.id);
    final compactHeight = constraints.maxHeight < 420;

    Widget buildArtwork(double artSize) {
      if (controller.animatedCanvasEnabled) {
        return AnimatedAlbumCanvas(
          artworkPath: track.artworkPath,
          customCanvasPath: controller.currentCustomCanvasPath,
          fallbackCanvasUrl: controller.currentCustomCanvasFallbackUrl,
          isPlaying: controller.isPlaying,
          size: artSize,
          deferVideo: false,
        );
      }
      return ArtworkBox(
        artworkPath: track.artworkPath,
        size: artSize,
        radius: KazuPalette.radiusCard,
        iconSize: (artSize * 0.2).clamp(28.0, 56.0),
      );
    }

    final titleRow = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InkWell(
                onTap: () => _openAlbum(context, controller, track),
                borderRadius: BorderRadius.circular(KazuPalette.radiusCompact),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(
                    track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: compactHeight ? 18 : 22,
                      fontWeight: FontWeight.w700,
                      color: p.textPrimary,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 2),
              InkWell(
                onTap: () => _openArtist(context, controller, track),
                borderRadius: BorderRadius.circular(KazuPalette.radiusCompact),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(
                    track.nowPlayingArtistCredit,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w400,
                      color: p.textBody,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        IconButton(
          onPressed: () => pickPlaylistForTrack(context, track),
          icon: Icon(Icons.playlist_add_rounded, color: p.iconIdle),
          tooltip: 'Add to playlist',
        ),
        IconButton(
          onPressed: () async {
            await controller.toggleFavorite(track.id);
            if (context.mounted) {
              showCleanToast(
                context,
                isFav ? 'Removed from favorites' : 'Added to favorites',
              );
            }
          },
          icon: Icon(
            isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
            color: isFav ? p.textPrimary : p.iconIdle,
          ),
          tooltip: 'Favorite',
        ),
      ],
    );

    if (_showLyrics) {
      final compactArtSize = (constraints.maxHeight * 0.34).clamp(110.0, 220.0);
      return Row(
        children: [
          Expanded(
            flex: 4,
            child: Center(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!compactHeight) ...[
                      buildArtwork(compactArtSize),
                      const SizedBox(height: 16),
                    ],
                    titleRow,
                    const SizedBox(height: 10),
                    _buildSeekBar(p, controller, track),
                    const SizedBox(height: 10),
                    _buildTransportRow(p, controller, compact: true),
                    const SizedBox(height: 10),
                    _buildUtilityBar(context, p, controller),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 24),
          Expanded(
            flex: 6,
            child: SyncedLyricsView(
              toolbarIconColor: p.iconIdle,
              loadState: controller.lyricsState,
              document: controller.currentLyrics,
              isPlaying: controller.isPlaying,
              positionProvider: () => controller.lyricsPosition,
              errorMessage: controller.lyricsError,
              onSeek: controller.seekTo,
              onAdjustTiming: () => showLyricsTimingSheet(context),
              onEditLyrics: () => showEditLyricsSheet(context),
              onFetchOnline: controller.fetchLyricsOnline,
              onImportFile: () async {
                final ok = await controller.importLyricsForCurrentTrack();
                if (context.mounted && ok) {
                  showCleanToast(context, 'Imported synced lyrics');
                }
              },
            ),
          ),
        ],
      );
    }

    final maxArtW = constraints.maxWidth * 0.44;
    final maxArtH = constraints.maxHeight * 0.90;
    final artSize = (maxArtW < maxArtH ? maxArtW : maxArtH).clamp(150.0, 420.0);

    return Row(
      children: [
        Expanded(flex: 5, child: Center(child: buildArtwork(artSize))),
        const SizedBox(width: 28),
        Expanded(
          flex: 6,
          child: Center(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  titleRow,
                  SizedBox(height: compactHeight ? 10 : 16),
                  _buildSeekBar(p, controller, track),
                  SizedBox(height: compactHeight ? 10 : 16),
                  _buildTransportRow(p, controller, compact: compactHeight),
                  SizedBox(height: compactHeight ? 8 : 16),
                  _buildUtilityBar(context, p, controller),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildLyricsLayout(
    BuildContext context,
    KazuPalette p,
    AudioTrack track,
    MusicController controller,
  ) {
    return Column(
      children: [
        Expanded(
          child: SyncedLyricsView(
            toolbarIconColor: p.iconIdle,
            loadState: controller.lyricsState,
            document: controller.currentLyrics,
            isPlaying: controller.isPlaying,
            positionProvider: () => controller.lyricsPosition,
            errorMessage: controller.lyricsError,
            onSeek: controller.seekTo,
            onAdjustTiming: () => showLyricsTimingSheet(context),
            onEditLyrics: () => showEditLyricsSheet(context),
            onFetchOnline: controller.fetchLyricsOnline,
            onImportFile: () async {
              final ok = await controller.importLyricsForCurrentTrack();
              if (context.mounted && ok) {
                showCleanToast(context, 'Imported synced lyrics');
              }
            },
          ),
        ),
        const SizedBox(height: 8),
        _buildSeekBar(p, controller, track),
        const SizedBox(height: 8),
        _buildTransportRow(p, controller, compact: true),
        const SizedBox(height: 10),
        _buildUtilityBar(context, p, controller),
      ],
    );
  }

  void _openAlbum(
    BuildContext context,
    MusicController controller,
    AudioTrack track,
  ) {
    final album =
        controller.albums
            .where((a) => a.tracks.any((t) => t.id == track.id))
            .firstOrNull ??
        AlbumGroup(
          name: track.album,
          artist: track.artist,
          tracks: [track],
          artworkPath: track.artworkPath,
        );
    Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => AlbumDetailScreen(album: album)),
    );
  }

  Future<void> _openArtist(
    BuildContext context,
    MusicController controller,
    AudioTrack track,
  ) => openTrackArtist(context, track);

  Widget _buildSeekBar(
    KazuPalette p,
    MusicController controller,
    AudioTrack track,
  ) {
    final seekBar = RepaintBoundary(
      child: ValueListenableBuilder<Duration>(
        valueListenable: controller.positionNotifier,
        builder: (context, pos, _) {
          final durMs = controller.durationNotifier.value.inMilliseconds;
          final totalMs = durMs > 0
              ? durMs.toDouble()
              : (track.durationMs > 0 ? track.durationMs.toDouble() : 1.0);
          final currentMs = (_dragValueMs ?? pos.inMilliseconds.toDouble())
              .clamp(0.0, totalMs);

          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Slider(
                inactiveColor:
                    controller.playerBackgroundStyle ==
                        PlayerBackgroundStyle.solid
                    ? null
                    : p.iconIdle.withValues(alpha: 0.80),
                min: 0,
                max: totalMs,
                value: currentMs,
                onChanged: (val) => setState(() => _dragValueMs = val),
                onChangeEnd: (val) {
                  controller.seekTo(Duration(milliseconds: val.round()));
                  setState(() => _dragValueMs = null);
                },
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      _formatDuration(
                        Duration(milliseconds: currentMs.round()),
                      ),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: p.textMuted,
                      ),
                    ),
                    Text(
                      _formatDuration(Duration(milliseconds: totalMs.round())),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: p.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
    if (_showLyrics || !controller.showPlayerAudioSpecs) return seekBar;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        seekBar,
        const SizedBox(height: 4),
        Text(
          track.formattedSpecLine,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: p.textMuted,
          ),
        ),
      ],
    );
  }

  Widget _buildTransportRow(
    KazuPalette p,
    MusicController controller, {
    required bool compact,
  }) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        IconButton(
          onPressed: controller.toggleShuffle,
          icon: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.shuffle_rounded,
                size: compact ? 20 : 22,
                color: controller.shuffleEnabled ? p.textPrimary : p.iconIdle,
              ),
              const SizedBox(height: 3),
              Container(
                width: 4,
                height: 4,
                decoration: BoxDecoration(
                  color: controller.shuffleEnabled
                      ? p.textPrimary
                      : Colors.transparent,
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ),
          tooltip: 'Shuffle',
        ),
        IconButton(
          onPressed: controller.skipPrevious,
          icon: Icon(
            Icons.skip_previous_rounded,
            size: compact ? 30 : 34,
            color: p.textPrimary,
          ),
          tooltip: 'Previous',
        ),
        InkWell(
          onTap: controller.togglePlayPause,
          borderRadius: BorderRadius.circular(KazuPalette.radiusControl),
          child: Container(
            width: compact ? 56 : 64,
            height: compact ? 44 : 52,
            decoration: BoxDecoration(
              color: p.brandAccent,
              borderRadius: BorderRadius.circular(KazuPalette.radiusControl),
            ),
            child: controller.isPlaybackLoading
                ? Center(
                    child: BusyIndicator(
                      label: 'Loading audio',
                      color: p.onAccent,
                    ),
                  )
                : Icon(
                    controller.isPlaying
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    color: p.onAccent,
                    size: compact ? 26 : 30,
                  ),
          ),
        ),
        IconButton(
          onPressed: controller.skipNext,
          icon: Icon(
            Icons.skip_next_rounded,
            size: compact ? 30 : 34,
            color: p.textPrimary,
          ),
          tooltip: 'Next',
        ),
        IconButton(
          onPressed: controller.cycleRepeatMode,
          icon: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                controller.repeatMode == AudioServiceRepeatMode.one
                    ? Icons.repeat_one_rounded
                    : Icons.repeat_rounded,
                size: compact ? 20 : 22,
                color: controller.repeatMode != AudioServiceRepeatMode.none
                    ? p.textPrimary
                    : p.iconIdle,
              ),
              const SizedBox(height: 3),
              Container(
                width: 4,
                height: 4,
                decoration: BoxDecoration(
                  color: controller.repeatMode != AudioServiceRepeatMode.none
                      ? p.textPrimary
                      : Colors.transparent,
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ),
          tooltip: 'Repeat mode',
        ),
      ],
    );
  }
}

class _UtilityButton extends StatelessWidget {
  const _UtilityButton({
    required this.palette,
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  });

  final KazuPalette palette;
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(KazuPalette.radiusControl),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, color: active ? p.textPrimary : p.iconIdle),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                color: active ? p.textPrimary : p.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
