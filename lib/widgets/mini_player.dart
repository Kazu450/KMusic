import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/audio_track.dart';
import '../screens/now_playing_screen.dart';
import '../state/music_controller.dart';
import '../theme/app_tokens.dart';
import 'artwork_box.dart';
import 'playback_buttons.dart';

class MiniPlayer extends StatelessWidget {
  const MiniPlayer({
    super.key,
    required this.track,
    required this.isPlaying,
    required this.positionListenable,
    required this.durationListenable,
    required this.onTap,
    this.onOpenStart,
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
  final VoidCallback? onOpenStart;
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
        color: tint == null
            ? p.surface
            : Color.alphaBlend(p.albumTintOverlay(tint), p.canvas),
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
                Builder(
                  builder: (context) {
                    final compact = MediaQuery.sizeOf(context).width < 350;
                    final btnMin = compact ? 36.0 : 40.0;
                    return Padding(
                      padding: EdgeInsets.fromLTRB(
                        compact ? 8 : 10,
                        8,
                        4,
                        8,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Listener(
                              behavior: HitTestBehavior.opaque,
                              onPointerDown: onOpenStart == null
                                  ? null
                                  : (_) => onOpenStart!(),
                              child: Row(
                                children: [
                                  ArtworkBox(
                                    artworkPath: track.artworkPath,
                                    size: compact ? 38 : 42,
                                    radius: KazuPalette.radiusCompact,
                                    iconSize: 18,
                                  ),
                                  SizedBox(width: compact ? 8 : 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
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
                                ],
                              ),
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
                              constraints: BoxConstraints(
                                minWidth: btnMin,
                                minHeight: btnMin,
                              ),
                              tooltip: 'Favorite',
                            ),
                          const SizedBox(width: 2),
                          CircularPlayPauseButton(
                            isPlaying: isPlaying,
                            isLoading: isLoading,
                            onPressed: onPlayPause,
                            size: compact ? 34 : 36,
                            iconSize: compact ? 20 : 21,
                          ),
                          const SizedBox(width: 2),
                          IconButton(
                            onPressed: onNext,
                            icon: Icon(
                              Icons.skip_next_rounded,
                              color: p.iconActive,
                              size: 22,
                            ),
                            constraints: BoxConstraints(
                              minWidth: btnMin,
                              minHeight: btnMin,
                            ),
                            tooltip: 'Next track',
                          ),
                        ],
                      ),
                    );
                  },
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
                          valueColor: AlwaysStoppedAnimation<Color>(
                            p.brandAccent,
                          ),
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
            onOpenStart: controller.prepareNowPlayingOpen,
            onTap: () {
              Navigator.push(context, NowPlayingScreen.route());
            },
            onPlayPause: controller.togglePlayPause,
            onNext: controller.skipNext,
          ),
        );
      },
    );
  }
}
