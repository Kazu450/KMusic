import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';

class BusyIndicator extends StatelessWidget {
  const BusyIndicator({
    super.key,
    required this.label,
    this.size = 16,
    this.color,
  });

  final String label;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: CircularProgressIndicator(
        semanticsLabel: label,
        color: color ?? context.palette.textMuted,
        strokeWidth: 2,
      ),
    );
  }
}

class LoadingStatus extends StatelessWidget {
  const LoadingStatus({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Row(
        children: [
          ExcludeSemantics(child: BusyIndicator(label: label)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: TextStyle(fontSize: 12, color: context.palette.textMuted),
            ),
          ),
        ],
      ),
    );
  }
}
