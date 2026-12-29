import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Multi-color bottom-edge and full-screen vertical gradient palette sampled
/// directly from the lower strip of an animated cover (or static album cover)
/// in true undistorted RGB space.
@immutable
class EdgeBlendPalette {
  const EdgeBlendPalette({
    required this.leftEdge,
    required this.centerEdge,
    required this.rightEdge,
    required this.leftSeam,
    required this.centerSeam,
    required this.rightSeam,
    required this.midColor,
    required this.deepColor,
    required this.bottomColor,
  });

  final Color leftEdge;
  final Color centerEdge;
  final Color rightEdge;
  final Color leftSeam;
  final Color centerSeam;
  final Color rightSeam;
  final Color midColor;
  final Color deepColor;
  final Color bottomColor;

  static final EdgeBlendPalette fallback = EdgeBlendPalette.fromSingleColor(
    ArtworkPaletteService.defaultPalette.last,
  );

  /// Builds a harmonious multi-stop palette from a single base color.
  factory EdgeBlendPalette.fromSingleColor(Color raw) {
    return EdgeBlendPalette._fromZones(
      rawLeft: raw,
      rawCenter: raw,
      rawRight: raw,
      rawMain: raw,
    );
  }

  /// Builds a rich multi-color palette from left, center, right, and overall
  /// bottom-strip colors in pure linear RGB (zero HSL hue shift).
  factory EdgeBlendPalette._fromZones({
    required Color rawLeft,
    required Color rawCenter,
    required Color rawRight,
    required Color rawMain,
  }) {
    // Use the original luminance before limiting highlights, so pale covers
    // retain their tint all the way through the controls.
    final light = Curves.easeInOut.transform(
      ((rawMain.computeLuminance() - 0.18) / 0.42).clamp(0.0, 1.0),
    );
    Color shapeEdge(Color c) =>
        ArtworkPaletteService.ensureReadableDarkSingleColor(
          c,
          maxLuminance: 0.135 + 0.245 * light,
        );

    final mainEdge = shapeEdge(rawMain);
    final leftEdge = shapeEdge(Color.lerp(rawLeft, rawMain, 0.22)!);
    final centerEdge = shapeEdge(Color.lerp(rawCenter, rawMain, 0.22)!);
    final rightEdge = shapeEdge(Color.lerp(rawRight, rawMain, 0.22)!);

    final brightMix = (mainEdge.computeLuminance() / 0.08).clamp(0.0, 1.0);
    double scale(double dark, double pale) => dark + (pale - dark) * light;
    final midScale = scale(0.72 - brightMix * 0.20, 0.86);
    final deepScale = scale(0.46 - brightMix * 0.16, 0.69);
    final bottomScale = scale(0.20 - brightMix * 0.08, 0.52);

    final midColor = Color.lerp(Colors.black, mainEdge, midScale)!;
    final deepColor = Color.lerp(Colors.black, mainEdge, deepScale)!;
    final bottomColor = Color.lerp(Colors.black, mainEdge, bottomScale)!;

    // Exact seam color where the tall artwork overlay hands off to the lower
    // full-screen backdrop so there is zero horizontal color discontinuity.
    final leftSeam = Color.lerp(leftEdge, midColor, 0.42)!;
    final centerSeam = Color.lerp(centerEdge, midColor, 0.42)!;
    final rightSeam = Color.lerp(rightEdge, midColor, 0.42)!;

    return EdgeBlendPalette(
      leftEdge: leftEdge,
      centerEdge: centerEdge,
      rightEdge: rightEdge,
      leftSeam: leftSeam,
      centerSeam: centerSeam,
      rightSeam: rightSeam,
      midColor: midColor,
      deepColor: deepColor,
      bottomColor: bottomColor,
    );
  }

