import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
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
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  int _step = 0;
  static const int _totalSteps = 5;

  final _nameController = TextEditingController();
  late final AnimationController _pulseController;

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
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    )..repeat(reverse: true);
    _nameController.addListener(() {
      if (mounted) setState(() {});
    });
    _refreshPermissions();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pulseController.dispose();
    _nameController.dispose();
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

    await controller.completeOnboarding(name: _nameController.text);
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
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.97, end: 1.0).animate(curved),
              child: child,
            ),
          );
        },
      ),
    );
  }

  void _nextStep() {
    FocusScope.of(context).unfocus();
    if (_step < _totalSteps - 1) {
      setState(() => _step++);
    } else {
      _finishOnboarding();
    }
  }

  void _prevStep() {
    FocusScope.of(context).unfocus();
    if (_step > 0) {
      setState(() => _step--);
    }
  }

  String _timeGreeting() {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'Good morning';
    if (hour < 18) return 'Good afternoon';
    return 'Good evening';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final controller = context.watch<MusicController>();

    return Scaffold(
      backgroundColor: p.canvas,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 14, 24, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      if (_step > 0)
                        IconButton(
                          onPressed: _prevStep,
                          icon: Icon(
                            Icons.arrow_back_rounded,
                            color: p.textPrimary,
                          ),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 36,
                            minHeight: 36,
                          ),
                          tooltip: 'Back',
                        )
                      else
                        const SizedBox(width: 36, height: 36),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Row(
                          children: List.generate(_totalSteps, (i) {
                            final active = i <= _step;
                            return Expanded(
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 280),
                                curve: Curves.easeOutCubic,
                                height: 3,
                                margin: EdgeInsets.only(
                                  right: i == _totalSteps - 1 ? 0 : 6,
                                ),
                                decoration: BoxDecoration(
                                  color: active ? p.brandAccent : p.border,
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            );
                          }),
                        ),
                      ),
                      const SizedBox(width: 12),
                      if (_step == 1 || _step == 2)
                        TextButton(
                          onPressed: _nextStep,
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            minimumSize: const Size(44, 36),
                          ),
                          child: Text(
                            'Skip',
                            style: TextStyle(fontSize: 13, color: p.textMuted),
                          ),
                        )
                      else
                        const SizedBox(width: 44),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 340),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder: (child, animation) {
                        return FadeTransition(
                          opacity: animation,
                          child: SlideTransition(
                            position: Tween<Offset>(
                              begin: const Offset(0, 0.05),
                              end: Offset.zero,
                            ).animate(animation),
                            child: child,
                          ),
                        );
                      },
                      child: SingleChildScrollView(
                        key: ValueKey<int>(_step),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: _buildStepBody(context, p, controller),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    height: 52,
                    child: ElevatedButton(
                      onPressed: _finishing ? null : _nextStep,
                      child: Text(
                        _step == 0
                            ? 'Get Started'
                            : _step == _totalSteps - 1
                            ? (_finishing ? 'Setting up...' : 'Start Listening')
                            : 'Continue',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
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
  ) {
    switch (_step) {
      case 0:
        return _buildWelcomeStep(p);
      case 1:
        return _buildNameStep(p);
      case 2:
        return _buildStyleStep(p, controller);
      case 3:
        return _buildPermissionsStep(p);
      default:
        return _buildLibrarySetupStep(p, controller);
    }
  }

  Widget _buildWelcomeStep(KazuPalette p) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        AnimatedBuilder(
          animation: _pulseController,
          builder: (context, child) {
            final glow = 0.08 + (_pulseController.value * 0.14);
            final scale = 0.98 + (_pulseController.value * 0.04);
            return Transform.scale(
              scale: scale,
              child: Container(
                width: 68,
                height: 68,
                decoration: BoxDecoration(
                  color: p.surface,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: p.brandAccent.withValues(alpha: 0.28 + glow),
                    width: 1.2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: p.brandAccent.withValues(alpha: glow),
                      blurRadius: 24,
                      spreadRadius: 1,
                    ),
                  ],
                ),
                child: Icon(
                  Icons.graphic_eq_rounded,
                  size: 32,
                  color: p.brandAccent,
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 28),
        _StaggerFade(
          delayMs: 60,
          child: Text(
            'Welcome to\n$appName',
            style: TextStyle(
              fontSize: 32,
              fontWeight: FontWeight.w800,
              color: p.textPrimary,
              letterSpacing: -0.8,
              height: 1.12,
            ),
          ),
        ),
        const SizedBox(height: 12),
        _StaggerFade(
          delayMs: 140,
          child: Text(
            'Your local music library, elevated with lossless playback, word-synced lyrics, and a distraction-free AMOLED interface.',
            style: TextStyle(fontSize: 14, color: p.textMuted, height: 1.5),
          ),
        ),
        const SizedBox(height: 32),
        _StaggerFade(
          delayMs: 220,
          child: _FeatureItem(
            icon: Icons.high_quality_outlined,
            title: 'Lossless & Hi-Res Audio',
            subtitle: 'FLAC, WAV, M4A, MP3, OGG, and OPUS with 5-band EQ',
          ),
        ),
        const SizedBox(height: 18),
        _StaggerFade(
          delayMs: 300,
          child: _FeatureItem(
            icon: Icons.lyrics_outlined,
            title: 'Word-Synced Lyrics & Motion Art',
            subtitle: 'Smooth animated lyrics and dynamic album backdrops',
          ),
        ),
        const SizedBox(height: 18),
        _StaggerFade(
          delayMs: 380,
          child: _FeatureItem(
            icon: Icons.auto_graph_rounded,
            title: 'Your Listening Rewind',
            subtitle:
                'Track top songs, artists, and albums with backup support',
          ),
        ),
      ],
    );
  }

  Widget _buildNameStep(KazuPalette p) {
    final trimmed = _nameController.text.trim();
    final preview = trimmed.isEmpty
        ? _timeGreeting()
        : '${_timeGreeting()}, $trimmed';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        Text(
          'What should we call you?',
          style: TextStyle(
            fontSize: 28,
            fontWeight: FontWeight.w800,
            color: p.textPrimary,
            letterSpacing: -0.6,
            height: 1.15,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'Personalize your Home greeting. You can change or clear this anytime in Settings.',
          style: TextStyle(fontSize: 14, color: p.textMuted, height: 1.45),
        ),
        const SizedBox(height: 28),
        TextField(
          controller: _nameController,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _nextStep(),
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: p.textPrimary,
          ),
          decoration: const InputDecoration(
            hintText: 'Enter your name',
            prefixIcon: Icon(Icons.person_outline_rounded, size: 20),
          ),
        ),
        const SizedBox(height: 22),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          child: Container(
            key: ValueKey<String>(preview),
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(KazuPalette.radiusCard),
              border: Border.all(color: p.border, width: 1),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'HOME PREVIEW',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.0,
                    color: p.textMuted,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  preview,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: p.textPrimary,
                    letterSpacing: -0.3,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStyleStep(KazuPalette p, MusicController controller) {
    final selected = controller.playerBackgroundStyle;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        Text(
          'Pick your player look',
          style: TextStyle(
            fontSize: 28,
            fontWeight: FontWeight.w800,
            color: p.textPrimary,
            letterSpacing: -0.6,
            height: 1.15,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'Choose how Now Playing adapts to your album covers.',
          style: TextStyle(fontSize: 14, color: p.textMuted, height: 1.45),
        ),
        const SizedBox(height: 24),
        ...PlayerBackgroundStyle.values.map((style) {
          final isSelected = style == selected;
          return Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: InkWell(
              onTap: () => controller.setPlayerBackgroundStyle(style),
              borderRadius: BorderRadius.circular(KazuPalette.radiusCard),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: p.surface,
                  borderRadius: BorderRadius.circular(KazuPalette.radiusCard),
                  border: Border.all(
                    color: isSelected ? p.brandAccent : p.border,
                    width: isSelected ? 1.5 : 1,
                  ),
                ),
                child: Row(
                  children: [
                    _StylePreviewSwatch(style: style),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            style.label,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: p.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            style.subtitle,
                            style: TextStyle(fontSize: 12, color: p.textMuted),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(
                      isSelected
                          ? Icons.check_circle_rounded
                          : Icons.radio_button_unchecked_rounded,
                      size: 22,
                      color: isSelected ? p.brandAccent : p.iconIdle,
                    ),
                  ],
                ),
              ),
            ),
          );
        }),
      ],
    );
  }

  Widget _buildPermissionsStep(KazuPalette p) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        Text(
          'Allow permissions',
          style: TextStyle(
            fontSize: 28,
            fontWeight: FontWeight.w800,
            color: p.textPrimary,
            letterSpacing: -0.6,
            height: 1.15,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'Grant access so the app can discover your local music files, show lock-screen controls, and write edited tags.',
          style: TextStyle(fontSize: 14, color: p.textMuted, height: 1.45),
        ),
        const SizedBox(height: 24),
        _PermissionTile(
          icon: Icons.library_music_outlined,
          title: 'Music & Audio',
          subtitle: 'Required to scan songs stored on your device',
          granted: _audioGranted,
          tag: 'Required',
          onTap: _requestAudioPermission,
        ),
        const SizedBox(height: 12),
        _PermissionTile(
          icon: Icons.notifications_none_rounded,
          title: 'Notifications',
          subtitle: 'Shows media controls on lock screen and shade',
          granted: _notificationsGranted,
          tag: 'Recommended',
          onTap: _requestNotificationPermission,
        ),
        const SizedBox(height: 12),
        _PermissionTile(
          icon: Icons.edit_note_rounded,
          title: 'All Files Access',
          subtitle: 'Allows saving edited song & album tags to audio files',
          granted: _allFilesGranted,
          tag: 'Optional',
          onTap: _requestAllFilesPermission,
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
        const SizedBox(height: 12),
        Text(
          'Add your music',
          style: TextStyle(
            fontSize: 28,
            fontWeight: FontWeight.w800,
            color: p.textPrimary,
            letterSpacing: -0.6,
            height: 1.15,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'Scan internal storage and SD cards automatically, pick custom folders, or import specific songs right now.',
          style: TextStyle(fontSize: 14, color: p.textMuted, height: 1.45),
        ),
        const SizedBox(height: 24),
        _LibraryActionTile(
          icon: Icons.radar_rounded,
          title: 'Scan Device & SD Card',
          subtitle: busy
              ? 'Scanning storage & SD card...'
              : (trackCount > 0
                    ? '$trackCount tracks ready in library'
                    : 'Searches internal storage & mounted SD cards'),
          busy: busy,
          highlight: trackCount > 0,
          onTap: busy ? null : () => _handleOnboardingScan(controller),
        ),
        const SizedBox(height: 12),
        _LibraryActionTile(
          icon: Icons.create_new_folder_outlined,
          title: 'Add a Folder',
          subtitle: folderCount > 0
              ? '$folderCount custom ${folderCount == 1 ? 'folder' : 'folders'} added'
              : 'Choose any folder on device or SD card',
          busy: false,
          highlight: folderCount > 0,
          onTap: busy ? null : () => _handleOnboardingAddFolder(controller),
        ),
        const SizedBox(height: 12),
        _LibraryActionTile(
          icon: Icons.audio_file_outlined,
          title: 'Import Songs',
          subtitle: 'Pick FLAC, MP3, WAV, M4A, OGG, AAC, or OPUS files',
          busy: false,
          highlight: false,
          onTap: busy ? null : () => _handleOnboardingImportSongs(controller),
        ),
      ],
    );
  }
}

