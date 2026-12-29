import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/audio_track.dart';
import '../state/music_controller.dart';
import '../theme/app_tokens.dart';
import '../widgets/music_icon.dart';
import '../widgets/mini_player.dart';
import 'home_screen.dart';
import 'library_screen.dart';
import 'now_playing_screen.dart';
import 'search_screen.dart';
import 'settings_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int _selectedIndex = 0;
  final _searchKey = GlobalKey<SearchScreenState>();
  final _libraryKey = GlobalKey<LibraryScreenState>();
  DateTime? _lastResumePruneAt;
  static const _resumePruneInterval = Duration(minutes: 5);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    final controller = context.read<MusicController>();
    if (state == AppLifecycleState.resumed) {
      controller.onAppResumed();
      final now = DateTime.now();
      if (_lastResumePruneAt == null ||
          now.difference(_lastResumePruneAt!) >= _resumePruneInterval) {
        _lastResumePruneAt = now;
        controller.pruneMissingTracks();
      }
    } else if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      controller.onAppBackgrounded();
    }
  }

  Widget _withBackNavigation(Widget child) {
    return PopScope<Object?>(
      canPop: _selectedIndex == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || _selectedIndex == 0) return;
        final handled = switch (_selectedIndex) {
          1 => _searchKey.currentState?.handleBack() ?? false,
          2 => _libraryKey.currentState?.handleBack() ?? false,
          _ => false,
        };
        if (!handled) setState(() => _selectedIndex = 0);
      },
      child: _SearchKeyboardMotion(enabled: _selectedIndex == 1, child: child),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final size = MediaQuery.sizeOf(context);
    final isWide =
        size.width >= 720 || (size.width > size.height && size.width >= 600);
    final extendRail = size.width >= 1000;
    final screens = [
      const HomeScreen(),
      SearchScreen(key: _searchKey),
      LibraryScreen(key: _libraryKey),
      const SettingsScreen(),
    ];

    final mainColumn = Column(
      children: [
        Expanded(
          child: IndexedStack(
            index: _selectedIndex,
            children: List.generate(
              screens.length,
              (i) =>
                  TickerMode(enabled: _selectedIndex == i, child: screens[i]),
            ),
          ),
        ),
        Selector<
          MusicController,
          ({
            AudioTrack? track,
            bool isPlaying,
            bool isLoading,
            bool isFavorite,
            Color? albumTint,
          })
        >(
          selector: (_, controller) {
            final track = controller.currentTrack;
            return (
              track: track,
              isPlaying: controller.isPlaying,
              isLoading: controller.isPlaybackLoading,
              isFavorite: track != null && controller.isFavorite(track.id),
              albumTint: controller.miniPlayerAlbumTint,
            );
          },
          builder: (context, state, _) {
            final currentTrack = state.track;
            if (currentTrack == null) return const SizedBox.shrink();
            final controller = context.read<MusicController>();
            return RepaintBoundary(
              child: MiniPlayer(
                track: currentTrack,
                isPlaying: state.isPlaying,
                isLoading: state.isLoading,
                albumTint: state.albumTint,
                positionListenable: controller.positionNotifier,
                durationListenable: controller.durationNotifier,
                isFavorite: state.isFavorite,
                onToggleFavorite: () =>
                    controller.toggleFavorite(currentTrack.id),
                onOpenStart: controller.prepareNowPlayingOpen,
                onTap: () {
                  Navigator.push(context, NowPlayingScreen.route());
                },
                onPlayPause: controller.togglePlayPause,
                onNext: controller.skipNext,
              ),
            );
          },
        ),
      ],
    );

    if (isWide) {
      return _withBackNavigation(
        Scaffold(
          backgroundColor: p.canvas,
          body: SafeArea(
            child: Row(
              children: [
                Container(
                  decoration: BoxDecoration(
                    color: p.canvas,
                    border: Border(
                      right: BorderSide(color: p.border, width: 1),
                    ),
                  ),
                  child: NavigationRail(
                    selectedIndex: _selectedIndex,
                    onDestinationSelected: (i) =>
                        setState(() => _selectedIndex = i),
                    backgroundColor: p.canvas,
                    extended: extendRail,
                    minWidth: 72,
                    minExtendedWidth: 184,
                    labelType: extendRail
                        ? NavigationRailLabelType.none
                        : NavigationRailLabelType.all,
                    indicatorColor: p.subtle,
                    selectedIconTheme: IconThemeData(
                      color: p.textPrimary,
                      size: 22,
                    ),
                    unselectedIconTheme: IconThemeData(
                      color: p.iconIdle,
                      size: 21,
                    ),
                    selectedLabelTextStyle: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: p.textPrimary,
                    ),
                    unselectedLabelTextStyle: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: p.textMuted,
                    ),
                    destinations: const [
                      NavigationRailDestination(
                        icon: MusicIcon(MusicSymbol.home),
                        selectedIcon: MusicIcon(
                          MusicSymbol.home,
                          selected: true,
                        ),
                        label: Text('Home'),
                      ),
                      NavigationRailDestination(
                        icon: MusicIcon(MusicSymbol.search),
                        selectedIcon: MusicIcon(
                          MusicSymbol.search,
                          selected: true,
                        ),
                        label: Text('Search'),
                      ),
                      NavigationRailDestination(
                        icon: MusicIcon(MusicSymbol.library),
                        selectedIcon: MusicIcon(
                          MusicSymbol.library,
                          selected: true,
                        ),
                        label: Text('Library'),
                      ),
                      NavigationRailDestination(
                        icon: Icon(Icons.settings_outlined),
                        selectedIcon: Icon(Icons.settings_rounded),
                        label: Text('Settings'),
                      ),
                    ],
                  ),
                ),
                Expanded(child: mainColumn),
              ],
            ),
          ),
        ),
      );
    }

    return _withBackNavigation(
      Scaffold(
        backgroundColor: p.canvas,
        body: SafeArea(bottom: false, child: mainColumn),
        bottomNavigationBar: Container(
          decoration: BoxDecoration(
            color: p.canvas,
            border: Border(top: BorderSide(color: p.border, width: 1)),
          ),
          child: SafeArea(
            top: false,
            maintainBottomViewPadding: true,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 60),
              child: Row(
                children: [
                  _NavItem(
                    icon: const MusicIcon(MusicSymbol.home),
                    activeIcon: const MusicIcon(
                      MusicSymbol.home,
                      selected: true,
                    ),
                    label: 'Home',
                    active: _selectedIndex == 0,
                    onTap: () => setState(() => _selectedIndex = 0),
                  ),
                  _NavItem(
                    icon: const MusicIcon(MusicSymbol.search),
                    activeIcon: const MusicIcon(
                      MusicSymbol.search,
                      selected: true,
                    ),
                    label: 'Search',
                    active: _selectedIndex == 1,
                    onTap: () => setState(() => _selectedIndex = 1),
                  ),
                  _NavItem(
                    icon: const MusicIcon(MusicSymbol.library),
                    activeIcon: const MusicIcon(
                      MusicSymbol.library,
                      selected: true,
                    ),
                    label: 'Library',
                    splashFactory: NoSplash.splashFactory,
                    active: _selectedIndex == 2,
                    onTap: () => setState(() => _selectedIndex = 2),
                  ),
                  _NavItem(
                    icon: const Icon(Icons.settings_outlined),
                    activeIcon: const Icon(Icons.settings_rounded),
                    label: 'Settings',
                    active: _selectedIndex == 3,
                    onTap: () => setState(() => _selectedIndex = 3),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Let Scaffold position both the results and the player using one inset.
/// Follow frame-by-frame IME updates directly. Smooth only large jumps on
/// keyboards that report the final height without intermediate frames.
class _SearchKeyboardMotion extends StatefulWidget {
  const _SearchKeyboardMotion({required this.enabled, required this.child});
  final bool enabled;
  final Widget child;

  @override
  State<_SearchKeyboardMotion> createState() => _SearchKeyboardMotionState();
}

class _SearchKeyboardMotionState extends State<_SearchKeyboardMotion>
    with SingleTickerProviderStateMixin {
  late final _height = AnimationController.unbounded(vsync: this);
  double? _lastInset;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncHeight();
  }

  @override
  void didUpdateWidget(_SearchKeyboardMotion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.enabled != oldWidget.enabled) _syncHeight();
  }

  void _syncHeight() {
    final target = MediaQuery.viewInsetsOf(context).bottom;
    final previous = _lastInset;
    _lastInset = target;
    if (!widget.enabled ||
        previous == null ||
        MediaQuery.disableAnimationsOf(context)) {
      _height.value = target;
    } else if (target != previous) {
      if ((target - previous).abs() < 80 || (target > 0 && previous > 0)) {
        _height.value = target;
      } else {
        _height.animateTo(
          target,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
      }
    }
  }

  @override
  void dispose() {
    _height.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return AnimatedBuilder(
      animation: _height,
      child: widget.child,
      builder: (_, child) => MediaQuery(
        data: media.copyWith(
          viewInsets: media.viewInsets.copyWith(bottom: _height.value),
        ),
        child: child!,
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    this.splashFactory,
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final Widget icon;
  final InteractiveInkFeatureFactory? splashFactory;
  final Widget activeIcon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Expanded(
      child: InkWell(
        splashFactory: splashFactory,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 24,
                height: 2,
                margin: const EdgeInsets.only(bottom: 6),
                decoration: BoxDecoration(
                  color: active ? p.brandAccent : Colors.transparent,
                  borderRadius: BorderRadius.circular(1),
                ),
              ),
              IconTheme.merge(
                data: IconThemeData(
                  size: 21,
                  color: active ? p.textPrimary : p.iconIdle,
                ),
                child: active ? activeIcon : icon,
              ),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                softWrap: false,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                  color: active ? p.textPrimary : p.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
