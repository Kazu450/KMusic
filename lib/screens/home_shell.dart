import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/audio_track.dart';
import '../state/music_controller.dart';
import '../theme/app_tokens.dart';
import '../widgets/animated_artwork_canvas.dart';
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
    if (state == AppLifecycleState.resumed) {
      final controller = context.read<MusicController>();
      controller.onAppResumed();
      controller.pruneMissingTracks();
      controller.prewarmCurrentCanvasIfClosed();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      AnimatedCanvasCache.clearAll();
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
      child: child,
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
            return MiniPlayer(
              track: currentTrack,
              isPlaying: state.isPlaying,
              isLoading: state.isLoading,
              albumTint: state.albumTint,
              positionListenable: controller.positionNotifier,
              durationListenable: controller.durationNotifier,
              isFavorite: state.isFavorite,
              onToggleFavorite: () =>
                  controller.toggleFavorite(currentTrack.id),
              onTap: () {
                if (controller.animatedCanvasEnabled) {
                  AnimatedCanvasCache.prewarmLocal(
                    controller.currentPreferredCanvasPath,
                  );
                }
                Navigator.push(context, NowPlayingScreen.route());
              },
              onPlayPause: controller.togglePlayPause,
              onNext: controller.skipNext,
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
                        icon: Icon(Icons.home_outlined),
                        selectedIcon: Icon(Icons.home_rounded),
                        label: Text('Home'),
                      ),
                      NavigationRailDestination(
                        icon: Icon(Icons.search_rounded),
                        selectedIcon: Icon(Icons.search_rounded),
                        label: Text('Search'),
                      ),
                      NavigationRailDestination(
                        icon: Icon(Icons.library_music_outlined),
                        selectedIcon: Icon(Icons.library_music_rounded),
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
            child: SizedBox(
              height: 60,
              child: Row(
                children: [
                  _NavItem(
                    icon: Icons.home_outlined,
                    activeIcon: Icons.home_rounded,
                    label: 'Home',
                    active: _selectedIndex == 0,
                    onTap: () => setState(() => _selectedIndex = 0),
                  ),
                  _NavItem(
                    icon: Icons.search_rounded,
                    activeIcon: Icons.search_rounded,
                    label: 'Search',
                    active: _selectedIndex == 1,
                    onTap: () => setState(() => _selectedIndex = 1),
                  ),
                  _NavItem(
                    icon: Icons.library_music_outlined,
                    activeIcon: Icons.library_music_rounded,
                    label: 'Library',
                    active: _selectedIndex == 2,
                    onTap: () => setState(() => _selectedIndex = 2),
                  ),
                  _NavItem(
                    icon: Icons.settings_outlined,
                    activeIcon: Icons.settings_rounded,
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

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final IconData activeIcon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Column(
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
            Icon(
              active ? activeIcon : icon,
              size: 21,
              color: active ? p.textPrimary : p.iconIdle,
            ),
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                color: active ? p.textPrimary : p.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
