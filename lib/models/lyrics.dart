class LyricWord {
  const LyricWord({
    required this.text,
    required this.start,
    required this.end,
  });

  final String text;
  final Duration start;
  final Duration end;

  double progressAt(Duration position) {
    if (position <= start) return 0.0;
    if (position >= end) return 1.0;
    final total = (end - start).inMilliseconds;
    if (total <= 0) return 1.0;
    return ((position - start).inMilliseconds / total).clamp(0.0, 1.0);
  }
}

class LyricLine {
  const LyricLine({
    required this.start,
    required this.end,
    required this.text,
    required this.words,
    required this.hasExactWordTimings,
    this.hasInferredEnd = false,
    this.alignRight = false,
    this.bgWords = const [],
    this.bgText,
    this.isBackgroundOnly = false,
  });

  final Duration start;
  final Duration end;
  final String text;
  final List<LyricWord> words;
  final bool hasExactWordTimings;
  final bool hasInferredEnd;

  /// Duets: the second singer is shown on the right, like Apple Music.
  final bool alignRight;

  /// Background vocals (Apple Music `ttm:role="x-bg"` or `((...))`), rendered
  /// smaller underneath the main lyric line.
  final List<LyricWord> bgWords;
  final String? bgText;
  final bool isBackgroundOnly;

  bool get isInstrumental =>
      _instrumentalPlaceholder.hasMatch(text.trim()) &&
      (bgText == null || bgText!.trim().isEmpty) &&
      bgWords.every((word) => word.text.trim().isEmpty);

  static final _instrumentalPlaceholder = RegExp(r'^(?:\s*|(?:\.\s*){3,}|…+|(?:•\s*){3,})$');
}

typedef InstrumentalGap = ({Duration start, Duration end, int beforeLine});

class LyricsDocument {
  const LyricsDocument({
    required this.lines,
    required this.isSynced,
    required this.hasExactWordTimings,
    required this.source,
    this.plainText,
  });

  final List<LyricLine> lines;
  final bool isSynced;
  final bool hasExactWordTimings;
  final String source;
  final String? plainText;

  bool get isEmpty => lines.isEmpty && (plainText == null || plainText!.trim().isEmpty);

  /// Finds sustained gaps between vocal cues, including overlapping vocal lines.
  /// A start-only lyric format needs a conservative estimate of each line's end.
  List<InstrumentalGap> instrumentalGaps() {
    if (!isSynced) return const [];

    const minimumGap = Duration(seconds: 8);
    final gaps = <InstrumentalGap>[];
    Duration? vocalEnd;

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (line.isInstrumental) continue;
      if (vocalEnd != null && line.start - vocalEnd >= minimumGap) {
        gaps.add((start: vocalEnd, end: line.start, beforeLine: i));
      }

      var end = line.end;
      if (line.hasInferredEnd) {
        final length = line.text.runes.length + (line.bgText?.runes.length ?? 0);
        // Allow for held notes and slow delivery before inferring silence.
        final estimateMs = (3500 + length * 150).clamp(7000, 30000);
        end = line.start + Duration(milliseconds: estimateMs);
        final next = i + 1 < lines.length ? lines[i + 1].start : null;
        if (next != null && next > line.start && next < end) end = next;
      } else {
        for (final word in [...line.words, ...line.bgWords]) {
          if (word.end > end) end = word.end;
        }
      }
      if (vocalEnd == null || end > vocalEnd) vocalEnd = end;
    }
    return gaps;
  }

  /// Returns the index of the active lyric line at [position], or `-1` if before the first line.
  int activeLineIndexAt(Duration position) {
    if (!isSynced || lines.isEmpty) return -1;
    var low = 0;
    var high = lines.length - 1;
    var best = -1;
    while (low <= high) {
      final mid = (low + high) >> 1;
      if (lines[mid].start <= position) {
        best = mid;
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }
    return best;
  }

  /// Every line that is being sung at [position]. Overlapping duet lines are
  /// all returned; the latest started line stays active briefly after it ends.
  List<int> activeLineIndicesAt(Duration position) {
    final latest = activeLineIndexAt(position);
    if (latest < 0) return const [];
    final result = <int>[];
    final from = latest - 4 < 0 ? 0 : latest - 4;
    for (var i = from; i <= latest; i++) {
      final line = lines[i];
      final grace = i == latest
          ? const Duration(milliseconds: 1200)
          : const Duration(milliseconds: 150);
      if (position < line.end + grace) result.add(i);
    }
    return result;
  }

  LyricsDocument copyWith({
    List<LyricLine>? lines,
    bool? isSynced,
    bool? hasExactWordTimings,
    String? source,
    String? plainText,
  }) {
    return LyricsDocument(
      lines: lines ?? this.lines,
      isSynced: isSynced ?? this.isSynced,
      hasExactWordTimings: hasExactWordTimings ?? this.hasExactWordTimings,
      source: source ?? this.source,
      plainText: plainText ?? this.plainText,
    );
  }
}
