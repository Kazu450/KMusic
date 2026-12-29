import '../widgets/confirm_removal.dart';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/audio_track.dart';
import '../state/music_controller.dart';
import '../theme/app_tokens.dart';
import '../widgets/clean_toast.dart';
import '../widgets/collection_controls.dart';
import '../widgets/empty_state_view.dart';
import 'playlist_detail_screen.dart';

class PlaylistsScreen extends StatelessWidget {
  const PlaylistsScreen({super.key});

  Future<void> _createPlaylist(
    BuildContext context,
    MusicController controller,
  ) async {
    final textController = TextEditingController();
    final p = context.palette;
    final name = await showDialog<String>(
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

    if (name != null && name.trim().isNotEmpty && context.mounted) {
      await controller.createPlaylist(name);
      if (context.mounted) {
        showCleanToast(context, 'Created "${name.trim()}"');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Consumer<MusicController>(
      builder: (context, controller, _) {
        final favorites = controller.favoriteTracks;
        final favoritesCount = favorites.length;
        final playlists = controller.sortedPlaylists;
        final viewMode = controller.collectionViewMode('playlists');
        final sortField = controller.collectionSortField('playlists');
        String? firstArt(List<AudioTrack> list) {
          for (final t in list) {
            if (t.artworkPath != null && t.artworkPath!.isNotEmpty) {
              return t.artworkPath;
            }
          }
          return null;
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 10, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Playlists',
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w700,
                            color: p.textPrimary,
                            letterSpacing: -0.4,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${playlists.length + 1} collections',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: p.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => _createPlaylist(context, controller),
                    icon: Icon(Icons.add_rounded, color: p.iconActive),
                    tooltip: 'Create playlist',
                  ),
                ],
              ),
            ),
            CollectionControlsBar(
              sortField: sortField,
              sortOptions: const [
                CollectionSortField.recents,
                CollectionSortField.recentlyAdded,
                CollectionSortField.alphabetical,
                CollectionSortField.mostTracks,
              ],
              viewMode: viewMode,
              sheetTitle: 'Sort Playlists By',
              onSelectSort: (f) =>
                  controller.setCollectionSortField('playlists', f),
              onToggleViewMode: () =>
                  controller.toggleCollectionViewMode('playlists'),
            ),
            Expanded(
              child: viewMode == CollectionViewMode.grid
                  ? ThreeColumnCollectionGrid(
                      itemCount: playlists.length + 1,
                      itemBuilder: (context, index) {
                        if (index == 0) {
                          return CollectionGridTile(
                            title: 'Favorites',
                            subtitle: '$favoritesCount tracks',
                            artworkPath: firstArt(favorites),
                            fallbackIcon: Icons.favorite_rounded,
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute<void>(
                                builder: (_) => const PlaylistDetailScreen(
                                  playlistId: 'favorites',
                                  isFavorites: true,
                                ),
                              ),
                            ),
                          );
                        }
                        final pl = playlists[index - 1];
                        final plTracks = controller.tracksForPlaylist(pl);
                        return CollectionGridTile(
                          title: pl.name,
                          subtitle: '${plTracks.length} tracks',
                          artworkPath: firstArt(plTracks),
                          fallbackIcon: Icons.queue_music_rounded,
                          onTap: () {
                            controller.markPlaylistPlayed(pl.id);
                            Navigator.push(
                              context,
                              MaterialPageRoute<void>(
                                builder: (_) =>
                                    PlaylistDetailScreen(playlistId: pl.id),
                              ),
                            );
                          },
                        );
                      },
                    )
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                      children: [
                        _PlaylistCard(
                          title: 'Favorites',
                          subtitle: '$favoritesCount tracks',
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute<void>(
                              builder: (_) => const PlaylistDetailScreen(
                                playlistId: 'favorites',
                                isFavorites: true,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        if (playlists.isEmpty)
                          EmptyStateView(
                            title: 'No custom playlists yet',
                            description: 'Organize your FLAC and MP3 tracks into custom playlists for focused listening.',
                            primaryLabel: 'Create playlist',
                            onPrimaryPressed: () =>
                                _createPlaylist(context, controller),
                          )
                        else
                          ...playlists.map((pl) {
                            final count = controller
                                .tracksForPlaylist(pl)
                                .length;
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: _PlaylistCard(
                                title: pl.name,
                                subtitle: '$count tracks',
                                onTap: () {
                                  controller.markPlaylistPlayed(pl.id);
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute<void>(
                                      builder: (_) => PlaylistDetailScreen(
                                        playlistId: pl.id,
                                      ),
                                    ),
                                  );
                                },
                                onDelete: () async {
                                  if (!await confirmRemoval(
                                        context,
                                        "Delete playlist?",
                                        "Delete ${pl.name} and its track list? Your audio files will stay on your device.",
                                        "Delete",
                                      ) ||
                                      !context.mounted)
                                    return;
                                  await controller.deletePlaylist(pl.id);
                                  if (context.mounted) {
                                    showCleanToast(
                                      context,
                                      'Deleted "${pl.name}"',
                                    );
                                  }
                                },
                              ),
                            );
                          }),
                      ],
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _PlaylistCard extends StatelessWidget {
  const _PlaylistCard({
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.onDelete,
  });

  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(KazuPalette.radiusCompact),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: p.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 12, color: p.textMuted),
                  ),
                ],
              ),
            ),
            if (onDelete != null)
              IconButton(
                onPressed: onDelete,
                icon: Icon(
                  Icons.delete_outline_rounded,
                  size: 18,
                  color: p.iconIdle,
                ),
                tooltip: 'Delete playlist',
              ),
            Icon(Icons.chevron_right_rounded, color: p.iconIdle, size: 18),
          ],
        ),
      ),
    );
  }
}
