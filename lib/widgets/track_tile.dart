import 'package:flutter/material.dart';

import '../models/audio_track.dart';
import '../theme/app_tokens.dart';
import 'artwork_box.dart';
import 'swipe_to_queue_tile.dart';

/// Compact Spotify-inspired track row with monochrome typography, unboxed
/// audio metadata, and an emerald left indicator bar when active.
class TrackTile extends StatelessWidget {
  const TrackTile({
    super.key,
    this.borderless = false,
    required this.track,
    required this.onTap,
    this.onLongPress,
    this.onMoreTap,
    this.onSwipeQueue,
    this.isActive = false,
    this.isPlaying = false,
    this.selectionMode = false,
    this.isSelected = false,
  });

  final AudioTrack track;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onMoreTap;
  final VoidCallback? onSwipeQueue;
  final bool isActive;
  final bool isPlaying;
  final bool selectionMode;
  final bool isSelected;

  final bool borderless;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final highlighted = selectionMode ? isSelected : isActive;

    final tile = InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: BorderRadius.circular(KazuPalette.radiusCompact),
      child: Container(
        constraints: const BoxConstraints(minHeight: 58),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
        decoration: highlighted && !borderless
            ? BoxDecoration(
                color: p.subtle.withValues(alpha: isSelected ? 0.85 : 0.65),
                borderRadius: BorderRadius.circular(KazuPalette.radiusCompact),
              )
            : null,
        child: Row(
          children: [
            if (selectionMode) ...[
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: Icon(
                  isSelected
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked_rounded,
                  size: 22,
                  color: isSelected ? p.brandAccent : p.iconIdle,
                ),
              ),
            ] else if (isActive) ...[
              Container(
                width: 2.5,
                height: 34,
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
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: isActive ? FontWeight.w700 : FontWeight.w600,
                      color: p.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${track.displayArtists} · ${track.album}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w400,
                      color: p.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Text(
              isActive && isPlaying ? 'Playing' : track.formattedDuration,
              style: TextStyle(
                fontSize: 12,
                fontWeight: isActive ? FontWeight.w600 : FontWeight.w500,
                color: isActive ? p.textPrimary : p.textMuted,
              ),
            ),
            if (onMoreTap != null && !selectionMode) ...[
              const SizedBox(width: 2),
              IconButton(
                onPressed: onMoreTap,
                icon: Icon(
                  Icons.more_vert_rounded,
                  size: 18,
                  color: p.iconIdle,
                ),
                constraints: const BoxConstraints(minWidth: 38, minHeight: 38),
                padding: EdgeInsets.zero,
                tooltip: 'Track options',
              ),
            ],
          ],
        ),
      ),
    );

    final onSwipeQueue = this.onSwipeQueue;
    if (onSwipeQueue == null) return tile;
    return SwipeToQueueTile(
      enabled: !selectionMode,
      onQueue: onSwipeQueue,
      child: tile,
    );
  }
}
