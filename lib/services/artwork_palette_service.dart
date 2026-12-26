import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

class ArtworkPaletteService {
  final Map<String, List<Color>> _cache = {};

  static const List<Color> defaultPalette = [
    Color(0xFF27272A),
    Color(0xFF18181B),
    Color(0xFF0E0E11),
  ];

  /// Samples the full cover for Ambient Blur, ranking colors strictly by
  /// pixel area so the dominant color is whichever color covers the most of
  /// the artwork.
  static List<Color> softWaveColors(List<int> rgba) {
    final chromaticBuckets = <int, _ColorBucket>{};
    final allBuckets = <int, _ColorBucket>{};
    var chromaticPixels = 0;
    var usablePixels = 0;

    for (var offset = 0; offset + 3 < rgba.length; offset += 4) {
      if (rgba[offset + 3] < 128) continue;
      final r = rgba[offset];
      final g = rgba[offset + 1];
      final b = rgba[offset + 2];
      final luma = 0.2126 * r + 0.7152 * g + 0.0722 * b;
      if (luma < 8 || luma > 248) continue;
      usablePixels++;

      final hsl = HSLColor.fromColor(Color.fromARGB(255, r, g, b));
      final chromatic =
          hsl.saturation >= 0.16 && hsl.lightness > 0.06 && hsl.lightness < 0.94;
      final key = chromatic
          ? ((hsl.hue + 15) / 30).floor() % 12
          : 12 + (hsl.lightness * 3).floor().clamp(0, 2);

      final allBucket = allBuckets.putIfAbsent(key, () => _ColorBucket());
      allBucket.rSum += r;
      allBucket.gSum += g;
      allBucket.bSum += b;
      allBucket.weightSum++;

      if (chromatic) {
        chromaticPixels++;
        final cBucket = chromaticBuckets.putIfAbsent(key, () => _ColorBucket());
        cBucket.rSum += r;
        cBucket.gSum += g;
        cBucket.bSum += b;
        cBucket.weightSum++;
      }
    }

    final useChromatic =
        usablePixels > 0 &&
        (chromaticPixels / usablePixels) >= 0.15 &&
        chromaticBuckets.isNotEmpty;
    final source = useChromatic ? chromaticBuckets : allBuckets;
    final groups =
        source.entries.where((entry) => entry.value.weightSum >= 2).toList()
          ..sort((a, b) => b.value.weightSum.compareTo(a.value.weightSum));

    return groups
        .map((group) {
          final color = group.value.toColor();
          if (group.key >= 12) return color;
          final hsl = HSLColor.fromColor(color);
          return hsl.withLightness(hsl.lightness.clamp(0.24, 0.46)).toColor();
        })
        .toList(growable: false);
  }

  /// Averages the bottom 25% of the artwork so full-bleed tall covers melt
  /// seamlessly into the exact tone at the lower edge of the image.
  static Color? bottomEdgeColor(List<int> rgba, int width, int height) {
    if (width <= 0 || height <= 0 || rgba.length < width * height * 4) {
      return null;
    }
    final startRow = (height * 0.72).floor().clamp(0, height - 1);
    var rSum = 0;
    var gSum = 0;
    var bSum = 0;
    var count = 0;
    for (var y = startRow; y < height; y++) {
      final rowOffset = y * width * 4;
      for (var x = 0; x < width; x++) {
        final i = rowOffset + x * 4;
        if (rgba[i + 3] < 128) continue;
        rSum += rgba[i];
        gSum += rgba[i + 1];
        bSum += rgba[i + 2];
        count++;
      }
    }
    if (count == 0) return null;
    final raw = Color.fromARGB(
      255,
      (rSum / count).round().clamp(0, 255),
      (gSum / count).round().clamp(0, 255),
      (bSum / count).round().clamp(0, 255),
    );
    final hsl = HSLColor.fromColor(raw);
    return hsl
        .withLightness(hsl.lightness.clamp(0.14, 0.38))
        .withSaturation((hsl.saturation * 0.92).clamp(0.0, 0.78))
        .toColor();
  }

  List<Color>? getCachedPalette(String? artworkPath) {
    if (artworkPath == null || artworkPath.isEmpty) return null;
    return _cache[artworkPath];
  }

