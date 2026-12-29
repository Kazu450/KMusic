import '../widgets/confirm_removal.dart';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/audio_track.dart';
import '../state/music_controller.dart';
import '../theme/app_tokens.dart';
import 'artwork_box.dart';
import 'clean_bottom_sheet.dart';
import 'clean_toast.dart';
import 'track_actions_sheet.dart';

/// Compact monochrome header bar shown while multi-selecting tracks.
class TrackMultiSelectHeader extends StatelessWidget {
  const TrackMultiSelectHeader({
    super.key,
    this.borderless = false,
    required this.selectedCount,
    required this.totalCount,
    required this.onClose,
    required this.onToggleSelectAll,
  });

  final int selectedCount;
  final int totalCount;
  final VoidCallback onClose;
  final VoidCallback onToggleSelectAll;

  final bool borderless;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final allSelected = totalCount > 0 && selectedCount >= totalCount;

    return Container(
      padding: const EdgeInsets.fromLTRB(4, 2, 8, 2),
      decoration: borderless
          ? null
          : BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(KazuPalette.radiusControl),
              border: Border.all(color: p.border, width: 1),
            ),
      child: Row(
        children: [
          IconButton(
            onPressed: onClose,
            icon: Icon(Icons.close_rounded, size: 20, color: p.iconActive),
            tooltip: 'Cancel selection',
            constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              '$selectedCount selected',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: p.textPrimary,
              ),
            ),
          ),
          TextButton(
            onPressed: totalCount == 0 ? null : onToggleSelectAll,
            child: Text(allSelected ? 'Clear all' : 'Select all'),
          ),
        ],
      ),
    );
  }
}

/// Docked bottom action bar for multi-selected tracks (Play next, Queue,
/// Add to playlist, Like/Unlike, and optional Remove from playlist).
class TrackMultiSelectActionBar extends StatelessWidget {
  const TrackMultiSelectActionBar({
    super.key,
    this.borderless = false,
    required this.selectedTracks,
    required this.onDone,
    this.playlistId,
    this.isFavoritesPlaylist = false,
    this.respectSystemBottomInset = true,
  });

  final bool borderless;
  final List<AudioTrack> selectedTracks;
  final VoidCallback onDone;
  final String? playlistId;
  final bool isFavoritesPlaylist;
  final bool respectSystemBottomInset;

  Future<void> _addSelectedToPlaylist(
    BuildContext context,
    MusicController controller,
  ) async {
    final ids = selectedTracks.map((t) => t.id).toList();
    if (ids.isEmpty) return;

    final playlists = controller.playlists;
    String? targetId;
    if (playlists.isEmpty) {
      final created = await _promptNewPlaylistName(context);
      if (created != null && created.trim().isNotEmpty) {
        await controller.createPlaylist(created, initialTrackIds: ids);
        if (context.mounted) {
          showCleanToast(
            context,
            'Added ${ids.length} ${ids.length == 1 ? 'song' : 'songs'} to "${created.trim()}"',
          );
          onDone();
        }
      }
      return;
    }

    final p = context.palette;
    targetId = await showCleanOptionSheet<String>(
      context: context,
      title: 'Add ${ids.length} to Playlist',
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

    if (targetId == null || !context.mounted) return;
    if (targetId == '__new__') {
      final created = await _promptNewPlaylistName(context);
      if (created != null && created.trim().isNotEmpty) {
        await controller.createPlaylist(created, initialTrackIds: ids);
        if (context.mounted) {
          showCleanToast(
            context,
            'Added ${ids.length} ${ids.length == 1 ? 'song' : 'songs'} to "${created.trim()}"',
          );
          onDone();
        }
      }
      return;
    }

    final added = await controller.addTracksToPlaylist(targetId, ids);
    if (context.mounted) {
      showCleanToast(
        context,
        added == 0
            ? 'Already in playlist'
            : 'Added $added ${added == 1 ? 'song' : 'songs'} to playlist',
      );
      onDone();
    }
  }

  Future<String?> _promptNewPlaylistName(BuildContext context) {
    final textController = TextEditingController();
    final p = context.palette;
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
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
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final controller = context.watch<MusicController>();
    final count = selectedTracks.length;
    final allLiked =
        count > 0 && selectedTracks.every((t) => controller.isFavorite(t.id));

    final content = Container(
      decoration: borderless
          ? null
          : BoxDecoration(
              color: p.surface,
              border: Border(top: BorderSide(color: p.border, width: 1)),
            ),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _ActionItem(
            icon: Icons.playlist_play_rounded,
            label: 'Play next',
            enabled: count > 0,
            onTap: () async {
              await controller.playTracksNext(selectedTracks);
              if (context.mounted) {
                showCleanToast(
                  context,
                  'Playing $count ${count == 1 ? 'song' : 'songs'} next',
                );
                onDone();
              }
            },
          ),
          _ActionItem(
            icon: Icons.queue_music_rounded,
            label: 'Queue',
            enabled: count > 0,
            onTap: () async {
              await controller.addTracksToQueue(selectedTracks);
              if (context.mounted) {
                showCleanToast(
                  context,
                  'Added $count ${count == 1 ? 'song' : 'songs'} to queue',
                );
                onDone();
              }
            },
          ),
          _ActionItem(
            icon: Icons.playlist_add_rounded,
            label: 'Playlist',
            enabled: count > 0,
            onTap: () => _addSelectedToPlaylist(context, controller),
          ),
          if (playlistId != null && !isFavoritesPlaylist)
            _ActionItem(
              icon: Icons.remove_circle_outline_rounded,
              label: 'Remove',
              enabled: count > 0,
              onTap: () async {
                if (count > 1 &&
                        !await confirmRemoval(
                          context,
                          "Remove selected songs?",
                          "Remove $count songs from this playlist? Your audio files will stay on your device.",
                          "Remove",
                        ) ||
                    !context.mounted)
                  return;
                await controller.removeTracksFromPlaylist(
                  playlistId!,
                  selectedTracks.map((t) => t.id),
                );
                if (context.mounted) {
                  showCleanToast(
                    context,
                    'Removed $count ${count == 1 ? 'song' : 'songs'}',
                  );
                  onDone();
                }
              },
            )
          else
            _ActionItem(
              icon: allLiked
                  ? Icons.favorite_rounded
                  : Icons.favorite_border_rounded,
              label: allLiked ? 'Unlike' : 'Like',
              enabled: count > 0,
              onTap: () async {
                await controller.setFavoritesForTracks(
                  selectedTracks.map((t) => t.id),
                  !allLiked,
                );
                if (context.mounted) {
                  showCleanToast(
                    context,
                    allLiked
                        ? 'Removed $count from favorites'
                        : 'Added $count to favorites',
                  );
                  onDone();
                }
              },
            ),
        ],
      ),
    );

    if (!respectSystemBottomInset) return content;
    return BottomSheetSafeArea(extraBottom: 0, child: content);
  }
}

class _ActionItem extends StatelessWidget {
  const _ActionItem({
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final fg = enabled ? p.textPrimary : p.textMuted.withValues(alpha: 0.45);
    return Expanded(
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(KazuPalette.radiusControl),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 21, color: fg),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                softWrap: false,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
