import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/eq_preset.dart';
import '../state/music_controller.dart';
import '../theme/app_tokens.dart';
import 'clean_bottom_sheet.dart';

Future<void> showEqualizerSheet(BuildContext context) {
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
        child: SingleChildScrollView(
          child: Consumer<MusicController>(
            builder: (context, controller, _) {
              final supported = controller.isEqualizerSupported;
              return Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Equalizer',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color: p.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                supported ? '5-band hardware audio equalizer' : 'Hardware EQ tuning applies on Android devices',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: p.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Switch(
                          value: controller.eqEnabled,
                          onChanged: controller.setEqEnabled,
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Divider(height: 1, color: p.border),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: EqPreset.presets.map((preset) {
                        final selected = controller.eqPresetName == preset.name;
                        return InkWell(
                          onTap: () => controller.applyEqPreset(preset),
                          borderRadius: BorderRadius.circular(
                            KazuPalette.radiusControl,
                          ),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: selected ? p.brandAccent : p.canvas,
                              borderRadius: BorderRadius.circular(
                                KazuPalette.radiusControl,
                              ),
                              border: Border.all(
                                color: selected ? p.brandAccent : p.border,
                                width: 1,
                              ),
                            ),
                            child: Text(
                              preset.name,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: selected ? p.onAccent : p.textPrimary,
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 20),
                    SizedBox(
                      height: 188,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: List.generate(5, (i) {
                          final gain = controller.eqBands[i];
                          return Expanded(
                            child: Column(
                              children: [
                                Text(
                                  '${gain >= 0 ? '+' : ''}${gain.toStringAsFixed(1)}',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: p.textPrimary,
                                  ),
                                ),
                                Expanded(
                                  child: RotatedBox(
                                    quarterTurns: 3,
                                    child: Slider(
                                      min: -12.0,
                                      max: 12.0,
                                      value: gain.clamp(-12.0, 12.0),
                                      onChanged: controller.eqEnabled
                                          ? (val) =>
                                                controller.setEqBand(i, val)
                                          : null,
                                    ),
                                  ),
                                ),
                                Text(
                                  EqPreset.bandLabels[i],
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w500,
                                    color: p.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          );
                        }),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      );
    },
  );
}
