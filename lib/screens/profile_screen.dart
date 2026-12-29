import '../widgets/confirm_removal.dart';

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/listening_history.dart';
import '../state/music_controller.dart';
import '../theme/app_tokens.dart';
import '../widgets/artwork_box.dart';
import '../widgets/clean_bottom_sheet.dart';
import '../widgets/clean_toast.dart';
import '../widgets/mini_player.dart';
import 'artist_detail_screen.dart';
import 'listening_history_screen.dart';
import 'playlist_detail_screen.dart';
import 'replay_screen.dart';

class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  static const Set<String> _losslessFormats = {
    'FLAC',
    'WAV',
    'ALAC',
    'AIFF',
    'AIF',
    'DSF',
    'DFF',
    'APE',
    'WV',
  };

  String _listenerTitle(ReplayStats stats, int losslessPercent) {
    if (stats.totalPlays == 0) {
      return losslessPercent >= 50 ? 'Hi-Res Collector' : 'Music Listener';
    }
    final peak = stats.peakHour;
    if (peak != null && (peak >= 22 || peak <= 4)) {
      return losslessPercent >= 50
          ? 'Midnight Audiophile'
          : 'Night Owl Listener';
    }
    if (stats.longestStreakDays >= 7) {
      return 'Daily Devotee';
    }
    if (stats.uniqueGenresCount >= 5) {
      return 'Genre Explorer';
    }
    if (losslessPercent >= 60) {
      return 'Lossless Purist';
    }
    if (stats.totalPlays >= 100) {
      return 'Heavy Rotation';
    }
    return 'Music Enthusiast';
  }

  String _formatListeningTime(ReplayStats stats) {
    if (stats.totalListenedMs <= 0) return '0 min';
    if (stats.totalMinutes < 60) return '${stats.totalMinutes} min';
    return '${stats.totalHours.toStringAsFixed(1)} hrs';
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 MB';
    const gb = 1024 * 1024 * 1024;
    const mb = 1024 * 1024;
    if (bytes >= gb) {
      return '${(bytes / gb).toStringAsFixed(2)} GB';
    }
    return '${(bytes / mb).toStringAsFixed(1)} MB';
  }

  Future<void> _showPhotoActionSheet(
    BuildContext context,
    MusicController controller, {
    required bool isBanner,
  }) async {
    final p = context.palette;
    final hasExisting = isBanner
        ? controller.userBannerPath != null
        : controller.userAvatarPath != null;

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: p.surface,
      isScrollControlled: true,
      useSafeArea: true,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(KazuPalette.radiusSheet),
        ),
        side: BorderSide(color: p.border, width: 1),
      ),
      builder: (ctx) {
        return BottomSheetSafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isBanner ? 'Cover banner' : 'Profile picture',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: p.textPrimary,
                  ),
                ),
                const SizedBox(height: 12),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    Icons.photo_library_outlined,
                    color: p.iconActive,
                  ),
                  title: Text(
                    isBanner ? 'Upload cover banner' : 'Upload profile picture',
                    style: TextStyle(
                      color: p.textPrimary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  onTap: () async {
                    Navigator.pop(ctx);
                    final saved = isBanner
                        ? await controller.pickAndSetUserBanner()
                        : await controller.pickAndSetUserAvatar();
                    if (!context.mounted) return;
                    if (saved != null) {
                      showCleanToast(
                        context,
                        isBanner
                            ? 'Cover banner updated'
                            : 'Profile picture updated',
                      );
                    }
                  },
                ),
                if (hasExisting)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      Icons.delete_outline_rounded,
                      color: p.iconIdle,
                    ),
                    title: Text(
                      isBanner
                          ? 'Remove cover banner'
                          : 'Remove profile picture',
                      style: TextStyle(
                        color: p.textPrimary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    onTap: () async {
                      Navigator.pop(ctx);
                      if (!await confirmRemoval(
                            context,
                            "Remove ${isBanner ? 'cover banner' : 'profile picture'}?",
                            "The original image will stay on your device.",
                            "Remove",
                          ) ||
                          !context.mounted)
                        return;
                      if (isBanner) {
                        await controller.clearUserBanner();
                      } else {
                        await controller.clearUserAvatar();
                      }
                      if (!context.mounted) return;
                      showCleanToast(
                        context,
                        isBanner
                            ? 'Cover banner removed'
                            : 'Profile picture removed',
                      );
                    },
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _showEditProfileSheet(
    BuildContext context,
    MusicController controller,
  ) async {
    final p = context.palette;
    final nameCtrl = TextEditingController(text: controller.userName);
    final bioCtrl = TextEditingController(text: controller.userBio);

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: p.surface,
      isScrollControlled: true,
      useSafeArea: true,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(KazuPalette.radiusSheet),
        ),
        side: BorderSide(color: p.border, width: 1),
      ),
      builder: (ctx) {
        return BottomSheetSafeArea(
          child: Consumer<MusicController>(
            builder: (context, ctrl, _) {
              final avatarPath = ctrl.userAvatarPath;
              final bannerPath = ctrl.userBannerPath;
              return SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Edit profile',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: p.textPrimary,
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(ctx),
                          icon: Icon(Icons.close_rounded, color: p.iconIdle),
                          tooltip: 'Close',
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        _ProfileAvatarCircle(
                          avatarPath: avatarPath,
                          userName: nameCtrl.text.trim().isNotEmpty
                              ? nameCtrl.text.trim()
                              : ctrl.userName,
                          size: 64,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              OutlinedButton(
                                onPressed: () async {
                                  final saved = await ctrl
                                      .pickAndSetUserAvatar();
                                  if (saved != null && context.mounted) {
                                    showCleanToast(
                                      context,
                                      'Profile picture updated',
                                    );
                                  }
                                },
                                child: Text(
                                  avatarPath == null
                                      ? 'Upload photo'
                                      : 'Change photo',
                                ),
                              ),
                              if (avatarPath != null)
                                TextButton(
                                  onPressed: () async {
                                    if (!await confirmRemoval(
                                          context,
                                          "Remove profile picture?",
                                          "The original image will stay on your device.",
                                          "Remove",
                                        ) ||
                                        !context.mounted)
                                      return;
                                    await ctrl.clearUserAvatar();
                                    if (context.mounted) {
                                      showCleanToast(
                                        context,
                                        'Profile picture removed',
                                      );
                                    }
                                  },
                                  child: const Text('Remove'),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Cover banner',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: p.textBody,
                            ),
                          ),
                        ),
                        OutlinedButton(
                          onPressed: () async {
                            final saved = await ctrl.pickAndSetUserBanner();
                            if (saved != null && context.mounted) {
                              showCleanToast(context, 'Cover banner updated');
                            }
                          },
                          child: Text(
                            bannerPath == null ? 'Upload banner' : 'Change',
                          ),
                        ),
                        if (bannerPath != null) ...[
                          const SizedBox(width: 6),
                          TextButton(
                            onPressed: () async {
                              if (!await confirmRemoval(
                                    context,
                                    "Remove cover banner?",
                                    "The original image will stay on your device.",
                                    "Remove",
                                  ) ||
                                  !context.mounted)
                                return;
                              await ctrl.clearUserBanner();
                              if (context.mounted) {
                                showCleanToast(context, 'Cover banner removed');
                              }
                            },
                            child: const Text('Remove'),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Display name',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: p.textMuted,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: nameCtrl,
                      textCapitalization: TextCapitalization.words,
                      maxLength: 32,
                      style: TextStyle(color: p.textPrimary, fontSize: 15),
                      decoration: const InputDecoration(
                        hintText: 'Your name',
                        counterText: '',
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'Bio',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: p.textMuted,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: bioCtrl,
                      maxLines: 3,
                      minLines: 2,
                      maxLength: 120,
                      textCapitalization: TextCapitalization.sentences,
                      style: TextStyle(color: p.textPrimary, fontSize: 14),
                      decoration: const InputDecoration(
                        hintText: 'What are you listening to lately?',
                      ),
                    ),
                    const SizedBox(height: 18),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: () async {
                          await ctrl.setUserName(nameCtrl.text);
                          await ctrl.setUserBio(bioCtrl.text);
                          if (!ctx.mounted) return;
                          Navigator.pop(ctx);
                          if (context.mounted) {
                            showCleanToast(context, 'Profile saved');
                          }
                        },
                        child: const Text('Save changes'),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );

    nameCtrl.dispose();
    bioCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final wide = MediaQuery.sizeOf(context).width >= 680;

    return Scaffold(
      backgroundColor: p.canvas,
      bottomNavigationBar: const DockedMiniPlayer(),
      body: Consumer<MusicController>(
        builder: (context, controller, _) {
          final allTimeStats = controller.replayStatsFor(ReplayPeriod.allTime);
          final tracks = controller.allTracks;
          final albums = controller.albums;
          final playlists = controller.sortedPlaylists;
          final favorites = controller.favoriteTracks;

          var totalBytes = 0;
          var losslessCount = 0;
          final genreCounts = <String, int>{};
          for (final t in tracks) {
            totalBytes += t.fileSizeBytes;
            if (_losslessFormats.contains(t.format.toUpperCase())) {
              losslessCount++;
            }
            final g = t.genre?.trim();
            if (g != null && g.isNotEmpty) {
              genreCounts[g] = (genreCounts[g] ?? 0) + 1;
            }
          }
          final losslessPercent = tracks.isEmpty
              ? 0
              : ((losslessCount * 100) / tracks.length).round();

          String topGenreLabel = 'Not tagged yet';
          if (allTimeStats.topGenres.isNotEmpty) {
            topGenreLabel = allTimeStats.topGenres.first.name;
          } else if (genreCounts.isNotEmpty) {
            final sortedGenres = genreCounts.entries.toList()
              ..sort((a, b) => b.value.compareTo(a.value));
            topGenreLabel = sortedGenres.first.key;
          }

          final displayName = controller.userName.isNotEmpty
              ? controller.userName
              : 'Music Listener';
          final listenerArchetype = _listenerTitle(
            allTimeStats,
            losslessPercent,
          );

          final tracksById = {for (final t in tracks) t.id: t};
          final topTracks = allTimeStats.topTracks.take(5).toList();
          final topArtists = allTimeStats.topArtists.take(10).toList();

          return CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: _buildHeroHeader(
                  context,
                  p,
                  controller,
                  displayName: displayName,
                  archetype: listenerArchetype,
                  trackCount: tracks.length,
                  albumCount: albums.length,
                  playlistCount: playlists.length,
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  wide ? 28 : 16,
                  8,
                  wide ? 28 : 16,
                  28,
                ),
                sliver: SliverList(
                  delegate: SliverChildListDelegate([
                    _buildSectionHeader(
                      p,
                      title: 'Listening Snapshot',
                      actionLabel: 'Open Rewind',
                      onAction: () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => const ReplayScreen(),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    _buildStatsGrid(p, wide: wide, stats: allTimeStats),
                    const SizedBox(height: 8),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.history_rounded),
                      title: const Text('Listening History'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => const ListeningHistoryScreen(),
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    Divider(height: 1, color: p.border.withValues(alpha: 0.6)),
                    const SizedBox(height: 20),
                    _buildSectionHeader(p, title: 'Library & Audio Profile'),
                    const SizedBox(height: 12),
                    _buildLibraryDnaSection(
                      p,
                      totalBytes: totalBytes,
                      totalTracks: tracks.length,
                      losslessCount: losslessCount,
                      losslessPercent: losslessPercent,
                      favoritesCount: favorites.length,
                      topGenre: topGenreLabel,
                    ),
                    if (topArtists.isNotEmpty) ...[
                      const SizedBox(height: 20),
                      Divider(
                        height: 1,
                        color: p.border.withValues(alpha: 0.6),
                      ),
                      const SizedBox(height: 20),
                      _buildSectionHeader(p, title: 'Top Artists'),
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 108,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: topArtists.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 14),
                          itemBuilder: (context, index) {
                            final stat = topArtists[index];
                            final group = stat.artistId == null
                                ? controller.uniqueArtistNamed(stat.name)
                                : controller.artistById(stat.artistId!);
                            return _TopArtistChip(
                              stat: stat,
                              onTap: group == null
                                  ? null
                                  : () => Navigator.push(
                                      context,
                                      MaterialPageRoute<void>(
                                        builder: (_) =>
                                            ArtistDetailScreen(artist: group),
                                      ),
                                    ),
                            );
                          },
                        ),
                      ),
                    ],
                    const SizedBox(height: 20),
                    Divider(height: 1, color: p.border.withValues(alpha: 0.6)),
                    const SizedBox(height: 20),
                    _buildSectionHeader(p, title: 'Most Played Tracks'),
                    const SizedBox(height: 8),
                    if (topTracks.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          'Play songs from your library to build your personal top tracks and listening stats.',
                          style: TextStyle(
                            fontSize: 13,
                            color: p.textBody,
                            height: 1.4,
                          ),
                        ),
                      )
                    else
                      Column(
                        children: List.generate(topTracks.length, (i) {
                          final item = topTracks[i];
                          final track = tracksById[item.trackId];
                          return Column(
                            children: [
                              if (i > 0)
                                Divider(
                                  height: 1,
                                  color: p.border.withValues(alpha: 0.45),
                                ),
                              InkWell(
                                onTap: track == null
                                    ? null
                                    : () {
                                        controller.playSmartRadio(
                                          track,
                                          source: const PlaybackSource(
                                            label: 'PLAYING FROM',
                                            title: 'Profile Top Tracks',
                                          ),
                                        );
                                      },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 10,
                                  ),
                                  child: Row(
                                    children: [
                                      SizedBox(
                                        width: 22,
                                        child: Text(
                                          '${i + 1}',
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                            color: p.textMuted,
                                          ),
                                        ),
                                      ),
                                      ArtworkBox(
                                        artworkPath: item.artworkPath,
                                        size: 42,
                                        radius: KazuPalette.radiusCompact,
                                        iconSize: 18,
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              item.title,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 14,
                                                fontWeight: FontWeight.w600,
                                                color: p.textPrimary,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              item.artist,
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
                                        '${item.minutes} min',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w500,
                                          color: p.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          );
                        }),
                      ),
                    if (favorites.isNotEmpty || playlists.isNotEmpty) ...[
                      const SizedBox(height: 20),
                      Divider(
                        height: 1,
                        color: p.border.withValues(alpha: 0.6),
                      ),
                      const SizedBox(height: 20),
                      _buildSectionHeader(p, title: 'Your Playlists'),
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 158,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          children: [
                            if (favorites.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(right: 12),
                                child: _ProfilePlaylistCard(
                                  title: 'Liked Songs',
                                  subtitle:
                                      '${favorites.length} ${favorites.length == 1 ? 'track' : 'tracks'}',
                                  customArtwork: const LikedSongsArtwork(
                                    size: 112,
                                    radius: KazuPalette.radiusCompact,
                                  ),
                                  onTap: () => Navigator.push(
                                    context,
                                    MaterialPageRoute<void>(
                                      builder: (_) =>
                                          const PlaylistDetailScreen(
                                            playlistId: '__favorites__',
                                            isFavorites: true,
                                          ),
                                    ),
                                  ),
                                ),
                              ),
                            ...playlists.map((pl) {
                              final plTracks = controller.tracksForPlaylist(pl);
                              final cover =
                                  pl.artworkPath ??
                                  (plTracks.isNotEmpty
                                      ? plTracks.first.artworkPath
                                      : null);
                              return Padding(
                                padding: const EdgeInsets.only(right: 12),
                                child: _ProfilePlaylistCard(
                                  title: pl.name,
                                  subtitle:
                                      '${plTracks.length} ${plTracks.length == 1 ? 'track' : 'tracks'}',
                                  artworkPath: cover,
                                  onTap: () => Navigator.push(
                                    context,
                                    MaterialPageRoute<void>(
                                      builder: (_) => PlaylistDetailScreen(
                                        playlistId: pl.id,
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            }),
                          ],
                        ),
                      ),
                    ],
                  ]),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildHeroHeader(
    BuildContext context,
    KazuPalette p,
    MusicController controller, {
    required String displayName,
    required String archetype,
    required int trackCount,
    required int albumCount,
    required int playlistCount,
  }) {
    final topPad = MediaQuery.paddingOf(context).top;
    final bannerPath = controller.userBannerPath;
    final avatarPath = controller.userAvatarPath;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Stack(
          clipBehavior: Clip.none,
          children: [
            GestureDetector(
              onTap: () =>
                  _showPhotoActionSheet(context, controller, isBanner: true),
              child: Container(
                height: topPad + 132,
                width: double.infinity,
                decoration: BoxDecoration(
                  color: p.surface,
                  border: Border(bottom: BorderSide(color: p.border, width: 1)),
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (bannerPath != null && File(bannerPath).existsSync())
                      Image.file(
                        File(bannerPath),
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      )
                    else
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [p.subtle, p.surface, p.canvas],
                          ),
                        ),
                      ),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.black.withValues(alpha: 0.45),
                            Colors.black.withValues(alpha: 0.15),
                            p.canvas.withValues(alpha: 0.82),
                          ],
                        ),
                      ),
                    ),
                    Positioned(
                      top: topPad + 6,
                      left: 8,
                      right: 12,
                      child: Row(
                        children: [
                          IconButton(
                            onPressed: () => Navigator.pop(context),
                            icon: const Icon(
                              Icons.arrow_back_rounded,
                              color: Colors.white,
                            ),
                            tooltip: 'Back',
                          ),
                          const Spacer(),
                          OutlinedButton(
                            onPressed: () =>
                                _showEditProfileSheet(context, controller),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              backgroundColor: Colors.black.withValues(
                                alpha: 0.45,
                              ),
                              side: BorderSide(
                                color: Colors.white.withValues(alpha: 0.25),
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 8,
                              ),
                              minimumSize: const Size(0, 34),
                            ),
                            child: const Text(
                              'Edit profile',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              left: 16,
              bottom: -44,
              child: GestureDetector(
                onTap: () =>
                    _showPhotoActionSheet(context, controller, isBanner: false),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: p.canvas,
                      ),
                      child: _ProfileAvatarCircle(
                        avatarPath: avatarPath,
                        userName: controller.userName,
                        size: 88,
                      ),
                    ),
                    Positioned(
                      right: 0,
                      bottom: 2,
                      child: Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: p.surface,
                          border: Border.all(color: p.border, width: 1.5),
                        ),
                        child: Icon(
                          Icons.camera_alt_outlined,
                          size: 14,
                          color: p.iconActive,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 52),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                displayName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                  color: p.textPrimary,
                  letterSpacing: -0.4,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '$archetype · $trackCount songs · $albumCount albums · $playlistCount playlists',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: p.textMuted,
                ),
              ),
              const SizedBox(height: 8),
              if (controller.userBio.isNotEmpty)
                Text(
                  controller.userBio,
                  style: TextStyle(
                    fontSize: 14,
                    color: p.textBody,
                    height: 1.4,
                  ),
                )
              else
                GestureDetector(
                  onTap: () => _showEditProfileSheet(context, controller),
                  child: Text(
                    'Add a short bio',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: p.textMuted,
                    ),
                  ),
                ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSectionHeader(
    KazuPalette p, {
    required String title,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: p.textPrimary,
            ),
          ),
        ),
        if (actionLabel != null && onAction != null)
          TextButton(onPressed: onAction, child: Text(actionLabel)),
      ],
    );
  }

  Widget _buildStatsGrid(
    KazuPalette p, {
    required bool wide,
    required ReplayStats stats,
  }) {
    final cards = [
      _StatTile(label: 'Listening time', value: _formatListeningTime(stats)),
      _StatTile(label: 'Songs', value: '${stats.uniqueSongs}'),
      _StatTile(label: 'Artists', value: '${stats.uniqueArtists}'),
      _StatTile(label: 'Peak hour', value: stats.peakHourLabel),
    ];

    if (wide) {
      return Row(
        children: List.generate(cards.length, (i) {
          return Expanded(
            child: Padding(
              padding: EdgeInsets.only(left: i == 0 ? 0 : 16),
              child: cards[i],
            ),
          );
        }),
      );
    }

    return Column(
      children: [
        Row(
          children: [
            Expanded(child: cards[0]),
            const SizedBox(width: 16),
            Expanded(child: cards[1]),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(child: cards[2]),
            const SizedBox(width: 16),
            Expanded(child: cards[3]),
          ],
        ),
      ],
    );
  }

  Widget _buildLibraryDnaSection(
    KazuPalette p, {
    required int totalBytes,
    required int totalTracks,
    required int losslessCount,
    required int losslessPercent,
    required int favoritesCount,
    required String topGenre,
  }) {
    final ratio = totalTracks == 0 ? 0.0 : losslessCount / totalTracks;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Lossless audio',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: p.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '$losslessCount of $totalTracks tracks ($losslessPercent%)',
                    style: TextStyle(fontSize: 12, color: p.textMuted),
                  ),
                ],
              ),
            ),
            Text(
              _formatBytes(totalBytes),
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: p.textPrimary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: LinearProgressIndicator(
            value: ratio.clamp(0.0, 1.0),
            minHeight: 4,
            backgroundColor: p.subtle,
            valueColor: AlwaysStoppedAnimation<Color>(p.brandAccent),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Top genre',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: p.textMuted,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    topGenre,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: p.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Liked songs',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: p.textMuted,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '$favoritesCount ${favoritesCount == 1 ? 'track' : 'tracks'}',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: p.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}

extension on ReplayStats {
  int get uniqueGenresCount => topGenres.length;
}

class _StatTile extends StatelessWidget {
  const _StatTile({required this.label, required this.value});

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
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: p.textMuted,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: p.textPrimary,
            letterSpacing: -0.4,
          ),
        ),
      ],
    );
  }
}

class _TopArtistChip extends StatelessWidget {
  const _TopArtistChip({required this.stat, this.onTap});

  final RankedArtistStat stat;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: 78,
        child: Column(
          children: [
            ClipOval(
              child: ArtworkBox(
                artworkPath: stat.artworkPath,
                size: 68,
                radius: 34,
                iconSize: 24,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              stat.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: p.textPrimary,
              ),
            ),
            Text(
              '${stat.minutes} min',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: p.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProfilePlaylistCard extends StatelessWidget {
  const _ProfilePlaylistCard({
    required this.title,
    required this.subtitle,
    this.artworkPath,
    this.customArtwork,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final String? artworkPath;
  final Widget? customArtwork;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: 112,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            customArtwork ??
                ArtworkBox(
                  artworkPath: artworkPath,
                  size: 112,
                  radius: KazuPalette.radiusCompact,
                  iconSize: 32,
                ),
            const SizedBox(height: 6),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: p.textPrimary,
              ),
            ),
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: p.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProfileAvatarCircle extends StatelessWidget {
  const _ProfileAvatarCircle({
    required this.avatarPath,
    required this.userName,
    required this.size,
  });

  final String? avatarPath;
  final String userName;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final hasFile = avatarPath != null && File(avatarPath!).existsSync();

    if (hasFile) {
      return ClipOval(
        child: Image.file(
          File(avatarPath!),
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _buildFallback(p),
        ),
      );
    }
    return _buildFallback(p);
  }

  Widget _buildFallback(KazuPalette p) {
    final trimmed = userName.trim();
    final initial = trimmed.isNotEmpty ? trimmed[0].toUpperCase() : null;

    return Container(
      width: size,
      height: size,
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
                fontSize: size * 0.42,
                fontWeight: FontWeight.w700,
                color: p.textPrimary,
              ),
            )
          : Icon(
              Icons.person_outline_rounded,
              size: size * 0.48,
              color: p.iconActive,
            ),
    );
  }
}
