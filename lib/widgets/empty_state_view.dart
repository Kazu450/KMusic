import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';

/// Actionable empty state without emojis or decorative icon tiles.
class EmptyStateView extends StatelessWidget {
  const EmptyStateView({
    super.key,
    this.borderless = false,
    required this.title,
    required this.description,
    required this.primaryLabel,
    required this.onPrimaryPressed,
    this.secondaryLabel,
    this.onSecondaryPressed,
  });

  final String title;
  final String description;
  final String primaryLabel;
  final VoidCallback onPrimaryPressed;
  final String? secondaryLabel;
  final VoidCallback? onSecondaryPressed;

  final bool borderless;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final screenW = MediaQuery.sizeOf(context).width;
    final compact = screenW < 360;
    final textScaler = MediaQuery.textScalerOf(context);
    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.all(compact ? 14 : 24),
        child: Container(
          width: double.infinity,
          constraints: const BoxConstraints(maxWidth: 420),
          padding: EdgeInsets.all(compact ? 18 : 24),
          decoration: borderless
              ? null
              : BoxDecoration(
                  color: p.surface,
                  borderRadius: BorderRadius.circular(KazuPalette.radiusCard),
                  border: Border.all(color: p.border, width: 1),
                ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  color: p.textPrimary,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                description,
                style: TextStyle(fontSize: 14, height: 1.45, color: p.textBody),
              ),
              const SizedBox(height: 20),
              LayoutBuilder(
                builder: (context, constraints) {
                  final hasSecondary =
                      secondaryLabel != null && onSecondaryPressed != null;
                  final stackButtons =
                      hasSecondary &&
                      (constraints.maxWidth < 250 ||
                          (textScaler.scale(14) > 17 &&
                              constraints.maxWidth < 300));
                  final primaryBtn = borderless
                      ? TextButton(
                          onPressed: onPrimaryPressed,
                          child: Text(primaryLabel),
                        )
                      : ElevatedButton(
                          onPressed: onPrimaryPressed,
                          child: Text(
                            primaryLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        );
                  if (!hasSecondary) {
                    return SizedBox(width: double.infinity, child: primaryBtn);
                  }
                  final secondaryBtn = borderless
                      ? TextButton(
                          onPressed: onSecondaryPressed,
                          child: Text(secondaryLabel!),
                        )
                      : OutlinedButton(
                          onPressed: onSecondaryPressed,
                          child: Text(
                            secondaryLabel!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        );
                  if (stackButtons) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        primaryBtn,
                        const SizedBox(height: 10),
                        secondaryBtn,
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(child: primaryBtn),
                      const SizedBox(width: 10),
                      Expanded(child: secondaryBtn),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
