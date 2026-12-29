import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'app_brand.dart';
import 'screens/home_shell.dart';
import 'screens/onboarding_screen.dart';
import 'services/audio_handler.dart';
import 'services/library_scanner.dart';
import 'services/storage_service.dart';
import 'state/music_controller.dart';
import 'theme/app_theme.dart';
import 'theme/app_tokens.dart';
import 'widgets/animated_artwork_canvas.dart';

const kAudioServiceConfig = AudioServiceConfig(
  androidNotificationChannelId: 'com.kazu.music.playback',
  androidNotificationChannelName: '$appName Playback',
  androidNotificationIcon: 'drawable/ic_notification_kmusic',
  androidNotificationOngoing: false,
  androidStopForegroundOnPause: false,
  androidResumeOnClick: false,
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Keep decoded image cache lean to avoid GC pauses and memory pressure.
  PaintingBinding.instance.imageCache.maximumSize = 180;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 64 << 20;
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarIconBrightness: Brightness.light,
      systemNavigationBarContrastEnforced: false,
    ),
  );

  final audioHandler = KazuAudioHandler();
  try {
    await AudioService.init(
      builder: () => audioHandler,
      config: kAudioServiceConfig,
    ).timeout(const Duration(seconds: 8));
  } catch (_) {
    // Keep the same local player if the Android service binds late or fails.
  }

  final storage = await StorageService.create();
  final showOnboarding = !storage.loadOnboardingCompleted();
  final scanner = LibraryScanner(storage);
  final controller = MusicController(
    storage: storage,
    scanner: scanner,
    audioHandler: audioHandler,
  );
  unawaited(controller.initialize());

  runApp(
    KMusicApp(
      controller: controller,
      showOnboarding: showOnboarding,
    ),
  );
}

class KMusicApp extends StatelessWidget {
  const KMusicApp({
    super.key,
    required this.controller,
    this.showOnboarding = false,
  });

  final MusicController controller;
  final bool showOnboarding;

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<MusicController>.value(
      value: controller,
      child: MaterialApp(
        title: appName,
        debugShowCheckedModeBanner: false,
        navigatorObservers: [appRouteObserver],
        theme: buildKazuTheme(KazuPalette.amoledDark),
        home: showOnboarding ? const OnboardingScreen() : const HomeShell(),
      ),
    );
  }
}
