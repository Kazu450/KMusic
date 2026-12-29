import 'package:flutter/material.dart';

import '../models/personal_mix.dart';
import '../theme/app_tokens.dart';

class MixCover extends StatelessWidget {
  const MixCover(this.mix, this.size, {super.key});
  final PersonalMix mix;
  final double size;

  static Color tint(PersonalMix mix) => Color(switch (mix.kind) {
    MixKind.repeat => 0xff314997,
    MixKind.rediscover => 0xff874e70,
    MixKind.time => switch (mix.period) {
      'Morning' => 0xffd17041,
      'Afternoon' => 0xff1d8379,
      'Evening' => 0xff8e4c73,
      _ => 0xff253067,
    },
  });

  @override
  Widget build(BuildContext context) {
    final name = switch (mix.kind) {
      MixKind.repeat => 'Repeat',
      MixKind.time => mix.period,
      MixKind.rediscover => 'Rediscover',
    };
    final pixels = (size * MediaQuery.devicePixelRatioOf(context)).ceil().clamp(
      1,
      1200,
    );
    return SizedBox.square(
      dimension: size,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(KazuPalette.radiusControl),
        child: Image.asset(
          'assets/mixes/$name.png',
          fit: BoxFit.cover,
          cacheWidth: pixels,
          excludeFromSemantics: true,
        ),
      ),
    );
  }
}
