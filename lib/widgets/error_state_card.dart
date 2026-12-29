import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';

/// Neutral 1px-bordered inline error card with a Retry action.
class ErrorStateCard extends StatelessWidget {
  const ErrorStateCard({
    super.key,
    this.borderless = false,
    required this.message,
    required this.onRetry,
    this.title = 'Unable to load music',
  });

  final String title;
  final String message;
  final VoidCallback onRetry;

  final bool borderless;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Container(
          width: double.infinity,
          constraints: const BoxConstraints(maxWidth: 420),
          padding: const EdgeInsets.all(20),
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
              Row(
                children: [
                  Icon(
                    Icons.error_outline_rounded,
                    size: 18,
                    color: p.textMuted,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: p.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                message,
                style: TextStyle(fontSize: 14, height: 1.4, color: p.textBody),
              ),
              const SizedBox(height: 16),
              if (borderless)
                TextButton(onPressed: onRetry, child: const Text('Retry'))
              else
                ElevatedButton(onPressed: onRetry, child: const Text('Retry')),
            ],
          ),
        ),
      ),
    );
  }
}