class _LibraryActionTile extends StatelessWidget {
  const _LibraryActionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.busy,
    required this.highlight,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool busy;
  final bool highlight;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(KazuPalette.radiusCard),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(KazuPalette.radiusCard),
          border: Border.all(
            color: highlight ? p.brandAccent.withValues(alpha: 0.5) : p.border,
            width: 1,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: p.subtle,
                borderRadius: BorderRadius.circular(KazuPalette.radiusControl),
              ),
              child: busy
                  ? Padding(
                      padding: const EdgeInsets.all(10),
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: p.brandAccent,
                      ),
                    )
                  : Icon(icon, size: 20, color: p.textPrimary),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: p.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 12, color: p.textMuted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(Icons.chevron_right_rounded, size: 20, color: p.iconIdle),
          ],
        ),
      ),
    );
  }
}

class _StaggerFade extends StatelessWidget {
  const _StaggerFade({required this.delayMs, required this.child});

  final int delayMs;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: Duration(milliseconds: 420 + delayMs),
      curve: Curves.easeOutCubic,
      builder: (context, value, child) {
        final threshold = delayMs / (420 + delayMs);
        final t = ((value - threshold) / (1 - threshold)).clamp(0.0, 1.0);
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, (1 - t) * 14),
            child: child,
          ),
        );
      },
      child: child,
    );
  }
}

