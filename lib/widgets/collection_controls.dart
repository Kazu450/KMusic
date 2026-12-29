import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/audio_track.dart';
import '../theme/app_tokens.dart';
import 'artwork_box.dart';
import 'clean_bottom_sheet.dart';

class CollectionControlsBar extends StatelessWidget {
  const CollectionControlsBar({
    super.key,
    required this.sortField,
    required this.sortOptions,
    required this.viewMode,
    required this.onSelectSort,
    required this.onToggleViewMode,
    this.sheetTitle = 'Sort By',
    this.trailing,
    this.sortDirectionButton,
  });

  final CollectionSortField sortField;
  final List<CollectionSortField> sortOptions;
  final CollectionViewMode viewMode;
  final ValueChanged<CollectionSortField> onSelectSort;
  final VoidCallback onToggleViewMode;
  final String sheetTitle;
  final Widget? trailing;
  final Widget? sortDirectionButton;

  Future<void> _openSortSheet(BuildContext context) async {
    final picked = await showCleanOptionSheet<CollectionSortField>(
      context: context,
      title: sheetTitle,
      selectedValue: sortField,
      options: sortOptions
          .map(
            (f) =>
                CleanSheetOption<CollectionSortField>(value: f, label: f.label),
          )
          .toList(),
    );
    if (picked != null) {
      onSelectSort(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isGrid = viewMode == CollectionViewMode.grid;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 10, 6),
      child: Row(
        children: [
          InkWell(
            onTap: () => _openSortSheet(context),
            borderRadius: BorderRadius.circular(KazuPalette.radiusControl),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.swap_vert_rounded, size: 17, color: p.iconActive),
                  const SizedBox(width: 6),
                  Text(
                    sortField.label,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: p.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
          ),
          ?sortDirectionButton,
          const Spacer(),
          ?trailing,
          IconButton(
            onPressed: onToggleViewMode,
            icon: Icon(
              isGrid ? Icons.view_list_rounded : Icons.grid_view_rounded,
              size: 20,
              color: p.iconActive,
            ),
            tooltip: isGrid ? 'List view' : 'Grid view',
            constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
          ),
        ],
      ),
    );
  }
}

class CollectionGridTile extends StatelessWidget {
  const CollectionGridTile({
    super.key,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.artworkPath,
    this.customArtworkBuilder,
    this.fallbackIcon = Icons.music_note_rounded,
    this.isCircular = false,
    this.onLongPress,
  });

  final String title;
  final String subtitle;
  final String? artworkPath;
  final Widget Function(double size, double radius)? customArtworkBuilder;
  final IconData fallbackIcon;
  final bool isCircular;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final hasArt = artworkPath != null && artworkPath!.isNotEmpty;
    final align = isCircular
        ? CrossAxisAlignment.center
        : CrossAxisAlignment.start;
    final textAlign = isCircular ? TextAlign.center : TextAlign.left;

    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: BorderRadius.circular(KazuPalette.radiusControl),
      child: Column(
        crossAxisAlignment: align,
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: LayoutBuilder(
              builder: (_, constraints) {
                final size = constraints.maxWidth;
                final radius = isCircular
                    ? size / 2
                    : KazuPalette.radiusControl;
                if (customArtworkBuilder != null) {
                  return customArtworkBuilder!(size, radius);
                }
                if (hasArt) {
                  return ArtworkBox(
                    artworkPath: artworkPath,
                    size: size,
                    radius: radius,
                    iconSize: 28,
                  );
                }
                return Container(
                  decoration: BoxDecoration(
                    color: p.surface,
                    shape: isCircular ? BoxShape.circle : BoxShape.rectangle,
                    borderRadius: isCircular
                        ? null
                        : BorderRadius.circular(KazuPalette.radiusControl),
                  ),
                  child: Center(
                    child: Icon(fallbackIcon, size: 28, color: p.iconIdle),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 6),
          Text(
            title,
            textAlign: textAlign,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: p.textPrimary,
              height: 1.2,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            textAlign: textAlign,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: p.textMuted, height: 1.2),
          ),
        ],
      ),
    );
  }
}

class ThreeColumnCollectionGrid extends StatelessWidget {
  const ThreeColumnCollectionGrid({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
  });

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const horizontalPadding = 16.0;
        const crossSpacing = 10.0;
        final width = constraints.maxWidth;
        final columns = width >= 960
            ? 6
            : width >= 720
            ? 5
            : width >= 520
            ? 4
            : width < 340
            ? 2
            : 3;
        final availableWidth =
            (width - (horizontalPadding * 2) - (crossSpacing * (columns - 1)))
                .clamp(90.0, 2000.0);
        final tileWidth = availableWidth / columns;
        final textScaler = MediaQuery.textScalerOf(context);
        final textExtent =
            (textScaler.scale(13) * 1.25 + textScaler.scale(11) * 1.25 + 16.0)
                .ceilToDouble();
        return GridView.builder(
          padding: const EdgeInsets.fromLTRB(
            horizontalPadding,
            4,
            horizontalPadding,
            20,
          ),
          itemCount: itemCount,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: crossSpacing,
            mainAxisSpacing: 14,
            mainAxisExtent: tileWidth + math.max(46.0, textExtent),
          ),
          itemBuilder: itemBuilder,
        );
      },
    );
  }
}
