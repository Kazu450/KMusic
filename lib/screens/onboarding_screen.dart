import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../app_brand.dart';
import '../state/music_controller.dart';
import '../theme/app_tokens.dart';
import '../widgets/clean_toast.dart';
import '../widgets/loading_status.dart';
import 'home_shell.dart';

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  int _step = 0;
  bool _goingForward = true;
  static const int _totalSteps = 4;

  bool _audioGranted = false;
  bool _notificationsGranted = false;
  bool _allFilesGranted = false;
  bool _hasAddedOrScanned = false;
  bool _busyAction = false;
  bool _finishing = false;

  late final AnimationController _ambientController;
  late final AnimationController _layoutMorphController;
  bool _layoutMorphInitialized = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ambientController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 10),
    );
    _layoutMorphController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
    );
    _refreshPermissions();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (reduceMotion) {
      if (_ambientController.isAnimating) {
        _ambientController.stop();
      }
    } else if (!_ambientController.isAnimating) {
      _ambientController.repeat();
    }

    final controller = context.read<MusicController>();
    final target = controller.nowPlayingLayout == NowPlayingLayout.immersive
        ? 1.0
        : 0.0;
    if (!_layoutMorphInitialized) {
      _layoutMorphController.value = target;
      _layoutMorphInitialized = true;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ambientController.dispose();
    _layoutMorphController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      _refreshPermissions();
    }
  }

  Future<void> _refreshPermissions() async {
    if (!Platform.isAndroid) {
      if (!mounted) return;
      setState(() {
        _audioGranted = true;
        _notificationsGranted = true;
        _allFilesGranted = true;
      });
      return;
    }
    try {
      final audio =
          await Permission.audio.isGranted ||
          await Permission.storage.isGranted;
      final notif = await Permission.notification.isGranted;
      final allFiles = await Permission.manageExternalStorage.isGranted;
      if (!mounted) return;
      setState(() {
        _audioGranted = audio;
        _notificationsGranted = notif;
        _allFilesGranted = allFiles;
      });
    } catch (_) {}
  }

  Future<void> _requestAudioPermission() async {
    if (!Platform.isAndroid) return;
    try {
      final audioStatus = await Permission.audio.request();
      if (!audioStatus.isGranted) {
        await Permission.storage.request();
      }
    } catch (_) {}
    await _refreshPermissions();
  }

  Future<void> _requestNotificationPermission() async {
    if (!Platform.isAndroid) return;
    try {
      await Permission.notification.request();
    } catch (_) {}
    await _refreshPermissions();
  }

  Future<void> _requestAllFilesPermission() async {
    if (!Platform.isAndroid) return;
    try {
      await Permission.manageExternalStorage.request();
    } catch (_) {}
    await _refreshPermissions();
  }

  Future<void> _handleOnboardingScan(MusicController controller) async {
    if (_busyAction) return;
    setState(() => _busyAction = true);
    try {
      final added = await controller.scanDeviceMusic();
      await _refreshPermissions();
      if (!mounted) return;
      if (added < 0) {
        showCleanToast(context, 'Allow Music & Audio permission to scan');
      } else {
        setState(() => _hasAddedOrScanned = true);
        showCleanToast(
          context,
          added == 0
              ? 'Scan complete (${controller.allTracks.length} tracks)'
              : 'Found $added audio tracks',
        );
      }
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  Future<void> _handleOnboardingAddFolder(MusicController controller) async {
    if (_busyAction) return;
    setState(() => _busyAction = true);
    try {
      final added = await controller.addAndScanFolder();
      if (!mounted) return;
      if (added > 0) {
        setState(() => _hasAddedOrScanned = true);
        showCleanToast(context, 'Added $added tracks from folder');
      } else if (added == 0) {
        showCleanToast(context, 'No audio files found in that folder');
      }
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  Future<void> _handleOnboardingImportSongs(MusicController controller) async {
    if (_busyAction) return;
    setState(() => _busyAction = true);
    try {
      final added = await controller.importAudioFiles();
      if (!mounted) return;
      if (added > 0) {
        setState(() => _hasAddedOrScanned = true);
        showCleanToast(context, 'Imported $added audio tracks');
      }
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  Future<void> _selectNowPlayingLayout(
    MusicController controller,
    NowPlayingLayout layout,
  ) async {
    HapticFeedback.selectionClick();
    final target = layout == NowPlayingLayout.immersive ? 1.0 : 0.0;
    if (MediaQuery.disableAnimationsOf(context)) {
      _layoutMorphController.value = target;
    } else {
      _layoutMorphController.animateTo(
        target,
        curve: Curves.easeOutCubic,
      );
    }
    await controller.setNowPlayingLayout(layout);
  }

  Future<void> _finishOnboarding() async {
    if (_finishing) return;
    setState(() => _finishing = true);

    final controller = context.read<MusicController>();
    if (Platform.isAndroid) {
      if (!_audioGranted) {
        await _requestAudioPermission();
      }
      if (!_notificationsGranted) {
        await _requestNotificationPermission();
      }
    }

    await controller.completeOnboarding();
    if (!_hasAddedOrScanned &&
        controller.allTracks.isEmpty &&
        (_audioGranted || !Platform.isAndroid)) {
      unawaited(controller.scanDeviceMusic());
    }

    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 460),
        pageBuilder: (_, _, _) => const HomeShell(),
        transitionsBuilder: (_, animation, _, child) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutQuart,
          );
          return FadeTransition(
            opacity: curved,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 0.025),
                end: Offset.zero,
              ).animate(curved),
              child: child,
            ),
          );
        },
      ),
    );
  }

  void _nextStep() {
    FocusScope.of(context).unfocus();
    HapticFeedback.lightImpact();
    if (_step < _totalSteps - 1) {
      setState(() {
        _goingForward = true;
        _step++;
      });
    } else {
      _finishOnboarding();
    }
  }

  void _prevStep() {
    FocusScope.of(context).unfocus();
    if (_step > 0) {
      setState(() {
        _goingForward = false;
        _step--;
      });
    }
  }

  String get _primaryActionLabel {
    if (_finishing) return 'Setting up…';
    if (_step == 0) return 'Get Started';
    if (_step == _totalSteps - 1) return 'Start Listening';
    return 'Continue';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final controller = context.watch<MusicController>();
    final progress = (_step + 1) / _totalSteps;
    final stepNum = '${_step + 1}'.padLeft(2, '0');
    final totalNum = '$_totalSteps'.padLeft(2, '0');

    return PopScope(
      canPop: _step == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _step > 0) {
          _prevStep();
        }
      },
      child: Scaffold(
        backgroundColor: p.canvas,
        body: Stack(
          fit: StackFit.expand,
          children: [
            // Soft edge-free ambient radial glow on pure AMOLED black.
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: Listenable.merge([
                    _ambientController,
                    _layoutMorphController,
                  ]),
                  builder: (context, _) {
                    return CustomPaint(
                      painter: _AmbientBackdropPainter(
                        phase: _ambientController.value,
                        step: _step,
                        immersiveMix: _layoutMorphController.value,
                        isDark: p.isDark,
                      ),
                    );
                  },
                ),
              ),
            ),
            SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 540),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Minimal unboxed top bar: back, rolling step numeral, skip.
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 14, 24, 12),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 44,
                              height: 44,
                              child: AnimatedSwitcher(
                                duration: const Duration(milliseconds: 220),
                                child: _step > 0
                                    ? Align(
                                        key: const ValueKey('back'),
                                        alignment: Alignment.centerLeft,
                                        child: IconButton(
                                          onPressed: _prevStep,
                                          icon: Icon(
                                            Icons.arrow_back_rounded,
                                            size: 22,
                                            color: p.textPrimary,
                                          ),
                                          padding: EdgeInsets.zero,
                                          constraints: const BoxConstraints(
                                            minWidth: 44,
                                            minHeight: 44,
                                          ),
                                          alignment: Alignment.centerLeft,
                                          tooltip: 'Back',
                                        ),
                                      )
                                    : const SizedBox.shrink(
                                        key: ValueKey('empty'),
                                      ),
                              ),
                            ),
                            Expanded(
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  AnimatedSwitcher(
                                    duration: const Duration(milliseconds: 260),
                                    transitionBuilder: (child, anim) {
                                      final dy = _goingForward ? 0.35 : -0.35;
                                      return FadeTransition(
                                        opacity: anim,
                                        child: SlideTransition(
                                          position: Tween<Offset>(
                                            begin: Offset(0, dy),
                                            end: Offset.zero,
                                          ).animate(anim),
                                          child: child,
                                        ),
                                      );
                                    },
                                    child: Text(
                                      stepNum,
                                      key: ValueKey(stepNum),
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: 1.6,
                                        color: p.textPrimary,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ),
                                  Text(
                                    ' / $totalNum',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                      letterSpacing: 1.6,
                                      color: p.iconIdle,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            SizedBox(
                              width: 44,
                              height: 44,
                              child: AnimatedSwitcher(
                                duration: const Duration(milliseconds: 220),
                                child: _step == 1
                                    ? Align(
                                        key: const ValueKey('skip'),
                                        alignment: Alignment.centerRight,
                                        child: GestureDetector(
                                          behavior: HitTestBehavior.opaque,
                                          onTap: _nextStep,
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 10,
                                            ),
                                            child: Text(
                                              'Skip',
                                              style: TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w500,
                                                color: p.textMuted,
                                              ),
                                            ),
                                          ),
                                        ),
                                      )
                                    : const SizedBox.shrink(
                                        key: ValueKey('noskip'),
                                      ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      // Continuous hairline progress sweep (zero boxes or pills).
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: SizedBox(
                          height: 1.5,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              ColoredBox(
                                color: p.border.withValues(alpha: 0.45),
                              ),
                              TweenAnimationBuilder<double>(
                                tween: Tween<double>(end: progress),
                                duration: const Duration(milliseconds: 420),
                                curve: Curves.easeOutCubic,
                                builder: (context, value, _) {
                                  return FractionallySizedBox(
                                    alignment: Alignment.centerLeft,
                                    widthFactor: value.clamp(0.0, 1.0),
                                    child: ColoredBox(color: p.brandAccent),
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
                      // Main editorial step content with directional slide-fade.
                      Expanded(
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 380),
                          switchInCurve: Curves.easeOutQuart,
                          switchOutCurve: Curves.easeInCubic,
                          layoutBuilder: (currentChild, previousChildren) {
                            return Stack(
                              alignment: Alignment.topCenter,
                              children: [
                                ...previousChildren,
                                ?currentChild,
                              ],
                            );
                          },
                          transitionBuilder: (child, animation) {
                            final isIncoming =
                                child.key == ValueKey<int>(_step);
                            final beginX = isIncoming
                                ? (_goingForward ? 0.06 : -0.06)
                                : (_goingForward ? -0.04 : 0.04);
                            return FadeTransition(
                              opacity: animation,
                              child: SlideTransition(
                                position: Tween<Offset>(
                                  begin: Offset(beginX, 0),
                                  end: Offset.zero,
                                ).animate(animation),
                                child: child,
                              ),
                            );
                          },
                          child: SingleChildScrollView(
                            key: ValueKey<int>(_step),
                            padding: const EdgeInsets.fromLTRB(24, 18, 24, 24),
                            child: _buildStepBody(context, p, controller),
                          ),
                        ),
                      ),
                      // Clean unboxed editorial footer CTA separated by 1px hairline.
                      _UnboxedActionFooter(
                        label: _primaryActionLabel,
                        busy: _finishing,
                        ambientAnimation: _ambientController,
                        onTap: _finishing ? null : _nextStep,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStepBody(
    BuildContext context,
    KazuPalette p,
    MusicController controller,
  ) {
    switch (_step) {
      case 0:
        return _buildWelcomeStep(p);
      case 1:
        return _buildStyleStep(p, controller);
      case 2:
        return _buildPermissionsStep(p);
      default:
        return _buildLibrarySetupStep(p, controller);
    }
  }

  Widget _buildWelcomeStep(KazuPalette p) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _EditorialReveal(
          delayMs: 0,
          child: SizedBox(
            height: 96,
            width: double.infinity,
            child: AnimatedBuilder(
              animation: _ambientController,
              builder: (context, _) {
                return CustomPaint(
                  painter: _HarmonicRibbonPainter(
                    phase: _ambientController.value,
                    primaryColor: p.textPrimary,
                    mutedColor: p.textMuted,
                    amplitudeScale: 1.0,
                  ),
                );
              },
            ),
          ),
        ),
        const SizedBox(height: 18),
        _EditorialReveal(
          delayMs: 50,
          child: Text(
            'WELCOME TO',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 2.6,
              color: p.textMuted,
            ),
          ),
        ),
        const SizedBox(height: 10),
        _EditorialReveal(
          delayMs: 110,
          child: Text(
            appName,
            style: TextStyle(
              fontSize: 38,
              fontWeight: FontWeight.w800,
              color: p.textPrimary,
              letterSpacing: -1.2,
              height: 1.04,
            ),
          ),
        ),
        const SizedBox(height: 14),
        _EditorialReveal(
          delayMs: 170,
          child: Text(
            'Your local library, stripped of clutter — lossless playback, motion covers, and lyrics in sync.',
            style: TextStyle(
              fontSize: 14.5,
              color: p.textMuted,
              height: 1.55,
            ),
          ),
        ),
        const SizedBox(height: 30),
        _EditorialReveal(
          delayMs: 220,
          child: _HairlineRule(color: p.border),
        ),
        _EditorialReveal(
          delayMs: 260,
          child: const _EditorialFeatureRow(
            indexLabel: '01',
            title: 'Hi-Res Local Audio',
            subtitle:
                'Play FLAC, WAV, MP3, M4A, OGG, AAC, and OPUS with live audio specs right below the seek bar.',
          ),
        ),
        _HairlineRule(color: p.border),
        _EditorialReveal(
          delayMs: 320,
          child: const _EditorialFeatureRow(
            indexLabel: '02',
            title: 'Immersive Player & Synced Lyrics',
            subtitle:
                'Official tall animated covers, word-by-word lyrics, and built-in lyric editing.',
          ),
        ),
        _HairlineRule(color: p.border),
        _EditorialReveal(
          delayMs: 380,
          child: const _EditorialFeatureRow(
            indexLabel: '03',
            title: 'Rewind & On-File Edits',
            subtitle:
                'See your top tracks, artists, and albums — and save tag changes directly to your audio files.',
          ),
        ),
      ],
    );
  }

  Widget _buildStyleStep(KazuPalette p, MusicController controller) {
    final selected = controller.nowPlayingLayout;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _EditorialReveal(
          delayMs: 0,
          child: Text(
            'NOW PLAYING',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 2.6,
              color: p.textMuted,
            ),
          ),
        ),
        const SizedBox(height: 10),
        _EditorialReveal(
          delayMs: 60,
          child: Text(
            'Choose how your\nplayer feels',
            style: TextStyle(
              fontSize: 32,
              fontWeight: FontWeight.w800,
              color: p.textPrimary,
              letterSpacing: -0.9,
              height: 1.1,
            ),
          ),
        ),
        const SizedBox(height: 10),
        _EditorialReveal(
          delayMs: 110,
          child: Text(
            'Both styles adapt color to every cover. You can switch anytime in Settings.',
            style: TextStyle(
              fontSize: 14,
              color: p.textMuted,
              height: 1.5,
            ),
          ),
        ),
        const SizedBox(height: 16),
        // Unboxed atmospheric motion study morphing between Standard and Immersive.
        _EditorialReveal(
          delayMs: 150,
          child: SizedBox(
            height: 88,
            width: double.infinity,
            child: AnimatedBuilder(
              animation: Listenable.merge([
                _ambientController,
                _layoutMorphController,
              ]),
              builder: (context, _) {
                return CustomPaint(
                  painter: _NowPlayingMoodPainter(
                    phase: _ambientController.value,
                    immersiveMix: _layoutMorphController.value,
                    primaryColor: p.textPrimary,
                    mutedColor: p.textMuted,
                    isDark: p.isDark,
                  ),
                );
              },
            ),
          ),
        ),
        const SizedBox(height: 14),
        _HairlineRule(color: p.border),
        ...List.generate(NowPlayingLayout.values.length, (i) {
          final layout = NowPlayingLayout.values[i];
          final isSelected = layout == selected;
          final detail = layout == NowPlayingLayout.classic
              ? 'Framed square cover, crisp top header, and full transport controls.'
              : 'Edge-to-edge official tall animated covers dissolving smoothly into controls.';
          return Column(
            children: [
              _EditorialReveal(
                delayMs: 200 + (i * 70),
                child: _UnboxedChoiceRow(
                  title: layout.label,
                  subtitle: detail,
                  selected: isSelected,
                  onTap: () => _selectNowPlayingLayout(controller, layout),
                ),
              ),
              if (i < NowPlayingLayout.values.length - 1)
                _HairlineRule(color: p.border),
            ],
          );
        }),
      ],
    );
  }

  Widget _buildPermissionsStep(KazuPalette p) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _EditorialReveal(
          delayMs: 0,
          child: Text(
            'PERMISSIONS',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 2.6,
              color: p.textMuted,
            ),
          ),
        ),
        const SizedBox(height: 10),
        _EditorialReveal(
          delayMs: 60,
          child: Text(
            'Let $appName\nreach your files',
            style: TextStyle(
              fontSize: 32,
              fontWeight: FontWeight.w800,
              color: p.textPrimary,
              letterSpacing: -0.9,
              height: 1.1,
            ),
          ),
        ),
        const SizedBox(height: 10),
        _EditorialReveal(
          delayMs: 110,
          child: Text(
            'Used strictly on your device to discover local songs, show lock-screen controls, and write tag edits.',
            style: TextStyle(
              fontSize: 14,
              color: p.textMuted,
              height: 1.5,
            ),
          ),
        ),
        const SizedBox(height: 28),
        _HairlineRule(color: p.border),
        _EditorialReveal(
          delayMs: 160,
          child: _UnboxedPermissionRow(
            title: 'Music & Audio',
            role: 'Required',
            subtitle: 'Scan and play songs stored on your device',
            granted: _audioGranted,
            onTap: _requestAudioPermission,
          ),
        ),
        _HairlineRule(color: p.border),
        _EditorialReveal(
          delayMs: 230,
          child: _UnboxedPermissionRow(
            title: 'Notifications',
            role: 'Recommended',
            subtitle: 'Show media controls on lock screen and shade',
            granted: _notificationsGranted,
            onTap: _requestNotificationPermission,
          ),
        ),
        _HairlineRule(color: p.border),
        _EditorialReveal(
          delayMs: 300,
          child: _UnboxedPermissionRow(
            title: 'All Files Access',
            role: 'Optional',
            subtitle: 'Write edited song & album tags directly to audio files',
            granted: _allFilesGranted,
            onTap: _requestAllFilesPermission,
          ),
        ),
      ],
    );
  }

  Widget _buildLibrarySetupStep(KazuPalette p, MusicController controller) {
    final trackCount = controller.allTracks.length;
    final folderCount = controller.watchedFolders.length;
    final busy = _busyAction || controller.isScanning;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _EditorialReveal(
          delayMs: 0,
          child: Text(
            'YOUR LIBRARY',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 2.6,
              color: p.textMuted,
            ),
          ),
        ),
        const SizedBox(height: 10),
        _EditorialReveal(
          delayMs: 60,
          child: Text(
            'Bring in your\nmusic',
            style: TextStyle(
              fontSize: 32,
              fontWeight: FontWeight.w800,
              color: p.textPrimary,
              letterSpacing: -0.9,
              height: 1.1,
            ),
          ),
        ),
        const SizedBox(height: 10),
        _EditorialReveal(
          delayMs: 110,
          child: Text(
            'Scan your device, link custom folders, or import specific tracks right away.',
            style: TextStyle(
              fontSize: 14,
              color: p.textMuted,
              height: 1.5,
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topLeft,
          child: (trackCount > 0 || folderCount > 0)
              ? Padding(
                  padding: const EdgeInsets.only(top: 18),
                  child: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 10,
                    runSpacing: 4,
                    children: [
                      if (trackCount > 0)
                        Text(
                          '$trackCount ${trackCount == 1 ? 'track' : 'tracks'} ready',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: p.textPrimary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      if (trackCount > 0 && folderCount > 0)
                        Text(
                          '·',
                          style: TextStyle(
                            fontSize: 13.5,
                            color: p.iconIdle,
                          ),
                        ),
                      if (folderCount > 0)
                        Text(
                          '$folderCount ${folderCount == 1 ? 'folder' : 'folders'} linked',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: p.textMuted,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                    ],
                  ),
                )
              : const SizedBox.shrink(),
        ),
        const SizedBox(height: 26),
        _HairlineRule(color: p.border),
        _EditorialReveal(
          delayMs: 160,
          child: _UnboxedLibraryRow(
            title: controller.watchedFolders.isEmpty
                ? 'Scan Device & SD Card'
                : 'Scan Selected Folders',
            subtitle: busy
                ? 'Scanning audio files…'
                : folderCount > 0
                ? 'Searches only your linked folders'
                : (trackCount > 0
                      ? 'Rescan internal storage & mounted SD cards'
                      : 'Searches internal storage & mounted SD cards'),
            busy: busy,
            emphasized: trackCount > 0,
            onTap: busy ? null : () => _handleOnboardingScan(controller),
          ),
        ),
        _HairlineRule(color: p.border),
        _EditorialReveal(
          delayMs: 230,
          child: _UnboxedLibraryRow(
            title: 'Add a Folder',
            subtitle: folderCount > 0
                ? '$folderCount custom ${folderCount == 1 ? 'folder' : 'folders'} added'
                : 'Choose any folder on device or SD card',
            busy: false,
            emphasized: folderCount > 0,
            onTap: busy ? null : () => _handleOnboardingAddFolder(controller),
          ),
        ),
        _HairlineRule(color: p.border),
        _EditorialReveal(
          delayMs: 300,
          child: _UnboxedLibraryRow(
            title: 'Import Audio Files',
            subtitle: 'Pick FLAC, MP3, WAV, M4A, OGG, AAC, or OPUS files',
            busy: false,
            emphasized: false,
            onTap: busy ? null : () => _handleOnboardingImportSongs(controller),
          ),
        ),
      ],
    );
  }
}

