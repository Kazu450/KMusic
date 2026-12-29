import 'dart:async';
import 'dart:io';

import '../widgets/mix_cover.dart';
import 'playlist_detail_screen.dart';

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_brand.dart';
import '../models/audio_track.dart';
import '../state/music_controller.dart';
import '../theme/app_tokens.dart';
import '../widgets/music_icon.dart';
import '../widgets/artwork_box.dart';
import '../widgets/clean_toast.dart';
import '../widgets/empty_state_view.dart';
import '../widgets/error_state_card.dart';
import '../widgets/loading_status.dart';
import '../widgets/playback_buttons.dart';
import '../widgets/skeleton_list.dart';
import '../widgets/track_actions_sheet.dart';
import 'album_detail_screen.dart';
import 'profile_screen.dart';
import 'replay_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final Random _random = Random();
  PageController _quickPageController = PageController(viewportFraction: 0.88);
  double _quickViewportFraction = 0.88;
  List<String> _quickPlayIds = const [];
  int _lastLibraryCount = -1;

  void _syncQuickPageController(double width) {
    final target = width >= 900
        ? 0.44
        : width >= 600
        ? 0.58
        : 0.88;
    if ((_quickViewportFraction - target).abs() < 0.01) return;
    final currentPage = _quickPageController.hasClients
        ? (_quickPageController.page?.round() ?? 0)
        : 0;
    final old = _quickPageController;
    _quickViewportFraction = target;
    _quickPageController = PageController(
      initialPage: currentPage,
      viewportFraction: target,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  @override
  void dispose() {
    _quickPageController.dispose();
    super.dispose();
  }

  List<AudioTrack> _resolveQuickPlayTracks(List<AudioTrack> allTracks) {
    if (allTracks.isEmpty) return const [];
    final byId = {for (final t in allTracks) t.id: t};
    final valid = _quickPlayIds
        .map((id) => byId[id])
        .whereType<AudioTrack>()
        .toList();
    if (valid.isNotEmpty && _lastLibraryCount == allTracks.length) {
      return valid;
    }
    final shuffled = List<AudioTrack>.from(allTracks)..shuffle(_random);
    final picked = shuffled.take(16).toList();
    _quickPlayIds = picked.map((t) => t.id).toList();
    _lastLibraryCount = allTracks.length;
    return picked;
  }

  void _reshuffleQuickPlay(List<AudioTrack> allTracks) {
    if (allTracks.isEmpty) return;
    final shuffled = List<AudioTrack>.from(allTracks)..shuffle(_random);
    setState(() {
      _quickPlayIds = shuffled.take(16).map((t) => t.id).toList();
      _lastLibraryCount = allTracks.length;
    });
  }

  Widget _buildProfileAvatarButton(KazuPalette p, MusicController controller) {
    final avatarPath = controller.userAvatarPath;
    final hasFile = avatarPath != null && File(avatarPath).existsSync();
    if (hasFile) {
      return Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: p.border, width: 1),
        ),
        child: ClipOval(
          child: Image.file(
            File(avatarPath),
            width: 32,
            height: 32,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => _buildProfileFallback(p, controller),
          ),
        ),
      );
    }
    return _buildProfileFallback(p, controller);
  }

  Widget _buildProfileFallback(KazuPalette p, MusicController controller) {
    final trimmed = controller.userName.trim();
    final initial = trimmed.isNotEmpty ? trimmed[0].toUpperCase() : null;
    return Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: p.subtle,
        border: Border.all(color: p.border, width: 1),
      ),
      alignment: Alignment.center,
      child: initial != null
          ? Text(
              initial,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: p.textPrimary,
              ),
            )
          : Icon(Icons.person_outline_rounded, size: 18, color: p.iconActive),
    );
  }

  Future<void> _handleScan(
    BuildContext context,
    MusicController controller,
  ) async {
    final added = await controller.scanDeviceMusic();
    if (!context.mounted) return;
    if (added < 0) {
      showCleanToast(context, 'Permission or folder scan failed');
    } else if (added == 0) {
      showCleanToast(context, 'Library is up to date');
    } else {
      showCleanToast(context, 'Added $added audio tracks');
    }
  }

  Future<void> _handleImport(
    BuildContext context,
    MusicController controller,
  ) async {
    final added = await controller.importAudioFiles();
    if (!context.mounted) return;
    if (added < 0) {
      showCleanToast(context, 'Could not import selected files');
    } else if (added > 0) {
      showCleanToast(context, 'Imported $added audio tracks');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    return Consumer<MusicController>(
      builder: (context, controller, _) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 10, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AppWordmark(
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w700,
                            color: p.textPrimary,
                            letterSpacing: -0.4,
                          ),
                        ),
                        if (controller.isImporting ||
                            controller.isScanning) ...[
                          const SizedBox(height: 4),
                          LoadingStatus(
                            label: controller.isImporting
                                ? 'Importing audio files…'
                                : 'Scanning local audio files…',
                          ),
                        ],
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) => const ReplayScreen(),
                      ),
                    ),
                    icon: MusicIcon(MusicSymbol.rewind, color: p.iconActive),
                    tooltip: 'Rewind',
                  ),
                  const SizedBox(width: 2),
                  Tooltip(
                    message: 'Profile',
                    child: InkWell(
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => const ProfileScreen(),
                        ),
                      ),
                      customBorder: const CircleBorder(),
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: _buildProfileAvatarButton(p, controller),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(child: _buildBody(context, p, controller)),
          ],
        );
      },
    );
  }

  Widget _buildBody(
    BuildContext context,
    KazuPalette p,
    MusicController controller,
  ) {
    switch (controller.viewState) {
      case LibraryViewState.loading:
        return const SkeletonList(variant: SkeletonVariant.home);
      case LibraryViewState.error:
        return ErrorStateCard(
          message: controller.errorMessage ?? 'Failed to load music files.',
          onRetry: () => controller.scanDeviceMusic(),
        );
      case LibraryViewState.empty:
        return EmptyStateView(
          title: 'Your music library is empty',
          description: 'Scan your device Music and Downloads folders or import FLAC, MP3, WAV, M4A, OGG, and OPUS files directly.',
          primaryLabel: 'Import files',
          onPrimaryPressed: () => _handleImport(context, controller),
          secondaryLabel: 'Scan device',
          onSecondaryPressed: () => _handleScan(context, controller),
        );
      case LibraryViewState.data:
        return _buildHomeContent(context, p, controller);
    }
  }

  Widget _buildHomeContent(
    BuildContext context,
    KazuPalette p,
    MusicController controller,
  ) {
    final allTracks = controller.allTracks;
    final quickTracks = _resolveQuickPlayTracks(allTracks);
    final currentId = controller.currentTrack?.id;
    final textScaler = MediaQuery.textScalerOf(context);
    _syncQuickPageController(MediaQuery.sizeOf(context).width);
    final quickRowHeight = max(
      64.0,
      (20.0 + textScaler.scale(14) * 1.35 + textScaler.scale(12) * 1.35)
          .ceilToDouble(),
    );
    final recentCardHeight =
        146 + 1.6 * (textScaler.scale(13) + 2 * textScaler.scale(11));
    final recentSlice = controller.recentlyAddedTracks.take(10).toList();
    final albums = controller.albums.take(10).toList();

    final quickPages = <List<AudioTrack>>[];
    for (var i = 0; i < quickTracks.length; i += 4) {
      final end = (i + 4 > quickTracks.length) ? quickTracks.length : i + 4;
      quickPages.add(quickTracks.sublist(i, end));
    }
    final quickRows = quickTracks.length >= 4 ? 4 : quickTracks.length;

    return ListView(
      padding: const EdgeInsets.fromLTRB(0, 4, 0, 24),
      children: [
        if (quickPages.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Quick Play',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: p.textPrimary,
                    ),
                  ),
                ),
                ShuffleButton(
                  borderless: true,

                  active: false,
                  tooltip: 'Refresh random picks',
                  onPressed: () {
                    _reshuffleQuickPlay(allTracks);
                    if (_quickPageController.hasClients) {
                      _quickPageController.jumpToPage(0);
                    }
                  },
                ),
                const SizedBox(width: 8),
                CircularPlayPauseButton(
                  isPlaying: false,
                  size: 36,
                  iconSize: 20,
                  tooltip: 'Play all',
                  onPressed: () {
                    if (allTracks.isEmpty) return;
                    final seed = allTracks[Random().nextInt(allTracks.length)];
                    controller.playSmartRadio(
                      seed,
                      pool: allTracks,
                      source: const PlaybackSource(
                        label: 'PLAYING FROM',
                        title: 'Quick Play',
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: (quickRows * quickRowHeight).clamp(
              quickRowHeight,
              quickRowHeight * 4,
            ),
            child: PageView.builder(
              controller: _quickPageController,
              padEnds: false,
              itemCount: quickPages.length,
              itemBuilder: (_, pageIdx) {
                final pageTracks = quickPages[pageIdx];
                return Padding(
                  padding: EdgeInsets.only(
                    left: pageIdx == 0 ? 16 : 6,
                    right: 10,
                  ),
                  child: Column(
                    children: List.generate(pageTracks.length, (rowIdx) {
                      final track = pageTracks[rowIdx];
                      final active = track.id == currentId;
                      return SizedBox(
                        height: quickRowHeight,
                        child: InkWell(
                          onTap: () => controller.playSmartRadio(
                            track,
                            source: const PlaybackSource(
                              label: 'PLAYING FROM',
                              title: 'Quick Play',
                            ),
                          ),
                          borderRadius: BorderRadius.circular(
                            KazuPalette.radiusCompact,
                          ),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 6,
                            ),
                            decoration: active
                                ? BoxDecoration(
                                    color: p.subtle.withValues(alpha: 0.65),
                                    borderRadius: BorderRadius.circular(
                                      KazuPalette.radiusCompact,
                                    ),
                                  )
                                : null,
                            child: Row(
                              children: [
                                ArtworkBox(
                                  artworkPath: track.artworkPath,
                                  size: 48,
                                  radius: KazuPalette.radiusCompact,
                                  iconSize: 18,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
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
                                IconButton(
                                  onPressed: () =>
                                      showTrackActionsSheet(context, track),
                                  icon: Icon(
                                    Icons.more_vert_rounded,
                                    size: 18,
                                    color: p.iconIdle,
                                  ),
                                  tooltip: 'Track options',
                                  constraints: const BoxConstraints(
                                    minWidth: 36,
                                    minHeight: 36,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 22),
        ],
        if (allTracks.isNotEmpty) const _MadeForYou(),
        if (recentSlice.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              'Recently Added',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: p.textPrimary,
              ),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: recentCardHeight,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              scrollDirection: Axis.horizontal,
              itemCount: recentSlice.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (_, idx) {
                final track = recentSlice[idx];
                return InkWell(
                  onTap: () => controller.playSmartRadio(
                    track,
                    source: const PlaybackSource(
                      label: 'PLAYING FROM',
                      title: 'Recently Added',
                    ),
                  ),
                  onLongPress: () => showTrackActionsSheet(context, track),
                  borderRadius: BorderRadius.circular(
                    KazuPalette.radiusControl,
                  ),
                  child: SizedBox(
                    width: 136,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ArtworkBox(
                          artworkPath: track.artworkPath,
                          size: 136,
                          radius: KazuPalette.radiusControl,
                          iconSize: 32,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          track.title,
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
                          track.displayArtists,
                          maxLines: 2,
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
          const SizedBox(height: 20),
        ],
        if (albums.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              'Your Albums',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: p.textPrimary,
              ),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 192,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              scrollDirection: Axis.horizontal,
              itemCount: albums.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (_, idx) {
                final album = albums[idx];
                return InkWell(
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => AlbumDetailScreen(album: album),
                    ),
                  ),
                  borderRadius: BorderRadius.circular(
                    KazuPalette.radiusControl,
                  ),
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
                          '${album.displayArtist} · ${album.releaseType}',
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
        ],
      ],
    );
  }
}

class _MadeForYou extends StatefulWidget {
  const _MadeForYou();
  @override
  State<_MadeForYou> createState() => _MadeForYouState();
}

class _MadeForYouState extends State<_MadeForYou> {
  Timer? _timer;
  @override
  void initState() {
    super.initState();
    _schedule();
  }

  void _schedule() {
    final now = DateTime.now();
    final hour = [5, 12, 17, 22, 24].firstWhere((h) => h > now.hour);
    _timer = Timer(
      DateTime(now.year, now.month, now.day, hour).difference(now),
      () {
        if (mounted) {
          setState(() {});
          _schedule();
        }
      },
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mixes = context.select((MusicController c) => c.madeForYou);
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 16, bottom: 12),
          child: Text(
            'Made for You',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: p.textPrimary,
            ),
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              for (final mix in mixes)
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: InkWell(
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => PlaylistDetailScreen(
                          playlistId: 'mix-${mix.kind.name}-${mix.title}',
                          mix: mix,
                        ),
                      ),
                    ),
                    child: SizedBox(
                      width: 144,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          MixCover(mix, 144),
                          const SizedBox(height: 8),
                          Text(
                            mix.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: p.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 22),
      ],
    );
  }
}
