import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/audio_track.dart';
import '../state/music_controller.dart';
import '../theme/app_tokens.dart';
import '../widgets/artwork_box.dart';
import '../widgets/clean_bottom_sheet.dart';
import '../widgets/clean_toast.dart';
import '../widgets/collection_controls.dart';
import '../widgets/empty_state_view.dart';
import '../widgets/error_state_card.dart';
import '../widgets/multi_select_bar.dart';
import '../widgets/loading_status.dart';
import '../widgets/playback_buttons.dart';
import '../widgets/skeleton_list.dart';
import '../widgets/swipe_to_queue_tile.dart';
import '../widgets/track_actions_sheet.dart';
import '../widgets/track_tile.dart';
import 'album_detail_screen.dart';
import 'artist_detail_screen.dart';
import 'collection_detail_screen.dart';
import 'playlist_detail_screen.dart';

enum _LibraryTab {
  songs('Songs'),
  playlists('Playlists'),
  albums('Albums'),
  artists('Artists'),
  folders('Folders');

  const _LibraryTab(this.label);
  final String label;
}

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});

  @override
  LibraryScreenState createState() => LibraryScreenState();
}

class LibraryScreenState extends State<LibraryScreen> {
  _LibraryTab _tab = _LibraryTab.songs;
  final Set<String> _selectedSongIds = <String>{};
  final ScrollController _songsScrollController = ScrollController();

  @override
  void dispose() {
    _songsScrollController.dispose();
    super.dispose();
  }

  bool get _isSelectingSongs => _selectedSongIds.isNotEmpty;

  bool handleBack() {
    if (_isSelectingSongs) {
      _clearSongSelection();
      return true;
    }
    if (_tab == _LibraryTab.songs) return false;
    setState(() => _tab = _LibraryTab.songs);
    return true;
  }

  void _toggleSongSelection(String id) {
    setState(() {
      if (_selectedSongIds.contains(id)) {
        _selectedSongIds.remove(id);
      } else {
        _selectedSongIds.add(id);
      }
    });
  }

  void _clearSongSelection() {
    if (_selectedSongIds.isEmpty) return;
    setState(() => _selectedSongIds.clear());
  }

  Future<void> _handleScan(MusicController controller) async {
    final added = await controller.scanDeviceMusic();
    if (!mounted) return;
    if (added < 0) {
      showCleanToast(context, 'Permission or folder scan failed');
    } else if (added == 0) {
      showCleanToast(context, 'Library is up to date');
    } else {
      showCleanToast(context, 'Added $added audio tracks');
    }
  }

  Future<void> _handleImport(MusicController controller) async {
    final added = await controller.importAudioFiles();
    if (!mounted) return;
    if (added < 0) {
      showCleanToast(context, 'Could not import selected files');
    } else if (added > 0) {
      showCleanToast(context, 'Imported $added audio tracks');
    }
  }

  Future<void> _handleAddFolder(MusicController controller) async {
    final added = await controller.addAndScanFolder();
    if (!mounted) return;
    if (added < 0) {
      showCleanToast(context, 'Failed to scan selected folder');
    } else if (added > 0) {
      showCleanToast(context, 'Added $added tracks from folder');
    }
  }

  Future<void> _createPlaylist(MusicController controller) async {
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

    if (name != null && name.trim().isNotEmpty && mounted) {
      await controller.createPlaylist(name);
      if (mounted) {
        showCleanToast(context, 'Created "${name.trim()}"');
      }
    }
  }

  Future<void> _showSortSheet(MusicController controller) async {
    final picked = await showCleanOptionSheet<LibrarySortField>(
      context: context,
      title: 'Sort Songs By',
      selectedValue: controller.sortField,
      options: LibrarySortField.values
          .map(
            (f) => CleanSheetOption<LibrarySortField>(value: f, label: f.label),
          )
          .toList(),
    );
    if (picked == null) return;
    final asc = picked == controller.sortField
        ? !controller.sortAscending
        : true;
    await controller.setSort(picked, ascending: asc);
    if (mounted && picked == LibrarySortField.custom) {
      await _editCustomOrder(controller, 'songs');
    }
  }