  Future<List<Color>> extractPalette(String? artworkPath) async {
    if (artworkPath == null || artworkPath.isEmpty) {
      return defaultPalette;
    }
    final cached = _cache[artworkPath];
    if (cached != null) return cached;

    try {
      final file = File(artworkPath);
      if (!await file.exists()) return defaultPalette;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) return defaultPalette;

      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: 48,
        targetHeight: 48,
      );
      final frame = await codec.getNextFrame();
      final imgWidth = frame.image.width;
      final imgHeight = frame.image.height;
      final byteData = await frame.image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      frame.image.dispose();
      codec.dispose();

      if (byteData == null) return defaultPalette;

      final data = byteData.buffer.asUint8List();
      final chromaticBuckets = <int, _ColorBucket>{};
      final allBuckets = <int, _ColorBucket>{};
      var chromaticPixels = 0;
      var usablePixels = 0;

      for (var px = 0; px < imgWidth * imgHeight; px++) {
        final i = px * 4;
        if (i + 3 >= data.length) break;
        final r = data[i];
        final g = data[i + 1];
        final b = data[i + 2];
        final a = data[i + 3];
        if (a < 128) continue;

        final maxC = r > g ? (r > b ? r : b) : (g > b ? g : b);
        final minC = r < g ? (r < b ? r : b) : (g < b ? g : b);
        final luma = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        // Skip pure black/white clipping extremes.
        if (luma < 8 || luma > 248) continue;

        usablePixels++;
        final saturation = maxC == 0 ? 0.0 : (maxC - minC) / maxC;
        final qr = r >> 4;
        final qg = g >> 4;
        final qb = b >> 4;
        final key = (qr << 8) | (qg << 4) | qb;

        // Weight strictly by area (pixel count) with only a light tie-breaker
        // so the color occupying the largest region of the cover wins.
        final baseWeight = 1.0 + saturation * 0.08;
        final allBucket = allBuckets.putIfAbsent(key, () => _ColorBucket());
        allBucket.rSum += r * baseWeight;
        allBucket.gSum += g * baseWeight;
        allBucket.bSum += b * baseWeight;
        allBucket.weightSum += baseWeight;

        // Track genuinely colored pixels separately so colored covers win over
        // neutral borders, while truly B&W covers stay monochrome.
        if (saturation >= 0.14 && luma >= 14 && luma <= 242) {
          chromaticPixels++;
          final cWeight = 1.0 + saturation * 0.12;
          final cBucket =
              chromaticBuckets.putIfAbsent(key, () => _ColorBucket());
          cBucket.rSum += r * cWeight;
          cBucket.gSum += g * cWeight;
          cBucket.bSum += b * cWeight;
          cBucket.weightSum += cWeight;
        }
      }

      if (allBuckets.isEmpty) {
        _cache[artworkPath] = defaultPalette;
        return defaultPalette;
      }

      // If at least 10% of usable pixels have real color, use chromatic
      // clusters for primary accuracy; otherwise treat the cover as monochrome.
      final isChromaticCover =
          usablePixels > 0 && (chromaticPixels / usablePixels) >= 0.10;
      final sourceBuckets = isChromaticCover && chromaticBuckets.isNotEmpty
          ? _mergeNearbyBuckets(chromaticBuckets.values.toList())
          : _mergeNearbyBuckets(allBuckets.values.toList());

      final sorted = sourceBuckets
        ..sort((a, b) => b.weightSum.compareTo(a.weightSum));

      final extracted = <Color>[];
      // Pass 1: pick the dominant color first, then distinct secondary hues.
      for (final bucket in sorted) {
        final raw = bucket.toColor();
        final c = extracted.isEmpty
            ? _tunePrimaryColor(raw, allowChromatic: isChromaticCover)
            : _tuneAmbientColor(raw, allowChromatic: isChromaticCover);
        if (extracted.isEmpty ||
            extracted.every(
              (prev) =>
                  _hueDistance(prev, c) >= 26 || _colorDistance(prev, c) >= 84,
            )) {
          extracted.add(c);
          if (extracted.length == 4) break;
        }
      }

      // Pass 2: if the cover is mostly one hue, fill remaining slots with
      // lighter/darker tonal variations actually present in the artwork.
      if (extracted.length < 4) {
        for (final bucket in sorted) {
          final c = _tuneAmbientColor(
            bucket.toColor(),
            allowChromatic: isChromaticCover,
          );
          if (extracted.every((prev) => _colorDistance(prev, c) >= 34)) {
            extracted.add(c);
            if (extracted.length == 4) break;
          }
        }
      }

