import 'dart:math' as math;

import 'package:flutter/gestures.dart';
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

  static const double triggerDistance = 108.0;
  static const double maxVisualOffset = 132.0;
  static const double horizontalSlop = 32.0;
  static const double edgeExclusionWidth = 28.0;
  static const double horizontalAngleRatio = 2.2;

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
    // Subtract initial activation slop so the row starts sliding smoothly from
    // 0px without jumping once the horizontal drag gesture is accepted.
    final effective = math.max(0.0, absRaw - SwipeToQueueTile.horizontalSlop);
    const resistance = 0.85;
    final weighted = effective * resistance;
    if (weighted <= SwipeToQueueTile.triggerDistance) {
      return sign * weighted;
    }
    final excess = weighted - SwipeToQueueTile.triggerDistance;
    final damped = SwipeToQueueTile.triggerDistance + (excess * 0.22);
    return sign * damped.clamp(0.0, SwipeToQueueTile.maxVisualOffset);
  }

  void _handleDragStart(DragStartDetails details) {
    if (!widget.enabled) return;
    _snapController.stop();
    _dragging = true;
    _rawDrag = 0.0;
  }

  void _handleDragUpdate(DragUpdateDetails details) {
    if (!widget.enabled || !_dragging) return;
    final nextRaw = _rawDrag + details.delta.dx;
    final nextOffset = _applyRubberBand(nextRaw);
    final nextArmed = nextOffset.abs() >= SwipeToQueueTile.triggerDistance;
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
    final screenWidth = MediaQuery.sizeOf(context).width;

    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: <Type, GestureRecognizerFactory>{
        _DeliberateHorizontalDragRecognizer:
            GestureRecognizerFactoryWithHandlers<
                _DeliberateHorizontalDragRecognizer>(
              () => _DeliberateHorizontalDragRecognizer(
                screenWidth: screenWidth,
              ),
              (_DeliberateHorizontalDragRecognizer instance) {
                instance.screenWidth = screenWidth;
                instance.onStart = _handleDragStart;
                instance.onUpdate = _handleDragUpdate;
                instance.onEnd = (_) => _finishDrag(allowTrigger: true);
                instance.onCancel = () => _finishDrag(allowTrigger: false);
              },
            ),
      },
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

    final showLabel = revealedWidth >= 64.0;
    final labelOpacity = ((revealedWidth - 64.0) / 24.0).clamp(0.0, 1.0);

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

/// Horizontal drag recognizer that yields immediately to diagonal or vertical
/// list scrolling, ignores system edge-back zones, and requires a deliberate
/// horizontal travel distance before claiming the gesture arena.
class _DeliberateHorizontalDragRecognizer
    extends HorizontalDragGestureRecognizer {
  _DeliberateHorizontalDragRecognizer({required this.screenWidth});

  double screenWidth;
  final Map<int, Offset> _pointerStarts = <int, Offset>{};
  final Map<int, Offset> _pointerLatest = <int, Offset>{};
  bool _accepted = false;

  @override
  bool isPointerAllowed(PointerEvent event) {
    if (!super.isPointerAllowed(event)) return false;
    if (screenWidth > SwipeToQueueTile.edgeExclusionWidth * 4) {
      final x = event.position.dx;
      if (x < SwipeToQueueTile.edgeExclusionWidth ||
          x > screenWidth - SwipeToQueueTile.edgeExclusionWidth) {
        return false;
      }
    }
    return true;
  }

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _pointerStarts[event.pointer] = event.position;
    _pointerLatest[event.pointer] = event.position;
    super.addAllowedPointer(event);
  }

  @override
  void acceptGesture(int pointer) {
    _accepted = true;
    super.acceptGesture(pointer);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent) {
      _pointerLatest[event.pointer] = event.position;
      if (!_accepted) {
        final start = _pointerStarts[event.pointer];
        if (start != null) {
          final dx = (event.position.dx - start.dx).abs();
          final dy = (event.position.dy - start.dy).abs();
          if (dy > 14.0 &&
              dx < dy * SwipeToQueueTile.horizontalAngleRatio) {
            resolve(GestureDisposition.rejected);
            return;
          }
        }
      }
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      _pointerStarts.remove(event.pointer);
      _pointerLatest.remove(event.pointer);
    }
    super.handleEvent(event);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) {
    final minSlop = math.max(
      SwipeToQueueTile.horizontalSlop,
      computeHitSlop(pointerDeviceKind, gestureSettings),
    );
    if (globalDistanceMoved.abs() <= minSlop) return false;
    for (final entry in _pointerStarts.entries) {
      final latest = _pointerLatest[entry.key];
      if (latest == null) continue;
      final dx = (latest.dx - entry.value.dx).abs();
      final dy = (latest.dy - entry.value.dy).abs();
      if (dy > 8.0 && dx < dy * SwipeToQueueTile.horizontalAngleRatio) {
        return false;
      }
    }
    return true;
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _accepted = false;
    _pointerStarts.clear();
    _pointerLatest.clear();
    super.didStopTrackingLastPointer(pointer);
  }
}
