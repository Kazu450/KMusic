import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';

enum SkeletonVariant { list, home }

/// Synchronized diagonal shimmer sweep that glides across monochrome skeleton
/// silhouettes and respects reduced-motion preferences.
class ShimmerSweep extends StatefulWidget {
  const ShimmerSweep({
    super.key,
    required this.child,
    this.duration = const Duration(milliseconds: 1450),
  });

  final Widget child;
  final Duration duration;

  @override
  State<ShimmerSweep> createState() => _ShimmerSweepState();
}

class _ShimmerSweepState extends State<ShimmerSweep>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.duration,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (reduceMotion) {
      if (_controller.isAnimating) {
        _controller.stop();
      }
      _controller.value = 0.5;
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (reduceMotion) return widget.child;

    final base = p.isDark
        ? Colors.white.withValues(alpha: 0.0)
        : Colors.black.withValues(alpha: 0.0);
    final highlight = p.isDark
        ? Colors.white.withValues(alpha: 0.14)
        : Colors.white.withValues(alpha: 0.65);

    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final slide = -1.4 + (_controller.value * 2.8);
        return ShaderMask(
          blendMode: BlendMode.srcATop,
          shaderCallback: (bounds) {
            return LinearGradient(
              begin: Alignment(slide - 0.55, -0.35),
              end: Alignment(slide + 0.55, 0.35),
              colors: [base, highlight, base],
              stops: const [0.0, 0.5, 1.0],
            ).createShader(bounds);
          },
          child: child,
        );
      },
    );
  }
}

/// Clean unboxed skeleton placeholder matching Kazu's Music's AMOLED layout
/// with synchronized directional shimmer and subtle hairline dividers.
class SkeletonList extends StatelessWidget {
  const SkeletonList({
    super.key,
    this.itemCount = 7,
    this.variant = SkeletonVariant.list,
  });

  final int itemCount;
  final SkeletonVariant variant;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ExcludeSemantics(
      child: ShimmerSweep(
        child: variant == SkeletonVariant.home
            ? _buildHomeSkeleton(p)
            : _buildListSkeleton(p),
      ),
    );
  }

  Widget _buildListSkeleton(KazuPalette p) {
    return ListView.separated(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
      itemCount: itemCount,
      separatorBuilder: (_, _) => Divider(
        height: 1,
        thickness: 1,
        color: p.border.withValues(alpha: 0.28),
      ),
      itemBuilder: (_, index) => _SkeletonTrackRow(index: index),
    );
  }

  Widget _buildHomeSkeleton(KazuPalette p) {
    final quickCount = itemCount.clamp(1, 4);
    return ListView(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(0, 10, 0, 96),
      children: [
        // Quick Play header
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: const [
              _SkeletonBar(width: 108, height: 15),
              Spacer(),
              _SkeletonBar(width: 48, height: 11, muted: true),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            children: List.generate(quickCount, (i) {
              return Column(
                children: [
                  _SkeletonTrackRow(index: i),
                  if (i < quickCount - 1)
                    Divider(
                      height: 1,
                      thickness: 1,
                      color: p.border.withValues(alpha: 0.25),
                    ),
                ],
              );
            }),
          ),
        ),
        const SizedBox(height: 28),
        // Recently Added shelf
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16),
          child: _SkeletonBar(width: 132, height: 15),
        ),
        const SizedBox(height: 14),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: List.generate(3, (i) {
              return Padding(
                padding: EdgeInsets.only(right: i == 2 ? 0 : 14),
                child: _SkeletonShelfItem(index: i),
              );
            }),
          ),
        ),
        const SizedBox(height: 28),
        // Albums shelf
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16),
          child: _SkeletonBar(width: 82, height: 15),
        ),
        const SizedBox(height: 14),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: List.generate(3, (i) {
              return Padding(
                padding: EdgeInsets.only(right: i == 2 ? 0 : 14),
                child: _SkeletonShelfItem(index: i + 3),
              );
            }),
          ),
        ),
      ],
    );
  }
}

class _SkeletonTrackRow extends StatelessWidget {
  const _SkeletonTrackRow({required this.index});

  final int index;

  static const _titleFactors = <double>[
    0.62,
    0.78,
    0.48,
    0.70,
    0.54,
    0.82,
    0.60,
  ];
  static const _subtitleFactors = <double>[
    0.38,
    0.50,
    0.32,
    0.44,
    0.36,
    0.52,
    0.40,
  ];

  @override
  Widget build(BuildContext context) {
    final titleFactor = _titleFactors[index % _titleFactors.length];
    final subtitleFactor = _subtitleFactors[index % _subtitleFactors.length];
    final p = context.palette;
    final artTone = p.isDark
        ? const Color(0xFF141418)
        : p.subtle;

    return SizedBox(
      height: 64,
      child: Row(
        children: [
          SizedBox(
            width: 44,
            height: 44,
            child: ColoredBox(color: artTone),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final maxW = constraints.maxWidth;
                return Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _SkeletonBar(width: maxW * titleFactor, height: 11),
                    const SizedBox(height: 9),
                    _SkeletonBar(
                      width: maxW * subtitleFactor,
                      height: 8.5,
                      muted: true,
                    ),
                  ],
                );
              },
            ),
          ),
          const SizedBox(width: 14),
          const _SkeletonBar(width: 30, height: 8.5, muted: true),
        ],
      ),
    );
  }
}

class _SkeletonShelfItem extends StatelessWidget {
  const _SkeletonShelfItem({required this.index});

  final int index;

  static const _lineA = <double>[110, 92, 122, 102, 86, 116];
  static const _lineB = <double>[72, 64, 84, 68, 58, 78];

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final artTone = p.isDark ? const Color(0xFF141418) : p.subtle;
    return SizedBox(
      width: 136,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 136,
            height: 136,
            child: ColoredBox(color: artTone),
          ),
          const SizedBox(height: 10),
          _SkeletonBar(width: _lineA[index % _lineA.length], height: 10.5),
          const SizedBox(height: 7),
          _SkeletonBar(
            width: _lineB[index % _lineB.length],
            height: 8.5,
            muted: true,
          ),
        ],
      ),
    );
  }
}

class _SkeletonBar extends StatelessWidget {
  const _SkeletonBar({
    required this.width,
    required this.height,
    this.muted = false,
  });

  final double width;
  final double height;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final color = p.isDark
        ? (muted ? const Color(0xFF131317) : const Color(0xFF1B1B21))
        : (muted ? p.subtle.withValues(alpha: 0.7) : p.subtle);

    return SizedBox(
      width: width,
      height: height,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              color,
              color,
              color.withValues(alpha: 0.45),
            ],
            stops: const [0.0, 0.82, 1.0],
          ),
        ),
      ),
    );
  }
}
