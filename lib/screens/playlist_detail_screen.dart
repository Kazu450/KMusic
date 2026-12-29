import '../widgets/confirm_removal.dart';

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/audio_track.dart';
import '../models/playlist.dart';
import '../models/personal_mix.dart';
import '../widgets/mix_cover.dart';
import '../services/artwork_palette_service.dart';
import '../state/music_controller.dart';
import '../theme/app_tokens.dart';
import '../widgets/artwork_box.dart';
import '../widgets/clean_bottom_sheet.dart';
import '../widgets/clean_toast.dart';
import '../widgets/empty_state_view.dart';
import '../widgets/mini_player.dart';
import '../widgets/multi_select_bar.dart';
import '../widgets/playback_buttons.dart';
import '../widgets/swipe_to_queue_tile.dart';
import '../widgets/track_actions_sheet.dart';

class PlaylistDetailScreen extends StatefulWidget {
  const PlaylistDetailScreen({
    super.key,
    required this.playlistId,
    this.isFavorites = false,
    this.mix,
  });

  final PersonalMix? mix;
  final String playlistId;
  final bool isFavorites;

  @override
  State<PlaylistDetailScreen> createState() => _PlaylistDetailScreenState();
}

class _PlaylistDetailScreenState extends State<PlaylistDetailScreen> {
  Color _headerTint = ArtworkPaletteService.defaultPalette.first;
  String? _loadedTintArtPath;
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

  String? _resolvePlaylistArt(Playlist? playlist, List<AudioTrack> tracks) {
    final custom = playlist?.artworkPath;
    if (custom != null && custom.isNotEmpty && File(custom).existsSync()) {
      return custom;
    }
    for (final t in tracks) {
      final a = t.artworkPath;
      if (a != null && a.isNotEmpty && File(a).existsSync()) return a;
    }
    return null;
  }

