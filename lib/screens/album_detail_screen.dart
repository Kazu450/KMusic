import '../widgets/confirm_removal.dart';

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/audio_track.dart';
import '../services/artwork_palette_service.dart';
import '../state/music_controller.dart';
import '../theme/app_tokens.dart';
import '../widgets/animated_artwork_canvas.dart';
import '../widgets/artwork_box.dart';
import '../widgets/clean_bottom_sheet.dart';
import '../widgets/clean_toast.dart';
import '../widgets/edit_metadata_sheet.dart';
import '../widgets/loading_status.dart';
import '../widgets/mini_player.dart';
import '../widgets/multi_select_bar.dart';
import '../widgets/playback_buttons.dart';
import '../widgets/swipe_to_queue_tile.dart';
import '../widgets/track_actions_sheet.dart';
import 'artist_detail_screen.dart';

class AlbumDetailScreen extends StatefulWidget {
  const AlbumDetailScreen({super.key, required this.album});

  final AlbumGroup album;

  @override
  State<AlbumDetailScreen> createState() => _AlbumDetailScreenState();
}

class _AlbumDetailScreenState extends State<AlbumDetailScreen> {
  late String _albumName;
  late String _artistName;
  String? _artworkPath;
  int? _activeArtworkQuality;
  String? _catalogAction;
  Color _headerTint = ArtworkPaletteService.defaultPalette.first;
  final Set<String> _selectedIds = <String>{};

  bool get _isSelecting => _selectedIds.isNotEmpty;

  void _toggleSelection(String id) {
    setState(() {
      if (_selectedIds.contains(id)) {
        _selectedIds.remove(id);
      } else {
        _selectedIds.add(id);
      }
    });
  }

  void _clearSelection() {
    if (_selectedIds.isEmpty) return;
    setState(() => _selectedIds.clear());
  }

