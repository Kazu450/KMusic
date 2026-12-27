import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';
import 'loading_status.dart';

/// Pure circular Play / Pause button styled consistently across the entire app.
class CircularPlayPauseButton extends StatelessWidget {
  const CircularPlayPauseButton({
    super.key,
    required this.isPlaying,
    required this.onPressed,
    this.isLoading = false,
    this.size = 52,
    this.iconSize = 28,
    this.palette,
    this.tooltip,
  });

  final bool isPlaying;
  final VoidCallback? onPressed;
  final bool isLoading;
  final double size;
  final double iconSize;
  final KazuPalette? palette;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final p = palette ?? context.palette;
    final disabled = onPressed == null;
    final bgColor = disabled ? p.subtle : p.brandAccent;
    final fgColor = disabled ? p.iconIdle : p.onAccent;
    final tip =
        tooltip ??
        (isLoading ? 'Loading audio' : (isPlaying ? 'Pause' : 'Play'));

    return Tooltip(
      message: tip,
      child: Material(
        color: bgColor,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          customBorder: const CircleBorder(),
          child: SizedBox.square(
            dimension: size,
            child: Center(
              child: isLoading
                  ? BusyIndicator(
                      label: 'Loading audio',
                      size: (iconSize * 0.65).clamp(14.0, 22.0),
                      color: fgColor,
                    )
                  : Icon(
                      isPlaying
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      color: fgColor,
                      size: iconSize,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class ShuffleButton extends StatelessWidget {
  const ShuffleButton({
    super.key,
    required this.active,
    required this.onPressed,
    this.compact = false,
    this.borderless = false,
    this.palette,
    this.tooltip = 'Shuffle',
  });

  final bool active;
  final VoidCallback? onPressed;
  final bool compact;
  final bool borderless;
  final KazuPalette? palette;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    final p = palette ?? context.palette;
    if (borderless) {
      final color = active ? p.textPrimary : p.iconIdle;
      return Semantics(
        toggled: active,
        child: IconButton(
          tooltip: tooltip,
          onPressed: onPressed,
          style: IconButton.styleFrom(
            backgroundColor: Colors.transparent,
            side: BorderSide.none,
          ),
          icon: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.shuffle_rounded, size: 22, color: color),
              if (active) ...[
                const SizedBox(height: 3),
                Icon(Icons.circle, size: 4, color: color),
              ],
            ],
          ),
        ),
      );
    }
    final style = OutlinedButton.styleFrom(
      backgroundColor: active ? p.brandAccent.withValues(alpha: 0.14) : null,
      foregroundColor: active ? p.brandAccent : palette?.textPrimary,
      side: active ? BorderSide(color: p.brandAccent) : null,
      minimumSize: compact ? const Size(44, 38) : null,
      padding: compact ? EdgeInsets.zero : null,
    );
    const icon = Icon(Icons.shuffle_rounded, size: 18);
    final indicator = Container(
      width: 5,
      height: 5,
      decoration: BoxDecoration(color: p.brandAccent, shape: BoxShape.circle),
    );
    return Semantics(
      toggled: active,
      child: Tooltip(
        message: tooltip,
        child: compact
            ? OutlinedButton(
                onPressed: onPressed,
                style: style,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [icon, if (active) indicator],
                ),
              )
            : OutlinedButton.icon(
                onPressed: onPressed,
                style: style,
                icon: icon,
                label: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Shuffle'),
                    if (active) ...[const SizedBox(width: 6), indicator],
                  ],
                ),
              ),
      ),
    );
  }
}
