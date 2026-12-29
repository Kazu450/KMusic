import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/audio_track.dart';
import '../state/music_controller.dart';
import '../theme/app_tokens.dart';
import 'artwork_box.dart';
import 'clean_bottom_sheet.dart';

Future<void> showQueueSheet(BuildContext context) {
  final p = context.palette;
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: p.surface,
    isScrollControlled: true,
    useSafeArea: true,
    shape: RoundedRectangleBorder(
      borderRadius: const BorderRadius.vertical(
        top: Radius.circular(KazuPalette.radiusSheet),
      ),
      side: BorderSide(color: p.border, width: 1),
    ),
    builder: (ctx) {
      return BottomSheetSafeArea(
        extraBottom: 0,
        child: DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.65,
          minChildSize: 0.4,
          maxChildSize: 0.9,
          builder: (_, scrollController) {
            return Consumer<MusicController>(
              builder: (context, controller, _) {
                final queue = controller.queueTracks;
                final start = queue.isEmpty
                    ? 0
                    : controller.currentQueueIndex.clamp(0, queue.length - 1);
                final upcoming = queue.isEmpty ? 0 : queue.length - start - 1;
                final editable = controller.canEditQueue;
                bool stillCurrent(int index) {
                  if (!controller.canEditQueue ||
                      start != controller.currentQueueIndex)
                    return false;
                  final live = controller.queueTracks;
                  return live.length == queue.length &&
                      identical(live[index], queue[index]);
                }

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 18, 12, 12),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Play Queue',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                    color: p.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                AnimatedSwitcher(
                                  duration: const Duration(milliseconds: 180),
                                  child: Text(
                                    '$upcoming up next',
                                    key: ValueKey(upcoming),
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: p.textMuted,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.pop(ctx),
                            icon: Icon(Icons.close_rounded, color: p.iconIdle),
                          ),
                        ],
                      ),
                    ),
                    Divider(height: 1, color: p.border),
                    if (queue.isEmpty)
                      Expanded(
                        child: Center(
                          child: Text(
                            'Your play queue is empty.',
                            style: TextStyle(color: p.textMuted, fontSize: 14),
                          ),
                        ),
                      )
                    else
                      Expanded(
                        child: ReorderableListView.builder(
                          scrollController: scrollController,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          buildDefaultDragHandles: false,
                          header: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 240),
                            transitionBuilder: (child, animation) =>
                                FadeTransition(
                                  opacity: animation,
                                  child: SlideTransition(
                                    position: Tween(
                                      begin: const Offset(0, .14),
                                      end: Offset.zero,
                                    ).animate(animation),
                                    child: child,
                                  ),
                                ),
                            child: _QueueRow(
                              key: ValueKey((start, queue[start].id)),
                              track: queue[start],
                              onPlay: () => controller.playQueueIndex(start),
                              onRemove: editable
                                  ? () async {
                                      if (stillCurrent(start))
                                        await controller.removeFromQueue(start);
                                    }
                                  : null,
                            ),
                          ),
                          itemCount: upcoming,
                          onReorderItem: (from, to) {
                            final oldIndex = start + 1 + from;
                            if (stillCurrent(oldIndex))
                              controller.reorderQueue(oldIndex, start + 1 + to);
                          },
                          proxyDecorator: (child, index, animation) =>
                              ScaleTransition(
                                scale: Tween(
                                  begin: 1.0,
                                  end: 1.035,
                                ).animate(animation),
                                child: Material(
                                  color: p.surface,
                                  elevation: 6,
                                  child: child,
                                ),
                              ),
                          itemBuilder: (context, index) {
                            final absolute = start + 1 + index;
                            final track = queue[absolute];
                            return _QueueRow(
                              key: ValueKey((absolute, track.id)),
                              track: track,
                              dragIndex: index,
                              onPlay: () => controller.playQueueIndex(absolute),
                              onRemove: editable
                                  ? () async {
                                      if (stillCurrent(absolute))
                                        await controller.removeFromQueue(
                                          absolute,
                                        );
                                    }
                                  : null,
                            );
                          },
                        ),
                      ),
                  ],
                );
              },
            );
          },
        ),
      );
    },
  );
}

class _QueueRow extends StatefulWidget {
  const _QueueRow({
    super.key,
    required this.track,
    required this.onPlay,
    required this.onRemove,
    this.dragIndex,
  });
  final AudioTrack track;
  final VoidCallback onPlay;
  final Future<void> Function()? onRemove;
  final int? dragIndex;
  @override
  State<_QueueRow> createState() => _QueueRowState();
}

class _QueueRowState extends State<_QueueRow> {
  bool removing = false;
  static const duration = Duration(milliseconds: 180);

  Future<void> remove() async {
    final action = widget.onRemove;
    if (removing || action == null) return;
    setState(() => removing = true);
    try {
      if (!MediaQuery.disableAnimationsOf(context))
        await Future<void>.delayed(duration);
      await action();
    } finally {
      if (mounted) setState(() => removing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final track = widget.track;
    final active = widget.dragIndex == null;
    return IgnorePointer(
      ignoring: removing,
      child: TweenAnimationBuilder<double>(
        duration: duration,
        curve: Curves.easeOut,
        tween: Tween(end: removing ? 0.0 : 1.0),
        builder: (_, value, child) => ClipRect(
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: value,
            child: Opacity(opacity: value, child: child),
          ),
        ),
        child: Material(
          color: active ? p.subtle.withValues(alpha: .65) : Colors.transparent,
          borderRadius: BorderRadius.circular(KazuPalette.radiusCompact),
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 10,
              vertical: 2,
            ),
            onTap: widget.onPlay,
            leading: ArtworkBox(
              artworkPath: track.artworkPath,
              size: 40,
              radius: KazuPalette.radiusCompact,
              iconSize: 16,
            ),
            title: Text(
              track.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                color: p.textPrimary,
              ),
            ),
            subtitle: Text(
              track.displayArtists,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: p.textMuted),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  onPressed: widget.onRemove == null ? null : remove,
                  icon: Icon(Icons.close_rounded, size: 18, color: p.iconIdle),
                  tooltip: 'Remove from queue',
                ),
                if (active)
                  Icon(
                    Icons.graphic_eq_rounded,
                    size: 20,
                    color: p.textPrimary,
                    semanticLabel: 'Current track',
                  )
                else
                  ReorderableDragStartListener(
                    index: widget.dragIndex!,
                    enabled: widget.onRemove != null,
                    child: Icon(
                      Icons.drag_handle_rounded,
                      size: 20,
                      color: p.iconIdle,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