  Future<void> _editCustomOrder(
    MusicController controller,
    String section,
  ) async {
    final entries = switch (section) {
      'songs' => controller.filteredSortedTracks.map(
        (item) =>
            (id: item.id, title: item.title, subtitle: item.displayArtists),
      ),
      'playlists' => controller.sortedPlaylists.map(
        (item) => (id: item.id, title: item.name, subtitle: ''),
      ),
      'albums' => controller.visibleSortedAlbums.map(
        (item) => (
          id: item.identityKey,
          title: item.name,
          subtitle: item.displayArtist,
        ),
      ),
      'artists' => controller.sortedArtists.map(
        (item) => (id: item.id, title: item.name, subtitle: ''),
      ),
      _ => const <({String id, String title, String subtitle})>[],
    };
    final items = entries.toList();
    if (items.isEmpty) return;

    final order = await showModalBottomSheet<List<String>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: context.palette.surface,
      builder: (context) => FractionallySizedBox(
        heightFactor: 0.85,
        child: BottomSheetSafeArea(
          child: StatefulBuilder(
            builder: (context, setSheetState) => Column(
              children: [
                ListTile(
                  title: const Text('Custom order'),
                  subtitle: const Text(
                    'Drag the handles to rearrange this list.',
                  ),
                  trailing: TextButton(
                    onPressed: () => Navigator.pop(
                      context,
                      items.map((item) => item.id).toList(),
                    ),
                    child: const Text('Save'),
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: ReorderableListView.builder(
                    buildDefaultDragHandles: false,
                    itemCount: items.length,
                    itemBuilder: (context, index) {
                      final item = items[index];
                      return ListTile(
                        key: ValueKey(item.id),
                        title: Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: item.subtitle.isEmpty
                            ? null
                            : Text(
                                item.subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                        trailing: ReorderableDragStartListener(
                          index: index,
                          child: const Padding(
                            padding: EdgeInsets.all(12),
                            child: Icon(Icons.drag_handle_rounded),
                          ),
                        ),
                      );
                    },
                    onReorderItem: (from, to) => setSheetState(() {
                      items.insert(to, items.removeAt(from));
                    }),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (order != null) await controller.saveCustomLibraryOrder(section, order);
  }

  Future<void> _selectCollectionSort(
    MusicController controller,
    String section,
    CollectionSortField field,
  ) async {
    await controller.setCollectionSortField(section, field);
    if (mounted && field == CollectionSortField.custom) {
      await _editCustomOrder(controller, section);
    }
  }

  Widget _reorderButton(MusicController controller, String section) =>
      IconButton(
        onPressed: () => _editCustomOrder(controller, section),
        tooltip: 'Rearrange $section',
        icon: const Icon(Icons.drag_handle_rounded, size: 20),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final noPressOverlay = WidgetStateProperty.resolveWith<Color?>(
      (states) =>
          states.contains(WidgetState.pressed) ? Colors.transparent : null,
    );
    return Theme(
      data: theme.copyWith(
        splashFactory: NoSplash.splashFactory,
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
        iconButtonTheme: IconButtonThemeData(
          style: (theme.iconButtonTheme.style ?? const ButtonStyle()).copyWith(
            overlayColor: noPressOverlay,
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: (theme.textButtonTheme.style ?? const ButtonStyle()).copyWith(
            overlayColor: noPressOverlay,
          ),
        ),
      ),
      child: _buildLibrary(context),
    );
  }

  Widget _buildLibrary(BuildContext context) {
    final p = context.palette;
    return Consumer<MusicController>(
      builder: (context, controller, _) {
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
                          'Your Library',
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w700,
                            color: p.textPrimary,
                            letterSpacing: -0.4,
                          ),
                        ),
                        const SizedBox(height: 2),
                        if (controller.isImporting)
                          const LoadingStatus(label: 'Importing audio files…')
                        else if (controller.isScanning)
                          const LoadingStatus(
                            label: 'Scanning local audio files…',
                          )
                        else
                          Text(
                            '${controller.allTracks.length} tracks · ${controller.playlists.length + 1} playlists',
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
                    onPressed: () => _createPlaylist(controller),
                    icon: Icon(Icons.playlist_add_rounded, color: p.iconActive),
                    tooltip: 'Create playlist',
                  ),
                ],
              ),
            ),
            SizedBox(
              height: 30 + MediaQuery.textScalerOf(context).scale(14) * 1.4,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: _LibraryTab.values.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (_, idx) {
                  final t = _LibraryTab.values[idx];
                  final active = _tab == t;
                  return Semantics(
                    selected: active,
                    button: true,
                    child: InkResponse(
                      onTap: () => setState(() {
                        _tab = t;
                        if (t != _LibraryTab.songs) _selectedSongIds.clear();
                      }),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const SizedBox(height: 8),
                            Text(
                              t.label,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: active ? p.textPrimary : p.textMuted,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Container(
                              width: active ? 24 : 0,
                              height: 2,
                              color: p.brandAccent,
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 10),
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
    if (_tab == _LibraryTab.playlists) {
      return _buildPlaylistsTab(context, p, controller);
    }
    if (_tab == _LibraryTab.folders) {
      return _buildFoldersTab(context, p, controller);
    }

    switch (controller.viewState) {
      case LibraryViewState.loading:
        return const SkeletonList();
      case LibraryViewState.error:
        return ErrorStateCard(
          borderless: true,
          message: controller.errorMessage ?? 'Failed to load music files.',
          onRetry: () => controller.scanDeviceMusic(),
        );
      case LibraryViewState.empty:
        return EmptyStateView(
          borderless: true,
          title: 'Your music library is empty',
          description: 'Scan your device Music and Downloads folders or import FLAC, MP3, WAV, M4A, OGG, and OPUS files directly.',
          primaryLabel: 'Import files',
          onPrimaryPressed: () => _handleImport(controller),
          secondaryLabel: 'Scan device',
          onSecondaryPressed: () => _handleScan(controller),
        );
      case LibraryViewState.data:
        switch (_tab) {
          case _LibraryTab.songs:
            return _buildSongsList(context, p, controller);
          case _LibraryTab.albums:
            return _buildAlbumsList(context, p, controller);
          case _LibraryTab.artists:
            return _buildArtistsList(context, p, controller);
          case _LibraryTab.playlists:
          case _LibraryTab.folders:
            return const SizedBox.shrink();
        }
    }
  }

  Widget _buildSongsList(
    BuildContext context,
    KazuPalette p,
    MusicController controller,
  ) {
    final tracks = controller.filteredSortedTracks;
    final currentId = controller.currentTrack?.id;
    final selectedTracks = _isSelectingSongs
        ? tracks.where((t) => _selectedSongIds.contains(t.id)).toList()
        : const <AudioTrack>[];

    return Column(
      children: [
        if (_isSelectingSongs)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: TrackMultiSelectHeader(
              borderless: true,
              selectedCount: selectedTracks.length,
              totalCount: tracks.length,
              onClose: _clearSongSelection,
              onToggleSelectAll: () {
                setState(() {
                  if (selectedTracks.length >= tracks.length) {
                    _selectedSongIds.clear();
                  } else {
                    _selectedSongIds
                      ..clear()
                      ..addAll(tracks.map((t) => t.id));
                  }
                });
              },
            ),
          ),
        Expanded(
          key: const ValueKey('library_songs_list_expanded'),
          child: ListView.separated(
            key: const PageStorageKey<String>('library_songs_list'),
            controller: _songsScrollController,
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
            itemCount: tracks.length + (_isSelectingSongs ? 0 : 1),
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              if (!_isSelectingSongs && index == 0) {
                return Row(
                  children: [
                    InkWell(
                      onTap: () => _showSortSheet(controller),
                      borderRadius: BorderRadius.circular(
                        KazuPalette.radiusCompact,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 10,
                        ),
                        child: Row(
                          children: [
                            Text(
                              controller.sortField.label,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: p.textPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (controller.sortField == LibrarySortField.custom)
                      _reorderButton(controller, 'songs')
                    else
                      _SortDirectionButton(
                        ascending: controller.sortAscending,
                        onPressed: () => controller.setSort(
                          controller.sortField,
                          ascending: !controller.sortAscending,
                        ),
                      ),
                    const Spacer(),
                    ShuffleButton(
                      borderless: true,
                      active: controller.isContextShuffled(
                        PlaybackSource.songsKey,
                      ),
                      onPressed: () => controller.toggleContextShuffle(
                        PlaybackSource.songsKey,
                      ),
                    ),
                    const SizedBox(width: 10),
                    CircularPlayPauseButton(
                      isPlaying:
                          controller.isPlaying &&
                          currentId != null &&
                          tracks.any((t) => t.id == currentId),
                      size: 42,
                      iconSize: 22,
                      onPressed: tracks.isEmpty
                          ? null
                          : () {
                              final playingSongs =
                                  controller.isPlaying &&
                                  currentId != null &&
                                  tracks.any((t) => t.id == currentId);
                              if (playingSongs) {
                                controller.togglePlayPause();
                              } else {
                                controller.playTracks(
                                  tracks,
                                  pickRandomStartWhenShuffled: true,
                                  source: const PlaybackSource(
                                    label: 'PLAYING FROM LIBRARY',
                                    title: 'Songs',
                                    contextKey: PlaybackSource.songsKey,
                                  ),
                                );
                              }
                            },
                    ),
                  ],
                );
              }

              final trackIdx = _isSelectingSongs ? index : index - 1;
              final track = tracks[trackIdx];
              final selected = _selectedSongIds.contains(track.id);
              return TrackTile(
                borderless: true,
                track: track,
                isActive: track.id == currentId,
                isPlaying: controller.isPlaying,
                selectionMode: _isSelectingSongs,
                isSelected: selected,
                onTap: () {
                  if (_isSelectingSongs) {
                    _toggleSongSelection(track.id);
                  } else {
                    controller.playTracks(
                      tracks,
                      initialIndex: trackIdx,
                      source: const PlaybackSource(
                        label: 'PLAYING FROM LIBRARY',
                        title: 'Songs',
                        contextKey: PlaybackSource.songsKey,
                      ),
                    );
                  }
                },
                onLongPress: () {
                  HapticFeedback.selectionClick();
                  _toggleSongSelection(track.id);
                },
                onSwipeQueue: () =>
                    queueTrackWithToast(context, controller, track),
                onMoreTap: () => showTrackActionsSheet(context, track),
              );
            },
          ),
        ),
        if (_isSelectingSongs)
          TrackMultiSelectActionBar(
            borderless: true,
            selectedTracks: selectedTracks,
            onDone: _clearSongSelection,
            respectSystemBottomInset: false,
          ),
      ],
    );
  }

  static const _playlistSortOptions = [
    CollectionSortField.recents,
    CollectionSortField.recentlyAdded,
    CollectionSortField.alphabetical,
    CollectionSortField.mostTracks,
    CollectionSortField.custom,
  ];

  static const _albumSortOptions = [
    CollectionSortField.recents,
    CollectionSortField.recentlyAdded,
    CollectionSortField.alphabetical,
    CollectionSortField.artist,
    CollectionSortField.mostTracks,
    CollectionSortField.custom,
  ];

  static const _artistSortOptions = [
    CollectionSortField.recents,
    CollectionSortField.recentlyAdded,
    CollectionSortField.alphabetical,
    CollectionSortField.mostTracks,
    CollectionSortField.custom,
  ];

  String? _firstArtworkPath(List<AudioTrack> tracks) {
    for (final t in tracks) {
      if (t.artworkPath != null && t.artworkPath!.isNotEmpty) {
        return t.artworkPath;
      }
    }
    return null;
  }

  Widget _buildPlaylistsTab(
    BuildContext context,
    KazuPalette p,
    MusicController controller,
  ) {
    final playlists = controller.sortedPlaylists;
    final favorites = controller.favoriteTracks;
    final favoritesCount = favorites.length;
    final viewMode = controller.collectionViewMode('playlists');
    final sortField = controller.collectionSortField('playlists');

    void openFavorites() {
      Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => const PlaylistDetailScreen(
            playlistId: 'favorites',
            isFavorites: true,
          ),
        ),
      );
    }

    Future<void> confirmDeletePlaylist(String id, String name) async {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(
            'Delete playlist?',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: p.textPrimary,
            ),
          ),
          content: Text(
            'Remove "$name" from your playlists? Your audio files on device will not be deleted.',
            style: TextStyle(fontSize: 13, color: p.textMuted, height: 1.4),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(ctx).colorScheme.error,
              ),
              child: const Text('Delete'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      await controller.deletePlaylist(id);
      if (context.mounted) {
        showCleanToast(context, 'Deleted "$name"');
      }
    }

    final showLikedSongs = favoritesCount > 0;

    return Column(
      children: [
        CollectionControlsBar(
          sortField: sortField,
          sortOptions: _playlistSortOptions,
          viewMode: viewMode,
          sheetTitle: 'Sort Playlists By',
          sortDirectionButton: sortField == CollectionSortField.custom
              ? _reorderButton(controller, 'playlists')
              : _SortDirectionButton(
                  ascending: controller.collectionSortAscending('playlists'),
                  onPressed: () =>
                      controller.toggleCollectionSortDirection('playlists'),
                ),
          onSelectSort: (field) =>
              _selectCollectionSort(controller, 'playlists', field),
          onToggleViewMode: () =>
              controller.toggleCollectionViewMode('playlists'),
        ),
        Expanded(
          child: !showLikedSongs && playlists.isEmpty
              ? EmptyStateView(
                  borderless: true,
                  title: 'No playlists yet',
                  description: 'Create a custom playlist or like songs to see them here.',
                  primaryLabel: 'Create playlist',
                  onPrimaryPressed: () => _createPlaylist(controller),
                )
              : viewMode == CollectionViewMode.grid
              ? ThreeColumnCollectionGrid(
                  itemCount: playlists.length + (showLikedSongs ? 1 : 0),
                  itemBuilder: (context, index) {
                    if (showLikedSongs && index == 0) {
                      return CollectionGridTile(
                        title: 'Liked Songs',
                        subtitle: '$favoritesCount tracks',
                        customArtworkBuilder: (size, radius) =>
                            LikedSongsArtwork(size: size, radius: radius),
                        onTap: openFavorites,
                      );
                    }
                    final pl = playlists[showLikedSongs ? index - 1 : index];
                    final plTracks = controller.tracksForPlaylist(pl);
                    return CollectionGridTile(
                      title: pl.name,
                      subtitle: '${plTracks.length} tracks',
                      artworkPath:
                          pl.artworkPath ?? _firstArtworkPath(plTracks),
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
                      onLongPress: () => confirmDeletePlaylist(pl.id, pl.name),
                    );
                  },
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                  children: [
                    if (showLikedSongs) ...[
                      _CollectionRowCard(
                        title: 'Liked Songs',
                        subtitle: '$favoritesCount tracks',
                        customArtwork: const LikedSongsArtwork(
                          size: 46,
                          radius: KazuPalette.radiusControl,
                        ),
                        onTap: openFavorites,
                      ),
                      const SizedBox(height: 8),
                    ],
                    if (playlists.isEmpty)
                      EmptyStateView(
                        borderless: true,
                        title: 'No custom playlists yet',
                        description: 'Organize your FLAC and MP3 tracks into custom playlists for focused listening.',
                        primaryLabel: 'Create playlist',
                        onPrimaryPressed: () => _createPlaylist(controller),
                      )
                    else
                      ...playlists.map((pl) {
                        final plTracks = controller.tracksForPlaylist(pl);
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: _CollectionRowCard(
                            title: pl.name,
                            subtitle: '${plTracks.length} tracks',
                            artworkPath:
                                pl.artworkPath ?? _firstArtworkPath(plTracks),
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
                            onDelete: () =>
                                confirmDeletePlaylist(pl.id, pl.name),
                          ),
                        );
                      }),
                  ],
                ),
        ),
      ],
    );
  }

  Future<void> _showAlbumLongPressMenu(
    BuildContext context,
    MusicController controller,
    AlbumGroup album,
  ) async {
    final action = await showCleanOptionSheet<String>(
      context: context,
      title: album.name,
      options: const [
        CleanSheetOption<String>(
          value: 'hide',
          label: 'Hide from Albums',
          subtitle: 'Keep songs in your library, but hide this album here',
        ),
      ],
    );
    if (!context.mounted || action != 'hide') return;
    await controller.hideAlbumFromLibrary(album);
    if (context.mounted) {
      showCleanToast(context, 'Hidden "${album.name}" from Albums');
    }
  }

  Future<void> _showHiddenAlbumsSheet(
    BuildContext context,
    MusicController controller,
  ) async {
    final p = context.palette;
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
              final hidden = ctrl.hiddenAlbums;
              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Hidden Albums',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: p.textPrimary,
                            ),
                          ),
                        ),
                        if (hidden.isNotEmpty)
                          TextButton(
                            onPressed: () async {
                              await ctrl.unhideAllAlbums();
                              if (ctx.mounted) Navigator.pop(ctx);
                              if (context.mounted) {
                                showCleanToast(context, 'Restored all albums');
                              }
                            },
                            child: const Text('Unhide all'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (hidden.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 20),
                        child: Text(
                          'No hidden albums.',
                          style: TextStyle(fontSize: 13, color: p.textMuted),
                        ),
                      )
                    else
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 360),
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: hidden.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (_, idx) {
                            final album = hidden[idx];
                            return Row(
                              children: [
                                ArtworkBox(
                                  artworkPath: album.artworkPath,
                                  size: 44,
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
                                        album.name,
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
                                        album.displayArtist,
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
                                TextButton(
                                  onPressed: () async {
                                    await ctrl.unhideAlbumFromLibrary(album);
                                    if (context.mounted) {
                                      showCleanToast(
                                        context,
                                        'Restored "${album.name}"',
                                      );
                                    }
                                  },
                                  child: const Text('Unhide'),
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
        );
      },
    );
  }

  Widget _buildAlbumsList(
    BuildContext context,
    KazuPalette p,
    MusicController controller,
  ) {
    final albums = controller.visibleSortedAlbums;
    final hiddenCount = controller.hiddenAlbums.length;
    final viewMode = controller.collectionViewMode('albums');
    final sortField = controller.collectionSortField('albums');

    return Column(
      children: [
        CollectionControlsBar(
          sortField: sortField,
          sortOptions: _albumSortOptions,
          viewMode: viewMode,
          sheetTitle: 'Sort Albums By',
          sortDirectionButton: sortField == CollectionSortField.custom
              ? _reorderButton(controller, 'albums')
              : _SortDirectionButton(
                  ascending: controller.collectionSortAscending('albums'),
                  onPressed: () =>
                      controller.toggleCollectionSortDirection('albums'),
                ),
          onSelectSort: (field) =>
              _selectCollectionSort(controller, 'albums', field),
          onToggleViewMode: () => controller.toggleCollectionViewMode('albums'),
          trailing: hiddenCount > 0
              ? IconButton(
                  onPressed: () => _showHiddenAlbumsSheet(context, controller),
                  icon: Icon(
                    Icons.visibility_off_outlined,
                    size: 19,
                    color: p.iconIdle,
                  ),
                  tooltip: 'Hidden albums ($hiddenCount)',
                  constraints: const BoxConstraints(
                    minWidth: 40,
                    minHeight: 40,
                  ),
                )
              : null,
        ),
        Expanded(
          child: albums.isEmpty && hiddenCount > 0
              ? EmptyStateView(
                  borderless: true,
                  title: 'All albums are hidden',
                  description:
                      'You have $hiddenCount hidden ${hiddenCount == 1 ? 'album' : 'albums'}. Restore any album to show it here again.',
                  primaryLabel: 'Hidden albums',
                  onPrimaryPressed: () =>
                      _showHiddenAlbumsSheet(context, controller),
                )
              : viewMode == CollectionViewMode.grid
              ? ThreeColumnCollectionGrid(
                  itemCount: albums.length,
                  itemBuilder: (context, index) {
                    final album = albums[index];
                    return CollectionGridTile(
                      title: album.name,
                      subtitle: album.displayArtist,
                      artworkPath: album.artworkPath,
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => AlbumDetailScreen(album: album),
                        ),
                      ),
                      onLongPress: () =>
                          _showAlbumLongPressMenu(context, controller, album),
                    );
                  },
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                  itemCount: albums.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final album = albums[index];
                    return InkWell(
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => AlbumDetailScreen(album: album),
                        ),
                      ),
                      onLongPress: () =>
                          _showAlbumLongPressMenu(context, controller, album),
                      borderRadius: BorderRadius.circular(
                        KazuPalette.radiusCompact,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 6,
                        ),
                        child: Row(
                          children: [
                            ArtworkBox(
                              artworkPath: album.artworkPath,
                              size: 52,
                              radius: KazuPalette.radiusCompact,
                              iconSize: 20,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    album.name,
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
                                    album.effectiveGenre != null
                                        ? '${album.displayArtist} · ${album.effectiveGenre}'
                                        : album.displayArtist,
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
                            Text(
                              album.isSingle
                                  ? 'Single'
                                  : '${album.releaseType} · ${album.trackCountLabel}',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                color: p.textMuted,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Icon(
                              Icons.chevron_right_rounded,
                              color: p.iconIdle,
                              size: 18,
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildArtistsList(
    BuildContext context,
    KazuPalette p,
    MusicController controller,
  ) {
    final artists = controller.sortedArtists;
    final viewMode = controller.collectionViewMode('artists');
    final sortField = controller.collectionSortField('artists');

    return Column(
      children: [
        CollectionControlsBar(
          sortField: sortField,
          sortOptions: _artistSortOptions,
          viewMode: viewMode,
          sheetTitle: 'Sort Artists By',
          sortDirectionButton: sortField == CollectionSortField.custom
              ? _reorderButton(controller, 'artists')
              : _SortDirectionButton(
                  ascending: controller.collectionSortAscending('artists'),
                  onPressed: () =>
                      controller.toggleCollectionSortDirection('artists'),
                ),
          onSelectSort: (field) =>
              _selectCollectionSort(controller, 'artists', field),
          onToggleViewMode: () =>
              controller.toggleCollectionViewMode('artists'),
        ),
        Expanded(
          child: viewMode == CollectionViewMode.grid
              ? ThreeColumnCollectionGrid(
                  itemCount: artists.length,
                  itemBuilder: (context, index) {
                    final artist = artists[index];
                    return CollectionGridTile(
                      title: artist.name,
                      subtitle: '${artist.tracks.length} tracks',
                      artworkPath: artist.artworkPath,
                      fallbackIcon: Icons.person_rounded,
                      isCircular: true,
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => ArtistDetailScreen(artist: artist),
                        ),
                      ),
                    );
                  },
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                  itemCount: artists.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final artist = artists[index];
                    return InkWell(
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => ArtistDetailScreen(artist: artist),
                        ),
                      ),
                      borderRadius: BorderRadius.circular(
                        KazuPalette.radiusCompact,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 6,
                        ),
                        child: Row(
                          children: [
                            ArtworkBox(
                              artworkPath: artist.artworkPath,
                              size: 48,
                              radius: 24,
                              iconSize: 20,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    artist.name,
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
                                    '${artist.genreSummary.isNotEmpty ? '${artist.genreSummary} · ' : ''}${artist.albumCount} albums · ${artist.tracks.length} tracks',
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
                            Icon(
                              Icons.chevron_right_rounded,
                              color: p.iconIdle,
                              size: 18,
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildFoldersTab(
    BuildContext context,
    KazuPalette p,
    MusicController controller,
  ) {
    final folders = controller.folders;
    if (folders.isEmpty) {
      return EmptyStateView(
        borderless: true,
        title: 'No audio folders added',
        description: 'Select a folder on your device containing FLAC, MP3, WAV, or M4A music files.',
        primaryLabel: 'Add folder',
        onPrimaryPressed: () => _handleAddFolder(controller),
        secondaryLabel: 'Import files',
        onSecondaryPressed: () => _handleImport(controller),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
      itemCount: folders.length + 1,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        if (index == 0) {
          return TextButton.icon(
            icon: const Icon(Icons.create_new_folder_outlined),
            onPressed: () => _handleAddFolder(controller),
            label: const Text('Add folder'),
          );
        }

        final folder = folders[index - 1];
        return InkWell(
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => CollectionDetailScreen(
                title: folder.name,
                subtitle: '${folder.tracks.length} tracks · ${folder.path}',
                tracks: folder.tracks,
              ),
            ),
          ),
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
                        folder.name,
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
                        folder.path,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: p.textMuted),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${folder.tracks.length} tracks',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: p.textBody,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: p.iconIdle, size: 18),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _SortDirectionButton extends StatelessWidget {
  const _SortDirectionButton({
    required this.ascending,
    required this.onPressed,
  });

  final bool ascending;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onPressed,
      tooltip: ascending ? 'Sort descending' : 'Sort ascending',
      icon: Icon(
        ascending ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded,
        size: 17,
        color: context.palette.iconActive,
      ),
    );
  }
}

class _CollectionRowCard extends StatelessWidget {
  const _CollectionRowCard({
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.artworkPath,
    this.customArtwork,
    this.fallbackIcon = Icons.queue_music_rounded,
    this.onDelete,
  });

  final String title;
  final String subtitle;
  final String? artworkPath;
  final Widget? customArtwork;
  final IconData fallbackIcon;
  final VoidCallback onTap;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(KazuPalette.radiusCompact),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        child: Row(
          children: [
            customArtwork ??
                (artworkPath != null && artworkPath!.isNotEmpty
                    ? ArtworkBox(
                        artworkPath: artworkPath,
                        size: 46,
                        radius: KazuPalette.radiusControl,
                        iconSize: 18,
                      )
                    : Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          color: p.subtle,
                          borderRadius: BorderRadius.circular(
                            KazuPalette.radiusControl,
                          ),
                        ),
                        child: Icon(fallbackIcon, size: 20, color: p.iconIdle),
                      )),
            const SizedBox(width: 12),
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
