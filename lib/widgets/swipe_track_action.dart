import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/audio_track.dart';
import '../state/music_controller.dart';
import '../theme/app_tokens.dart';
import 'clean_toast.dart';

/// Spotify-style non-dismissing horizontal swipe wrapper for song rows.
///
/// - Swipe right (start-to-end): adds the track to the queue.
/// - Swipe left (end-to-start): inserts the track to play next.
///
/// The row smoothly snaps back into place after triggering the action, with
/// tactile haptic feedback on crossing the swipe threshold and a clean toast.
class SwipeTrackAction extends StatefulWidget {
  const SwipeTrackAction({
    super.key,
    required this.swipeKey,
    required this.track,
    required this.child,
    this.enabled = true,
    this.borderRadius = KazuPalette.radiusCompact,
    this.onAddToQueue,
    this.onPlayNext,
  });

  final Key swipeKey;
  final AudioTrack track;
  final Widget child;
  final bool enabled;
  final double borderRadius;
  final Future<void> Function()? onAddToQueue;
  final Future<void> Function()? onPlayNext;

  @override
  State<SwipeTrackAction> createState() => _SwipeTrackActionState();
}

class _SwipeTrackActionState extends State<SwipeTrackAction> {
  static const double _triggerThreshold = 0.22;

  bool _reached = false;
  DismissDirection _activeDirection = DismissDirection.none;

  void _handleUpdate(DismissUpdateDetails details) {
    final nextReached = details.reached;
    final nextDirection = details.progress <= 0.001
        ? DismissDirection.none
        : details.direction;

    if (nextReached && !_reached) {
      HapticFeedback.lightImpact();
    }

    if (nextReached != _reached || nextDirection != _activeDirection) {
      setState(() {
        _reached = nextReached;
        _activeDirection = nextDirection;
      });
    }
  }

  Future<bool> _handleConfirm(DismissDirection direction) async {
    if (_reached || _activeDirection != DismissDirection.none) {
      setState(() {
        _reached = false;
        _activeDirection = DismissDirection.none;
      });
    }

    HapticFeedback.mediumImpact();

    if (direction == DismissDirection.startToEnd) {
      if (widget.onAddToQueue != null) {
        await widget.onAddToQueue!();
      } else {
        final controller = context.read<MusicController>();
        await controller.addToQueue(widget.track);
        if (mounted) {
          showCleanToast(context, 'Added to queue · ${widget.track.title}');
        }
      }
    } else if (direction == DismissDirection.endToStart) {
      if (widget.onPlayNext != null) {
        await widget.onPlayNext!();
      } else {
        final controller = context.read<MusicController>();
        await controller.playNext(widget.track);
        if (mounted) {
          showCleanToast(context, 'Playing next · ${widget.track.title}');
        }
      }
    }

    // Never dismiss the row from the list; snap back smoothly.
    return false;
  }

  Widget _buildSwipeBackdrop({
    required Alignment alignment,
    required Color idleColor,
    required Color activeColor,
    required IconData icon,
    required String label,
    required bool isActive,
    required bool leadingIcon,
  }) {
    final bgColor = isActive ? activeColor : idleColor;
    final content = AnimatedScale(
      scale: isActive ? 1.06 : 0.96,
      duration: const Duration(milliseconds: 120),
      curve: Curves.easeOutCubic,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: leadingIcon
            ? [
                Icon(icon, color: Colors.white, size: 22),
                const SizedBox(width: 8),
                Text(
                  label,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.1,
                  ),
                ),
              ]
            : [
                Text(
                  label,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.1,
                  ),
                ),
                const SizedBox(width: 8),
                Icon(icon, color: Colors.white, size: 22),
              ],
      ),
    );

    return AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      alignment: alignment,
      padding: EdgeInsets.only(
        left: leadingIcon ? 18 : 0,
        right: leadingIcon ? 0 : 18,
      ),
      color: bgColor,
      child: content,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) {
      return widget.child;
    }

    final rightReached =
        _reached && _activeDirection == DismissDirection.startToEnd;
    final leftReached =
        _reached && _activeDirection == DismissDirection.endToStart;

    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.borderRadius),
      child: Dismissible(
        key: widget.swipeKey,
        direction: DismissDirection.horizontal,
        dismissThresholds: const {
          DismissDirection.startToEnd: _triggerThreshold,
          DismissDirection.endToStart: _triggerThreshold,
        },
        movementDuration: const Duration(milliseconds: 220),
        onUpdate: _handleUpdate,
        confirmDismiss: _handleConfirm,
        background: _buildSwipeBackdrop(
          alignment: Alignment.centerLeft,
          idleColor: const Color(0xFF15803D),
          activeColor: const Color(0xFF1DB954),
          icon: Icons.queue_music_rounded,
          label: 'Add to queue',
          isActive: rightReached,
          leadingIcon: true,
        ),
        secondaryBackground: _buildSwipeBackdrop(
          alignment: Alignment.centerRight,
          idleColor: const Color(0xFF1E40AF),
          activeColor: const Color(0xFF2563EB),
          icon: Icons.playlist_play_rounded,
          label: 'Play next',
          isActive: leftReached,
          leadingIcon: false,
        ),
        child: widget.child,
      ),
    );
  }
}
