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
import 'home_shell.dart';

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  int _step = 0;
  bool _goingForward = true;
  static const int _totalSteps = 5;

  late final TextEditingController _nameController;
  late final AnimationController _waveController;

  bool _audioGranted = false;
  bool _notificationsGranted = false;
  bool _allFilesGranted = false;
  bool _hasAddedOrScanned = false;
  bool _busyAction = false;
  bool _finishing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final initialName = context.read<MusicController>().userName;
    _nameController = TextEditingController(text: initialName);
    _waveController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 8),
    )..repeat();
    _refreshPermissions();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _nameController.dispose();
    _waveController.dispose();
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
    HapticFeedback.selectionClick();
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
    HapticFeedback.selectionClick();
    if (!Platform.isAndroid) return;
    try {
      await Permission.notification.request();
    } catch (_) {}
    await _refreshPermissions();
  }

  Future<void> _requestAllFilesPermission() async {
    HapticFeedback.selectionClick();
    if (!Platform.isAndroid) return;
    try {
      await Permission.manageExternalStorage.request();
    } catch (_) {}
    await _refreshPermissions();
  }

  Future<void> _handleOnboardingScan(MusicController controller) async {
    if (_busyAction) return;
    HapticFeedback.selectionClick();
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
    HapticFeedback.selectionClick();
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
    HapticFeedback.selectionClick();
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

  Future<void> _finishOnboarding() async {
    if (_finishing) return;
    setState(() => _finishing = true);

    final controller = context.read<MusicController>();
    final trimmedName = _nameController.text.trim();
    if (trimmedName.isNotEmpty) {
      await controller.setUserName(trimmedName);
    }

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
        transitionDuration: const Duration(milliseconds: 420),
        pageBuilder: (_, _, _) => const HomeShell(),
        transitionsBuilder: (_, animation, _, child) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
          );
          return FadeTransition(
            opacity: curved,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 0.03),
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
    HapticFeedback.selectionClick();
    if (_step == 1) {
      final name = _nameController.text.trim();
      if (name.isNotEmpty) {
        unawaited(context.read<MusicController>().setUserName(name));
      }
    }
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
    HapticFeedback.selectionClick();
    if (_step > 0) {
      setState(() {
        _goingForward = false;
        _step--;
      });
    }
  }

  bool get _canSkipCurrentStep => _step == 1 || _step == 2;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final controller = context.watch<MusicController>();
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final progress = (_step + 1) / _totalSteps;

    return Scaffold(
      backgroundColor: p.canvas,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Continuous razor-thin progress rail (no rounded boxes)
                SizedBox(
                  height: 2,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ColoredBox(color: p.border),
                      TweenAnimationBuilder<double>(
                        tween: Tween<double>(end: progress),
                        duration: reduceMotion
                            ? Duration.zero
                            : const Duration(milliseconds: 360),
                        curve: Curves.easeOutCubic,
                        builder: (_, value, _) => FractionallySizedBox(
                          alignment: Alignment.centerLeft,
                          widthFactor: value.clamp(0.0, 1.0),
                          child: ColoredBox(color: p.brandAccent),
                        ),
                      ),
                    ],
                  ),
                ),

                // Top navigation bar
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
                  child: SizedBox(
                    height: 44,
                    child: Row(
                      children: [
                        if (_step > 0)
                          InkWell(
                            onTap: _prevStep,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                vertical: 10,
                                horizontal: 4,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.arrow_back_rounded,
                                    size: 18,
                                    color: p.textPrimary,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    'Back',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w500,
                                      color: p.textPrimary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          )
                        else
                          Text(
                            appName.toUpperCase(),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.6,
                              color: p.textMuted,
                            ),
                          ),
                        const Spacer(),
                        Text(
                          '0${_step + 1} / 0$_totalSteps',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.8,
                            color: p.textMuted,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        if (_canSkipCurrentStep) ...[
                          const SizedBox(width: 16),
                          InkWell(
                            onTap: _nextStep,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                vertical: 10,
                                horizontal: 4,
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
                        ],
                      ],
                    ),
                  ),
                ),

                // Step content with directional horizontal slide + fade
                Expanded(
                  child: AnimatedSwitcher(
                    duration: reduceMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 340),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, animation) {
                      final isIncoming = child.key == ValueKey<int>(_step);
                      final dx = _goingForward ? 0.06 : -0.06;
                      final offsetTween = isIncoming
                          ? Tween<Offset>(
                              begin: Offset(dx, 0),
                              end: Offset.zero,
                            )
                          : Tween<Offset>(
                              begin: Offset(-dx, 0),
                              end: Offset.zero,
                            );
                      return FadeTransition(
                        opacity: animation,
                        child: SlideTransition(
                          position: offsetTween.animate(animation),
                          child: child,
                        ),
                      );
                    },
                    child: SingleChildScrollView(
                      key: ValueKey<int>(_step),
                      padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
                      child: _buildStepBody(
                        context,
                        p,
                        controller,
                        reduceMotion,
                      ),
                    ),
                  ),
                ),

                // Flat unboxed bottom navigation bar (zero rectangular button box)
                Divider(height: 1, thickness: 1, color: p.border),
                InkWell(
                  onTap: _finishing ? null : _nextStep,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 20, 24, 22),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          _step == 0
                              ? 'Get Started'
                              : _step == _totalSteps - 1
                              ? (_finishing
                                    ? 'Setting up...'
                                    : 'Start Listening')
                              : 'Continue',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.2,
                            color: _finishing ? p.textMuted : p.textPrimary,
                          ),
                        ),
                        if (_finishing)
                          SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: p.textPrimary,
                            ),
                          )
                        else
                          Icon(
                            _step == _totalSteps - 1
                                ? Icons.check_rounded
                                : Icons.arrow_forward_rounded,
                            size: 20,
                            color: p.textPrimary,
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStepBody(
    BuildContext context,
    KazuPalette p,
    MusicController controller,
    bool reduceMotion,
  ) {
    switch (_step) {
      case 0:
        return _buildWelcomeStep(p, reduceMotion);
      case 1:
        return _buildNameStep(p, reduceMotion);
      case 2:
        return _buildLayoutStep(p, controller, reduceMotion);
      case 3:
        return _buildPermissionsStep(p, reduceMotion);
      default:
        return _buildLibrarySetupStep(p, controller, reduceMotion);
    }
  }

  Widget _buildWelcomeStep(KazuPalette p, bool reduceMotion) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Live monochrome harmonic wave header (unboxed, edge-to-edge)
        _EditorialReveal(
          delayMs: 0,
          reduceMotion: reduceMotion,
          child: SizedBox(
            height: 112,
            width: double.infinity,
            child: AnimatedBuilder(
              animation: _waveController,
              builder: (_, _) => CustomPaint(
                painter: _AcousticWavePainter(
                  phase: reduceMotion ? 0.25 : _waveController.value,
                  primaryColor: p.textPrimary,
                  mutedColor: p.border,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 18),
        _EditorialReveal(
          delayMs: 70,
          reduceMotion: reduceMotion,
          child: Text(
            'WELCOME',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.8,
              color: p.textMuted,
            ),
          ),
        ),
        const SizedBox(height: 8),
        _EditorialReveal(
          delayMs: 120,
          reduceMotion: reduceMotion,
          child: Text(
            'Your local library,\nelevated.',
            style: TextStyle(
              fontSize: 34,
              fontWeight: FontWeight.w800,
              color: p.textPrimary,
              letterSpacing: -1.0,
              height: 1.08,
            ),
          ),
        ),
        const SizedBox(height: 14),
        _EditorialReveal(
          delayMs: 180,
          reduceMotion: reduceMotion,
          child: Text(
            'Pure offline playback for the music already on your device and SD card — built for clarity, speed, and zero clutter.',
            style: TextStyle(fontSize: 14, color: p.textMuted, height: 1.55),
          ),
        ),
        const SizedBox(height: 30),
        Divider(height: 1, thickness: 1, color: p.border),
        _EditorialReveal(
          delayMs: 240,
          reduceMotion: reduceMotion,
          child: const _FlatFeatureRow(
            indexLabel: '01',
            title: 'Lossless & local audio',
            subtitle:
                'FLAC, WAV, MP3, M4A, AAC, OGG, and OPUS with direct tag editing.',
          ),
        ),
        Divider(height: 1, thickness: 1, color: p.border),
        _EditorialReveal(
          delayMs: 310,
          reduceMotion: reduceMotion,
          child: const _FlatFeatureRow(
            indexLabel: '02',
            title: 'Synced lyrics & motion covers',
            subtitle:
                'Word-by-word lyrics, custom edits, and full-bleed animated artwork.',
          ),
        ),
        Divider(height: 1, thickness: 1, color: p.border),
        _EditorialReveal(
          delayMs: 380,
          reduceMotion: reduceMotion,
          child: const _FlatFeatureRow(
            indexLabel: '03',
            title: 'Swipe to queue & Rewind',
            subtitle:
                'Swipe songs to queue or play next, and revisit your top music anytime.',
          ),
        ),
        Divider(height: 1, thickness: 1, color: p.border),
      ],
    );
  }

  Widget _buildNameStep(KazuPalette p, bool reduceMotion) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 16),
        _EditorialReveal(
          delayMs: 0,
          reduceMotion: reduceMotion,
          child: Text(
            'PROFILE',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.8,
              color: p.textMuted,
            ),
          ),
        ),
        const SizedBox(height: 10),
        _EditorialReveal(
          delayMs: 60,
          reduceMotion: reduceMotion,
          child: Text(
            'What should we\ncall you?',
            style: TextStyle(
              fontSize: 32,
              fontWeight: FontWeight.w800,
              color: p.textPrimary,
              letterSpacing: -0.9,
              height: 1.1,
            ),
          ),
        ),
        const SizedBox(height: 12),
        _EditorialReveal(
          delayMs: 120,
          reduceMotion: reduceMotion,
          child: Text(
            'Used for your greeting and listening Rewind. You can edit your name and photo anytime in Profile.',
            style: TextStyle(fontSize: 14, color: p.textMuted, height: 1.5),
          ),
        ),
        const SizedBox(height: 40),
        _EditorialReveal(
          delayMs: 180,
          reduceMotion: reduceMotion,
          child: ValueListenableBuilder<TextEditingValue>(
            valueListenable: _nameController,
            builder: (_, value, _) {
              final trimmed = value.text.trim();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: _nameController,
                    textCapitalization: TextCapitalization.words,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _nextStep(),
                    style: TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w700,
                      color: p.textPrimary,
                      letterSpacing: -0.5,
                    ),
                    cursorColor: p.brandAccent,
                    decoration: InputDecoration(
                      hintText: 'Your name',
                      hintStyle: TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w600,
                        color: p.iconIdle.withValues(alpha: 0.65),
                        letterSpacing: -0.5,
                      ),
                      filled: false,
                      contentPadding: const EdgeInsets.only(bottom: 14),
                      border: UnderlineInputBorder(
                        borderSide: BorderSide(color: p.border, width: 1),
                      ),
                      enabledBorder: UnderlineInputBorder(
                        borderSide: BorderSide(color: p.inputBorder, width: 1),
                      ),
                      focusedBorder: UnderlineInputBorder(
                        borderSide: BorderSide(
                          color: p.brandAccent,
                          width: 1.5,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  AnimatedOpacity(
                    opacity: trimmed.isEmpty ? 0.0 : 1.0,
                    duration: const Duration(milliseconds: 220),
                    child: Text(
                      trimmed.isEmpty ? '' : 'Welcome, $trimmed.',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: p.textBody,
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildLayoutStep(
    KazuPalette p,
    MusicController controller,
    bool reduceMotion,
  ) {
    final isMinimal = controller.tallArtwork;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        _EditorialReveal(
          delayMs: 0,
          reduceMotion: reduceMotion,
          child: Text(
            'NOW PLAYING',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.8,
              color: p.textMuted,
            ),
          ),
        ),
        const SizedBox(height: 8),
        _EditorialReveal(
          delayMs: 60,
          reduceMotion: reduceMotion,
          child: Text(
            'Choose your\nplayer layout',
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
          reduceMotion: reduceMotion,
          child: Text(
            'Switch between Standard and Minimal anytime in Settings.',
            style: TextStyle(fontSize: 14, color: p.textMuted, height: 1.5),
          ),
        ),
        const SizedBox(height: 24),
        // Flat geometric schematic preview (zero boxes/shadows — crisp 1px line art)
        _EditorialReveal(
          delayMs: 160,
          reduceMotion: reduceMotion,
          child: Center(
            child: _LayoutSchematicPreview(
              isMinimal: isMinimal,
              reduceMotion: reduceMotion,
            ),
          ),
        ),
        const SizedBox(height: 26),
        Divider(height: 1, thickness: 1, color: p.border),
        _EditorialReveal(
          delayMs: 220,
          reduceMotion: reduceMotion,
          child: _FlatSelectionRow(
            title: 'Standard',
            subtitle:
                'Top playback source header, 1:1 square artwork, and color gradient backdrop.',
            selected: !isMinimal,
            onTap: () {
              HapticFeedback.selectionClick();
              controller.setTallArtwork(false);
            },
          ),
        ),
        Divider(height: 1, thickness: 1, color: p.border),
        _EditorialReveal(
          delayMs: 280,
          reduceMotion: reduceMotion,
          child: _FlatSelectionRow(
            title: 'Minimal',
            subtitle:
                'Headerless full-bleed tall animated cover with ambient blur, or large square cover.',
            selected: isMinimal,
            onTap: () {
              HapticFeedback.selectionClick();
              controller.setTallArtwork(true);
            },
          ),
        ),
        Divider(height: 1, thickness: 1, color: p.border),
      ],
    );
  }

  Widget _buildPermissionsStep(KazuPalette p, bool reduceMotion) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        _EditorialReveal(
          delayMs: 0,
          reduceMotion: reduceMotion,
          child: Text(
            'ACCESS',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.8,
              color: p.textMuted,
            ),
          ),
        ),
        const SizedBox(height: 8),
        _EditorialReveal(
          delayMs: 60,
          reduceMotion: reduceMotion,
          child: Text(
            'Allow permissions',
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
          delayMs: 120,
          reduceMotion: reduceMotion,
          child: Text(
            'Grant access so the app can discover local audio, show lock-screen controls, and save edited tags to your files.',
            style: TextStyle(fontSize: 14, color: p.textMuted, height: 1.5),
          ),
        ),
        const SizedBox(height: 28),
        Divider(height: 1, thickness: 1, color: p.border),
        _EditorialReveal(
          delayMs: 180,
          reduceMotion: reduceMotion,
          child: _FlatPermissionRow(
            title: 'Music & Audio',
            tier: 'Required',
            subtitle: 'Discover songs stored on internal storage and SD cards.',
            granted: _audioGranted,
            onTap: _requestAudioPermission,
          ),
        ),
        Divider(height: 1, thickness: 1, color: p.border),
        _EditorialReveal(
          delayMs: 240,
          reduceMotion: reduceMotion,
          child: _FlatPermissionRow(
            title: 'Notifications',
            tier: 'Recommended',
            subtitle: 'Show media controls on the lock screen and shade.',
            granted: _notificationsGranted,
            onTap: _requestNotificationPermission,
          ),
        ),
        Divider(height: 1, thickness: 1, color: p.border),
        _EditorialReveal(
          delayMs: 300,
          reduceMotion: reduceMotion,
          child: _FlatPermissionRow(
            title: 'All Files Access',
            tier: 'Optional',
            subtitle: 'Write edited tags, covers, and lyrics into audio files.',
            granted: _allFilesGranted,
            onTap: _requestAllFilesPermission,
          ),
        ),
        Divider(height: 1, thickness: 1, color: p.border),
      ],
    );
  }

  Widget _buildLibrarySetupStep(
    KazuPalette p,
    MusicController controller,
    bool reduceMotion,
  ) {
    final trackCount = controller.allTracks.length;
    final folderCount = controller.watchedFolders.length;
    final busy = _busyAction || controller.isScanning;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        _EditorialReveal(
          delayMs: 0,
          reduceMotion: reduceMotion,
          child: Text(
            'LIBRARY',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.8,
              color: p.textMuted,
            ),
          ),
        ),
        const SizedBox(height: 8),
        _EditorialReveal(
          delayMs: 60,
          reduceMotion: reduceMotion,
          child: Text(
            'Add your music',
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
          delayMs: 120,
          reduceMotion: reduceMotion,
          child: Text(
            'Scan your device and SD card, pick specific folders, or import individual tracks.',
            style: TextStyle(fontSize: 14, color: p.textMuted, height: 1.5),
          ),
        ),
        if (trackCount > 0 || folderCount > 0) ...[
          const SizedBox(height: 16),
          Text(
            [
              if (trackCount > 0)
                '$trackCount ${trackCount == 1 ? 'track' : 'tracks'} ready',
              if (folderCount > 0)
                '$folderCount ${folderCount == 1 ? 'folder' : 'folders'} selected',
            ].join(' · '),
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: p.textPrimary,
            ),
          ),
        ],
        const SizedBox(height: 28),
        Divider(height: 1, thickness: 1, color: p.border),
        _EditorialReveal(
          delayMs: 180,
          reduceMotion: reduceMotion,
          child: _FlatActionRow(
            title: controller.watchedFolders.isEmpty
                ? 'Scan Device & SD Card'
                : 'Scan Selected Folders',
            subtitle: busy
                ? 'Scanning audio files...'
                : folderCount > 0
                ? 'Searches only your selected folders.'
                : 'Searches internal storage and mounted SD cards.',
            busy: busy,
            statusLabel: trackCount > 0 && !busy ? 'Ready' : null,
            onTap: busy ? null : () => _handleOnboardingScan(controller),
          ),
        ),
        Divider(height: 1, thickness: 1, color: p.border),
        _EditorialReveal(
          delayMs: 240,
          reduceMotion: reduceMotion,
          child: _FlatActionRow(
            title: 'Add a Folder',
            subtitle: 'Choose any music folder on device or SD card.',
            busy: false,
            statusLabel: folderCount > 0 ? '$folderCount added' : null,
            onTap: busy ? null : () => _handleOnboardingAddFolder(controller),
          ),
        ),
        Divider(height: 1, thickness: 1, color: p.border),
        _EditorialReveal(
          delayMs: 300,
          reduceMotion: reduceMotion,
          child: _FlatActionRow(
            title: 'Import Songs',
            subtitle: 'Pick FLAC, MP3, WAV, M4A, OGG, AAC, or OPUS files.',
            busy: false,
            onTap: busy ? null : () => _handleOnboardingImportSongs(controller),
          ),
        ),
        Divider(height: 1, thickness: 1, color: p.border),
      ],
    );
  }
}

