import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';

void showCleanToast(BuildContext context, String message) {
  final p = context.palette;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(
          message,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: p.toastText,
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
        ),
        backgroundColor: p.toastBg,
        behavior: SnackBarBehavior.floating,
        elevation: 0,
        margin: const EdgeInsets.all(16),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(KazuPalette.radiusCard),
          side: BorderSide(color: p.border, width: 1),
        ),
        duration: const Duration(seconds: 2),
      ),
    );
}
