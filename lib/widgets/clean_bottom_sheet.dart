import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';
import 'loading_status.dart';

class SaveButtonLabel extends StatelessWidget {
  const SaveButtonLabel({super.key, required this.saving, required this.label});

  final bool saving;
  final String label;

  @override
  Widget build(BuildContext context) {
    if (!saving) return Text(label);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const ExcludeSemantics(child: BusyIndicator(label: 'Saving', size: 15)),
        const SizedBox(width: 8),
        const Flexible(
          child: Text('Saving…', maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ],
    );
  }
}

class CleanSheetOption<T> {
  const CleanSheetOption({
    required this.value,
    required this.label,
    this.subtitle,
    this.leading,
  });

  final T value;
  final String label;
  final String? subtitle;
  final Widget? leading;
}

/// Ensures modal bottom sheets clear both the Android 3-button / gesture
/// navigation bar (even in edge-to-edge mode where `MediaQuery.padding.bottom`
/// can be zeroed inside modal routes) and the software keyboard.
class BottomSheetSafeArea extends StatelessWidget {
  const BottomSheetSafeArea({
    super.key,
    required this.child,
    this.extraBottom = 8,
  });

  final Widget child;
  final double extraBottom;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final systemBottom = mq.viewPadding.bottom > mq.padding.bottom
        ? mq.viewPadding.bottom
        : mq.padding.bottom;
    final keyboardBottom = mq.viewInsets.bottom;
    final bottomInset =
        (keyboardBottom > systemBottom ? keyboardBottom : systemBottom) +
        extraBottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: child,
    );
  }
}

/// Flat `16px`-radius modal bottom sheet picker with `48dp` touch rows.
Future<T?> showCleanOptionSheet<T>({
  required BuildContext context,
  required String title,
  required List<CleanSheetOption<T>> options,
  T? selectedValue,
}) {
  final p = context.palette;
  return showModalBottomSheet<T>(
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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: p.textPrimary,
                ),
              ),
            ),
            Divider(height: 1, color: p.border),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: options.map((opt) {
                  final active = opt.value == selectedValue;
                  return InkWell(
                    onTap: () => Navigator.pop(ctx, opt.value),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 48),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 12,
                      ),
                      child: Row(
                        children: [
                          if (opt.leading != null) ...[
                            opt.leading!,
                            const SizedBox(width: 12),
                          ],
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  opt.label,
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: active
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                    color: p.textPrimary,
                                  ),
                                ),
                                if (opt.subtitle != null) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    opt.subtitle!,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: p.textMuted,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          if (active)
                            Icon(
                              Icons.check_rounded,
                              size: 18,
                              color: p.iconActive,
                            ),
                        ],
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
            const SizedBox(height: 8),
          ],
        ),
      );
    },
  );
}