/// Subtle, continuous harmonic sine-wave linework for the welcome header.
class _AcousticWavePainter extends CustomPainter {
  const _AcousticWavePainter({
    required this.phase,
    required this.primaryColor,
    required this.mutedColor,
  });

  final double phase;
  final Color primaryColor;
  final Color mutedColor;

  @override
  void paint(Canvas canvas, Size size) {
    final midY = size.height * 0.54;
    final twoPi = math.pi * 2;
    const waves = [
      (amp: 24.0, freq: 1.5, speed: 1.0, alpha: 0.92, stroke: 1.4),
      (amp: 16.0, freq: 2.3, speed: -1.0, alpha: 0.36, stroke: 1.0),
      (amp: 10.0, freq: 3.1, speed: 2.0, alpha: 0.18, stroke: 0.9),
    ];

    // Quiet baseline horizon
    final basePaint = Paint()
      ..color = mutedColor.withValues(alpha: 0.65)
      ..strokeWidth = 1.0;
    canvas.drawLine(Offset(0, midY), Offset(size.width, midY), basePaint);

    for (final w in waves) {
      final path = Path();
      final paint = Paint()
        ..color = primaryColor.withValues(alpha: w.alpha)
        ..style = PaintingStyle.stroke
        ..strokeWidth = w.stroke
        ..strokeCap = StrokeCap.round;

      const steps = 96;
      for (var i = 0; i <= steps; i++) {
        final t = i / steps;
        final x = t * size.width;
        // Hann window envelope so waves taper cleanly to 0 at both edges.
        final env = math.sin(t * math.pi);
        final envelope = env * env;
        final angle = t * w.freq * twoPi + phase * w.speed * twoPi;
        final y = midY + math.sin(angle) * w.amp * envelope;
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _AcousticWavePainter oldDelegate) {
    return oldDelegate.phase != phase ||
        oldDelegate.primaryColor != primaryColor ||
        oldDelegate.mutedColor != mutedColor;
  }
}

/// Pure hairline monochrome schematic preview that morphs cleanly between
/// Standard (header + square art) and Minimal (headerless full-bleed cover).
class _LayoutSchematicPreview extends StatelessWidget {
  const _LayoutSchematicPreview({
    required this.isMinimal,
    required this.reduceMotion,
  });

  final bool isMinimal;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final dur = reduceMotion ? Duration.zero : const Duration(milliseconds: 300);

    return SizedBox(
      width: 132,
      height: 196,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(color: p.inputBorder, width: 1),
        ),
        child: Stack(
          children: [
            // Header bar (visible only in Standard)
            AnimatedPositioned(
              duration: dur,
              curve: Curves.easeOutCubic,
              top: isMinimal ? -18 : 10,
              left: 12,
              right: 12,
              child: AnimatedOpacity(
                duration: dur,
                opacity: isMinimal ? 0.0 : 1.0,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Container(width: 10, height: 1.5, color: p.iconIdle),
                    Container(width: 34, height: 2, color: p.textMuted),
                    Container(width: 10, height: 1.5, color: p.iconIdle),
                  ],
                ),
              ),
            ),

            // Artwork region morphing between 1:1 framed and full-bleed tall
            AnimatedPositioned(
              duration: dur,
              curve: Curves.easeOutCubic,
              top: isMinimal ? 0 : 26,
              left: isMinimal ? 0 : 14,
              right: isMinimal ? 0 : 14,
              height: isMinimal ? 124 : 96,
              child: AnimatedContainer(
                duration: dur,
                curve: Curves.easeOutCubic,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: isMinimal
                        ? [
                            p.textPrimary.withValues(alpha: 0.22),
                            p.textPrimary.withValues(alpha: 0.06),
                            Colors.transparent,
                          ]
                        : [
                            p.textPrimary.withValues(alpha: 0.14),
                            p.textPrimary.withValues(alpha: 0.08),
                          ],
                  ),
                  border: isMinimal
                      ? null
                      : Border.all(color: p.border, width: 1),
                ),
              ),
            ),