      // Final safety fallback: derive harmonious shades from the primary cover
      // color.
      while (extracted.length < 4) {
        final base = extracted.isNotEmpty ? extracted.first : defaultPalette[0];
        final hsl = HSLColor.fromColor(base);
        final idx = extracted.length;
        final shiftedHue = isChromaticCover
            ? (hsl.hue + (idx == 1 ? 18 : (idx == 2 ? -18 : 34))) % 360
            : hsl.hue;
        final shiftedLight =
            (hsl.lightness + (idx.isOdd ? 0.07 : -0.06)).clamp(0.14, 0.48);
        extracted.add(
          hsl
              .withHue(shiftedHue < 0 ? shiftedHue + 360 : shiftedHue)
              .withLightness(shiftedLight)
              .toColor(),
        );
      }

      _cache[artworkPath] = extracted;
      return extracted;
    } catch (_) {
      return defaultPalette;
    }
  }

  /// Merges fine quantized buckets that sit close together in RGB space so a
  /// dominant region spanning a bin boundary isn't split and outvoted by a
  /// smaller cluster.
  List<_ColorBucket> _mergeNearbyBuckets(List<_ColorBucket> buckets) {
    buckets.sort((a, b) => b.weightSum.compareTo(a.weightSum));
    final merged = <_ColorBucket>[];
    for (final b in buckets) {
      final bColor = b.toColor();
      _ColorBucket? target;
      for (final existing in merged) {
        if (_colorDistance(existing.toColor(), bColor) <= 36) {
          target = existing;
          break;
        }
      }
      if (target != null) {
        target.rSum += b.rSum;
        target.gSum += b.gSum;
        target.bSum += b.bSum;
        target.weightSum += b.weightSum;
      } else {
        final copy = _ColorBucket()
          ..rSum = b.rSum
          ..gSum = b.gSum
          ..bSum = b.bSum
          ..weightSum = b.weightSum;
        merged.add(copy);
        if (merged.length >= 24) break;
      }
    }
    return merged;
  }

  Color _tunePrimaryColor(Color raw, {required bool allowChromatic}) {
    final hsl = HSLColor.fromColor(raw);
    if (!allowChromatic || hsl.saturation < 0.09) {
      final sat = hsl.saturation.clamp(0.0, 0.08);
      final light = hsl.lightness.clamp(0.18, 0.36);
      return hsl.withSaturation(sat).withLightness(light).toColor();
    }
    final sat = hsl.saturation.clamp(0.18, 0.88);
    final light = hsl.lightness.clamp(0.20, 0.46);
    return hsl.withSaturation(sat).withLightness(light).toColor();
  }

  Color _tuneAmbientColor(Color raw, {required bool allowChromatic}) {
    final hsl = HSLColor.fromColor(raw);
    if (!allowChromatic || hsl.saturation < 0.09) {
      final sat = hsl.saturation.clamp(0.0, 0.08);
      final light = hsl.lightness.clamp(0.16, 0.36);
      return hsl.withSaturation(sat).withLightness(light).toColor();
    }
    final sat = hsl.saturation.clamp(0.22, 0.82);
    final light = hsl.lightness.clamp(0.20, 0.48);
    return hsl.withSaturation(sat).withLightness(light).toColor();
  }

  double _hueDistance(Color a, Color b) {
    final ha = HSLColor.fromColor(a).hue;
    final hb = HSLColor.fromColor(b).hue;
    final diff = (ha - hb).abs();
    return diff > 180 ? 360 - diff : diff;
  }

  double _colorDistance(Color a, Color b) {
    final dr = ((a.r - b.r) * 255).abs();
    final dg = ((a.g - b.g) * 255).abs();
    final db = ((a.b - b.b) * 255).abs();
    return dr + dg + db;
  }
}

class _ColorBucket {
  double rSum = 0;
  double gSum = 0;
  double bSum = 0;
  double weightSum = 0;

  Color toColor() {
    if (weightSum == 0) return const Color(0xFF4F46E5);
    return Color.fromARGB(
      255,
      (rSum / weightSum).round().clamp(0, 255),
      (gSum / weightSum).round().clamp(0, 255),
      (bSum / weightSum).round().clamp(0, 255),
    );
  }
}
