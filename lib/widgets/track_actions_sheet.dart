import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_brand.dart';
import '../models/audio_track.dart';
import '../models/playlist.dart';
import '../screens/album_detail_screen.dart';
import '../screens/artist_detail_screen.dart';
import '../services/audio_handler.dart';
import '../state/music_controller.dart';
import '../theme/app_tokens.dart';
import 'artwork_box.dart';
import 'clean_bottom_sheet.dart';
import 'clean_toast.dart';
import 'edit_lyrics_sheet.dart';
import 'edit_metadata_sheet.dart';
import 'sleep_timer_sheet.dart';
import 'track_info_sheet.dart';

Future<void> showTrackActionsSheet(
  BuildContext context,
  AudioTrack track, {
  String? playlistId,
  bool showSleepTimer = false,
}) {
  final p = context.palette;
  final controller = context.read<MusicController>();
  final fav = controller.isFavorite(track.id);

  return showModalBottomSheet<void>(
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
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: p.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      track.displayArtists,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: p.textMuted),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: p.border),
              _ActionRow(
                icon: Icons.playlist_play_rounded,
                label: 'Play next',
                onTap: () async {
                  Navigator.pop(ctx);
                  await controller.playNext(track);
                  if (context.mounted) {
                    showCleanToast(context, 'Added next in queue');
                  }
                },
              ),
              _ActionRow(
                icon: Icons.queue_music_rounded,
                label: 'Add to queue',
                onTap: () async {
                  Navigator.pop(ctx);
                  await controller.addToQueue(track);
                  if (context.mounted) {
                    showCleanToast(context, 'Added to queue');
                  }
                },
              ),
              _ActionRow(
                icon: fav
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded,
                label: fav ? 'Remove from favorites' : 'Add to favorites',
                onTap: () async {
                  Navigator.pop(ctx);
                  await controller.toggleFavorite(track.id);
                  if (context.mounted) {
                    showCleanToast(
                      context,
                      fav ? 'Removed from favorites' : 'Added to favorites',
                    );
                  }
                },
              ),
              _ActionRow(
                icon: Icons.playlist_add_rounded,
                label: 'Add to playlist',
                onTap: () async {
                  Navigator.pop(ctx);
                  await pickPlaylistForTrack(context, track);
                },
              ),
              if (playlistId != null)
                _ActionRow(
                  icon: Icons.remove_circle_outline_rounded,
                  label: 'Remove from this playlist',
                  onTap: () async {
                    Navigator.pop(ctx);
                    await controller.removeTrackFromPlaylist(
                      playlistId,
                      track.id,
                    );
                    if (context.mounted) {
                      showCleanToast(context, 'Removed from playlist');
                    }
                  },
                ),
              _ActionRow(
                icon: Icons.album_outlined,
                label: 'Go to album',
                onTap: () {
                  Navigator.pop(ctx);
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
                    MaterialPageRoute<void>(
                      builder: (_) => AlbumDetailScreen(album: album),
                    ),
                  );
                },
              ),
              _ActionRow(
                icon: Icons.person_outline_rounded,
                label: 'Go to artist',
                onTap: () {
                  Navigator.pop(ctx);
                  unawaited(openTrackArtist(context, track));
                },
              ),
              _ActionRow(
                icon: Icons.edit_outlined,
                label: 'Edit track metadata',
                onTap: () {
                  Navigator.pop(ctx);
                  showEditTrackMetadataSheet(context, track);
                },
              ),
              _ActionRow(
                icon: Icons.lyrics_outlined,
                label: 'Edit lyrics',
                onTap: () {
                  Navigator.pop(ctx);
                  showEditLyricsSheet(context, track: track);
                },
              ),
              if (showSleepTimer)
                _ActionRow(
                  icon: Icons.timer_outlined,
                  label: controller.sleepMode != SleepTimerMode.off
                      ? 'Sleep timer (On)'
                      : 'Sleep timer',
                  onTap: () {
                    Navigator.pop(ctx);
                    showSleepTimerSheet(context);
                  },
                ),
              _ActionRow(
                icon: Icons.info_outline_rounded,
                label: 'Audio specifications',
                onTap: () {
                  Navigator.pop(ctx);
                  showTrackInfoSheet(context, track);
                },
              ),
              Divider(height: 1, color: p.border),
              _ActionRow(
                icon: Icons.delete_outline_rounded,
                label: 'Delete from device',
                onTap: () {
                  Navigator.pop(ctx);
                  unawaited(
                    _confirmDeleteFromDevice(context, controller, track),
                  );
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      );
    },
  );
}