            // Title + seekbar + transport schematic lines
            Positioned(
              left: 14,
              right: 14,
              bottom: 14,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(width: 62, height: 4, color: p.textPrimary),
                  const SizedBox(height: 5),
                  Container(width: 38, height: 2.5, color: p.textMuted),
                  const SizedBox(height: 12),
                  Stack(
                    children: [
                      Container(height: 1.5, color: p.border),
                      FractionallySizedBox(
                        widthFactor: 0.42,
                        child: Container(height: 1.5, color: p.textPrimary),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(width: 8, height: 8, color: p.iconIdle),
                      const SizedBox(width: 16),
                      Container(width: 14, height: 14, color: p.textPrimary),
                      const SizedBox(width: 16),
                      Container(width: 8, height: 8, color: p.iconIdle),
                    ],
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

class _EditorialReveal extends StatelessWidget {
  const _EditorialReveal({
    required this.delayMs,
    required this.reduceMotion,
    required this.child,
  });

  final int delayMs;
  final bool reduceMotion;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (reduceMotion) return child;
    final totalMs = 360 + delayMs;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: Duration(milliseconds: totalMs),
      curve: Curves.easeOutCubic,
      builder: (_, value, child) {
        final threshold = delayMs / totalMs;
        final t = ((value - threshold) / (1 - threshold)).clamp(0.0, 1.0);
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, (1 - t) * 10),
            child: child,
          ),
        );
      },
      child: child,
    );
  }
}

