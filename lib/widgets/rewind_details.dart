import 'dart:io';

import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';

String songPlayLabel(int count) => count == 1 ? '1 play' : '$count plays';

class RewindArtistAvatar extends StatelessWidget {
  const RewindArtistAvatar({
    required this.artworkPath,
    required this.size,
    this.iconSize = 20,
  });

  final String? artworkPath;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final path = artworkPath;
    final hasPath = path != null && path.isNotEmpty;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final decodePx = (size * dpr).round().clamp(32, 1024);

    return ClipOval(
      child: Container(
        width: size,
        height: size,
        color: p.subtle,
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
      ),
    );
  }

  Widget _fallback(KazuPalette p) {
    return Center(
      child: Icon(Icons.person_rounded, size: iconSize, color: p.iconIdle),
    );
  }
}