  void _ensureTintLoaded(String? artPath) {
    if (artPath == _loadedTintArtPath) return;
    _loadedTintArtPath = artPath;
    if (artPath == null || artPath.isEmpty) {
      if (_headerTint != ArtworkPaletteService.defaultPalette.first) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            setState(() {
              _headerTint = ArtworkPaletteService.defaultPalette.first;
            });
          }
        });
      }
      return;
    }
    _loadTint(artPath);
  }

  Future<void> _loadTint(String artPath) async {
    if (!File(artPath).existsSync()) return;
    final colors = await context.read<MusicController>().extractPalette(
      artPath,
    );
    if (mounted && colors.isNotEmpty && _loadedTintArtPath == artPath) {
      setState(() => _headerTint = colors.first);
    }
  }

  String _formatTotalDuration(List<AudioTrack> tracks) {
    final totalMs = tracks.fold<int>(0, (sum, t) => sum + t.durationMs);
    final totalMinutes = (totalMs / 60000).round();
    if (totalMinutes < 60) return '$totalMinutes min';
    final hours = totalMinutes ~/ 60;
    final mins = totalMinutes % 60;
    return '${hours}h ${mins}m';
  }

  Future<void> _pickPlaylistImage(
    BuildContext context,
    MusicController controller,
    Playlist playlist,
  ) async {
    final picked = await controller.pickCoverImageFile();
    if (picked != null && context.mounted) {
      await controller.updatePlaylistImage(playlist.id, picked);
      if (context.mounted) {
        showCleanToast(context, 'Playlist image updated');
      }
    }
  }

  Future<void> _showPlaylistMenu(
    BuildContext context,
    MusicController controller,
    Playlist playlist,
  ) async {
    final hasCustomArt =
        playlist.artworkPath != null && playlist.artworkPath!.isNotEmpty;
    final action = await showCleanOptionSheet<String>(
      context: context,
      title: 'Playlist Options',
      options: [
        const CleanSheetOption<String>(
          value: 'image',
          label: 'Change playlist image',
          subtitle: 'Pick a cover image from your device',
        ),
        if (hasCustomArt)
          const CleanSheetOption<String>(
            value: 'remove_image',
            label: 'Remove custom image',
            subtitle: 'Use artwork from tracks in this playlist',
          ),
        const CleanSheetOption<String>(
          value: 'rename',
          label: 'Rename playlist',
          subtitle: 'Change playlist title',
        ),
      ],
    );
    if (!context.mounted || action == null) return;
    switch (action) {
      case 'image':
        await _pickPlaylistImage(context, controller, playlist);
      case 'remove_image':
        if (!await confirmRemoval(
              context,
              "Remove playlist image?",
              "The playlist will use its automatic cover again.",
              "Remove",
            ) ||
            !context.mounted)
          return;
        await controller.updatePlaylistImage(playlist.id, null);
        if (context.mounted) {
          showCleanToast(context, 'Custom playlist image removed');
        }
      case 'rename':
        await _showRenameDialog(context, controller, playlist);
    }
  }

  Future<void> _showRenameDialog(
    BuildContext context,
    MusicController controller,
    Playlist playlist,
  ) async {
    final textController = TextEditingController(text: playlist.name);
    final p = context.palette;
    final renamed = await showDialog<String>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: Text(
            'Rename Playlist',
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
              child: const Text('Save'),
            ),
          ],
        );
      },
    );

    if (renamed != null && renamed.trim().isNotEmpty && context.mounted) {
      await controller.renamePlaylist(playlist.id, renamed);
      if (context.mounted) {
        showCleanToast(context, 'Playlist renamed');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    return Consumer<MusicController>(
      builder: (context, controller, _) {
        final mix = widget.mix;
        Playlist? playlist;
        if (mix == null && !widget.isFavorites) {
          for (final pl in controller.playlists) {
            if (pl.id == widget.playlistId) {
              playlist = pl;
              break;
            }
          }
        }

        final title = widget.isFavorites
            ? 'Liked Songs'
            : (mix?.title ?? playlist?.name ?? 'Playlist');
        final byId = mix == null
            ? null
            : {for (final t in controller.allTracks) t.id: t};
        final List<AudioTrack> tracks = mix != null
            ? mix.ids.map((id) => byId![id]).whereType<AudioTrack>().toList()
            : widget.isFavorites
            ? controller.favoriteTracks
            : (playlist != null
                  ? controller.tracksForPlaylist(playlist)
                  : <AudioTrack>[]);
        final currentId = controller.currentTrack?.id;
        final isPlaylistPlaying =
            controller.isPlaying &&
            currentId != null &&
            tracks.any((t) => t.id == currentId);
        final effectiveArt = mix != null || widget.isFavorites
            ? null
            : _resolvePlaylistArt(playlist, tracks);
        if (!widget.isFavorites) {
          _ensureTintLoaded(effectiveArt);
        }
        final headerTint = widget.isFavorites
            ? LikedSongsArtwork.headerTint
            : mix != null
            ? MixCover.tint(mix)
            : _headerTint;
        final playlistContextKey = PlaybackSource.playlistKey(
          widget.isFavorites ? 'favorites' : widget.playlistId,
        );
        final isPlaylistShuffled = controller.isContextShuffled(
          playlistContextKey,
        );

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
                    playlistId: mix != null || widget.isFavorites
                        ? null
                        : widget.playlistId,
                    isFavoritesPlaylist: widget.isFavorites,
                  )
                : const DockedMiniPlayer(),
            body: CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          headerTint.withValues(alpha: p.isDark ? 0.42 : 0.18),
                          p.canvas,
                        ],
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
                                if (!widget.isFavorites && playlist != null)
                                  IconButton(
                                    onPressed: () => _showPlaylistMenu(
                                      context,
                                      controller,
                                      playlist!,
                                    ),
                                    icon: Icon(
                                      Icons.more_horiz_rounded,
                                      color: p.textPrimary,
                                    ),
                                    tooltip: 'Playlist options',
                                  ),
                              ],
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
                                  if (mix != null) {
                                    return MixCover(
                                      mix,
                                      artSize.clamp(0.0, constraints.maxWidth),
                                    );
                                  }
                                  if (widget.isFavorites) {
                                    return LikedSongsArtwork(
                                      size: artSize,
                                      radius: KazuPalette.radiusControl,
                                    );
                                  }
                                  return GestureDetector(
                                    onTap: playlist != null
                                        ? () => _pickPlaylistImage(
                                            context,
                                            controller,
                                            playlist!,
                                          )
                                        : null,
                                    child: ArtworkBox(
                                      artworkPath: effectiveArt,
                                      size: artSize,
                                      radius: KazuPalette.radiusControl,
                                      iconSize: 54,
                                    ),
                                  );
                                },
                              ),
                            ),
                            const SizedBox(height: 20),
                            Text(
                              title,
                              style: TextStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.w700,
                                color: p.textPrimary,
                                letterSpacing: -0.4,
                              ),
                            ),
                            const SizedBox(height: 6),
                            if (mix != null) ...[
                              Text(
                                mix.subtitle,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w500,
                                  color: p.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 5),
                            ],
                            if (mix == null || tracks.isNotEmpty) ...[
                              Text(
                                tracks.isEmpty
                                    ? 'Playlist · 0 tracks'
                                    : 'Playlist · ${tracks.length} ${tracks.length == 1 ? 'track' : 'tracks'} · ${_formatTotalDuration(tracks)}',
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
                                    active: isPlaylistShuffled,
                                    onPressed: () =>
                                        controller.toggleContextShuffle(
                                          playlistContextKey,
                                        ),
                                  ),
                                  const Spacer(),
                                  CircularPlayPauseButton(
                                    isPlaying: isPlaylistPlaying,
                                    size: 52,
                                    iconSize: 28,
                                    onPressed: tracks.isEmpty
                                        ? null
                                        : () {
                                            if (isPlaylistPlaying) {
                                              controller.togglePlayPause();
                                            } else {
                                              controller.playTracks(
                                                tracks,
                                                pickRandomStartWhenShuffled:
                                                    true,
                                                source: PlaybackSource(
                                                  label:
                                                      'PLAYING FROM PLAYLIST',
                                                  title: title,
                                                  contextKey:
                                                      playlistContextKey,
                                                ),
                                              );
                                            }
                                          },
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                if (tracks.isEmpty && mix != null)
                  const SliverToBoxAdapter(child: SizedBox(height: 32))
                else if (tracks.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: EmptyStateView(
                      title: widget.isFavorites
                          ? 'No favorite tracks yet'
                          : 'This playlist is empty',
                      description: widget.isFavorites
                          ? 'Mark songs as favorites from the player or track menu to find them quickly here.'
                          : 'Open the options menu on any track in your library to add songs to this playlist.',
                      primaryLabel: 'Browse library',
                      onPrimaryPressed: () => Navigator.pop(context),
                    ),
                  )
                else ...[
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
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                    sliver: SliverList.separated(
                      itemCount: tracks.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 6),
                      itemBuilder: (context, idx) {
                        final track = tracks[idx];
                        final active = track.id == currentId;
                        final selected = _selectedIds.contains(track.id);
                        final highlighted = _isSelecting ? selected : active;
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
                                    label: 'PLAYING FROM PLAYLIST',
                                    title: title,
                                    contextKey: playlistContextKey,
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
                              constraints: const BoxConstraints(minHeight: 58),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 6,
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
                                            : Icons
                                                  .radio_button_unchecked_rounded,
                                        size: 22,
                                        color: selected
                                            ? p.brandAccent
                                            : p.iconIdle,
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
                                  ArtworkBox(
                                    artworkPath: track.artworkPath,
                                    size: 46,
                                    radius: KazuPalette.radiusCompact,
                                    iconSize: 18,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Text(
                                          track.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: active
                                                ? FontWeight.w700
                                                : FontWeight.w500,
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
                                  if (!_isSelecting)
                                    IconButton(
                                      onPressed: () => showTrackActionsSheet(
                                        context,
                                        track,
                                        playlistId:
                                            mix != null || widget.isFavorites
                                            ? null
                                            : widget.playlistId,
                                      ),
                                      icon: Icon(
                                        Icons.more_horiz_rounded,
                                        size: 18,
                                        color: p.iconIdle,
                                      ),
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
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}
