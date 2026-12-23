import 'dart:io';

import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';

/// Geometric artwork container (`6px`, `8px`, or `12px` radius) with
/// pixel-sized decoding and neutral monochrome fallback.
class ArtworkBox extends StatelessWidget {
  const ArtworkBox({
    super.key,
    required this.artworkPath,
    this.size = 48,
    this.radius = KazuPalette.radiusControl,
    this.iconSize = 20,
  });

  final String? artworkPath;
  final double size;
  final double radius;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final path = artworkPath;
    final hasPath = path != null && path.isNotEmpty;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final decodePx = (size * dpr).round().clamp(32, 1024);

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: p.subtle,
        borderRadius: BorderRadius.circular(radius),
      ),
      clipBehavior: Clip.antiAlias,
      child: hasPath
          ? Image.file(
              File(path),
              fit: BoxFit.cover,
              cacheWidth: decodePx,
              cacheHeight: decodePx,
              gaplessPlayback: true,
              filterQuality: size <= 72
                  ? FilterQuality.low
                  : FilterQuality.medium,
              errorBuilder: (_, _, _) => _fallback(p),
            )
          : _fallback(p),
    );
  }

  Widget _fallback(KazuPalette p) {
    return Center(
      child: Icon(Icons.music_note_rounded, size: iconSize, color: p.iconIdle),
    );
  }
}

/// Dedicated monochrome artwork for the Liked Songs collection.
class LikedSongsArtwork extends StatelessWidget {
  const LikedSongsArtwork({
    super.key,
    this.size = 48,
    this.radius = KazuPalette.radiusControl,
  });

  final double size;
  final double radius;

  static const Color headerTint = Color(0xFF3A3A3E);

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          stops: [0.0, 0.55, 1.0],
          colors: [Color(0xFF424247), Color(0xFF1F1F23), Color(0xFF0E0E10)],
        ),
      ),
      child: Center(
        child: Icon(
          Icons.favorite_rounded,
          size: (size * 0.42).clamp(18.0, 112.0),
          color: Colors.white,
        ),
      ),
    );
  }
}