  static EdgeBlendPalette lerp(
    EdgeBlendPalette a,
    EdgeBlendPalette b,
    double t,
  ) {
    return EdgeBlendPalette(
      leftEdge: Color.lerp(a.leftEdge, b.leftEdge, t)!,
      centerEdge: Color.lerp(a.centerEdge, b.centerEdge, t)!,
      rightEdge: Color.lerp(a.rightEdge, b.rightEdge, t)!,
      leftSeam: Color.lerp(a.leftSeam, b.leftSeam, t)!,
      centerSeam: Color.lerp(a.centerSeam, b.centerSeam, t)!,
      rightSeam: Color.lerp(a.rightSeam, b.rightSeam, t)!,
      midColor: Color.lerp(a.midColor, b.midColor, t)!,
      deepColor: Color.lerp(a.deepColor, b.deepColor, t)!,
      bottomColor: Color.lerp(a.bottomColor, b.bottomColor, t)!,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EdgeBlendPalette &&
          leftEdge == other.leftEdge &&
          centerEdge == other.centerEdge &&
          rightEdge == other.rightEdge &&
          leftSeam == other.leftSeam &&
          centerSeam == other.centerSeam &&
          rightSeam == other.rightSeam &&
          midColor == other.midColor &&
          deepColor == other.deepColor &&
          bottomColor == other.bottomColor;

  @override
  int get hashCode => Object.hash(
    leftEdge,
    centerEdge,
    rightEdge,
    leftSeam,
    centerSeam,
    rightSeam,
    midColor,
    deepColor,
    bottomColor,
  );
}

class ArtworkPaletteService {
  static const MethodChannel _nativeChannel = MethodChannel(
    'com.kazu.music/media_scanner',
  );

  static const _streamChannel = MethodChannel('com.kazu.music/motion_frame');

  // Only colors are retained in memory. Reuse an exact local sample when
  // disabling the cache turns the same artwork into a streaming URL.
  void rememberStreamBlend(String? path, String? stream) {
    final palette = getCachedEdgeBlendPalette(path);
    if (palette != null && stream != null && _isRemoteUrl(stream)) {
      _edgePaletteCache[stream] = palette;
    }
  }

  final _pendingSamples = <String, Future<EdgeBlendPalette?>>{};

  Future<EdgeBlendPalette?> prepareSample(String source, Future<Uri?> Function() resolve) {
    final cached = _edgePaletteCache[source];
    if (cached != null) return Future.value(cached);
    return _pendingSamples.putIfAbsent(source, () async {
      try {
        final asset = await resolve();
        return asset == null ? null : await streamBlend(source, asset);
      } catch (_) {
        return null;
      } finally {
        _pendingSamples.remove(source);
      }
    });
  }

  Future<EdgeBlendPalette?> streamBlend(String stream, Uri asset) async {
    final cached = _edgePaletteCache[stream];
    if (cached != null) return cached;
    if (asset.scheme != 'https') return null;
    final frame = await _decodeVideoFrameRgba(asset.toString(), streaming:true);
    if (frame == null) return null;
    return _edgePaletteCache[stream] = edgeBlendPaletteFromRgba(frame.rgba,frame.width,frame.height);
  }

  final Map<String, List<Color>> _cache = {};
  final Map<String, Color> _edgeCache = {};
  final Map<String, EdgeBlendPalette> _edgePaletteCache = {};

  static const List<Color> defaultPalette = [
    Color(0xFF27272A),
    Color(0xFF18181B),
    Color(0xFF0E0E11),
  ];

  /// Preserves the exact RGB hue of [raw] with zero HSL distortion.
  /// Dark and mid-tone colors (e.g. near-black `#010001` or deep navy
  /// `#04081E`) pass through unchanged so dark blues and blacks never shift
  /// toward violet. Only bright/light colors (`computeLuminance() > 0.14`) are
  /// scaled linearly in RGB toward black so white controls remain crisp.
  static Color ensureReadableDarkSingleColor(
    Color raw, {
    double maxLuminance = 0.14,
  }) {
    final lum = raw.computeLuminance();
    if (lum <= maxLuminance) return raw;
    var lo = 0.0;
    var hi = 1.0;
    for (var i = 0; i < 10; i++) {
      final mid = (lo + hi) * 0.5;
      final candidate = Color.lerp(Colors.black, raw, mid)!;
      if (candidate.computeLuminance() > maxLuminance) {
        hi = mid;
      } else {
        lo = mid;
      }
    }
    return Color.lerp(Colors.black, raw, lo)!;
  }

  /// Computes the true undistorted RGB dominant color along the bottom edge
  /// strip of [rgba] (width × height) within horizontal fraction
  /// `[startXFrac, endXFrac)`, including dark/near-black pixels with zero
  /// saturation boost or lightness lifting.
  static Color dominantBottomEdgeColorFromRgba(
    List<int> rgba,
    int width,
    int height, {
    double startYFrac = 0.74,
    double startXFrac = 0.06,
    double endXFrac = 0.94,
  }) {
    if (width <= 0 || height <= 0 || rgba.length < width * height * 4) {
      return defaultPalette.last;
    }
    final startY = (height * startYFrac).floor().clamp(0, height - 1);
    final startX = (width * startXFrac).floor().clamp(0, width - 1);
    final endX = (width * endXFrac).ceil().clamp(startX + 1, width);

    final buckets = <int, _ColorBucket>{};
    for (var y = startY; y < height; y++) {
      // Weight rows closer to the very bottom slightly higher so the blend
      // hugs the exact pixels touching the seam.
      final rowWeight =
          1.0 + 0.65 * ((y - startY) / ((height - startY).clamp(1, height)));
      for (var x = startX; x < endX; x++) {
        final i = (y * width + x) * 4;
        if (i + 3 >= rgba.length) break;
        if (rgba[i + 3] < 128) continue;
        final r = rgba[i];
        final g = rgba[i + 1];
        final b = rgba[i + 2];
        final key = ((r >> 4) << 8) | ((g >> 4) << 4) | (b >> 4);
        final bucket = buckets.putIfAbsent(key, () => _ColorBucket());
        bucket.rSum += r * rowWeight;
        bucket.gSum += g * rowWeight;
        bucket.bSum += b * rowWeight;
        bucket.weightSum += rowWeight;
      }
    }
    if (buckets.isEmpty) return defaultPalette.last;

    // Merge nearby RGB clusters (distance <= 36) without any HSL manipulation
    // so a dominant dark-blue bottom edge beats small corner badges/text.
    final list = buckets.values.toList()
      ..sort((a, b) => b.weightSum.compareTo(a.weightSum));
    final merged = <_ColorBucket>[];
    for (final b in list) {
      final bc = b.toColor();
      _ColorBucket? target;
      for (final existing in merged) {
        final ec = existing.toColor();
        final dist =
            ((ec.r - bc.r) * 255).abs() +
            ((ec.g - bc.g) * 255).abs() +
            ((ec.b - bc.b) * 255).abs();
        if (dist <= 36) {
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
        if (merged.length >= 16) break;
      }
    }
    merged.sort((a, b) => b.weightSum.compareTo(a.weightSum));
    return merged.first.toColor();
  }

  /// Extracts a multi-zone (left, center, right) + multi-stop vertical blend
  /// palette directly from raw RGBA image or video-frame pixels.
  static EdgeBlendPalette edgeBlendPaletteFromRgba(
    List<int> rgba,
    int width,
    int height,
  ) {
    if (width <= 0 || height <= 0 || rgba.length < width * height * 4) {
      return EdgeBlendPalette.fallback;
    }
    final rawLeft = dominantBottomEdgeColorFromRgba(
      rgba,
      width,
      height,
      startYFrac: 0.76,
      startXFrac: 0.02,
      endXFrac: 0.38,
    );
    final rawCenter = dominantBottomEdgeColorFromRgba(
      rgba,
      width,
      height,
      startYFrac: 0.76,
      startXFrac: 0.28,
      endXFrac: 0.72,
    );
    final rawRight = dominantBottomEdgeColorFromRgba(
      rgba,
      width,
      height,
      startYFrac: 0.76,
      startXFrac: 0.62,
      endXFrac: 0.98,
    );
    final rawMain = dominantBottomEdgeColorFromRgba(
      rgba,
      width,
      height,
      startYFrac: 0.76,
      startXFrac: 0.04,
      endXFrac: 0.96,
    );
    return EdgeBlendPalette._fromZones(
      rawLeft: rawLeft,
      rawCenter: rawCenter,
      rawRight: rawRight,
      rawMain: rawMain,
    );
  }

  Color? getCachedEdgeBlendColor(String? artworkPath) {
    if (artworkPath == null || artworkPath.isEmpty) return null;
    return _edgeCache[artworkPath];
  }

  EdgeBlendPalette? getCachedEdgeBlendPalette(String? path) {
    if (path == null || path.isEmpty) return null;
    return _edgePaletteCache[path];
  }

  static bool _isRemoteUrl(String path) =>
      path.startsWith('http://') || path.startsWith('https://');

  static bool _isImageFile(String path) {
    final lower = path.split('?').first.toLowerCase();
    return lower.endsWith('.gif') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg');
  }

  Future<({List<int> rgba, int width, int height})?> _decodeImageRgba(
    String path, {
    int targetWidth = 48,
    int targetHeight = 64,
  }) async {
    try {
      final file = File(path);
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) return null;
      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: targetWidth,
        targetHeight: targetHeight,
      );
      final frame = await codec.getNextFrame();
      final w = frame.image.width;
      final h = frame.image.height;
      final byteData = await frame.image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      frame.image.dispose();
      codec.dispose();
      if (byteData == null) return null;
      return (rgba: byteData.buffer.asUint8List(), width: w, height: h);
    } catch (_) {
      return null;
    }
  }

  Future<({List<int> rgba, int width, int height})?> _decodeVideoFrameRgba(
    String path, {bool streaming = false}
  ) async {
    if (!streaming && (!Platform.isAndroid || _isRemoteUrl(path))) return null;
    try {
      final channel = streaming ? _streamChannel : _nativeChannel;
      final raw = await channel.invokeMapMethod<String, dynamic>(
        'extractVideoFrameRgba',
        {'path': path},
      );
      if (raw == null) return null;
      final w = raw['width'] as int?;
      final h = raw['height'] as int?;
      final bytes = raw['rgba'] as Uint8List?;
      if (w == null || h == null || bytes == null || w <= 0 || h <= 0) {
        return null;
      }
      if (bytes.length < w * h * 4) return null;
      return (rgba: bytes, width: w, height: h);
    } catch (_) {
      return null;
    }
  }

  /// Extracts a multi-color bottom-edge blend palette, prioritizing the actual
  /// tall animated video/GIF frame when available locally, then falling back
  /// to the static album artwork and finally [fallbackColor].
  Future<EdgeBlendPalette> extractEdgeBlendPalette({
    String? canvasPath,
    String? artworkPath,
    Color? fallbackColor,
  }) async {
    if (canvasPath != null &&
        canvasPath.isNotEmpty &&
        !_isRemoteUrl(canvasPath)) {
      final cached = _edgePaletteCache[canvasPath];
      if (cached != null) return cached;

      final decoded = _isImageFile(canvasPath)
          ? await _decodeImageRgba(canvasPath)
          : await _decodeVideoFrameRgba(canvasPath);
      if (decoded != null) {
        final palette = edgeBlendPaletteFromRgba(
          decoded.rgba,
          decoded.width,
          decoded.height,
        );
        _edgePaletteCache[canvasPath] = palette;
        return palette;
      }
    }

    if (artworkPath != null && artworkPath.isNotEmpty) {
      final cached = _edgePaletteCache[artworkPath];
      if (cached != null) return cached;

      final decoded = await _decodeImageRgba(
        artworkPath,
        targetWidth: 48,
        targetHeight: 48,
      );
      if (decoded != null) {
        final palette = edgeBlendPaletteFromRgba(
          decoded.rgba,
          decoded.width,
          decoded.height,
        );
        _edgePaletteCache[artworkPath] = palette;
        return palette;
      }
    }

    if (fallbackColor != null) {
      return EdgeBlendPalette.fromSingleColor(fallbackColor);
    }
    return EdgeBlendPalette.fallback;
  }

  Future<Color> extractEdgeBlendColor(String? artworkPath) async {
    if (artworkPath == null || artworkPath.isEmpty) {
      return defaultPalette.last;
    }
    final cached = _edgeCache[artworkPath];
    if (cached != null) return cached;

    final decoded = await _decodeImageRgba(
      artworkPath,
      targetWidth: 48,
      targetHeight: 48,
    );
    if (decoded == null) return defaultPalette.last;
    final color = dominantBottomEdgeColorFromRgba(
      decoded.rgba,
      decoded.width,
      decoded.height,
    );
    _edgeCache[artworkPath] = color;
    return color;
  }

  /// Samples the full cover for Soft Waves. A hue can qualify even if it
  /// occupies only a small part of the image.
  static List<Color> softWaveColors(List<int> rgba) {
    final buckets = <int, _ColorBucket>{};
    for (var offset = 0; offset + 3 < rgba.length; offset += 4) {
      if (rgba[offset + 3] < 128) continue;
      final r = rgba[offset];
      final g = rgba[offset + 1];
      final b = rgba[offset + 2];
      final hsl = HSLColor.fromColor(Color.fromARGB(255, r, g, b));
      final chromatic = hsl.saturation >= 0.18 &&
          hsl.lightness > 0.06 && hsl.lightness < 0.94;
      final key = chromatic
          ? ((hsl.hue + 15) / 30).floor() % 12
          : 12 + (hsl.lightness * 3).floor().clamp(0, 2);
      final bucket = buckets.putIfAbsent(key, () => _ColorBucket());
      bucket.rSum += r;
      bucket.gSum += g;
      bucket.bSum += b;
      bucket.weightSum++;
    }

    final groups = buckets.entries.where((entry) => entry.value.weightSum >= 2)
        .toList()
      ..sort((a, b) => b.value.weightSum.compareTo(a.value.weightSum));
    return groups.map((group) {
      final color = group.value.toColor();
      if (group.key >= 12) return color;
      final hsl = HSLColor.fromColor(color);
      return hsl.withLightness(hsl.lightness.clamp(0.30, 0.52)).toColor();
    }).toList(growable: false);
  }

  List<Color>? getCachedPalette(String? artworkPath) {
    if (artworkPath == null || artworkPath.isEmpty) return null;
    return _cache[artworkPath];
  }

  final _pendingColors=<String,Future<List<Color>>>{};
  Future<List<Color>> extractPalette(String? artworkPath) {
    if(artworkPath==null || artworkPath.isEmpty)return Future.value(defaultPalette);
    final cached=_cache[artworkPath];
    if(cached!=null)return Future.value(cached);
    return _pendingColors.putIfAbsent(artworkPath,()=>_decodePalette(artworkPath).whenComplete((){_pendingColors.remove(artworkPath);}));
  }
  Future<List<Color>> _decodePalette(String artworkPath) async {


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

      final marginX = (imgWidth * 0.12).round();
      final marginY = (imgHeight * 0.12).round();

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
        if (luma < 12 || luma > 245) continue;

        usablePixels++;
        final x = px % imgWidth;
        final y = px ~/ imgWidth;
        final inInner = x >= marginX &&
            x < imgWidth - marginX &&
            y >= marginY &&
            y < imgHeight - marginY;
        final posWeight = inInner ? 1.15 : 0.85;

        final saturation = maxC == 0 ? 0.0 : (maxC - minC) / maxC;
        final qr = r >> 4;
        final qg = g >> 4;
        final qb = b >> 4;
        final key = (qr << 8) | (qg << 4) | qb;

        final baseWeight = posWeight * (1.0 + saturation * 0.75);
        final allBucket = allBuckets.putIfAbsent(key, () => _ColorBucket());
        allBucket.rSum += r * baseWeight;
        allBucket.gSum += g * baseWeight;
        allBucket.bSum += b * baseWeight;
        allBucket.weightSum += baseWeight;

        // Track genuinely colored pixels separately so subtle colored covers
        // win over neutral borders, while truly B&W covers stay neutral.
        if (saturation >= 0.14 && luma >= 18 && luma <= 240) {
          chromaticPixels++;
          final cWeight = posWeight * (1.0 + saturation * 1.1);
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