class _FeatureItem extends StatelessWidget {
  const _FeatureItem({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.circular(KazuPalette.radiusControl),
            border: Border.all(color: p.border, width: 1),
          ),
          child: Icon(icon, size: 20, color: p.textPrimary),
        ),
        const SizedBox(width: 14),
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
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: 13,
                  color: p.textMuted,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _StylePreviewSwatch extends StatelessWidget {
  const _StylePreviewSwatch({required this.style});

  final PlayerBackgroundStyle style;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    BoxDecoration decoration;
    switch (style) {
      case PlayerBackgroundStyle.gradient:
        decoration = BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          gradient: const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF4F5D75), Color(0xFF1A1E26), Color(0xFF000000)],
          ),
          border: Border.all(color: p.border, width: 1),
        );
      case PlayerBackgroundStyle.ambientBlur:
        decoration = BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          gradient: const RadialGradient(
            center: Alignment(-0.3, -0.4),
            radius: 1.1,
            colors: [Color(0xFF6B4E71), Color(0xFF283845), Color(0xFF0A0A0C)],
          ),
          border: Border.all(color: p.border, width: 1),
        );
      case PlayerBackgroundStyle.solid:
        decoration = BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          color: const Color(0xFF000000),
          border: Border.all(color: p.border, width: 1),
        );
    }

    return Container(
      width: 44,
      height: 54,
      decoration: decoration,
      alignment: Alignment.center,
      child: Container(
        width: 22,
        height: 22,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(4),
        ),
      ),
    );
  }
}

class _PermissionTile extends StatelessWidget {
  const _PermissionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.granted,
    required this.tag,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool granted;
  final String tag;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      onTap: granted ? null : onTap,
      borderRadius: BorderRadius.circular(KazuPalette.radiusCard),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(KazuPalette.radiusCard),
          border: Border.all(
            color: granted ? p.brandAccent.withValues(alpha: 0.5) : p.border,
            width: 1,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: p.subtle,
                borderRadius: BorderRadius.circular(KazuPalette.radiusControl),
              ),
              child: Icon(
                granted ? Icons.check_rounded : icon,
                size: 20,
                color: p.textPrimary,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: p.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 12, color: p.textMuted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: granted ? p.brandAccent : p.subtle,
                borderRadius: BorderRadius.circular(KazuPalette.radiusControl),
              ),
              child: Text(
                granted ? 'Allowed' : 'Allow',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: granted ? p.onAccent : p.textPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
