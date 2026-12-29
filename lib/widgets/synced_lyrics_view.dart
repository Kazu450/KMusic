import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import '../models/lyrics.dart';
import '../theme/app_tokens.dart';
import 'empty_state_view.dart';
import 'error_state_card.dart';
import 'loading_status.dart';
import 'skeleton_list.dart';

enum LyricsLoadState { loading, empty, error, data }

typedef _LyricViewState = ({
  List<int> active,
  int latest,
  int? gapBefore,
  bool showDots,
});
typedef _LyricScrollTarget = ({int index, bool isGap});

class SyncedLyricsView extends StatefulWidget {
  const SyncedLyricsView({
    super.key,
    this.centered = false,
    this.forceLeft = false,
    this.tapToSeek = true,
    this.fontSize = 25,
    required this.loadState,
    required this.document,
    required this.isPlaying,
    required this.positionProvider,
    required this.onSeek,
    required this.onFetchOnline,
    required this.onImportFile,
    required this.onAdjustTiming,
    this.onEditLyrics,
    this.errorMessage,
    this.toolbarIconColor,
  });

  final LyricsLoadState loadState;
  final LyricsDocument? document;
  final bool isPlaying;
  final bool centered, forceLeft, tapToSeek;
  final double fontSize;

  /// Returns the live (frame-accurate) playback position, already adjusted by
  /// the user's lyrics offsets.
  final Duration Function() positionProvider;
  final ValueChanged<Duration> onSeek;
  final VoidCallback onFetchOnline;
  final VoidCallback onImportFile;
  final VoidCallback onAdjustTiming;
  final VoidCallback? onEditLyrics;
  final String? errorMessage;
  final Color? toolbarIconColor;

  @override
  State<SyncedLyricsView> createState() => _SyncedLyricsViewState();
}