Future<void> _confirmDeleteFromDevice(
  BuildContext context,
  MusicController controller,
  AudioTrack track,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Delete from device?'),
      content: AppWordmark(
        prefix:
            'Permanently delete "${track.title}" from this device? '
            'It will also be removed from your ',
        suffix: ' library and playlists.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Delete file'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;
  final result = await controller.deleteTrackFromDevice(track);
  if (!context.mounted) return;
  showCleanToast(
    context,
    result.error ??
        (result.deleted ? 'Deleted from device' : 'Could not delete the file'),
  );
}

Future<void> openTrackArtist(BuildContext context, AudioTrack track) async {
  final controller = context.read<MusicController>();
  final candidates = track.artistCredits.toList();
  String? selectedId = candidates.firstOrNull?.id;

  if (candidates.length > 1) {
    unawaited(
      controller.ensureArtistPhotosFetched(
        candidates.map((credit) => credit.name).toList(),
      ),
    );
    final p = context.palette;
    final picked = await showModalBottomSheet<String>(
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
              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(left: 4, bottom: 10),
                      child: Text(
                        'Artists',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: p.textPrimary,
                        ),
                      ),
                    ),
                    ...candidates.map((credit) {
                      final photoPath = ctrl.artistById(credit.id)?.artworkPath;
                      final hasPhoto =
                          photoPath != null && photoPath.isNotEmpty;
                      return InkWell(
                        onTap: () => Navigator.pop(ctx, credit.id),
                        borderRadius: BorderRadius.circular(
                          KazuPalette.radiusCompact,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 8,
                          ),
                          child: Row(
                            children: [
                              hasPhoto
                                  ? ArtworkBox(
                                      artworkPath: photoPath,
                                      size: 44,
                                      radius: 22,
                                      iconSize: 20,
                                    )
                                  : Container(
                                      width: 44,
                                      height: 44,
                                      decoration: BoxDecoration(
                                        color: p.subtle,
                                        shape: BoxShape.circle,
                                      ),
                                      child: Icon(
                                        Icons.person_rounded,
                                        size: 20,
                                        color: p.iconIdle,
                                      ),
                                    ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  credit.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: p.textPrimary,
                                  ),
                                ),
                              ),
                              Icon(
                                Icons.chevron_right_rounded,
                                size: 18,
                                color: p.iconIdle,
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
    if (picked == null || !context.mounted) return;
    selectedId = picked;
  }

  final artist = selectedId == null ? null : controller.artistById(selectedId);
  if (artist == null) return;
  Navigator.push(
    context,
    MaterialPageRoute<void>(builder: (_) => ArtistDetailScreen(artist: artist)),
  );
}

String? resolvePlaylistCoverPath(
  MusicController controller,
  Playlist playlist,
) {
  final custom = playlist.artworkPath;
  if (custom != null && custom.isNotEmpty && File(custom).existsSync()) {
    return custom;
  }
  for (final t in controller.tracksForPlaylist(playlist)) {
    final a = t.artworkPath;
    if (a != null && a.isNotEmpty && File(a).existsSync()) return a;
  }
  return null;
}

Future<void> pickPlaylistForTrack(
  BuildContext context,
  AudioTrack track,
) async {
  final p = context.palette;
  final controller = context.read<MusicController>();
  final playlists = controller.playlists;
  if (playlists.isEmpty) {
    final created = await _showCreatePlaylistDialog(context);
    if (created != null && created.trim().isNotEmpty) {
      await controller.createPlaylist(created, initialTrackIds: [track.id]);
      if (context.mounted) {
        showCleanToast(context, 'Added to "$created"');
      }
    }
    return;
  }

  final selectedId = await showCleanOptionSheet<String>(
    context: context,
    title: 'Add to Playlist',
    options: [
      ...playlists.map(
        (pl) => CleanSheetOption<String>(
          value: pl.id,
          label: pl.name,
          subtitle: '${pl.trackIds.length} tracks',
          leading: ArtworkBox(
            artworkPath: resolvePlaylistCoverPath(controller, pl),
            size: 42,
            radius: KazuPalette.radiusCompact,
            iconSize: 18,
          ),
        ),
      ),
      CleanSheetOption<String>(
        value: '__new__',
        label: 'Create new playlist',
        leading: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: p.subtle,
            borderRadius: BorderRadius.circular(KazuPalette.radiusCompact),
          ),
          child: Icon(Icons.add_rounded, size: 20, color: p.iconActive),
        ),
      ),
    ],
  );

  if (selectedId == null || !context.mounted) return;
  if (selectedId == '__new__') {
    final created = await _showCreatePlaylistDialog(context);
    if (created != null && created.trim().isNotEmpty) {
      await controller.createPlaylist(created, initialTrackIds: [track.id]);
      if (context.mounted) {
        showCleanToast(context, 'Added to "$created"');
      }
    }
    return;
  }

  await controller.addTrackToPlaylist(selectedId, track.id);
  if (context.mounted) {
    showCleanToast(context, 'Added to playlist');
  }
}

Future<String?> _showCreatePlaylistDialog(BuildContext context) {
  final textController = TextEditingController();
  final p = context.palette;
  return showDialog<String>(
    context: context,
    builder: (ctx) {
      return AlertDialog(
        title: Text(
          'New Playlist',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: p.textPrimary,
          ),
        ),
        content: TextField(
          controller: textController,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Playlist name'),
          onSubmitted: (val) => Navigator.pop(ctx, val),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, textController.text),
            child: const Text('Create'),
          ),
        ],
      );
    },
  );
}

class _ActionRow extends StatelessWidget {
  const _ActionRow({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      onTap: onTap,
      child: Container(
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Row(
          children: [
            Icon(icon, size: 18, color: p.textMuted),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: p.textPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