  @override
  void initState() {
    super.initState();
    _albumName = widget.album.name;
    _artistName = widget.album.artist;
    _artworkPath = widget.album.artworkPath;
    _loadTint(_artworkPath);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctrl = context.read<MusicController>();
      ctrl.ensureAlbumAnimatedArtwork(
        _albumName,
        _artistName,
        sampleTrackTitle: widget.album.tracks.firstOrNull?.title,
      );
      ctrl.ensureArtistPhotosFetched(widget.album.albumArtists);
    });
  }

  Future<void> _loadTint(String? art) async {
    if (art == null || art.isEmpty || !File(art).existsSync()) return;
    final colors = await context.read<MusicController>().extractPalette(art);
    if (mounted && colors.isNotEmpty) {
      setState(() => _headerTint = colors.first);
    }
  }

  String _totalDurationLabel(List<AudioTrack> tracks) {
    final totalMs = tracks.fold<int>(0, (sum, t) => sum + t.durationMs);
    if (totalMs <= 0) return '0 min';
    final minutes = (totalMs / 60000).round();
    if (minutes >= 60) {
      final h = minutes ~/ 60;
      final m = minutes % 60;
      return '$h hr $m min';
    }
    return '$minutes min';
  }

  String _totalSizeLabel(List<AudioTrack> tracks) {
    final bytes = tracks.fold<int>(0, (sum, t) => sum + t.fileSizeBytes);
    if (bytes <= 0) return '0 MB';
    final mb = bytes / (1024 * 1024);
    if (mb >= 1024) {
      return '${(mb / 1024).toStringAsFixed(2)} GB';
    }
    return '${mb.toStringAsFixed(1)} MB';
  }

  Future<void> _openEditMetadata(
    AlbumGroup album,
    String? currentArt,
    String currentReleaseType,
    int? currentReleaseYear,
  ) async {
    final result = await showEditAlbumMetadataSheet(
      context,
      albumName: _albumName,
      artistName: _artistName,
      artistId: album.primaryArtistId,
      trackIds: album.tracks.map((track) => track.id).toSet(),
      currentArtworkPath: currentArt,
      currentReleaseType: currentReleaseType,
      currentReleaseYear: currentReleaseYear,
    );
    if (result != null && mounted) {
      setState(() {
        _albumName = result.album;
        _artistName = result.artist;
        if (result.artworkRestored || result.artworkPath != null) {
          _artworkPath = result.artworkPath;
        }
      });
      await _loadTint(_artworkPath);
    }
  }

  Future<void> _pickAnimatedArtwork(
    MusicController controller,
    AlbumGroup album,
  ) async {
    final saved = await controller.pickCustomCanvasForAlbum(
      _albumName,
      _artistName,
      artistId: album.primaryArtistId,
    );
    if (mounted && saved != null) {
      showCleanToast(context, 'Animated artwork applied to album');
    }
  }

  Future<void> _showAlbumMenu(
    BuildContext context,
    MusicController controller,
    AlbumGroup liveAlbum,
    String? currentArt,
    String? customCanvas,
    String? sampleTrackTitle,
  ) async {
    final isHidden = controller.isAlbumHidden(liveAlbum);
    final action = await showCleanOptionSheet<String>(
      context: context,
      title: 'Album Options',
      options: [
        const CleanSheetOption<String>(
          value: 'edit_meta',
          label: 'Edit album metadata',
          subtitle: 'Change album title, artist, or cover image',
        ),
        CleanSheetOption<String>(
          value: 'toggle_hidden',
          label: isHidden ? 'Show in Library Albums' : 'Hide from Albums',
          subtitle: isHidden
              ? 'Restore this album to your Library Albums tab'
              : 'Keep songs in your library, but hide this album from Albums',
        ),
        const CleanSheetOption<String>(
          value: 'rescan_catalog',
          label: 'Scan genre & release type',
          subtitle: 'Verify Single, EP, or Album and detect genre',
        ),
        const CleanSheetOption<String>(
          value: 'scan_motion',
          label: 'Scan animated artwork',
          subtitle: 'Auto-fetch square looping cover if available',
        ),
        const CleanSheetOption<String>(
          value: 'set_canvas',
          label: 'Set animated artwork',
          subtitle: 'Pick a looping .mp4, .mov, .webm, .gif, or .webp',
        ),
        if (customCanvas != null)
          const CleanSheetOption<String>(
            value: 'clear_canvas',
            label: 'Remove animated artwork',
          ),
      ],
    );

    if (!context.mounted || action == null) return;
    switch (action) {
      case 'edit_meta':
        await _openEditMetadata(
          liveAlbum,
          currentArt,
          liveAlbum.releaseType,
          liveAlbum.releaseYear,
        );
      case 'toggle_hidden':
        if (isHidden) {
          await controller.unhideAlbumFromLibrary(liveAlbum);
          if (context.mounted) {
            showCleanToast(context, 'Restored "${liveAlbum.name}" to Albums');
          }
        } else {
          await controller.hideAlbumFromLibrary(liveAlbum);
          if (context.mounted) {
            showCleanToast(context, 'Hidden "${liveAlbum.name}" from Albums');
          }
        }
      case 'rescan_catalog':
      case 'scan_motion':
        final motionOnly = action == 'scan_motion';
        setState(
          () => _catalogAction = motionOnly
              ? 'Looking for animated artwork…'
              : 'Scanning album details…',
        );
        try {
          if (motionOnly) {
            final found = await controller.scanAlbumAnimatedArtwork(
              _albumName,
              _artistName,
              sampleTrackTitle: sampleTrackTitle,
            );
            if (context.mounted) {
              showCleanToast(
                context,
                found != null
                    ? 'Animated artwork applied'
                    : 'No animated artwork found',
              );
            }
          } else {
            await controller.scanSingleAlbumCatalog(
              _albumName,
              _artistName,
              sampleTrackTitle: sampleTrackTitle,
            );
            if (context.mounted) {
              showCleanToast(context, 'Album genre & type updated');
            }
          }
        } catch (_) {
          if (context.mounted) {
            showCleanToast(context, 'Could not complete the album scan');
          }
        } finally {
          if (mounted) setState(() => _catalogAction = null);
        }
      case 'set_canvas':
        await _pickAnimatedArtwork(controller, liveAlbum);
      case 'clear_canvas':
        if (!await confirmRemoval(
              context,
              "Remove animated artwork?",
              "Automatic scans will skip this cover until you choose Scan animated artwork on this album.",
              "Remove",
            ) ||
            !context.mounted)
          return;
        await controller.clearCustomCanvasForAlbum(
          _albumName,
          _artistName,
          artistId: liveAlbum.primaryArtistId,
        );
        if (context.mounted) {
          showCleanToast(context, 'Animated artwork removed');
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final controller = context.watch<MusicController>();
    final quality = controller.animatedCanvasEnabled
        ? controller.animatedArtworkQuality
        : 0;
    if (_activeArtworkQuality != null &&
        _activeArtworkQuality != quality &&
        quality != 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        controller.ensureAlbumAnimatedArtwork(
          _albumName,
          _artistName,
          sampleTrackTitle: widget.album.tracks.firstOrNull?.title,
        );
      });
    }
    _activeArtworkQuality = quality;

    final originalTracks = widget.album.tracks.map((track) => track.id).toSet();
    final liveAlbum = controller.albums
        .where(
          (album) =>
              album.name == _albumName &&
              album.tracks.any((track) => originalTracks.contains(track.id)),
        )
        .firstOrNull;
    final tracks = List<AudioTrack>.from(
      liveAlbum?.tracks ?? widget.album.tracks,
    )..sort((a, b) => (a.trackNumber ?? 999).compareTo(b.trackNumber ?? 999));

    final effectiveArt = liveAlbum?.artworkPath ?? _artworkPath;
    final artistId = (liveAlbum ?? widget.album).primaryArtistId;
    final isFullArt = controller.nowPlayingLayout == NowPlayingLayout.immersive;
    final customCanvas = isFullArt
        ? controller.tallCanvasPathForAlbum(
            _albumName,
            _artistName,
            artistId: artistId,
          )
        : controller.canvasPathForAlbum(
            _albumName,
            _artistName,
            artistId: artistId,
          );
    final customCanvasFallback = isFullArt
        ? controller.tallCanvasFallbackUrlForAlbum(
            _albumName,
            _artistName,
            artistId: artistId,
          )
        : controller.canvasFallbackUrlForAlbum(
            _albumName,
            _artistName,
            artistId: artistId,
          );
    final showFullArtAlbumHero =
        isFullArt &&
        controller.animatedCanvasEnabled &&
        FullBleedAnimatedCanvas.hasPlayableCanvas(customCanvas);

    final effectiveGroup = AlbumGroup(
      name: _albumName,
      artist: _artistName,
      tracks: tracks,
      artworkPath: effectiveArt,
      genre: liveAlbum?.genre ?? widget.album.genre,
      detectedReleaseType:
          liveAlbum?.detectedReleaseType ?? widget.album.detectedReleaseType,
      customReleaseType: controller.customAlbumReleaseTypeFor(
        _albumName,
        _artistName,
        artistId: artistId,
      ),
      customReleaseYear: controller.customAlbumReleaseYearFor(
        _albumName,
        _artistName,
        artistId: artistId,
      ),
      detectedTrackCount:
          liveAlbum?.detectedTrackCount ?? widget.album.detectedTrackCount,
      releaseDate: liveAlbum?.releaseDate ?? widget.album.releaseDate,
      detectedAlbumArtists: liveAlbum?.detectedAlbumArtists.isNotEmpty == true
          ? liveAlbum!.detectedAlbumArtists
          : widget.album.detectedAlbumArtists,
    );

    final moreByArtist =
        controller.albums
            .where(
              (album) =>
                  album.identityKey != effectiveGroup.identityKey &&
                  album.artistIds.contains(artistId) &&
                  !album.tracks.any(
                    (track) => originalTracks.contains(track.id),
                  ),
            )
            .toList()
          ..sort((a, b) {
            final byYear = (b.releaseYear ?? 0).compareTo(a.releaseYear ?? 0);
            return byYear != 0
                ? byYear
                : a.name.toLowerCase().compareTo(b.name.toLowerCase());
          });

    final metaParts = <String>[
      effectiveGroup.releaseType,
      if (effectiveGroup.releaseYear != null) '${effectiveGroup.releaseYear}',
      if (effectiveGroup.effectiveGenre != null) effectiveGroup.effectiveGenre!,
      effectiveGroup.trackCountLabel,
      _totalDurationLabel(tracks),
    ];

    final currentTrackId = controller.currentTrack?.id;
    final isAlbumPlaying =
        controller.isPlaying && tracks.any((t) => t.id == currentTrackId);

    final albumArtistNames = effectiveGroup.albumArtists;
    final albumContextKey = AudioTrack.isLegacyArtistId(artistId)
        ? PlaybackSource.albumKey(_albumName, _artistName)
        : 'album:${effectiveGroup.identityKey}';
    final isAlbumShuffled = controller.isContextShuffled(albumContextKey);

    void openArtistByName(String name) {
      final ids = tracks
          .expand((track) => track.artistCredits)
          .where(
            (credit) =>
                AudioTrack.normalizeArtistName(credit.name) ==
                AudioTrack.normalizeArtistName(name),
          )
          .map((credit) => credit.id)
          .toSet();
      final targetArtist = ids.length == 1
          ? controller.artistById(ids.single)
          : (ids.isEmpty ? controller.uniqueArtistNamed(name) : null);
      if (targetArtist == null) return;
      Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => ArtistDetailScreen(artist: targetArtist),
        ),
      );
    }

    final selectedTracks = _isSelecting
        ? tracks.where((t) => _selectedIds.contains(t.id)).toList()
        : const <AudioTrack>[];

    return PopScope(
      canPop: !_isSelecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _isSelecting) {
          _clearSelection();
        }
      },
      child: Scaffold(
        backgroundColor: p.canvas,
        bottomNavigationBar: _isSelecting
            ? TrackMultiSelectActionBar(
                selectedTracks: selectedTracks,
                onDone: _clearSelection,
              )
            : const DockedMiniPlayer(),
        body: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Builder(
                builder: (context) {
                  final albumHeaderDetails = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _albumName,
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w700,
                          color: p.textPrimary,
                          letterSpacing: -0.3,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 12,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: albumArtistNames.map((name) {
                          final photoPath =
                              controller.customArtistPhotoFor(name) ??
                              controller.autoFetchedArtistPhotoFor(name);
                          final hasPhoto =
                              photoPath != null && photoPath.isNotEmpty;
                          return InkWell(
                            onTap: () => openArtistByName(name),
                            borderRadius: BorderRadius.circular(14),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  hasPhoto
                                      ? ArtworkBox(
                                          artworkPath: photoPath,
                                          size: 22,
                                          radius: 11,
                                          iconSize: 12,
                                        )
                                      : Container(
                                          width: 22,
                                          height: 22,
                                          decoration: BoxDecoration(
                                            color: p.subtle,
                                            shape: BoxShape.circle,
                                          ),
                                          child: Icon(
                                            Icons.person_rounded,
                                            size: 13,
                                            color: p.iconIdle,
                                          ),
                                        ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                        color: p.textPrimary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        metaParts.join(' · '),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: p.textMuted,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          ShuffleButton(
                            active: isAlbumShuffled,
                            onPressed: () => controller.toggleContextShuffle(
                              albumContextKey,
                            ),
                          ),
                          const Spacer(),
                          CircularPlayPauseButton(
                            isPlaying: isAlbumPlaying,
                            size: 52,
                            iconSize: 28,
                            onPressed: tracks.isEmpty
                                ? null
                                : () {
                                    if (isAlbumPlaying) {
                                      controller.togglePlayPause();
                                    } else {
                                      controller.playTracks(
                                        tracks,
                                        pickRandomStartWhenShuffled: true,
                                        source: PlaybackSource(
                                          label:
                                              'PLAYING FROM ${effectiveGroup.releaseType.toUpperCase()}',
                                          title: _albumName,
                                          contextKey: albumContextKey,
                                        ),
                                      );
                                    }
                                  },
                          ),
                        ],
                      ),
                    ],
                  );

                  if (showFullArtAlbumHero) {
                    final size = MediaQuery.sizeOf(context);
                    final topPad = MediaQuery.paddingOf(context).top;
                    final maxHero = math.max(
                      180.0,
                      size.height * (size.width > size.height ? 0.52 : 0.60),
                    );
                    final minHero = math.min(320.0, maxHero);
                    final heroHeight = (size.width * 4 / 3).clamp(
                      minHero,
                      maxHero,
                    );
                    return ColoredBox(
                      color: p.canvas,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            height: heroHeight,
                            width: double.infinity,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                AlbumArtworkFade(
                                  color: p.canvas,
                                  child: FullBleedAnimatedCanvas(
                                    artworkPath: effectiveArt,
                                    customCanvasPath: customCanvas,
                                    fallbackCanvasUrl: customCanvasFallback,
                                    isPlaying: true,
                                    keepWarmOnDispose: false,
                                    releaseWhenCovered: true,
                                    alignment: Alignment.topCenter,
                                  ),
                                ),
                                Positioned(
                                  top: 0,
                                  left: 0,
                                  right: 0,
                                  height: topPad + 48,
                                  child: IgnorePointer(
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        gradient: LinearGradient(
                                          begin: Alignment.topCenter,
                                          end: Alignment.bottomCenter,
                                          colors: [
                                            Colors.black.withValues(
                                              alpha: 0.34,
                                            ),
                                            Colors.transparent,
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                Positioned(
                                  top: topPad + 8,
                                  left: 16,
                                  right: 16,
                                  child: Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      IconButton(
                                        onPressed: () =>
                                            Navigator.maybePop(context),
                                        icon: const Icon(
                                          Icons.arrow_back_rounded,
                                          color: Colors.white,
                                        ),
                                        padding: EdgeInsets.zero,
                                        constraints: const BoxConstraints(
                                          minWidth: 40,
                                          minHeight: 40,
                                        ),
                                        tooltip: 'Back',
                                      ),
                                      IconButton(
                                        onPressed: _catalogAction != null
                                            ? null
                                            : () => _showAlbumMenu(
                                                context,
                                                controller,
                                                liveAlbum ?? widget.album,
                                                effectiveArt,
                                                customCanvas,
                                                tracks.firstOrNull?.title,
                                              ),
                                        icon: const Icon(
                                          Icons.more_horiz_rounded,
                                          color: Colors.white,
                                        ),
                                        tooltip: 'Album options',
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (_catalogAction case final String action)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 8),
                                    child: LoadingStatus(label: action),
                                  ),
                                albumHeaderDetails,
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  }

                  return Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [p.albumTintOverlay(_headerTint), p.canvas],
                      ),
                    ),
                    child: SafeArea(
                      bottom: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                IconButton(
                                  onPressed: () => Navigator.maybePop(context),
                                  icon: Icon(
                                    Icons.arrow_back_rounded,
                                    color: p.textPrimary,
                                  ),
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(
                                    minWidth: 40,
                                    minHeight: 40,
                                  ),
                                  tooltip: 'Back',
                                ),
                                IconButton(
                                  onPressed: _catalogAction != null
                                      ? null
                                      : () => _showAlbumMenu(
                                          context,
                                          controller,
                                          liveAlbum ?? widget.album,
                                          effectiveArt,
                                          customCanvas,
                                          tracks.firstOrNull?.title,
                                        ),
                                  icon: Icon(
                                    Icons.more_horiz_rounded,
                                    color: p.textPrimary,
                                  ),
                                  tooltip: 'Album options',
                                ),
                              ],
                            ),
                            if (_catalogAction case final String action)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: LoadingStatus(label: action),
                              ),
                            const SizedBox(height: 8),
                            Center(
                              child: LayoutBuilder(
                                builder: (context, constraints) {
                                  final screenH = MediaQuery.sizeOf(context)
                                      .height;
                                  final maxByWidth =
                                      constraints.maxWidth * 0.74;
                                  final maxByHeight = screenH * 0.44;
                                  final raw = maxByWidth < maxByHeight
                                      ? maxByWidth
                                      : maxByHeight;
                                  final artSize = raw.clamp(170.0, 300.0);
                                  const artRadius = KazuPalette.radiusControl;
                                  if (customCanvas != null &&
                                      controller.animatedCanvasEnabled) {
                                    return AnimatedAlbumCanvas(
                                      tall: false,
                                      artworkPath: effectiveArt,
                                      customCanvasPath: customCanvas,
                                      fallbackCanvasUrl: customCanvasFallback,
                                      isPlaying: true,
                                      size: artSize,
                                      radius: artRadius,
                                      releaseWhenCovered: true,
                                    );
                                  }
                                  return ArtworkBox(
                                    artworkPath: effectiveArt,
                                    size: artSize,
                                    radius: artRadius,
                                    iconSize: 54,
                                  );
                                },
                              ),
                            ),
                            const SizedBox(height: 20),
                            albumHeaderDetails,
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            if (_isSelecting)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: TrackMultiSelectHeader(
                    selectedCount: selectedTracks.length,
                    totalCount: tracks.length,
                    onClose: _clearSelection,
                    onToggleSelectAll: () {
                      setState(() {
                        if (selectedTracks.length >= tracks.length) {
                          _selectedIds.clear();
                        } else {
                          _selectedIds
                            ..clear()
                            ..addAll(tracks.map((t) => t.id));
                        }
                      });
                    },
                  ),
                ),
              ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              sliver: SliverList.separated(
                itemCount: tracks.length,
                separatorBuilder: (_, _) => const SizedBox(height: 6),
                itemBuilder: (context, idx) {
                  final track = tracks[idx];
                  final active = track.id == currentTrackId;
                  final selected = _selectedIds.contains(track.id);
                  final highlighted = _isSelecting ? selected : active;
                  final displayNumber = track.trackNumber ?? (idx + 1);
                  return SwipeToQueueTile(
                    enabled: !_isSelecting,
                    onQueue: () =>
                        queueTrackWithToast(context, controller, track),
                    child: InkWell(
                      onTap: () {
                        if (_isSelecting) {
                          _toggleSelection(track.id);
                        } else {
                          controller.playTracks(
                            tracks,
                            initialIndex: idx,
                            source: PlaybackSource(
                              label:
                                  'PLAYING FROM ${effectiveGroup.releaseType.toUpperCase()}',
                              title: _albumName,
                              contextKey: albumContextKey,
                            ),
                          );
                        }
                      },
                      onLongPress: () {
                        HapticFeedback.selectionClick();
                        _toggleSelection(track.id);
                      },
                      borderRadius: BorderRadius.circular(
                        KazuPalette.radiusCompact,
                      ),
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 56),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 7,
                        ),
                        decoration: highlighted
                            ? BoxDecoration(
                                color: p.subtle.withValues(
                                  alpha: selected ? 0.85 : 0.65,
                                ),
                                borderRadius: BorderRadius.circular(
                                  KazuPalette.radiusCompact,
                                ),
                              )
                            : null,
                        child: Row(
                          children: [
                            if (_isSelecting) ...[
                              Padding(
                                padding: const EdgeInsets.only(right: 10),
                                child: Icon(
                                  selected
                                      ? Icons.check_circle_rounded
                                      : Icons.radio_button_unchecked_rounded,
                                  size: 22,
                                  color: selected ? p.brandAccent : p.iconIdle,
                                ),
                              ),
                            ] else if (active) ...[
                              Container(
                                width: 2.5,
                                height: 30,
                                decoration: BoxDecoration(
                                  color: p.brandAccent,
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                              const SizedBox(width: 8),
                            ],
                            SizedBox(
                              width: 28,
                              child: Text(
                                '$displayNumber',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: active
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: active ? p.textPrimary : p.textMuted,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    track.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: active
                                          ? FontWeight.w700
                                          : FontWeight.w600,
                                      color: p.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    track.displayArtists,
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
                              active && controller.isPlaying
                                  ? 'Playing'
                                  : track.formattedDuration,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: active
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                color: active ? p.textPrimary : p.textMuted,
                              ),
                            ),
                            IconButton(
                              onPressed: () =>
                                  showTrackActionsSheet(context, track),
                              icon: Icon(
                                Icons.more_vert_rounded,
                                size: 18,
                                color: p.iconIdle,
                              ),
                              constraints: const BoxConstraints(
                                minWidth: 36,
                                minHeight: 36,
                              ),
                              padding: EdgeInsets.zero,
                              tooltip: 'Track options',
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Text(
                  '${tracks.length == 1 ? '1 song' : '${tracks.length} songs'} · ${_totalDurationLabel(tracks)} · ${_totalSizeLabel(tracks)}',
                  style: TextStyle(fontSize: 12, color: p.textMuted),
                ),
              ),
            ),
            ...buildAlbumReleaseSection(
              context,
              p,
              title: 'More by artist',
              items: moreByArtist,
              subtitleBuilder: (album) => [
                album.releaseType,
                if (album.releaseYear != null) '${album.releaseYear}',
              ].join(' · '),
            ),
            const SliverToBoxAdapter(
              child: SafeArea(top: false, child: SizedBox(height: 24)),
            ),
          ],
        ),
      ),
    );
  }
}

List<Widget> buildAlbumReleaseSection(
  BuildContext context,
  KazuPalette p, {
  required String title,
  required List<AlbumGroup> items,
  required String Function(AlbumGroup) subtitleBuilder,
}) {
  if (items.isEmpty) return const [];
  return [
    SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
        child: Text(
          title,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: p.textPrimary,
          ),
        ),
      ),
    ),
    SliverToBoxAdapter(
      child: SizedBox(
        height: 192,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          itemCount: items.length,
          separatorBuilder: (_, _) => const SizedBox(width: 12),
          itemBuilder: (_, idx) {
            final album = items[idx];
            return InkWell(
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => AlbumDetailScreen(album: album),
                ),
              ),
              borderRadius: BorderRadius.circular(KazuPalette.radiusControl),
              child: SizedBox(
                width: 136,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ArtworkBox(
                      artworkPath: album.artworkPath,
                      size: 136,
                      radius: KazuPalette.radiusControl,
                      iconSize: 32,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      album.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: p.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitleBuilder(album),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: p.textMuted),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    ),
  ];
}
