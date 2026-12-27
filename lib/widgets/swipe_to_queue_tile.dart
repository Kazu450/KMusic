import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/audio_track.dart';
import '../state/music_controller.dart';
import '../theme/app_tokens.dart';
import 'clean_toast.dart';

/// Adds [track] to the Spotify-style Up Next queue and shows a clean toast.
Future<void> queueTrackWithToast(
  BuildContext context,
  MusicController controller,
  AudioTrack track,
) async {
  await controller.addToQueue(track);
  if (context.mounted) {
    showCleanToast(context, 'Added to queue');
  }
}

/// Spotify-style bidirectional swipe-to-queue wrapper styled in Kazu's Music's
/// clean monochrome AMOLED theme. Swiping either left or right past the
/// threshold arms the action with haptic feedback and smoothly springs back on
/// release without removing the row from the list.
class SwipeToQueueTile extends StatefulWidget {
  const SwipeToQueueTile({
    super.key,
    required this.child,
    required this.onQueue,
    this.enabled = true,
    this.label = 'Queue',
    this.icon = Icons.queue_music_rounded,
    this.backgroundColor,
    this.borderRadius = const BorderRadius.all(
      Radius.circular(KazuPalette.radiusCompact),
    ),
  });

  final Widget child;
  final VoidCallback onQueue;
  final bool enabled;
  final String label;
  final IconData icon;
  final Color? backgroundColor;
  final BorderRadius borderRadius;

  static const double triggerDistance = 72.0;
  static const double maxVisualOffset = 108.0;

  @override
  State<SwipeToQueueTile> createState() => _SwipeToQueueTileState();
}

class _SwipeToQueueTileState extends State<SwipeToQueueTile>
    with SingleTickerProviderStateMixin {
  late final AnimationController _snapController;
  double _rawDrag = 0.0;
  double _dragOffset = 0.0;
  double _snapStartOffset = 0.0;
  bool _armed = false;
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    _snapController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    )..addListener(_onSnapTick);
  }

  @override
  void didUpdateWidget(covariant SwipeToQueueTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled && (_dragOffset != 0.0 || _dragging)) {
      _snapController.stop();
      _rawDrag = 0.0;
      _dragOffset = 0.0;
      _armed = false;
      _dragging = false;
    }
  }

  @override
  void dispose() {
    _snapController.dispose();
    super.dispose();
  }

  void _onSnapTick() {
    final t = Curves.easeOutCubic.transform(_snapController.value);
    setState(() {
      _dragOffset = _snapStartOffset * (1.0 - t);
    });
  }

  double _applyRubberBand(double raw) {
    final sign = raw < 0 ? -1.0 : 1.0;
    final absRaw = raw.abs();
    if (absRaw <= SwipeToQueueTile.triggerDistance) {
      return raw;
    }
    final excess = absRaw - SwipeToQueueTile.triggerDistance;
    final damped = SwipeToQueueTile.triggerDistance + (excess * 0.28);
    return sign * damped.clamp(0.0, SwipeToQueueTile.maxVisualOffset);
  }

  void _handleDragStart(DragStartDetails details) {
    if (!widget.enabled) return;
    _snapController.stop();
    _dragging = true;
    _rawDrag = _dragOffset;
  }

  void _handleDragUpdate(DragUpdateDetails details) {
    if (!widget.enabled || !_dragging) return;
    final nextRaw = _rawDrag + details.delta.dx;
    final nextOffset = _applyRubberBand(nextRaw);
    final nextArmed = nextRaw.abs() >= SwipeToQueueTile.triggerDistance;
    if (nextArmed && !_armed) {
      HapticFeedback.mediumImpact();
    } else if (!nextArmed && _armed) {
      HapticFeedback.selectionClick();
    }
    setState(() {
      _rawDrag = nextRaw;
      _dragOffset = nextOffset;
      _armed = nextArmed;
    });
  }

  void _finishDrag({required bool allowTrigger}) {
    if (!_dragging && _dragOffset == 0.0) return;
    final shouldQueue = allowTrigger && _armed && widget.enabled;
    _dragging = false;
    _rawDrag = 0.0;
    _armed = false;

    if (shouldQueue) {
      widget.onQueue();
    }

    if (MediaQuery.disableAnimationsOf(context) || _dragOffset.abs() < 0.5) {
      setState(() => _dragOffset = 0.0);
    } else {
      _snapStartOffset = _dragOffset;
      _snapController.forward(from: 0.0);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;

    final p = context.palette;
    final offset = _dragOffset;
    final active = offset.abs() > 0.5;
    final swipingRight = offset >= 0;
    final progress = (offset.abs() / SwipeToQueueTile.triggerDistance).clamp(
      0.0,
      1.0,
    );

    final fgBackground = widget.backgroundColor ?? p.canvas;

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: _handleDragStart,
      onHorizontalDragUpdate: _handleDragUpdate,
      onHorizontalDragEnd: (_) => _finishDrag(allowTrigger: true),
      onHorizontalDragCancel: () => _finishDrag(allowTrigger: false),
      child: active
          ? ClipRRect(
              borderRadius: widget.borderRadius,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Positioned.fill(
                    child: _SwipeQueueBackdrop(
                      palette: p,
                      swipingRight: swipingRight,
                      revealedWidth: offset.abs(),
                      progress: progress,
                      armed: _armed,
                      icon: widget.icon,
                      label: widget.label,
                      borderRadius: widget.borderRadius,
                    ),
                  ),
                  Transform.translate(
                    offset: Offset(offset, 0),
                    child: ColoredBox(
                      color: fgBackground,
                      child: widget.child,
                    ),
                  ),
                ],
              ),
            )
          : widget.child,
    );
  }
}

class _SwipeQueueBackdrop extends StatelessWidget {
  const _SwipeQueueBackdrop({
    required this.palette,
    required this.swipingRight,
    required this.revealedWidth,
    required this.progress,
    required this.armed,
    required this.icon,
    required this.label,
    required this.borderRadius,
  });

  final KazuPalette palette;
  final bool swipingRight;
  final double revealedWidth;
  final double progress;
  final bool armed;
  final IconData icon;
  final String label;
  final BorderRadius borderRadius;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final idleFill = Color.lerp(p.surface, p.subtle, progress)!;
    final fillColor = armed ? p.brandAccent : idleFill;
    final contentColor = armed
        ? p.onAccent
        : Color.lerp(p.textMuted, p.textPrimary, progress)!;
    final borderColor = armed
        ? p.brandAccent
        : p.border.withValues(alpha: 0.4 * progress);

    final showLabel = revealedWidth >= 50.0;
    final labelOpacity = ((revealedWidth - 50.0) / 22.0).clamp(0.0, 1.0);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: fillColor,
        borderRadius: borderRadius,
        border: Border.all(color: borderColor, width: 1),
      ),
      alignment: swipingRight ? Alignment.centerLeft : Alignment.centerRight,
      child: SizedBox(
        width: revealedWidth.clamp(0.0, SwipeToQueueTile.maxVisualOffset),
        child: Center(
          child: ClipRect(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedScale(
                  scale: armed ? 1.12 : (0.84 + progress * 0.16),
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOutBack,
                  child: Icon(icon, size: 20, color: contentColor),
                ),
                if (showLabel) ...[
                  const SizedBox(height: 2),
                  Opacity(
                    opacity: labelOpacity,
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.clip,
                      softWrap: false,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: armed ? FontWeight.w700 : FontWeight.w600,
                        letterSpacing: 0.1,
                        height: 1.1,
                        color: contentColor,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
