import 'dart:async';
import 'dart:math' as math;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/audio_track.dart';
import '../services/artwork_palette_service.dart';
import '../state/music_controller.dart';
import '../theme/app_tokens.dart';
import '../widgets/animated_artwork_canvas.dart';
import '../widgets/artwork_box.dart';
import '../widgets/clean_toast.dart';
import '../widgets/edit_lyrics_sheet.dart';
import '../widgets/lyrics_timing_sheet.dart';
import '../widgets/playback_buttons.dart';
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
    AnimatedCanvasCache.setNowPlayingOpen(true);
    context.read<MusicController>()
      ..loadDeferredTrack()
      ..prepareStreamBlend();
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
    AnimatedCanvasCache.setNowPlayingOpen(false);
    AnimatedCanvasCache.releasePrewarm();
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
    if (style == PlayerBackgroundStyle.solid || coverColors.isEmpty) {
      return base;
    }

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
        final p = _playerControlsPalette(
          basePalette,
          controller.playerBackgroundStyle,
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
        final isFullArt =
            controller.nowPlayingLayout == NowPlayingLayout.immersive;
        final scaffold = isFullArt
            ? _buildFullArtScaffold(context, p, track, controller)
            : Scaffold(
                backgroundColor: p.canvas,
                extendBody: true,
                extendBodyBehindAppBar: true,
                body: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (controller.playerBackgroundStyle !=
                        PlayerBackgroundStyle.solid)
                      AmbientArtworkBackdrop(
                        colors: controller.currentArtworkColors,
                        isPlaying: _routeSettled && controller.isPlaying,
                        artworkPath: track.artworkPath,
                        style: controller.playerBackgroundStyle,
                      ),
                    SafeArea(
                      child: Builder(
                        builder: (context) {
                          final size = MediaQuery.sizeOf(context);
                          final compactLandscapeLyrics =
                              _showLyrics &&
                              size.width > size.height &&
                              size.height < 460;
                          return Padding(
                            padding: compactLandscapeLyrics
                                ? const EdgeInsets.fromLTRB(16, 2, 16, 6)
                                : const EdgeInsets.fromLTRB(20, 8, 20, 16),
                            child: Column(
                              children: [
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
                                    compact: compactLandscapeLyrics,
                                  ),
                                ),
                                SizedBox(
                                  height: compactLandscapeLyrics ? 2 : 10,
                                ),
                                Expanded(
                                  child: LayoutBuilder(
                                    builder: (context, constraints) {
                                      final isWide =
                                          (size.width > size.height &&
                                              size.width >= 560) ||
                                          size.width >= 780;
                                      if (isWide) {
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
                                          ),
                                          _buildLyricsLayout(
                                            context,
                                            p,
                                            track,
                                            controller,
                                          ),
                                        ],
                                      );
                                    },
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              );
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

  Widget _addToPlaylist(
    BuildContext context,
    AudioTrack track,
    KazuPalette p,
  ) => IconButton(
    onPressed: () => pickPlaylistForTrack(context, track),
    icon: Icon(Icons.playlist_add_rounded, color: p.iconIdle),
    tooltip: 'Add to playlist',
  );
  Widget _trackOptions(BuildContext context, AudioTrack track, KazuPalette p) =>
      IconButton(
        onPressed: () =>
            showTrackActionsSheet(context, track, showSleepTimer: true),
        icon: Icon(Icons.more_horiz_rounded, size: 22, color: p.iconActive),
        tooltip: 'Track options',
      );

  Widget _buildHeader(
    BuildContext context,
    KazuPalette p,
    AudioTrack track,
    MusicController controller, {
    bool compact = false,
  }) {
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
          visualDensity: compact ? VisualDensity.compact : null,
          padding: compact ? EdgeInsets.zero : null,
          constraints: compact
              ? const BoxConstraints(minWidth: 36, minHeight: 34)
              : null,
          icon: Icon(
            Icons.keyboard_arrow_down_rounded,
            size: compact ? 24 : 26,
            color: p.iconActive,
          ),
          tooltip: 'Close player',
        ),
        Expanded(
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: compact ? 2 : 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  headerTag,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.9,
                    color: p.textMuted,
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
                    color: p.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ),
        IconButton(
          onPressed: () =>
              showTrackActionsSheet(context, track, showSleepTimer: true),
          visualDensity: compact ? VisualDensity.compact : null,
          padding: compact ? EdgeInsets.zero : null,
          constraints: compact
              ? const BoxConstraints(minWidth: 36, minHeight: 34)
              : null,
          icon: Icon(Icons.more_horiz_rounded, size: 22, color: p.iconActive),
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
          Flexible(
            child: _UtilityButton(
              palette: p,
              icon: Icons.lyrics_outlined,
              label: 'Lyrics',
              active: _showLyrics,
              onTap: () => setState(() => _showLyrics = !_showLyrics),
            ),
          ),
          Flexible(
            child: _UtilityButton(
              palette: p,
              icon: Icons.queue_music_rounded,
              label: 'Queue',
              onTap: () => showQueueSheet(context),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildArtworkOrCanvasLayout(
    BuildContext context,
    KazuPalette p,
    AudioTrack track,
    MusicController controller,
  ) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final textScaler = MediaQuery.textScalerOf(context);
        final compact =
            constraints.maxHeight < 580 || constraints.maxWidth < 340;
        final extraFontH = math.max(0.0, textScaler.scale(16) - 16.0) * 3.5;
        final reservedControlsH = (compact ? 248.0 : 292.0) + extraFontH;
        final maxByWidth = constraints.maxWidth * 0.98;
        final maxByHeight = math.min(
          constraints.maxHeight * 0.56,
          math.max(96.0, constraints.maxHeight - reservedControlsH - 16.0),
        );
        final artSize = math
            .min(400.0, math.min(maxByWidth, maxByHeight))
            .clamp(48.0, 400.0)
            .toDouble();

        return Column(
          children: [
            const Spacer(flex: 1),
            if (controller.animatedCanvasEnabled)
              AnimatedAlbumCanvas(
                tall: false,
                artworkPath: track.artworkPath,
                customCanvasPath: controller.currentCustomCanvasPath,
                fallbackCanvasUrl: controller.currentCustomCanvasFallbackUrl,
                isPlaying: !_showLyrics && controller.isPlaying,
                size: artSize,
                keepWarmOnDispose: true,
                prewarmNextPath: !_showLyrics
                    ? controller.nextTrackCanvasPath
                    : null,
              )
            else
              ArtworkBox(
                artworkPath: track.artworkPath,
                size: artSize,
                radius: KazuPalette.radiusCard,
                iconSize: (artSize * 0.2).clamp(28.0, 56.0),
              ),
            const Spacer(flex: 2),
            ..._playbackControls(
              context,
              p,
              track,
              controller,
              compact: compact,
            ),
          ],
        );
      },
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
          tall: false,
          artworkPath: track.artworkPath,
          customCanvasPath: controller.currentCustomCanvasPath,
          fallbackCanvasUrl: controller.currentCustomCanvasFallbackUrl,
          isPlaying: controller.isPlaying,
          size: artSize,
          keepWarmOnDispose: true,
          prewarmNextPath: controller.nextTrackCanvasPath,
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
        _addToPlaylist(context, track, p),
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
                      const SizedBox(height: 14),
                    ],
                    titleRow,
                    SizedBox(height: compactHeight ? 6 : 10),
                    _buildSeekBar(p, controller, track),
                    SizedBox(height: compactHeight ? 6 : 10),
                    _buildTransportRow(p, controller, compact: true),
                    SizedBox(height: compactHeight ? 6 : 10),
                    _buildUtilityBar(context, p, controller),
                  ],
                ),
              ),
            ),
          ),
          SizedBox(width: compactHeight ? 16 : 24),
          Expanded(
            flex: 6,
            child: _buildSyncedLyricsWidget(context, p, controller),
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

  Widget _buildSyncedLyricsWidget(
    BuildContext context,
    KazuPalette p,
    MusicController controller,
  ) {
    return SyncedLyricsView(
      key: ValueKey((
        controller.options.number('align'),
        controller.options.number('font'),
      )),
      centered: controller.options.number('align') == 2,
      forceLeft: controller.options.number('align') == 1,
      tapToSeek: controller.options.flag('tap'),
      fontSize: controller.options.number('font').toDouble(),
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
        Expanded(child: _buildSyncedLyricsWidget(context, p, controller)),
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
                    Expanded(
                      child: (!_showLyrics && controller.showPlayerAudioSpecs)
                          ? Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              child: Text(
                                track.formattedSpecLine,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w500,
                                  color: p.textMuted,
                                ),
                              ),
                            )
                          : const SizedBox.shrink(),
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
    return seekBar;
  }

  Widget _buildTransportRow(
    KazuPalette p,
    MusicController controller, {
    required bool compact,
  }) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        ShuffleButton(
          borderless: true,
          active: controller.shuffleEnabled,
          onPressed: controller.toggleShuffle,

          palette: p,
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
        CircularPlayPauseButton(
          isPlaying: controller.isPlaying,
          isLoading: controller.isPlaybackLoading,
          onPressed: controller.togglePlayPause,
          size: compact ? 54 : 64,
          iconSize: compact ? 28 : 34,
          palette: p,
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

  static Widget _motionTransition(Widget child, Animation<double> opacity) =>
      child is AnimatedEdgeBlendPalette
      ? FadeTransition(opacity: opacity, child: child)
      : child;

  EdgeBlendPalette _immersiveBlendPalette(MusicController controller) {
    final extracted = controller.currentEdgeBlendPalette;
    if (extracted != null && controller.currentMotionColorsReady)
      return extracted;
    final raw =
        controller.currentArtworkEdgeColor ??
        controller.currentTallCanvasBgColor ??
        (controller.currentArtworkColors.isNotEmpty
            ? controller.currentArtworkColors.first
            : ArtworkPaletteService.defaultPalette.last);
    return EdgeBlendPalette.fromSingleColor(raw);
  }

  /// Always keeps buttons, icons, and text crisp white in Full Art mode.
  KazuPalette _fullArtControlsPalette(KazuPalette base, Color bgColor) {
    return KazuPalette(
      isDark: true,
      canvas: bgColor,
      surface: base.surface,
      subtle: Colors.white.withValues(alpha: 0.10),
      border: Colors.white.withValues(alpha: 0.16),
      inputBorder: Colors.white.withValues(alpha: 0.24),
      textPrimary: const Color(0xFFFFFFFF),
      textBody: Colors.white.withValues(alpha: 0.82),
      textMuted: Colors.white.withValues(alpha: 0.68),
      iconIdle: Colors.white.withValues(alpha: 0.62),
      iconActive: const Color(0xFFFFFFFF),
      toastBg: base.toastBg,
      toastText: base.toastText,
      brandAccent: const Color(0xFFFFFFFF),
      brandAccentPressed: const Color(0xFFE4E4E7),
      onAccent: const Color(0xFF000000),
    );
  }

  Widget _buildFullArtScaffold(
    BuildContext context,
    KazuPalette p,
    AudioTrack track,
    MusicController controller,
  ) {
    final basePalette = context.palette;
    final size = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final isWide =
        (size.width > size.height && size.width >= 560) || size.width >= 780;
    final tallPath = controller.animatedCanvasEnabled
        ? controller.currentTallCanvasPath
        : null;
    final blendPalette = _immersiveBlendPalette(controller);
    final animatedControlsPalette = _fullArtControlsPalette(
      p,
      blendPalette.midColor,
    );
    final gradientControlsPalette = _playerControlsPalette(
      basePalette,
      PlayerBackgroundStyle.gradient,
      controller.currentArtworkColors,
    );

    return Scaffold(
      backgroundColor: basePalette.canvas,
      extendBody: true,
      extendBodyBehindAppBar: true,
      body: IndexedStack(
        index: _showLyrics ? 1 : 0,
        children: [
          FullBleedAnimatedCanvas(
            artworkPath: track.artworkPath,
            customCanvasPath: tallPath,
            fallbackCanvasUrl: controller.currentTallCanvasFallbackUrl,
            isPlaying: !_showLyrics && controller.isPlaying,
            keepWarmOnDispose: true,
            prewarmNextPath: !_showLyrics
                ? controller.nextTrackTallCanvasPath
                : null,
            alignment: isWide ? Alignment.center : Alignment.topCenter,
            builder: (motion) {
              // The blend can finish independently while the video is visible.
              final hasLiveMotion = motion != null;
              Widget reveal(Widget child) => AnimatedSwitcher(
                key: ValueKey(track.id),
                duration: const Duration(milliseconds: 240),
                transitionBuilder: _motionTransition,
                switchInCurve: Curves.easeOut,
                layoutBuilder: (current, previous) => Stack(
                  fit: StackFit.expand,
                  children: [
                    if (hasLiveMotion)
                      for (final old in previous) IgnorePointer(child: old),
                    ?current,
                  ],
                ),
                child: child,
              );
              final fp = hasLiveMotion
                  ? animatedControlsPalette
                  : gradientControlsPalette;

              if (!hasLiveMotion) {
                return reveal(
                  Stack(
                    fit: StackFit.expand,
                    children: [
                      ColoredBox(color: basePalette.canvas),
                      AmbientArtworkBackdrop(
                        colors: controller.currentArtworkColors,
                        isPlaying: false,
                        artworkPath: track.artworkPath,
                        style: PlayerBackgroundStyle.gradient,
                      ),
                      isWide
                          ? _buildFullArtWideView(
                              context,
                              fp,
                              track,
                              controller,
                              null,
                              padding,
                            )
                          : _buildFullArtPortraitView(
                              context,
                              fp,
                              track,
                              controller,
                              blendPalette,
                              null,
                              size,
                              padding,
                            ),
                    ],
                  ),
                );
              }

              final heroHeight = _fullArtHeroHeight(size);

              return reveal(
                AnimatedEdgeBlendPalette(
                  key: ValueKey(tallPath),
                  palette: blendPalette,
                  builder: (context, animatedPalette) {
                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        FullArtMultiColorBackdrop(
                          palette: animatedPalette,
                          heroHeight: isWide ? 0 : heroHeight,
                        ),
                        isWide
                            ? _buildFullArtWideView(
                                context,
                                fp,
                                track,
                                controller,
                                motion,
                                padding,
                              )
                            : _buildFullArtPortraitView(
                                context,
                                fp,
                                track,
                                controller,
                                animatedPalette,
                                motion,
                                size,
                                padding,
                              ),
                      ],
                    );
                  },
                ),
              );
            },
          ),
          _buildFullArtLyricsView(context, p, track, controller, padding),
        ],
      ),
    );
  }

  double _fullArtHeroHeight(Size size) {
    final maxHero = math.max(160.0, size.height * 0.72);
    final minHero = math.min(280.0, maxHero);
    return (size.width * 4 / 3).clamp(minHero, maxHero);
  }

  Widget _buildFullArtPortraitView(
    BuildContext context,
    KazuPalette fp,
    AudioTrack track,
    MusicController controller,
    EdgeBlendPalette blendPalette,
    Widget? motion,
    Size size,
    EdgeInsets padding,
  ) {
    // Match Apple Music's exact native 3:4 tall aspect ratio (width * 4 / 3)
    // so the animated artwork is NEVER zoomed in or cropped on the sides.
    final textScaler = MediaQuery.textScalerOf(context);
    final compact = size.height < 680 || size.width < 340;
    final extraFontH = math.max(0.0, textScaler.scale(16) - 16.0) * 4.2;
    final minControlsH = (compact ? 242.0 : 254.0) + extraFontH;
    final heroHeight = _fullArtHeroHeight(size);
    final bottomInset = padding.bottom + (compact ? 10.0 : 14.0);
    final maxControlsTop = math.max(
      padding.top + 8.0,
      size.height - bottomInset - minControlsH,
    );
    final minControlsTop = math.min(size.height * 0.52, maxControlsTop);
    final controlsTop = (heroHeight - 28).clamp(minControlsTop, maxControlsTop);
    final availableControlsH = math.max(
      0.0,
      size.height - bottomInset - controlsTop,
    );
    final controlsHeight = math.min(
      380.0,
      math.max(minControlsH, availableControlsH),
    );

    if (motion != null) {
      return Stack(
        fit: StackFit.expand,
        children: [
          // Official Apple Music tall 3:4 animated artwork with horizontal
          // left/center/right color matching seamlessly dissolving into the
          // multi-stop lower backdrop while keeping ~80% of the cover clear.
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: heroHeight,
            child: Stack(
              fit: StackFit.expand,
              children: [
                RepaintBoundary(child: SizedBox.expand(child: motion)),
                MultiColorArtworkBlendOverlay(palette: blendPalette),
              ],
            ),
          ),
          // Apple Music-proportioned controls (Title + Seek grouped near the
          // softened lower edge, Transport elevated cleanly with open space
          // below where the removed volume bar would sit, Lyrics & Queue at
          // bottom; zero top text/buttons/line).
          Positioned(
            top: controlsTop,
            left: compact ? 16 : 20,
            right: compact ? 16 : 20,
            bottom: bottomInset,
            child: _buildFullArtControls(
              context,
              fp,
              track,
              controller,
              compact: compact,
              expandVertical: true,
            ),
          ),
        ],
      );
    }

    // No animated artwork (or still downloading/loading) -> clean square cover
    // on the Color Gradient background, zero top text/buttons/line, and the
    // exact same control positioning.
    final horizontalPad = compact ? 16.0 : 20.0;
    final topInset = padding.top + (compact ? 10.0 : 16.0);
    final effectiveControlsH = math.min(
      controlsHeight,
      math.max(0.0, size.height - topInset - bottomInset - 96.0),
    );
    final availForArt = math.max(
      48.0,
      size.height - topInset - bottomInset - effectiveControlsH - 20.0,
    );
    final maxSquare = math.min(
      360.0,
      math.min(size.height * 0.42, availForArt),
    );
    final artSize = math.max(
      48.0,
      math.min(math.max(48.0, size.width - (horizontalPad * 2)), maxSquare),
    );

    return Padding(
      padding: EdgeInsets.fromLTRB(
        horizontalPad,
        topInset,
        horizontalPad,
        bottomInset,
      ),
      child: Column(
        children: [
          const Spacer(flex: 1),
          Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(KazuPalette.radiusCard),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.32),
                  blurRadius: 28,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            child: ArtworkBox(
              artworkPath: track.artworkPath,
              size: artSize,
              radius: KazuPalette.radiusCard,
              iconSize: (artSize * 0.2).clamp(28.0, 56.0),
            ),
          ),
          const Spacer(flex: 1),
          SizedBox(
            height: effectiveControlsH,
            child: _buildFullArtControls(
              context,
              fp,
              track,
              controller,
              compact: compact,
              expandVertical: true,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFullArtWideView(
    BuildContext context,
    KazuPalette fp,
    AudioTrack track,
    MusicController controller,
    Widget? motion,
    EdgeInsets padding,
  ) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        math.max(24.0, padding.left + 12.0),
        padding.top + 14,
        math.max(24.0, padding.right + 12.0),
        padding.bottom + 14,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxArtH = constraints.maxHeight * 0.88;
          final maxArtW = constraints.maxWidth * 0.42;
          final maxDim = math.max(80.0, math.min(maxArtW, maxArtH));
          final artSize = maxDim
              .clamp(math.min(160.0, maxDim), 380.0)
              .toDouble();
          return Row(
            children: [
              Expanded(
                flex: 5,
                child: Center(
                  child: motion != null
                      ? ClipRRect(
                          borderRadius: BorderRadius.circular(
                            KazuPalette.radiusCard,
                          ),
                          child: SizedBox(
                            width: artSize * 0.78,
                            height: artSize,
                            child: RepaintBoundary(
                              child: SizedBox.expand(child: motion),
                            ),
                          ),
                        )
                      : ArtworkBox(
                          artworkPath: track.artworkPath,
                          size: artSize,
                          radius: KazuPalette.radiusCard,
                          iconSize: 52,
                        ),
                ),
              ),
              const SizedBox(width: 28),
              Expanded(
                flex: 6,
                child: Center(
                  child: SingleChildScrollView(
                    child: _buildFullArtControls(
                      context,
                      fp,
                      track,
                      controller,
                      compact: constraints.maxHeight < 420,
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  List<Widget> _playbackControls(
    BuildContext context,
    KazuPalette p,
    AudioTrack track,
    MusicController controller, {
    bool compact = false,
    bool expandVertical = true,
    bool immersive = false,
  }) {
    final isFav = controller.isFavorite(track.id);
    return [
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
                        fontSize: compact ? 18 : 22,
                        fontWeight: FontWeight.w700,
                        color: p.textPrimary,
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
                        fontSize: compact ? 13 : 14,
                        fontWeight: FontWeight.w400,
                        color: p.textBody,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (!immersive) _addToPlaylist(context, track, p),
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
          if (immersive) _trackOptions(context, track, p),
        ],
      ),
      SizedBox(height: compact ? 10 : 16),
      _buildSeekBar(p, controller, track),
      if (expandVertical)
        const Spacer(flex: 3)
      else
        SizedBox(height: compact ? 10 : 14),
      _buildTransportRow(p, controller, compact: compact),
      if (expandVertical)
        const Spacer(flex: 4)
      else
        SizedBox(height: compact ? 8 : 14),
      _buildUtilityBar(context, p, controller),
    ];
  }

  Widget _buildFullArtControls(
    BuildContext context,
    KazuPalette fp,
    AudioTrack track,
    MusicController controller, {
    bool compact = false,
    bool expandVertical = false,
  }) {
    return SliderTheme(
      data: SliderTheme.of(context).copyWith(
        activeTrackColor: fp.textPrimary,
        inactiveTrackColor: fp.iconIdle.withValues(alpha: 0.45),
        thumbColor: fp.textPrimary,
        overlayColor: fp.textPrimary.withValues(alpha: 0.14),
      ),
      child: Column(
        mainAxisSize: expandVertical ? MainAxisSize.max : MainAxisSize.min,
        children: _playbackControls(
          context,
          fp,
          track,
          controller,
          compact: compact,
          expandVertical: expandVertical,
          immersive: true,
        ),
      ),
    );
  }

  Widget _buildFullArtLyricsView(
    BuildContext context,
    KazuPalette base,
    AudioTrack track,
    MusicController controller,
    EdgeInsets padding,
  ) {
    final basePalette = context.palette;
    final lp = _playerControlsPalette(
      basePalette,
      PlayerBackgroundStyle.gradient,
      controller.currentArtworkColors,
    );
    final size = MediaQuery.sizeOf(context);
    final isWide =
        (size.width > size.height && size.width >= 560) || size.width >= 780;
    final compactHeight = size.height < 440;

    final trackHeader = GestureDetector(
      behavior: HitTestBehavior.translucent,
      onVerticalDragStart: _handleVerticalDragStart,
      onVerticalDragUpdate: _handleVerticalDragUpdate,
      onVerticalDragEnd: _handleVerticalDragEnd,
      child: Row(
        children: [
          ArtworkBox(
            artworkPath: track.artworkPath,
            size: 42,
            radius: KazuPalette.radiusControl,
            iconSize: 20,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: lp.textPrimary,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  track.nowPlayingArtistCredit,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: lp.textBody),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: () =>
                showTrackActionsSheet(context, track, showSleepTimer: true),
            icon: Icon(Icons.more_horiz_rounded, size: 22, color: lp.iconActive),
            tooltip: 'Track options',
          ),
        ],
      ),
    );

    final lyricsWidget = _buildSyncedLyricsWidget(context, lp, controller);

    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(color: basePalette.canvas),
        AmbientArtworkBackdrop(
          colors: controller.currentArtworkColors,
          isPlaying: false,
          artworkPath: track.artworkPath,
          style: PlayerBackgroundStyle.gradient,
        ),
        if (isWide)
          Padding(
            padding: EdgeInsets.fromLTRB(
              math.max(20.0, padding.left + 12.0),
              padding.top + (compactHeight ? 6.0 : 14.0),
              math.max(20.0, padding.right + 12.0),
              padding.bottom + (compactHeight ? 6.0 : 14.0),
            ),
            child: Row(
              children: [
                Expanded(
                  flex: 4,
                  child: Center(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (!compactHeight) ...[
                            ArtworkBox(
                              artworkPath: track.artworkPath,
                              size: (size.height * 0.28).clamp(110.0, 200.0),
                              radius: KazuPalette.radiusCard,
                              iconSize: 40,
                            ),
                            const SizedBox(height: 14),
                          ],
                          trackHeader,
                          SizedBox(height: compactHeight ? 8 : 14),
                          _buildSeekBar(lp, controller, track),
                          SizedBox(height: compactHeight ? 6 : 12),
                          _buildTransportRow(lp, controller, compact: true),
                          SizedBox(height: compactHeight ? 6 : 10),
                          _buildUtilityBar(context, lp, controller),
                        ],
                      ),
                    ),
                  ),
                ),
                SizedBox(width: compactHeight ? 18 : 24),
                Expanded(flex: 6, child: lyricsWidget),
              ],
            ),
          )
        else
          Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              padding.top + 12,
              20,
              padding.bottom + 16,
            ),
            child: Column(
              children: [
                trackHeader,
                const SizedBox(height: 12),
                Expanded(child: lyricsWidget),
                const SizedBox(height: 8),
                _buildSeekBar(lp, controller, track),
                const SizedBox(height: 8),
                _buildTransportRow(lp, controller, compact: true),
                const SizedBox(height: 10),
                _buildUtilityBar(context, lp, controller),
              ],
            ),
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
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                softWrap: false,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  color: active ? p.textPrimary : p.textMuted,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