class _HairlineRule extends StatelessWidget {
  const _HairlineRule({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Divider(
      height: 1,
      thickness: 1,
      color: color.withValues(alpha: 0.42),
    );
  }
}

class _EditorialFeatureRow extends StatelessWidget {
  const _EditorialFeatureRow({
    required this.indexLabel,
    required this.title,
    required this.subtitle,
  });

  final String indexLabel;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 18),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 34,
            child: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                indexLabel,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.0,
                  color: p.iconIdle,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    color: p.textPrimary,
                    letterSpacing: -0.2,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 13,
                    color: p.textMuted,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _UnboxedChoiceRow extends StatelessWidget {
  const _UnboxedChoiceRow({
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      onTap: onTap,
      splashColor: p.textPrimary.withValues(alpha: 0.06),
      highlightColor: Colors.transparent,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // Slender vertical hairline accent that grows smoothly when active.
            AnimatedContainer(
              duration: const Duration(milliseconds: 280),
              curve: Curves.easeOutCubic,
              width: 2,
              height: selected ? 42 : 0,
              color: p.brandAccent,
            ),
            AnimatedContainer(
              duration: const Duration(milliseconds: 280),
              curve: Curves.easeOutCubic,
              width: selected ? 14 : 0,
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AnimatedDefaultTextStyle(
                    duration: const Duration(milliseconds: 220),
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? p.textPrimary : p.textMuted,
                      letterSpacing: -0.3,
                    ),
                    child: Text(title),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 13,
                      color: selected ? p.textBody : p.iconIdle,
                      height: 1.45,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              child: selected
                  ? Row(
                      key: const ValueKey('active'),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Active',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: p.textPrimary,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Icon(
                          Icons.check_rounded,
                          size: 18,
                          color: p.textPrimary,
                        ),
                      ],
                    )
                  : Text(
                      'Select',
                      key: const ValueKey('idle'),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: p.iconIdle,
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _UnboxedPermissionRow extends StatelessWidget {
  const _UnboxedPermissionRow({
    required this.title,
    required this.role,
    required this.subtitle,
    required this.granted,
    required this.onTap,
  });

  final String title;
  final String role;
  final String subtitle;
  final bool granted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      onTap: granted ? null : onTap,
      splashColor: p.textPrimary.withValues(alpha: 0.06),
      highlightColor: Colors.transparent,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 18),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: p.textPrimary,
                            letterSpacing: -0.2,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '·  $role',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: p.iconIdle,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 13,
                      color: p.textMuted,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 240),
              child: granted
                  ? Row(
                      key: const ValueKey('granted'),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Allowed',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: p.textMuted,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Icon(
                          Icons.check_rounded,
                          size: 16,
                          color: p.textPrimary,
                        ),
                      ],
                    )
                  : Row(
                      key: const ValueKey('allow'),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Allow',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: p.textPrimary,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          Icons.arrow_forward_rounded,
                          size: 15,
                          color: p.textPrimary,
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _UnboxedLibraryRow extends StatelessWidget {
  const _UnboxedLibraryRow({
    required this.title,
    required this.subtitle,
    required this.busy,
    required this.emphasized,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final bool busy;
  final bool emphasized;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      onTap: onTap,
      splashColor: p.textPrimary.withValues(alpha: 0.06),
      highlightColor: Colors.transparent,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 19),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                      color: p.textPrimary,
                      letterSpacing: -0.2,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 13,
                      color: emphasized ? p.textBody : p.textMuted,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            if (busy)
              BusyIndicator(label: subtitle, size: 18, color: p.textPrimary)
            else
              Icon(
                Icons.arrow_forward_rounded,
                size: 18,
                color: emphasized ? p.textPrimary : p.iconIdle,
              ),
          ],
        ),
      ),
    );
  }
}

