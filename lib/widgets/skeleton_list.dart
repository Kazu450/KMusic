import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';

/// Flat, unboxed geometry-matched skeleton list placeholder matching TrackTile.
class SkeletonList extends StatefulWidget {
  const SkeletonList({super.key, this.itemCount = 8});

  final int itemCount;

  @override
  State<SkeletonList> createState() => _SkeletonListState();
}

class _SkeletonListState extends State<SkeletonList>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  static const _titleWidths = <double>[176, 144, 198, 158, 186, 136, 168, 190];
  static const _subtitleWidths = <double>[118, 96, 134, 108, 126, 92, 114, 130];

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);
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

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = reduceMotion ? 0.5 : _controller.value;
        final alpha = 0.40 + (t * 0.45);
        final blockColor = p.subtle.withValues(alpha: alpha);
        final mutedBlockColor = p.subtle.withValues(alpha: alpha * 0.72);

        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 96),
          itemCount: widget.itemCount,
          separatorBuilder: (_, _) => const SizedBox(height: 6),
          itemBuilder: (_, index) {
            final titleW = _titleWidths[index % _titleWidths.length];
            final subW = _subtitleWidths[index % _subtitleWidths.length];
            return Container(
              constraints: const BoxConstraints(minHeight: 58),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
              child: Row(
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      color: blockColor,
                      borderRadius: BorderRadius.circular(
                        KazuPalette.radiusCompact,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          height: 13,
                          width: titleW,
                          decoration: BoxDecoration(
                            color: blockColor,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                        const SizedBox(height: 7),
                        Container(
                          height: 10,
                          width: subW,
                          decoration: BoxDecoration(
                            color: mutedBlockColor,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Container(
                    height: 11,
                    width: 32,
                    decoration: BoxDecoration(
                      color: mutedBlockColor,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
