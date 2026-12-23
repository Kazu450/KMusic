import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/audio_track.dart';
import '../screens/now_playing_screen.dart';
import '../state/music_controller.dart';
import '../theme/app_tokens.dart';
import 'artwork_box.dart';
import 'loading_status.dart';

class MiniPlayer extends StatelessWidget {
  const MiniPlayer({
    super.key,
    required this.track,
    required this.isPlaying,
    required this.positionListenable,
    required this.durationListenable,
    required this.onTap,
    required this.onPlayPause,
    required this.onNext,
    this.isFavorite = false,
    this.isLoading = false,
    this.albumTint,
    this.onToggleFavorite,
  });

  final AudioTrack track;
  final bool isPlaying;
  final bool isLoading;
  final Color? albumTint;
  final ValueListenable<Duration> positionListenable;
  final ValueListenable<Duration> durationListenable;
  final VoidCallback onTap;
  final VoidCallback onPlayPause;
  final VoidCallback onNext;
  final bool isFavorite;
  final VoidCallback? onToggleFavorite;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final tint = albumTint;

    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
      child: Material(
        color: tint == null ? p.surface : Color.alphaBlend(p.albumTintOverlay(tint), p.canvas),
        borderRadius: BorderRadius.circular(KazuPalette.radiusCard),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(KazuPalette.radiusCard),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(KazuPalette.radiusCard),
              border: Border.all(color: p.border, width: 1),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
                  child: Row(
                    children: [
                      ArtworkBox(
                        artworkPath: track.artworkPath,
                        size: 42,
                        radius: KazuPalette.radiusCompact,
                        iconSize: 18,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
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
                      if (onToggleFavorite != null)
                        IconButton(
                          onPressed: onToggleFavorite,
                          icon: Icon(
                            isFavorite
                                ? Icons.favorite_rounded
                                : Icons.favorite_border_rounded,
                            color: isFavorite ? p.textPrimary : p.iconIdle,
                            size: 20,
                          ),
                          constraints: const BoxConstraints(
                            minWidth: 40,
                            minHeight: 40,
                          ),
                          tooltip: 'Favorite',
                        ),
                      IconButton(
                        onPressed: onPlayPause,
                        icon: isLoading
                            ? BusyIndicator(label: 'Loading audio', color: p.textPrimary)
                            : Icon(
                                isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                color: p.textPrimary,
                                size: 24,
                              ),
                        constraints: const BoxConstraints(
                          minWidth: 42,
                          minHeight: 42,
                        ),
                        tooltip: isLoading ? 'Loading audio' : (isPlaying ? 'Pause' : 'Play'),
                      ),
                      IconButton(
                        onPressed: onNext,
                        icon: Icon(
                          Icons.skip_next_rounded,
                          color: p.iconActive,
                          size: 22,
                        ),
                        constraints: const BoxConstraints(
                          minWidth: 40,
                          minHeight: 40,
                        ),
                        tooltip: 'Next track',
                      ),
                    ],
                  ),
                ),
                RepaintBoundary(
                  child: SizedBox(
                    height: 2,
                    child: ValueListenableBuilder<Duration>(
                      valueListenable: positionListenable,
                      builder: (context, pos, _) {
                        final totalMs =
                            durationListenable.value.inMilliseconds > 0
                                ? durationListenable.value.inMilliseconds
                                : track.durationMs;
                        final progress = totalMs > 0
                            ? (pos.inMilliseconds / totalMs).clamp(0.0, 1.0)
                            : 0.0;
                        return LinearProgressIndicator(
                          value: progress,
                          backgroundColor: p.subtle,
                          valueColor:
                              AlwaysStoppedAnimation<Color>(p.brandAccent),
                        );
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Persistent mini player docked to the bottom of detail screens (Album, Artist,
/// Playlist, Folder) whenever a track is active.
class DockedMiniPlayer extends StatelessWidget {
  const DockedMiniPlayer({super.key});

  @override
  Widget build(BuildContext context) {
    return Consumer<MusicController>(
      builder: (context, controller, _) {
        final currentTrack = controller.currentTrack;
        if (currentTrack == null) return const SizedBox.shrink();
        return SafeArea(
          top: false,
          child: MiniPlayer(
            track: currentTrack,
            isPlaying: controller.isPlaying,
            isLoading: controller.isPlaybackLoading,
            albumTint: controller.miniPlayerAlbumTint,
            positionListenable: controller.positionNotifier,
            durationListenable: controller.durationNotifier,
            isFavorite: controller.isFavorite(currentTrack.id),
            onToggleFavorite: () => controller.toggleFavorite(currentTrack.id),
            onTap: () => Navigator.push(
              context,
              NowPlayingScreen.route(),
            ),
            onPlayPause: controller.togglePlayPause,
            onNext: controller.skipNext,
          ),
        );
      },
    );
  }
}