class _UnboxedActionFooter extends StatelessWidget {
  const _UnboxedActionFooter({
    required this.label,
    required this.busy,
    required this.ambientAnimation,
    required this.onTap,
  });

  final String label;
  final bool busy;
  final Animation<double> ambientAnimation;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: _HairlineRule(color: p.border),
        ),
        InkWell(
          onTap: onTap,
          splashColor: p.textPrimary.withValues(alpha: 0.08),
          highlightColor: Colors.transparent,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 18, 24, 22),
            child: Row(
              children: [
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 220),
                    layoutBuilder: (currentChild, previousChildren) {
                      return Stack(
                        alignment: Alignment.centerLeft,
                        children: [
                          ...previousChildren,
                          ?currentChild,
                        ],
                      );
                    },
                    child: Text(
                      label,
                      key: ValueKey(label),
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                        color: busy ? p.textMuted : p.textPrimary,
                      ),
                    ),
                  ),
                ),
                if (busy)
                  BusyIndicator(label: label, size: 18, color: p.textPrimary)
                else
                  AnimatedBuilder(
                    animation: ambientAnimation,
                    builder: (context, child) {
                      final dx = reduceMotion
                          ? 0.0
                          : math.sin(ambientAnimation.value * math.pi * 4) *
                                3.0;
                      return Transform.translate(
                        offset: Offset(dx, 0),
                        child: child,
                      );
                    },
                    child: Icon(
                      Icons.arrow_forward_rounded,
                      size: 22,
                      color: p.textPrimary,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _EditorialReveal extends StatelessWidget {
  const _EditorialReveal({required this.delayMs, required this.child});

  final int delayMs;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    final totalMs = 460 + delayMs;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: Duration(milliseconds: totalMs),
      curve: Curves.easeOutQuart,
      builder: (context, value, child) {
        final threshold = delayMs / totalMs;
        final t = ((value - threshold) / (1 - threshold)).clamp(0.0, 1.0);
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, (1 - t) * 16),
            child: child,
          ),
        );
      },
      child: child,
    );
  }
}

