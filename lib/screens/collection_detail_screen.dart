import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/audio_track.dart';
import '../state/music_controller.dart';
import '../theme/app_tokens.dart';
import '../widgets/artwork_box.dart';
import '../widgets/mini_player.dart';
import '../widgets/multi_select_bar.dart';
import '../widgets/track_actions_sheet.dart';
import '../widgets/track_tile.dart';

class CollectionDetailScreen extends StatefulWidget {
  const CollectionDetailScreen({
    super.key,
    required this.title,
    required this.subtitle,
    required this.tracks,
    this.artworkPath,
  });

  final String title;
  final String subtitle;
  final List<AudioTrack> tracks;
  final String? artworkPath;

  @override
  State<CollectionDetailScreen> createState() => _CollectionDetailScreenState();
}

class _CollectionDetailScreenState extends State<CollectionDetailScreen> {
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
  Widget build(BuildContext context) {
    final p = context.palette;
    return Consumer<MusicController>(
      builder: (context, controller, _) {
        final currentId = controller.currentTrack?.id;
        final folderContextKey = PlaybackSource.folderKey(widget.title);
        final isFolderShuffled = controller.isContextShuffled(folderContextKey);
        final selectedTracks = _isSelecting
            ? widget.tracks.where((t) => _selectedIds.contains(t.id)).toList()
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
            appBar: AppBar(
              title: Text(_isSelecting
                  ? '${selectedTracks.length} selected'
                  : widget.title),
              leading: _isSelecting
                  ? IconButton(
                      onPressed: _clearSelection,
                      icon: Icon(Icons.close_rounded, color: p.iconActive),
                      tooltip: 'Cancel selection',
                    )
                  : null,
              actions: [
                if (_isSelecting)
                  TextButton(
                    onPressed: () {
                      setState(() {
                        if (selectedTracks.length >= widget.tracks.length) {
                          _selectedIds.clear();
                        } else {
                          _selectedIds
                            ..clear()
                            ..addAll(widget.tracks.map((t) => t.id));
                        }
                      });
                    },
                    child: Text(
                      selectedTracks.length >= widget.tracks.length
                          ? 'Clear all'
                          : 'Select all',
                    ),
                  ),
              ],
              bottom: PreferredSize(
                preferredSize: const Size.fromHeight(1),
                child: Divider(height: 1, color: p.border),
              ),
            ),
            body: SafeArea(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
                children: [
                  if (!_isSelecting) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              ArtworkBox(
                                artworkPath: widget.artworkPath,
                                size: 72,
                                radius: KazuPalette.radiusControl,
                                iconSize: 28,
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      widget.title,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 18,
                                        fontWeight: FontWeight.w700,
                                        color: p.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      widget.subtitle,
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: p.textMuted,
                                      ),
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
                                child: ElevatedButton(
                                  onPressed: widget.tracks.isEmpty
                                      ? null
                                      : () => controller.playTracks(
                                            widget.tracks,
                                            pickRandomStartWhenShuffled: true,
                                            source: PlaybackSource(
                                              label: 'PLAYING FROM FOLDER',
                                              title: widget.title,
                                              contextKey: folderContextKey,
                                            ),
                                          ),
                                  child: const Text('Play all'),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: () => controller
                                      .toggleContextShuffle(folderContextKey),
                                  style: isFolderShuffled
                                      ? OutlinedButton.styleFrom(
                                          backgroundColor: p.brandAccent
                                              .withValues(alpha: 0.14),
                                          foregroundColor: p.brandAccent,
                                          side:
                                              BorderSide(color: p.brandAccent),
                                        )
                                      : null,
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Text('Shuffle'),
                                      if (isFolderShuffled) ...[
                                        const SizedBox(width: 6),
                                        Container(
                                          width: 5,
                                          height: 5,
                                          decoration: BoxDecoration(
                                            color: p.brandAccent,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  ...List.generate(widget.tracks.length, (i) {
                    final track = widget.tracks[i];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: TrackTile(
                        track: track,
                        isActive: track.id == currentId,
                        isPlaying: controller.isPlaying,
                        selectionMode: _isSelecting,
                        isSelected: _selectedIds.contains(track.id),
                        onTap: () {
                          if (_isSelecting) {
                            _toggleSelection(track.id);
                          } else {
                            controller.playSmartRadio(
                              track,
                              source: PlaybackSource(
                                label: 'PLAYING FROM FOLDER',
                                title: widget.title,
                              ),
                            );
                          }
                        },
                        onLongPress: () {
                          HapticFeedback.selectionClick();
                          _toggleSelection(track.id);
                        },
                        onMoreTap: () => showTrackActionsSheet(context, track),
                      ),
                    );
                  }),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