class _SyncedLyricsViewState extends State<SyncedLyricsView>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final ScrollController _scrollController = ScrollController();
  final Map<int, GlobalKey> _lineKeys = {};
  final Map<int, GlobalKey> _gapKeys = {};
  final ValueNotifier<Duration> _clock = ValueNotifier(Duration.zero);
  static const _inactiveLyrics = (
    active: <int>[],
    latest: -1,
    gapBefore: null,
    showDots: false,
  );
  final ValueNotifier<_LyricViewState> _lineState = ValueNotifier(
    _inactiveLyrics,
  );
  List<InstrumentalGap> _instrumentalGaps = const [];
  final Map<int, Widget> _pastCache = {};
  final Map<int, Widget> _futureCache = {};

  late final Ticker _ticker;
  Duration? _lastTickElapsed;
  _LyricScrollTarget? _springTarget;
  bool _isSpringActive = false;
  double _scrollVelocity = 0.0;
  bool _userScrolling = false;
  bool _isAwayFromCurrent = false;
  bool _appResumed = true;
  Timer? _resumeTimer;

  bool get _hasSyncedLyrics => widget.document?.isSynced ?? false;
  bool get _shouldTick =>
      _appResumed && _hasSyncedLyrics && (widget.isPlaying || _isSpringActive);

  void _syncTicker() {
    if (_shouldTick) {
      if (!_ticker.isActive) {
        _lastTickElapsed = null;
        _ticker.start();
      }
    } else if (_ticker.isActive) {
      _ticker.stop();
      _lastTickElapsed = null;
    }
  }

  static const double _springOmega = 6.2;
  static const _countdownLength = Duration(seconds: 3);
  static const _countdownFadeLead = Duration(milliseconds: 300);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _appResumed =
        lifecycle == null ||
        lifecycle == AppLifecycleState.resumed ||
        lifecycle == AppLifecycleState.inactive;
    _updateInstrumentalGaps();
    _syncState(widget.positionProvider(), allowScroll: false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = _currentScrollTarget;
      if (target.index >= 0) {
        final offset = _targetOffset(target);
        if (offset != null) {
          _springTarget = target;
          _scrollController.jumpTo(offset);
        }
      }
    });
    _ticker = createTicker(_onTick);
    _syncTicker();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed =
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    if (_appResumed == resumed) return;
    _appResumed = resumed;
    if (_appResumed && mounted) {
      _syncState(widget.positionProvider(), allowScroll: true);
    }
    _syncTicker();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    _resumeTimer?.cancel();
    _scrollController.dispose();
    _lineState.dispose();
    _clock.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _pastCache.clear();
    _futureCache.clear();
  }

  void _syncState(Duration pos, {bool allowScroll = true}) {
    _clock.value = pos;

    final doc = widget.document;
    if (doc == null || !doc.isSynced) {
      _lineState.value = _inactiveLyrics;
      return;
    }

    final gap = _instrumentalGapAt(pos);
    final showDots =
        widget.isPlaying &&
        gap != null &&
        pos >= gap.start + const Duration(milliseconds: 900) &&
        pos >= gap.end - _countdownLength - _countdownFadeLead &&
        pos < gap.end - _countdownFadeLead;
    final nextActive = gap == null
        ? doc
              .activeLineIndicesAt(pos)
              .where((i) => !doc.lines[i].isInstrumental)
              .toList()
        : const <int>[];
    var nextLatest = doc.activeLineIndexAt(pos);
    while (nextLatest >= 0 && doc.lines[nextLatest].isInstrumental) {
      nextLatest--;
    }
    final prev = _lineState.value;
    if (prev.latest != nextLatest ||
        prev.gapBefore != gap?.beforeLine ||
        prev.showDots != showDots ||
        !listEquals(prev.active, nextActive)) {
      _lineState.value = (
        active: nextActive,
        latest: nextLatest,
        gapBefore: gap?.beforeLine,
        showDots: showDots,
      );
    }

    final target = _currentScrollTarget;
    if (allowScroll && !_userScrolling && target != _springTarget) {
      _startSpring(target);
    }
  }

  void _updateInstrumentalGaps() {
    _instrumentalGaps = widget.document?.instrumentalGaps() ?? const [];
    _gapKeys
      ..clear()
      ..addEntries(
        _instrumentalGaps.map((gap) => MapEntry(gap.beforeLine, GlobalKey())),
      );
  }

  InstrumentalGap? _instrumentalGapAt(Duration position) {
    var low = 0;
    var high = _instrumentalGaps.length - 1;
    while (low <= high) {
      final index = (low + high) >> 1;
      final gap = _instrumentalGaps[index];
      if (position < gap.start) {
        high = index - 1;
      } else if (position >= gap.end) {
        low = index + 1;
      } else {
        return gap;
      }
    }
    return null;
  }

  _LyricScrollTarget get _currentScrollTarget {
    final state = _lineState.value;
    final gap = state.gapBefore;
    return (index: gap ?? state.latest, isGap: gap != null);
  }

  void _startSpring(_LyricScrollTarget target) {
    _springTarget = target;
    _isSpringActive = true;
    _syncTicker();
  }

  void _stopSpring() {
    _isSpringActive = false;
    _scrollVelocity = 0.0;
    _syncTicker();
  }

  void _stepSpring(Duration elapsed) {
    final prev = _lastTickElapsed;
    _lastTickElapsed = elapsed;
    if (_userScrolling || !_scrollController.hasClients) {
      return;
    }
    if (prev == null) return;

    final scrollTarget = _springTarget;
    if (scrollTarget == null) {
      if (_isSpringActive) _stopSpring();
      return;
    }

    final pos = _scrollController.position;
    final target = _targetOffset(scrollTarget);
    if (target == null) return;

    final displacement = pos.pixels - target;
    if (!_isSpringActive) {
      // Re-engage smoothly if layout above shifted (e.g. a background vocal
      // smoothly expanded or collapsed).
      if (widget.isPlaying && displacement.abs() > 1.2) {
        _isSpringActive = true;
      } else {
        return;
      }
    }

    final dt = ((elapsed - prev).inMicroseconds / 1000000.0).clamp(0.001, 0.05);
    if (displacement.abs() < 0.35 && _scrollVelocity.abs() < 4.0) {
      if (displacement.abs() > 0.01) {
        _scrollController.jumpTo(target);
      }
      _stopSpring();
      return;
    }

    // Exact analytical critically-damped spring: smooth continuous velocity
    // across rapid lyric changes with zero overshoot or stop-start stutter.
    final expTerm = math.exp(-_springOmega * dt);
    final a = displacement;
    final b = _scrollVelocity + _springOmega * a;
    final nextOffset = (target + (a + b * dt) * expTerm).clamp(
      pos.minScrollExtent,
      pos.maxScrollExtent,
    );
    _scrollVelocity = (b - _springOmega * (a + b * dt)) * expTerm;
    _scrollController.jumpTo(nextOffset);
  }

  void _onTick(Duration elapsed) {
    if (widget.isPlaying) {
      _syncState(widget.positionProvider(), allowScroll: true);
    }
    _stepSpring(elapsed);
  }

  @override
  void didUpdateWidget(covariant SyncedLyricsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.document != oldWidget.document) {
      _updateInstrumentalGaps();
      _lineKeys.clear();
      _pastCache.clear();
      _futureCache.clear();
      _springTarget = null;
      _isSpringActive = false;
      _scrollVelocity = 0.0;
      _userScrolling = false;
      _isAwayFromCurrent = false;
      if (_scrollController.hasClients) _scrollController.jumpTo(0);
    }
    _syncState(widget.positionProvider(), allowScroll: false);
    _syncTicker();
  }

  double? _targetOffset(_LyricScrollTarget target) {
    if (!mounted || !_scrollController.hasClients) return null;
    if (target.index < 0) return _scrollController.position.minScrollExtent;
    final keys = target.isGap ? _gapKeys : _lineKeys;
    final ctx = keys[target.index]?.currentContext;
    if (ctx == null) return null;
    final renderObj = ctx.findRenderObject();
    if (renderObj == null || !renderObj.attached) return null;

    final viewport = RenderAbstractViewport.of(renderObj);
    final pos = _scrollController.position;
    final align = pos.viewportDimension < 340 ? 0.24 : 0.28;
    final revealed = viewport.getOffsetToReveal(renderObj, align);
    return revealed.offset.clamp(pos.minScrollExtent, pos.maxScrollExtent);
  }

  bool _computeAwayFromCurrent() {
    if (!mounted || !_scrollController.hasClients) return false;
    final doc = widget.document;
    if (doc == null || !doc.isSynced) return false;

    final pos = _scrollController.position;
    final threshold = _isAwayFromCurrent ? 40.0 : 64.0;
    final target = _targetOffset(_currentScrollTarget);
    if (target == null) return false;
    return (pos.pixels - target).abs() > threshold;
  }

  void _updateAwayFromCurrent() {
    final away = _computeAwayFromCurrent();
    if (away != _isAwayFromCurrent && mounted) {
      setState(() => _isAwayFromCurrent = away);
    }
  }

  void _jumpToCurrent() {
    _resumeTimer?.cancel();
    if (_userScrolling || _isAwayFromCurrent) {
      setState(() {
        _userScrolling = false;
        _isAwayFromCurrent = false;
      });
    }
    final doc = widget.document;
    if (doc == null) return;
    if (_scrollController.hasClients) _startSpring(_currentScrollTarget);
  }

  void _onUserScroll() {
    _isSpringActive = false;
    _scrollVelocity = 0.0;
    final away = _computeAwayFromCurrent();
    if (!_userScrolling || away != _isAwayFromCurrent) {
      setState(() {
        _userScrolling = true;
        _isAwayFromCurrent = away;
      });
    }
    _resumeTimer?.cancel();
    _resumeTimer = Timer(const Duration(seconds: 5), () {
      if (!mounted) return;
      if (widget.isPlaying) {
        setState(() {
          _userScrolling = false;
          _isAwayFromCurrent = false;
        });
        _startSpring(_currentScrollTarget);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    switch (widget.loadState) {
      case LyricsLoadState.loading:
        return Column(
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(8, 12, 8, 0),
              child: LoadingStatus(label: 'Loading lyrics…'),
            ),
            Expanded(child: _buildSkeleton(p)),
          ],
        );
      case LyricsLoadState.error:
        return Center(
          child: SingleChildScrollView(
            child: ErrorStateCard(
              title: 'Could not load lyrics',
              message:
                  widget.errorMessage ?? 'Unable to fetch or parse lyrics.',
              onRetry: widget.onFetchOnline,
            ),
          ),
        );
      case LyricsLoadState.empty:
        return _buildEmpty();
      case LyricsLoadState.data:
        final doc = widget.document;
        if (doc == null || doc.isEmpty) return _buildEmpty();
        return _buildLyricsBody(context, p, doc);
    }
  }

  Widget _buildEmpty() {
    return Center(
      child: SingleChildScrollView(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            EmptyStateView(
              title: 'No lyrics found for this track',
              description: 'Fetch synced lyrics online, import a local .lrc / .ttml file, or paste your own lyrics.',
              primaryLabel: 'Fetch online',
              onPrimaryPressed: widget.onFetchOnline,
              secondaryLabel: widget.onEditLyrics != null
                  ? 'Paste / edit lyrics'
                  : 'Import file',
              onSecondaryPressed: widget.onEditLyrics ?? widget.onImportFile,
            ),
            if (widget.onEditLyrics != null) ...[
              const SizedBox(height: 4),
              TextButton(
                onPressed: widget.onImportFile,
                child: const Text('Import .lrc or .ttml file'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSkeleton(KazuPalette p) {
    const lineFractions = <double?>[
      0.74,
      0.56,
      0.84,
      0.42,
      null,
      0.68,
      0.80,
      0.50,
      0.64,
      null,
      0.72,
      0.46,
    ];
    final tone = p.isDark
        ? Colors.white.withValues(alpha: 0.14)
        : p.subtle.withValues(alpha: 0.85);

    return ExcludeSemantics(
      child: ShimmerSweep(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final maxW = (constraints.maxWidth - 24).clamp(120.0, 560.0);
            return ListView.separated(
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 28),
              itemCount: lineFractions.length,
              separatorBuilder: (_, _) => const SizedBox(height: 18),
              itemBuilder: (_, idx) {
                final frac = lineFractions[idx];
                if (frac == null) {
                  return const SizedBox(height: 14);
                }
                return Align(
                  alignment: Alignment.centerLeft,
                  child: SizedBox(
                    height: 15,
                    width: maxW * frac,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [tone, tone, tone.withValues(alpha: 0.35)],
                          stops: const [0.0, 0.84, 1.0],
                        ),
                      ),
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }

  Widget _buildLyricsBody(
    BuildContext context,
    KazuPalette p,
    LyricsDocument doc,
  ) {
    final toolbarIconColor = widget.toolbarIconColor ?? p.iconIdle;
    return LayoutBuilder(
      builder: (context, constraints) {
        final compactHeight = constraints.maxHeight < 380;
        final btnConstraints = compactHeight
            ? const BoxConstraints(minWidth: 36, minHeight: 34)
            : null;
        final btnPadding = compactHeight ? EdgeInsets.zero : null;
        final btnDensity = compactHeight ? VisualDensity.compact : null;
        final fadeStops = compactHeight
            ? const [0.0, 0.04, 0.88, 1.0]
            : const [0.0, 0.05, 0.86, 1.0];
        final listPadding = compactHeight
            ? const EdgeInsets.fromLTRB(4, 8, 4, 48)
            : const EdgeInsets.fromLTRB(4, 24, 4, 96);

        return Stack(
          children: [
            Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (doc.isSynced)
                      IconButton(
                        onPressed: widget.onAdjustTiming,
                        visualDensity: btnDensity,
                        padding: btnPadding,
                        constraints: btnConstraints,
                        icon: Icon(
                          Icons.tune_rounded,
                          size: 18,
                          color: toolbarIconColor,
                        ),
                        tooltip: 'Adjust lyric timing',
                      ),
                    if (widget.onEditLyrics != null)
                      IconButton(
                        onPressed: widget.onEditLyrics,
                        visualDensity: btnDensity,
                        padding: btnPadding,
                        constraints: btnConstraints,
                        icon: Icon(
                          Icons.edit_outlined,
                          size: 18,
                          color: toolbarIconColor,
                        ),
                        tooltip: 'Edit or paste lyrics',
                      ),
                    IconButton(
                      onPressed: widget.onImportFile,
                      visualDensity: btnDensity,
                      padding: btnPadding,
                      constraints: btnConstraints,
                      icon: Icon(
                        Icons.upload_file_outlined,
                        size: 18,
                        color: toolbarIconColor,
                      ),
                      tooltip: 'Import .lrc or .ttml',
                    ),
                    IconButton(
                      onPressed: widget.onFetchOnline,
                      visualDensity: btnDensity,
                      padding: btnPadding,
                      constraints: btnConstraints,
                      icon: Icon(
                        Icons.refresh_rounded,
                        size: 18,
                        color: toolbarIconColor,
                      ),
                      tooltip: 'Refresh online lyrics',
                    ),
                  ],
                ),
                Expanded(
                  child: NotificationListener<ScrollNotification>(
                    onNotification: (notification) {
                      if (notification is ScrollStartNotification &&
                          notification.dragDetails != null) {
                        _onUserScroll();
                      } else if (notification is ScrollUpdateNotification) {
                        if (notification.dragDetails != null) {
                          _onUserScroll();
                        } else if (_userScrolling) {
                          _updateAwayFromCurrent();
                        }
                      } else if (notification is ScrollEndNotification &&
                          _userScrolling) {
                        _updateAwayFromCurrent();
                      }
                      return false;
                    },
                    child: ShaderMask(
                      blendMode: BlendMode.dstIn,
                      shaderCallback: (bounds) {
                        return LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          stops: fadeStops,
                          colors: const [
                            Colors.transparent,
                            Colors.white,
                            Colors.white,
                            Colors.transparent,
                          ],
                        ).createShader(bounds);
                      },
                      child: RepaintBoundary(
                        child: MediaQuery(
                          data: MediaQuery.of(context).copyWith(
                            textScaler: TextScaler.linear(
                              MediaQuery.textScalerOf(context).scale(25) *
                                  widget.fontSize /
                                  625,
                            ),
                          ),
                          child: SingleChildScrollView(
                            controller: _scrollController,
                            physics: const BouncingScrollPhysics(
                              parent: AlwaysScrollableScrollPhysics(),
                            ),
                            padding: listPadding,
                            child: ValueListenableBuilder<_LyricViewState>(
                              valueListenable: _lineState,
                              builder: (context, state, _) {
                                final active = state.active.toSet();
                                final latest = state.latest;
                                return Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    for (var i = 0; i < doc.lines.length; i++) ...[
                                      if (_gapKeys[i] case final GlobalKey key)
                                        _buildInstrumentalRow(
                                          p,
                                          key: key,
                                          visible:
                                              state.showDots &&
                                              state.gapBefore == i,
                                          nextLineStart: doc.lines[i].start,
                                        ),
                                      _buildLine(
                                        p,
                                        doc,
                                        i,
                                        isActive: active.contains(i),
                                        isPast: latest > -1 && i < latest,
                                      ),
                                    ],
                                  ],
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (doc.isSynced)
              Positioned(
                right: 4,
                bottom: compactHeight ? 8 : 12,
                child: IgnorePointer(
                  ignoring: !_isAwayFromCurrent,
                  child: AnimatedOpacity(
                    opacity: _isAwayFromCurrent ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    child: AnimatedScale(
                      scale: _isAwayFromCurrent ? 1.0 : 0.88,
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      child: ElevatedButton.icon(
                        onPressed: _jumpToCurrent,
                        icon: const Icon(Icons.my_location_rounded, size: 16),
                        label: const Text('Current lyric'),
                        style: ElevatedButton.styleFrom(
                          minimumSize: Size(0, compactHeight ? 34 : 40),
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildInstrumentalRow(
    KazuPalette p, {
    required GlobalKey key,
    required bool visible,
    required Duration nextLineStart,
  }) {
    return AnimatedSize(
      key: key,
      alignment: AlignmentDirectional.topStart,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 240),
        switchInCurve: Curves.easeOut,
        switchOutCurve: Curves.easeIn,
        child: visible
            ? Align(
                key: const ValueKey('visible-instrumental-row'),
                alignment: AlignmentDirectional.centerStart,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 16,
                  ),
                  child: _buildInstrumentalDots(p, nextLineStart),
                ),
              )
            : const SizedBox.shrink(),
      ),
    );
  }

  Widget _buildInstrumentalDots(KazuPalette p, Duration nextLineStart) {
    return Semantics(
      key: const ValueKey('instrumental-dots'),
      label: 'Instrumental section',
      child: ValueListenableBuilder<Duration>(
        valueListenable: _clock,
        builder: (context, position, _) {
          final elapsed =
              position -
              (nextLineStart - _countdownFadeLead - _countdownLength);
          final elapsedMs = elapsed.inMilliseconds;
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < 3; i++)
                Opacity(
                  key: ValueKey('countdown-dot-$i'),
                  opacity:
                      0.28 +
                      0.72 *
                          Curves.easeOutCubic.transform(
                            ((elapsedMs - i * 1000) / 300).clamp(0.0, 1.0),
                          ),
                  child: Container(
                    width: 7,
                    height: 7,
                    margin: const EdgeInsetsDirectional.only(end: 6),
                    decoration: BoxDecoration(
                      color: p.textPrimary,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildLine(
    KazuPalette p,
    LyricsDocument doc,
    int index, {
    required bool isActive,
    required bool isPast,
  }) {
    final line = doc.lines[index];
    final key = _lineKeys.putIfAbsent(index, () => GlobalKey());
    final centered = widget.centered;
    final forceLeft = widget.forceLeft;
    final alignment = centered
        ? Alignment.center
        : (!forceLeft && line.alignRight)
        ? Alignment.centerRight
        : Alignment.centerLeft;

    if (doc.isSynced && line.isInstrumental) {
      return SizedBox.shrink(key: key);
    }

    final hasWordSyncedBg =
        doc.isSynced &&
        line.hasExactWordTimings &&
        (line.bgWords.isNotEmpty ||
            (line.bgText != null && line.bgText!.isNotEmpty));

    final Widget mainContent;
    if (isActive && doc.isSynced) {
      mainContent = _ActiveWordSyncedLine(
        centered: centered,
        forceLeft: forceLeft,
        line: line,
        clock: _clock,
        palette: p,
        includeBgVocals: !hasWordSyncedBg,
      );
    } else {
      final cache = isPast ? _pastCache : _futureCache;
      mainContent = cache.putIfAbsent(index, () {
        final baseColor = doc.isSynced
            ? p.textMuted.withValues(alpha: isPast ? 0.45 : 0.7)
            : p.textBody;
        final mainFontSize = line.isBackgroundOnly
            ? 17.0
            : (doc.isSynced ? 25.0 : 18.0);
        final mainWeight = line.isBackgroundOnly
            ? FontWeight.w600
            : FontWeight.w800;
        final mainColor = line.isBackgroundOnly
            ? baseColor.withValues(alpha: 0.85)
            : baseColor;
        final Widget mainText =
            (doc.isSynced && line.hasExactWordTimings && line.words.isNotEmpty)
            ? _buildStaticWordWrap(
                line.words,
                centered: centered,
                alignRight: (!forceLeft && line.alignRight),
                fontSize: mainFontSize,
                fontWeight: mainWeight,
                color: mainColor,
              )
            : Text(
                line.text,
                textAlign: centered
                    ? TextAlign.center
                    : (!forceLeft && line.alignRight)
                    ? TextAlign.right
                    : TextAlign.left,
                style: TextStyle(
                  fontSize: mainFontSize,
                  height: 1.32,
                  fontWeight: mainWeight,
                  color: mainColor,
                ),
              );
        final bg = line.bgText;
        // In word-by-word enhanced lyrics, background vocals are rendered by
        // the persistent animated row below so they expand/collapse smoothly.
        if (line.hasExactWordTimings || bg == null || bg.isEmpty) {
          return mainText;
        }
        return Column(
          crossAxisAlignment: centered
              ? CrossAxisAlignment.center
              : (!forceLeft && line.alignRight)
              ? CrossAxisAlignment.end
              : CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            mainText,
            const SizedBox(height: 4),
            Text(
              bg,
              textAlign: centered
                  ? TextAlign.center
                  : (!forceLeft && line.alignRight)
                  ? TextAlign.right
                  : TextAlign.left,
              style: TextStyle(
                fontSize: 16,
                height: 1.3,
                fontWeight: FontWeight.w600,
                color: baseColor.withValues(alpha: 0.85),
              ),
            ),
          ],
        );
      });
    }

    final Widget content = hasWordSyncedBg
        ? Column(
            crossAxisAlignment: centered
                ? CrossAxisAlignment.center
                : (!forceLeft && line.alignRight)
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              mainContent,
              _PersistentBgVocalRow(
                centered: centered,
                forceLeft: forceLeft,
                line: line,
                isActive: isActive,
                isPast: isPast,
                clock: _clock,
                palette: p,
              ),
            ],
          )
        : mainContent;

    final lineWidget = InkWell(
      onTap: widget.tapToSeek && doc.isSynced
          ? () {
              _resumeTimer?.cancel();
              if (_userScrolling || _isAwayFromCurrent) {
                setState(() {
                  _userScrolling = false;
                  _isAwayFromCurrent = false;
                });
              }
              widget.onSeek(line.start);
            }
          : null,
      borderRadius: BorderRadius.circular(KazuPalette.radiusControl),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 4),
        child: LayoutBuilder(
          builder: (context, constraints) {
            const highlightScale = 1.04;
            return Align(
              alignment: alignment,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: constraints.maxWidth / highlightScale,
                ),
                child: AnimatedScale(
                  scale: isActive ? highlightScale : 1.0,
                  alignment: alignment,
                  duration: const Duration(milliseconds: 420),
                  curve: Curves.easeOutCubic,
                  child: RepaintBoundary(child: content),
                ),
              ),
            );
          },
        ),
      ),
    );

    if (line.isBackgroundOnly && line.hasExactWordTimings && doc.isSynced) {
      final showBgOnly = isActive || isPast;
      return Container(
        key: key,
        alignment: alignment,
        child: ClipRect(
          child: AnimatedAlign(
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOutCubic,
            alignment: alignment,
            heightFactor: showBgOnly ? 1.0 : 0.0,
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
              opacity: showBgOnly ? 1.0 : 0.0,
              child: lineWidget,
            ),
          ),
        ),
      );
    }

    return Container(key: key, alignment: alignment, child: lineWidget);
  }
}

class _PersistentBgVocalRow extends StatelessWidget {
  const _PersistentBgVocalRow({
    required this.centered,
    required this.forceLeft,
    required this.line,
    required this.isActive,
    required this.isPast,
    required this.clock,
    required this.palette,
  });

  final bool centered, forceLeft;
  final LyricLine line;
  final bool isActive;
  final bool isPast;
  final ValueListenable<Duration> clock;
  final KazuPalette palette;

  Widget _buildContainer(bool visible, Widget child) {
    final bgAlign = centered
        ? Alignment.topCenter
        : (!forceLeft && line.alignRight)
        ? Alignment.topRight
        : Alignment.topLeft;
    return ClipRect(
      child: AnimatedAlign(
        duration: Duration(milliseconds: visible ? 300 : 360),
        curve: visible ? Curves.easeOutCubic : Curves.easeInOutCubic,
        alignment: bgAlign,
        heightFactor: visible ? 1.0 : 0.0,
        child: AnimatedOpacity(
          duration: Duration(milliseconds: visible ? 240 : 280),
          curve: Curves.easeOutCubic,
          opacity: visible ? 1.0 : 0.0,
          child: AnimatedScale(
            duration: Duration(milliseconds: visible ? 300 : 320),
            curve: Curves.easeOutCubic,
            scale: visible ? 1.0 : 0.94,
            alignment: bgAlign,
            child: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: child,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Once a background vocal has been sung (past), keep it visible and dimmed
    // so there is never a collapse jump above the active line; hide on future lines.
    if (!isActive) {
      final pastColor = palette.textMuted.withValues(alpha: 0.45);
      final fallbackWidget = line.bgWords.isNotEmpty
          ? _buildStaticWordWrap(
              line.bgWords,
              centered: centered,
              alignRight: (!forceLeft && line.alignRight),
              fontSize: 16.0,
              fontWeight: FontWeight.w600,
              color: pastColor,
            )
          : Text(
              line.bgText ?? line.bgWords.map((w) => w.text).join().trim(),
              textAlign: centered
                  ? TextAlign.center
                  : (!forceLeft && line.alignRight)
                  ? TextAlign.right
                  : TextAlign.left,
              style: TextStyle(
                fontSize: 16,
                height: 1.3,
                fontWeight: FontWeight.w600,
                color: pastColor,
              ),
            );
      return _buildContainer(isPast, fallbackWidget);
    }

    return ValueListenableBuilder<Duration>(
      valueListenable: clock,
      builder: (context, position, _) {
        final visible = line.bgWords.isNotEmpty
            ? position >=
                  line.bgWords.first.start - const Duration(milliseconds: 180)
            : true;

        final Widget bgWidget = line.bgWords.isNotEmpty
            ? _buildLyricWrap(
                line.bgWords,
                centered: centered,
                alignRight: (!forceLeft && line.alignRight),
                buildFragment: (word) => _SweepingWord(
                  text: word.text,
                  progress: word.progressAt(position),
                  activeColor: palette.textBody,
                  inactiveColor: palette.textMuted.withValues(alpha: 0.45),
                  fontSize: 16.0,
                  fontWeight: FontWeight.w600,
                ),
              )
            : Text(
                line.bgText!,
                textAlign: centered
                    ? TextAlign.center
                    : (!forceLeft && line.alignRight)
                    ? TextAlign.right
                    : TextAlign.left,
                style: TextStyle(
                  fontSize: 16,
                  height: 1.3,
                  fontWeight: FontWeight.w600,
                  color: palette.textBody,
                ),
              );

        return _buildContainer(visible, bgWidget);
      },
    );
  }
}

class _ActiveWordSyncedLine extends StatelessWidget {
  const _ActiveWordSyncedLine({
    required this.centered,
    required this.forceLeft,
    required this.line,
    required this.clock,
    required this.palette,
    this.includeBgVocals = true,
  });

  final bool centered, forceLeft;
  final LyricLine line;
  final ValueListenable<Duration> clock;
  final KazuPalette palette;
  final bool includeBgVocals;

  Widget _buildWordWrap(
    List<LyricWord> words,
    Duration position, {
    required double fontSize,
    required FontWeight weight,
    required Color activeColor,
    required Color inactiveColor,
  }) {
    return _buildLyricWrap(
      words,
      centered: centered,
      alignRight: (!forceLeft && line.alignRight),
      buildFragment: (word) => _SweepingWord(
        text: word.text,
        progress: word.progressAt(position),
        activeColor: activeColor,
        inactiveColor: inactiveColor,
        fontSize: fontSize,
        fontWeight: weight,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mainFontSize = line.isBackgroundOnly ? 17.0 : 25.0;
    final mainWeight = line.isBackgroundOnly
        ? FontWeight.w600
        : FontWeight.w800;

    if (!line.hasExactWordTimings) {
      final activeColor = line.isBackgroundOnly
          ? palette.textBody
          : palette.textPrimary;
      final glow = [
        Shadow(color: activeColor.withValues(alpha: 0.24), blurRadius: 10),
      ];
      final mainWidget = Text(
        line.text,
        textAlign: centered
            ? TextAlign.center
            : (!forceLeft && line.alignRight)
            ? TextAlign.right
            : TextAlign.left,
        style: TextStyle(
          fontSize: mainFontSize,
          height: 1.32,
          fontWeight: mainWeight,
          color: activeColor,
          shadows: glow,
        ),
      );
      if (line.bgText == null || line.bgText!.isEmpty) {
        return mainWidget;
      }
      return Column(
        crossAxisAlignment: centered
            ? CrossAxisAlignment.center
            : (!forceLeft && line.alignRight)
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          mainWidget,
          const SizedBox(height: 4),
          Text(
            line.bgText!,
            textAlign: centered
                ? TextAlign.center
                : (!forceLeft && line.alignRight)
                ? TextAlign.right
                : TextAlign.left,
            style: TextStyle(
              fontSize: 16,
              height: 1.3,
              fontWeight: FontWeight.w600,
              color: palette.textBody,
            ),
          ),
        ],
      );
    }

    return ValueListenableBuilder<Duration>(
      valueListenable: clock,
      builder: (context, position, _) {
        final Widget mainWidget = line.words.isEmpty
            ? Text(
                line.text,
                textAlign: centered
                    ? TextAlign.center
                    : (!forceLeft && line.alignRight)
                    ? TextAlign.right
                    : TextAlign.left,
                style: TextStyle(
                  fontSize: mainFontSize,
                  height: 1.32,
                  fontWeight: mainWeight,
                  color: palette.textPrimary,
                ),
              )
            : _buildWordWrap(
                line.words,
                position,
                fontSize: mainFontSize,
                weight: mainWeight,
                activeColor: line.isBackgroundOnly
                    ? palette.textBody
                    : palette.textPrimary,
                inactiveColor: palette.textMuted.withValues(alpha: 0.5),
              );

        if (!includeBgVocals ||
            (line.bgWords.isEmpty &&
                (line.bgText == null || line.bgText!.isEmpty))) {
          return mainWidget;
        }

        final bgVisible = line.bgWords.isNotEmpty
            ? (position >=
                      line.bgWords.first.start -
                          const Duration(milliseconds: 180) &&
                  position <=
                      line.bgWords.last.end + const Duration(milliseconds: 650))
            : true;

        final Widget bgWidget = line.bgWords.isNotEmpty
            ? _buildWordWrap(
                line.bgWords,
                position,
                fontSize: 16.0,
                weight: FontWeight.w600,
                activeColor: palette.textBody,
                inactiveColor: palette.textMuted.withValues(alpha: 0.45),
              )
            : Text(
                line.bgText!,
                textAlign: centered
                    ? TextAlign.center
                    : (!forceLeft && line.alignRight)
                    ? TextAlign.right
                    : TextAlign.left,
                style: TextStyle(
                  fontSize: 16,
                  height: 1.3,
                  fontWeight: FontWeight.w600,
                  color: palette.textBody,
                ),
              );

        final bgAlign = centered
            ? Alignment.topCenter
            : (!forceLeft && line.alignRight)
            ? Alignment.topRight
            : Alignment.topLeft;

        return Column(
          crossAxisAlignment: centered
              ? CrossAxisAlignment.center
              : (!forceLeft && line.alignRight)
              ? CrossAxisAlignment.end
              : CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            mainWidget,
            ClipRect(
              child: AnimatedAlign(
                duration: const Duration(milliseconds: 280),
                curve: Curves.easeOutCubic,
                alignment: bgAlign,
                heightFactor: bgVisible ? 1.0 : 0.0,
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                  opacity: bgVisible ? 1.0 : 0.0,
                  child: AnimatedScale(
                    duration: const Duration(milliseconds: 280),
                    curve: Curves.easeOutCubic,
                    scale: bgVisible ? 1.0 : 0.92,
                    alignment: bgAlign,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: bgWidget,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _SweepingWord extends StatelessWidget {
  const _SweepingWord({
    required this.text,
    required this.progress,
    required this.activeColor,
    required this.inactiveColor,
    this.fontSize = 28,
    this.fontWeight = FontWeight.w800,
  });

  final String text;
  final double progress;
  final Color activeColor;
  final Color inactiveColor;
  final double fontSize;
  final FontWeight fontWeight;

  TextStyle _style(Color color, {List<Shadow>? shadows}) => TextStyle(
    fontSize: fontSize,
    height: 1.3,
    fontWeight: fontWeight,
    color: color,
    shadows: shadows,
  );

  @override
  Widget build(BuildContext context) {
    // Paint only the glyphs so the wipe covers exactly the sung word; the
    // trailing space is added as plain spacing matching _buildStaticWordWrap.
    final hasSpace = text.endsWith(' ');
    final glyphs = text.trimRight();
    final spaceWidth = fontSize * _kWordSpaceFactor;

    final Widget word;
    if (progress <= 0.0) {
      word = Text(glyphs, style: _style(inactiveColor));
    } else if (progress >= 1.0) {
      word = Text(
        glyphs,
        style: _style(
          activeColor,
          shadows: [
            Shadow(color: activeColor.withValues(alpha: 0.26), blurRadius: 10),
          ],
        ),
      );
    } else {
      const edge = 0.10;
      final stopA = (progress - edge).clamp(0.0, 1.0);
      final stopB = (progress + edge).clamp(0.0, 1.0);
      word = ShaderMask(
        blendMode: BlendMode.srcIn,
        shaderCallback: (bounds) {
          return LinearGradient(
            colors: [activeColor, activeColor, inactiveColor, inactiveColor],
            stops: [0.0, stopA, stopB, 1.0],
          ).createShader(bounds);
        },
        child: Text(glyphs, style: _style(Colors.white)),
      );
    }

    if (!hasSpace) return word;
    return Padding(
      padding: EdgeInsetsDirectional.only(end: spaceWidth),
      child: word,
    );
  }
}

const double _kWordSpaceFactor = 0.22;
final _lyricFragments = RegExp(r'\s+|\S+\s*');

List<LyricWord> _keepGraphemesTogether(List<LyricWord> fragments) {
  if (fragments.length < 2) return fragments;
  final text = fragments.map((fragment) => fragment.text).join();
  final boundaries = <int>{};
  var offset = 0;
  for (final character in text.characters) {
    offset += character.length;
    boundaries.add(offset);
  }
  final merged = <LyricWord>[fragments.first];
  offset = fragments.first.text.length;
  for (final fragment in fragments.skip(1)) {
    if (boundaries.contains(offset)) {
      merged.add(fragment);
    } else {
      final previous = merged.removeLast();
      merged.add(
        LyricWord(
          text: previous.text + fragment.text,
          start: previous.start,
          end: fragment.end > previous.end ? fragment.end : previous.end,
        ),
      );
    }
    offset += fragment.text.length;
  }
  return merged;
}

List<List<LyricWord>> _groupLyricWords(List<LyricWord> source) {
  final groups = <List<LyricWord>>[];
  var current = <LyricWord>[];
  for (final word in source) {
    final duration = word.end - word.start;
    // A single timing span can contain several words or an entire line.
    for (final match in _lyricFragments.allMatches(word.text)) {
      final text = match.group(0)!;
      final glyphs = text.trimRight();
      if (glyphs.isEmpty) {
        if (current.isNotEmpty) {
          final last = current.removeLast();
          current.add(
            LyricWord(text: '${last.text} ', start: last.start, end: last.end),
          );
          groups.add(current);
          current = <LyricWord>[];
        }
        continue;
      }
      final hasSpace = glyphs.length != text.length;
      current.add(
        LyricWord(
          text: hasSpace ? '$glyphs ' : glyphs,
          start: word.start + duration * (match.start / word.text.length),
          end: word.start + duration * (match.end / word.text.length),
        ),
      );
      if (hasSpace) {
        groups.add(current);
        current = <LyricWord>[];
      }
    }
  }
  if (current.isNotEmpty) groups.add(current);
  return groups.map(_keepGraphemesTogether).toList();
}

Widget _buildLyricWrap(
  List<LyricWord> words, {
  required bool centered,
  required bool alignRight,
  required Widget Function(LyricWord) buildFragment,
}) {
  final alignment = centered
      ? WrapAlignment.center
      : alignRight
      ? WrapAlignment.end
      : WrapAlignment.start;
  return Wrap(
    alignment: alignment,
    runSpacing: 2,
    children: [
      for (final group in _groupLyricWords(words))
        if (group.length == 1)
          buildFragment(group.single)
        else
          Wrap(
            alignment: alignment,
            runSpacing: 2,
            children: group.map(buildFragment).toList(),
          ),
    ],
  );
}

/// Renders an inactive word-synced line with the exact same `Wrap` + spacing
/// geometry as `_ActiveWordSyncedLine` so lines never re-wrap between 1 and 2
/// lines when transitioning active ↔ inactive.
Widget _buildStaticWordWrap(
  List<LyricWord> words, {
  required bool centered,
  required bool alignRight,
  required double fontSize,
  required FontWeight fontWeight,
  required Color color,
}) {
  return _buildLyricWrap(
    words,
    centered: centered,
    alignRight: alignRight,
    buildFragment: (word) => _SweepingWord(
      text: word.text,
      progress: 0,
      activeColor: color,
      inactiveColor: color,
      fontSize: fontSize,
      fontWeight: fontWeight,
    ),
  );
}