/// Soft edge-free radial light that breathes quietly behind the canvas.
class _AmbientBackdropPainter extends CustomPainter {
  const _AmbientBackdropPainter({
    required this.phase,
    required this.step,
    required this.immersiveMix,
    required this.isDark,
  });

  final double phase;
  final int step;
  final double immersiveMix;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    if (!isDark) return;
    final angle = phase * math.pi * 2;
    final driftX = math.sin(angle) * 0.14;
    final driftY = math.cos(angle) * 0.06;

    final baseY = step == 1 ? -0.18 + (immersiveMix * 0.12) : -0.34;
    final alpha = step == 1 ? (0.09 + immersiveMix * 0.07) : 0.085;
    final radius = step == 1 ? (0.85 + immersiveMix * 0.25) : 0.92;

    final center = Alignment(driftX, baseY + driftY);
    final rect = Offset.zero & size;
    final paint = Paint()
      ..shader = RadialGradient(
        center: center,
        radius: radius,
        colors: [
          Colors.white.withValues(alpha: alpha),
          Colors.white.withValues(alpha: alpha * 0.35),
          Colors.transparent,
        ],
        stops: const [0.0, 0.45, 1.0],
      ).createShader(rect);
    canvas.drawRect(rect, paint);
  }

  @override
  bool shouldRepaint(_AmbientBackdropPainter oldDelegate) =>
      oldDelegate.phase != phase ||
      oldDelegate.step != step ||
      oldDelegate.immersiveMix != immersiveMix ||
      oldDelegate.isDark != isDark;
}