class _FlatFeatureRow extends StatelessWidget {
  const _FlatFeatureRow({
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
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 30,
            child: Text(
              indexLabel,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: p.textMuted,
                fontFeatures: const [FontFeature.tabularFigures()],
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
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: p.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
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
        ],
      ),
    );
  }
}

class _FlatSelectionRow extends StatelessWidget {
  const _FlatSelectionRow({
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
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 18),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              width: 2.5,
              height: selected ? 42 : 0,
              margin: const EdgeInsets.only(right: 14, top: 2),
              color: p.brandAccent,
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                      color: p.textPrimary,
                    ),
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
            const SizedBox(width: 12),
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                selected ? 'Selected' : 'Select',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? p.textPrimary : p.textMuted,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FlatPermissionRow extends StatelessWidget {
  const _FlatPermissionRow({
    required this.title,
    required this.tier,
    required this.subtitle,
    required this.granted,
    required this.onTap,
  });

  final String title;
  final String tier;
  final String subtitle;
  final bool granted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      onTap: granted ? null : onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 18),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: p.textPrimary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        tier,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: p.textMuted,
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
            const SizedBox(width: 16),
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (granted) ...[
                    Icon(Icons.check_rounded, size: 16, color: p.textPrimary),
                    const SizedBox(width: 4),
                  ],
                  Text(
                    granted ? 'Allowed' : 'Allow',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: granted ? FontWeight.w600 : FontWeight.w500,
                      color: granted ? p.textPrimary : p.textBody,
                    ),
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

class _FlatActionRow extends StatelessWidget {
  const _FlatActionRow({
    required this.title,
    required this.subtitle,
    required this.busy,
    this.statusLabel,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final bool busy;
  final String? statusLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 18),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: p.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 3),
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
            if (busy)
              SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: p.brandAccent,
                ),
              )
            else if (statusLabel != null)
              Text(
                statusLabel!,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: p.textPrimary,
                ),
              )
            else
              Icon(Icons.arrow_forward_rounded, size: 18, color: p.iconIdle),
          ],
        ),
      ),
    );
  }
}