/// Flowing multi-harmonic acoustic lines that taper cleanly to zero at both edges.
class _HarmonicRibbonPainter extends CustomPainter {
  const _HarmonicRibbonPainter({
    required this.phase,
    required this.primaryColor,
    required this.mutedColor,
    required this.amplitudeScale,
  });

  final double phase;
  final Color primaryColor;
  final Color mutedColor;
  final double amplitudeScale;

  @override
  void paint(Canvas canvas, Size size) {
    final midY = size.height * 0.52;
    final tau = math.pi * 2;
    final t = phase * tau;

    // Subtle baseline acoustic hairline fading at left & right edges.
    final basePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..shader = LinearGradient(
        colors: [
          Colors.transparent,
          mutedColor.withValues(alpha: 0.25),
          Colors.transparent,
        ],
      ).createShader(Offset.zero & size);
    canvas.drawLine(Offset(0, midY), Offset(size.width, midY), basePaint);

    // Three layered harmonic sine ribbons with smooth edge envelopes.
    const layers = <({double freq, double amp, double speed, double width, double opacity})>[
      (freq: 1.8, amp: 24.0, speed: 1.0, width: 1.35, opacity: 0.88),
      (freq: 2.6, amp: 15.0, speed: -1.4, width: 1.0, opacity: 0.45),
      (freq: 3.4, amp: 9.0, speed: 2.0, width: 0.85, opacity: 0.26),
    ];

    const steps = 96;
    for (final layer in layers) {
      final path = Path();
      for (var i = 0; i <= steps; i++) {
        final u = i / steps;
        final x = u * size.width;
        final envelope = math.pow(math.sin(u * math.pi), 1.65).toDouble();
        final y =
            midY +
            math.sin(u * tau * layer.freq + t * layer.speed) *
                layer.amp *
                amplitudeScale *
                envelope;
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = layer.width
        ..strokeCap = StrokeCap.round
        ..shader = LinearGradient(
          colors: [
            Colors.transparent,
            primaryColor.withValues(alpha: layer.opacity),
            primaryColor.withValues(alpha: layer.opacity),
            Colors.transparent,
          ],
          stops: const [0.0, 0.2, 0.8, 1.0],
        ).createShader(Offset.zero & size);
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_HarmonicRibbonPainter oldDelegate) =>
      oldDelegate.phase != phase ||
      oldDelegate.primaryColor != primaryColor ||
      oldDelegate.mutedColor != mutedColor ||
      oldDelegate.amplitudeScale != amplitudeScale;
}

/// Unboxed atmospheric motion study showing the difference between
/// Standard (centered restrained waves) and Immersive (expansive vertical glow & wave sweep).
class _NowPlayingMoodPainter extends CustomPainter {
  const _NowPlayingMoodPainter({
    required this.phase,
    required this.immersiveMix,
    required this.primaryColor,
    required this.mutedColor,
    required this.isDark,
  });

  final double phase;
  final double immersiveMix;
  final Color primaryColor;
  final Color mutedColor;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final t = phase * math.pi * 2;
    final mix = immersiveMix.clamp(0.0, 1.0);

    // Atmospheric radial bloom: tighter in Standard, wide vertical bleed in Immersive.
    final glowRadius = 0.42 + (mix * 0.58);
    final glowAlpha = isDark ? (0.10 + mix * 0.14) : (0.06 + mix * 0.08);
    final glowPaint = Paint()
      ..shader = RadialGradient(
        center: Alignment(math.sin(t) * 0.12, -0.15 + (mix * 0.1)),
        radius: glowRadius,
        colors: [
          primaryColor.withValues(alpha: glowAlpha),
          primaryColor.withValues(alpha: glowAlpha * 0.28),
          Colors.transparent,
        ],
        stops: const [0.0, 0.52, 1.0],
      ).createShader(rect);
    canvas.drawRect(rect, glowPaint);

    // Concentric fading acoustic arcs (Standard = tight center focus, Immersive = wide edge-to-edge drift).
    final scale = (size.height / 116.0).clamp(0.65, 1.25);
    final cx = size.width * 0.5;
    final cy = size.height * (0.48 - mix * 0.08);
    for (var i = 0; i < 4; i++) {
      final breath = math.sin(t + i * 1.1) * 2.5 * scale;
      final baseR = (16.0 + i * 12.0) * scale * (1.0 + mix * 0.65) + breath;
      final ringAlpha = (0.34 - i * 0.07) * (1.0 - mix * 0.35);
      final ringPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9
        ..color = primaryColor.withValues(alpha: ringAlpha.clamp(0.04, 0.4));
      canvas.drawArc(
        Rect.fromCircle(center: Offset(cx, cy), radius: baseR),
        -math.pi * (0.78 + mix * 0.18),
        math.pi * (0.56 + mix * 0.36),
        false,
        ringPaint,
      );
    }

    // Smooth wave horizon echoing Standard framing vs Immersive curved dissolve.
    final waveY = size.height * (0.64 + mix * 0.12);
    final waveSpan = 0.58 + (mix * 0.42);
    final startX = size.width * (0.5 - waveSpan * 0.5);
    final width = size.width * waveSpan;
    const steps = 80;

    for (var layer = 0; layer < 2; layer++) {
      final path = Path();
      final freq = layer == 0 ? 1.5 + mix * 0.8 : 2.6 + mix * 0.6;
      final amp = (layer == 0 ? 10.0 : 5.5) * (1.0 + mix * 0.75);
      final speed = layer == 0 ? 1.0 : -1.5;

      for (var i = 0; i <= steps; i++) {
        final u = i / steps;
        final x = startX + u * width;
        final env = math.pow(math.sin(u * math.pi), 1.5).toDouble();
        final curveLift = mix * math.sin(u * math.pi) * -10.0;
        final y =
            waveY +
            curveLift +
            math.sin(u * math.pi * 2 * freq + t * speed) * amp * env;
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }

      final strokePaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = layer == 0 ? 1.3 : 0.85
        ..strokeCap = StrokeCap.round
        ..shader = LinearGradient(
          colors: [
            Colors.transparent,
            primaryColor.withValues(alpha: layer == 0 ? 0.85 : 0.36),
            primaryColor.withValues(alpha: layer == 0 ? 0.85 : 0.36),
            Colors.transparent,
          ],
          stops: const [0.0, 0.22, 0.78, 1.0],
        ).createShader(Rect.fromLTWH(startX, 0, width, size.height));
      canvas.drawPath(path, strokePaint);
    }

    // Minimalist open seek-line trace underneath (zero boxes, pure hairline).
    final lineWidth = size.width * (0.44 + mix * 0.36);
    final lineLeft = (size.width - lineWidth) * 0.5;
    final lineY = size.height - 8;
    canvas.drawLine(
      Offset(lineLeft, lineY),
      Offset(lineLeft + lineWidth, lineY),
      Paint()
        ..strokeWidth = 1.0
        ..color = mutedColor.withValues(alpha: 0.28),
    );
    final progressFrac = 0.35 + (math.sin(t * 0.5) * 0.15 + 0.15);
    canvas.drawLine(
      Offset(lineLeft, lineY),
      Offset(lineLeft + lineWidth * progressFrac, lineY),
      Paint()
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round
        ..color = primaryColor.withValues(alpha: 0.82),
    );
  }

  @override
  bool shouldRepaint(_NowPlayingMoodPainter oldDelegate) =>
      oldDelegate.phase != phase ||
      oldDelegate.immersiveMix != immersiveMix ||
      oldDelegate.primaryColor != primaryColor ||
      oldDelegate.mutedColor != mutedColor ||
      oldDelegate.isDark != isDark;
}
