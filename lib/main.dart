import 'dart:async';
import 'dart:ui';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_nav_bar/google_nav_bar.dart';
import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'core/analytics/error_reporting_service.dart';
import 'core/audio/audio_route_service.dart';
import 'core/audio/music_audio_handler.dart';
import 'core/audio/music_player_controller.dart';
import 'core/audio/webview_stream_resolver.dart';
import 'core/audio/tracked_just_audio_platform.dart';
import 'core/auth/google_auth_service.dart';
import 'core/auth/youtube_cookie_service.dart';
import 'core/offline/download_notification_service.dart';
import 'core/offline/offline_download_service.dart';
import 'core/playlist/playlist_service.dart';
import 'core/sync/cloud_sync_service.dart';
import 'core/theme/app_font.dart';
import 'core/update/fcm_update_service.dart';
import 'features/auth/presentation/login_screen.dart';
import 'features/auth/presentation/onboarding_screen.dart';
import 'features/home/presentation/home_screen.dart';
import 'features/library/presentation/library_screen.dart';
import 'features/player/presentation/mini_player.dart';
import 'features/search/presentation/search_screen.dart';
import 'features/settings/presentation/settings_screen.dart';
import 'features/settings/presentation/youtube_signin_screen.dart';
import 'features/splash/presentation/splash_screen.dart';

/// Custom scroll behavior that completely removes scrollbar thumbs while enabling smooth dragging across all devices.
class HiddenScrollBehavior extends MaterialScrollBehavior {
  /// Creates hidden scrollbar behavior.
  const HiddenScrollBehavior();

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    return child;
  }

  @override
  Set<PointerDeviceKind> get dragDevices => <PointerDeviceKind>{
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.stylus,
  };
}

/// Global navigation key enabling background notification tap deep linking.
final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();

/// Entry point for Google Music Flutter application.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await TrackedJustAudioPlatform.install();

  final session = await AudioSession.instance;
  try {
    await session.setActive(false);
  } catch (_) {}
  await session.configure(const AudioSessionConfiguration.music());
  await AudioRouteService.instance.initialize();

  DownloadNotificationService.initialize(rootNavigatorKey);

  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );

  final offlineService = OfflineDownloadService();
  final playlistService = PlaylistService();

  late final GoogleMusicAudioHandler audioHandler;
  late final bool onboardingDone;

  await Future.wait<void>(<Future<void>>[
    AudioService.init(
      builder: () => GoogleMusicAudioHandler(),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.mkx.google_music.playback',
        androidNotificationChannelName: 'Google Music Playback',
        androidNotificationOngoing: false,
        androidStopForegroundOnPause: false,
        androidNotificationClickStartsActivity: true,
        androidResumeOnClick: true,
        androidNotificationIcon: 'mipmap/ic_launcher',
        notificationColor: Color(0xFFFF4E4E),
      ),
    ).then((GoogleMusicAudioHandler handler) => audioHandler = handler),
    () async {
      try {
        await Firebase.initializeApp();
        FirebaseMessaging.onBackgroundMessage(
          firebaseMessagingBackgroundHandler,
        );
        unawaited(FcmUpdateService.initialize(rootNavigatorKey));
      } catch (e) {
        debugPrint('[main] Firebase initialization error: $e');
      }
      await GoogleAuthService.instance.init();
    }(),
    YouTubeCookieService.instance.init(),
    OnboardingPrefs.isCompleted().then((bool done) => onboardingDone = done),
    offlineService.initialize(),
  ]);

  ErrorReportingService.instance.installGlobalHandlers();

  await playlistService.initialize(
    accountKey: GoogleAuthService.instance.activeStorageKey,
  );

  final playerController = MusicPlayerController(
    audioHandler: audioHandler,
    offlineService: offlineService,
    playlistService: playlistService,
  );
  await playerController.initialize();
  CloudSyncService.instance.attachController(playerController);
  if (GoogleAuthService.instance.firebaseUid != null) {
    unawaited(CloudSyncService.instance.syncNow(playerController));
  }

  runApp(
    GoogleMusicApp(
      controller: playerController,
      initialOnboardingDone: onboardingDone,
    ),
  );
}

/// Root widget hosting theme and navigation scaffold.
class GoogleMusicApp extends StatelessWidget {
  /// The initialized music controller.
  final MusicPlayerController controller;

  /// Whether the initial onboarding walkthrough was already completed.
  final bool initialOnboardingDone;

  /// Creates Google Music app instance.
  const GoogleMusicApp({
    super.key,
    required this.controller,
    required this.initialOnboardingDone,
  });

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<MusicPlayerController>.value(value: controller),
        ChangeNotifierProvider<GoogleAuthService>.value(
          value: GoogleAuthService.instance,
        ),
        ChangeNotifierProvider<CloudSyncService>.value(
          value: CloudSyncService.instance,
        ),
      ],
      child:
          Selector<
            MusicPlayerController,
            ({ThemeMode mode, Color accent, AppFontFamily font})
          >(
            selector: (_, music) => (
              mode: music.themeMode,
              accent: music.dynamicAccentColor,
              font: music.appFont,
            ),
            builder: (context, themeProps, child) {
              final font = themeProps.font.resolveFontFamily();

              /// Dynamically seed dark color scheme with muted tonal surfaces & containers.
              final ColorScheme baseDarkScheme = ColorScheme.fromSeed(
                seedColor: themeProps.accent,
                brightness: Brightness.dark,
              );

              final Color dynamicDarkSurface = Color.alphaBlend(
                themeProps.accent.withValues(alpha: 0.04),
                const Color(0xFF0F0E11),
              );

              final Color dynamicDarkCardLow = Color.alphaBlend(
                themeProps.accent.withValues(alpha: 0.05),
                baseDarkScheme.surfaceContainerLow,
              );

              final Color dynamicDarkCardMid = Color.alphaBlend(
                themeProps.accent.withValues(alpha: 0.07),
                baseDarkScheme.surfaceContainer,
              );

              final Color dynamicDarkCardHigh = Color.alphaBlend(
                themeProps.accent.withValues(alpha: 0.09),
                baseDarkScheme.surfaceContainerHigh,
              );

              final Color dynamicDarkCard = Color.alphaBlend(
                themeProps.accent.withValues(alpha: 0.06),
                baseDarkScheme.surfaceContainerLow,
              );

              final Color darkTonalBg = Color.alphaBlend(
                themeProps.accent.withValues(alpha: 0.46),
                const Color(0xFF1B1619),
              );

              final Color darkTonalFg = Colors.white.withValues(alpha: 0.94);

              final Color mutedDarkPrimary = Color.alphaBlend(
                themeProps.accent.withValues(alpha: 0.72),
                const Color(0xFFE6E1E5),
              );

              final ColorScheme unifiedDarkScheme = baseDarkScheme.copyWith(
                primary: mutedDarkPrimary,
                onPrimary: const Color(0xFF141216),
                primaryContainer: darkTonalBg,
                onPrimaryContainer: darkTonalFg,
                secondaryContainer: darkTonalBg,
                onSecondaryContainer: darkTonalFg,
                surface: dynamicDarkSurface,
                surfaceContainerLow: dynamicDarkCardLow,
                surfaceContainer: dynamicDarkCardMid,
                surfaceContainerHigh: dynamicDarkCardHigh,
                surfaceContainerHighest: dynamicDarkCard,
              );

              final ThemeData darkTheme = ThemeData(
                useMaterial3: true,
                brightness: Brightness.dark,
                scaffoldBackgroundColor: dynamicDarkSurface,
                colorScheme: unifiedDarkScheme,
                fontFamily: font,
                switchTheme: SwitchThemeData(
                  thumbColor: WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.selected)) {
                      return darkTonalFg;
                    }
                    return null;
                  }),
                  trackColor: WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.selected)) {
                      return darkTonalBg;
                    }
                    return null;
                  }),
                ),
                snackBarTheme: SnackBarThemeData(
                  backgroundColor: dynamicDarkCard,
                  contentTextStyle: TextStyle(
                    color: darkTonalFg,
                    fontFamily: font,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  behavior: SnackBarBehavior.floating,
                  elevation: 8,
                ),
              );

              /// Google Light Mode Color Grading: Soft Google Snow surface with muted tonal accents.
              final ColorScheme baseLightScheme = ColorScheme.fromSeed(
                seedColor: themeProps.accent,
                brightness: Brightness.light,
              );

              final Color dynamicLightSurface = Color.alphaBlend(
                themeProps.accent.withValues(alpha: 0.04),
                const Color(0xFFF9F9FC),
              );

              final Color dynamicLightCardLow = Color.alphaBlend(
                themeProps.accent.withValues(alpha: 0.03),
                const Color(0xFFF4F5F9),
              );

              final Color dynamicLightCardMid = Color.alphaBlend(
                themeProps.accent.withValues(alpha: 0.04),
                const Color(0xFFEBECEF),
              );

              final Color dynamicLightCardHigh = Color.alphaBlend(
                themeProps.accent.withValues(alpha: 0.05),
                const Color(0xFFE3E5EB),
              );

              final Color dynamicLightCard = Color.alphaBlend(
                themeProps.accent.withValues(alpha: 0.06),
                const Color(0xFFECEEF4),
              );

              final Color lightTonalBg = Color.alphaBlend(
                themeProps.accent.withValues(alpha: 0.20),
                baseLightScheme.surfaceContainerHighest,
              );

              const Color lightTonalFg = Color(0xFF191C1E);

              final Color mutedLightPrimary = Color.alphaBlend(
                themeProps.accent.withValues(alpha: 0.80),
                const Color(0xFF191C1E),
              );

              final ColorScheme unifiedLightScheme = baseLightScheme.copyWith(
                primary: mutedLightPrimary,
                primaryContainer: lightTonalBg,
                onPrimaryContainer: lightTonalFg,
                secondaryContainer: lightTonalBg,
                onSecondaryContainer: lightTonalFg,
                surface: dynamicLightSurface,
                surfaceContainerLowest: const Color(0xFFFFFFFF),
                surfaceContainerLow: dynamicLightCardLow,
                surfaceContainer: dynamicLightCardMid,
                surfaceContainerHigh: dynamicLightCardHigh,
                surfaceContainerHighest: dynamicLightCard,
                onSurface: lightTonalFg,
                onSurfaceVariant: const Color(0xFF44474E),
              );

              final ThemeData lightTheme = ThemeData(
                useMaterial3: true,
                brightness: Brightness.light,
                scaffoldBackgroundColor: dynamicLightSurface,
                colorScheme: unifiedLightScheme,
                fontFamily: font,
                switchTheme: SwitchThemeData(
                  thumbColor: WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.selected)) {
                      return lightTonalFg;
                    }
                    return null;
                  }),
                  trackColor: WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.selected)) {
                      return lightTonalBg;
                    }
                    return null;
                  }),
                ),
                snackBarTheme: SnackBarThemeData(
                  backgroundColor: dynamicLightCard,
                  contentTextStyle: TextStyle(
                    color: lightTonalFg,
                    fontFamily: font,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  behavior: SnackBarBehavior.floating,
                  elevation: 8,
                ),
              );

              final isDark =
                  themeProps.mode == ThemeMode.dark ||
                  (themeProps.mode == ThemeMode.system &&
                      MediaQuery.platformBrightnessOf(context) ==
                          Brightness.dark);

              final M3EColorScheme m3eColorScheme =
                  M3EColorScheme.fromSeed(
                    themeProps.accent,
                    brightness: isDark ? Brightness.dark : Brightness.light,
                  ).copyWith(
                    primary: isDark ? mutedDarkPrimary : mutedLightPrimary,
                    primaryContainer: isDark ? darkTonalBg : lightTonalBg,
                    onPrimaryContainer: isDark ? darkTonalFg : lightTonalFg,
                    secondaryContainer: isDark ? darkTonalBg : lightTonalBg,
                    onSecondaryContainer: isDark ? darkTonalFg : lightTonalFg,
                    surface: isDark ? dynamicDarkSurface : dynamicLightSurface,
                    surfaceContainerLow: isDark
                        ? dynamicDarkCardLow
                        : dynamicLightCardLow,
                    surfaceContainer: isDark
                        ? dynamicDarkCardMid
                        : dynamicLightCardMid,
                    surfaceContainerHigh: isDark
                        ? dynamicDarkCardHigh
                        : dynamicLightCardHigh,
                    surfaceContainerHighest: isDark
                        ? dynamicDarkCard
                        : dynamicLightCard,
                  );

              final m3eThemeData = M3EThemeData(colorScheme: m3eColorScheme)
                  .copyWith(fontFamily: font);

              return MaterialApp(
                navigatorKey: rootNavigatorKey,
                title: 'Google Music',
                debugShowCheckedModeBanner: false,
                scrollBehavior: const HiddenScrollBehavior(),
                themeMode: themeProps.mode,
                theme: lightTheme,
                darkTheme: darkTheme,
                themeAnimationDuration: const Duration(milliseconds: 650),
                themeAnimationCurve: Curves.easeInOutCubic,
                builder: (context, appChild) {
                  return ScrollConfiguration(
                    behavior: const HiddenScrollBehavior(),
                    child: M3ETheme(
                      data: m3eThemeData,
                      child: Stack(
                        children: <Widget>[
                          appChild ?? const SizedBox.shrink(),
                          if (!kIsWeb &&
                              defaultTargetPlatform == TargetPlatform.android)
                            WebViewStreamResolver.instance.hostWidget(),
                        ],
                      ),
                    ),
                  );
                },
                home: GoogleMusicSplashScreen(
                  nextScreen: AppEntryGate(
                    initialOnboardingDone: initialOnboardingDone,
                  ),
                ),
              );
            },
          ),
    );
  }
}

/// Reactive root gate routing between onboarding, mandatory login, and the main shell.
class AppEntryGate extends StatefulWidget {
  /// Whether onboarding was completed prior to app launch.
  final bool initialOnboardingDone;

  /// Creates an [AppEntryGate].
  const AppEntryGate({super.key, required this.initialOnboardingDone});

  @override
  State<AppEntryGate> createState() => _AppEntryGateState();
}

class _AppEntryGateState extends State<AppEntryGate> {
  late bool _onboardingDone = widget.initialOnboardingDone;

  @override
  Widget build(BuildContext context) {
    final GoogleAuthService auth = context.watch<GoogleAuthService>();
    if (!_onboardingDone && !auth.isSignedIn) {
      return OnboardingScreen(
        onCompleted: () => setState(() => _onboardingDone = true),
      );
    }
    if (!auth.isSignedIn) {
      return const LoginScreen();
    }
    return const MainNavigationShell();
  }
}

/// Root shell hosting the bottom navigation bar and mini player overlay.
class MainNavigationShell extends StatefulWidget {
  /// Creates navigation shell.
  const MainNavigationShell({super.key});

  @override
  State<MainNavigationShell> createState() => _MainNavigationShellState();
}

class _MainNavigationShellState extends State<MainNavigationShell> {
  int _selectedTab = 0;
  final ScrollController _homeScrollController = ScrollController();
  late final List<Widget> _screens;
  MusicPlayerController? _playerController;
  bool _ytPromptOpen = false;
  String? _lastYtPromptKey;

  @override
  void initState() {
    super.initState();
    _screens = <Widget>[
      HomeScreen(
        scrollController: _homeScrollController,
        onSearchTapped: () => _onTabSelected(1),
      ),
      const SearchScreen(),
      LibraryScreen(onSearchTapped: () => _onTabSelected(1)),
      const SettingsScreen(),
    ];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctrl = context.read<MusicPlayerController>();
      _playerController = ctrl;
      ctrl.addListener(_handlePlayerStateForYouTubePrompt);
    });
  }

  void _handlePlayerStateForYouTubePrompt() {
    if (kIsWeb || _ytPromptOpen || !mounted) return;
    final ctrl = _playerController;
    if (ctrl == null || !ctrl.needsYouTubeSignIn) return;
    final key = '${ctrl.currentSong?.id ?? ''}_${ctrl.errorMessage ?? ''}';
    if (_lastYtPromptKey == key) return;
    _lastYtPromptKey = key;
    _ytPromptOpen = true;

    final dialogCtx = rootNavigatorKey.currentContext ?? context;
    showDialog<void>(
      context: dialogCtx,
      builder: (BuildContext ctx) {
        return AlertDialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 24,
          ),
          icon: const Icon(Icons.lock_person_rounded),
          title: const Text('YouTube Verification Required'),
          content: const Text(
            'YouTube asked to confirm you\'re not a bot on this network. '
            'Sign in once to continue playback.',
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Later'),
            ),
            FilledButton(
              onPressed: () async {
                Navigator.of(ctx).pop();
                final connected = await YouTubeSignInScreen.ensureConnected(
                  dialogCtx,
                  emailHint: GoogleAuthService.instance.currentUser?.email,
                );
                if (connected) {
                  await ctrl.retryCurrentSongAfterYouTubeSignIn();
                }
              },
              child: const Text('Sign In'),
            ),
          ],
        );
      },
    ).whenComplete(() {
      _ytPromptOpen = false;
    });
  }

  @override
  void dispose() {
    _playerController?.removeListener(_handlePlayerStateForYouTubePrompt);
    _homeScrollController.dispose();
    super.dispose();
  }

  void _onTabSelected(int index) {
    M3EHaptics.trigger(M3EHapticFeedback.light);
    if (index == 0 && _selectedTab == 0) {
      /// User tapped Home tab while already on Home: scroll smoothly to top.
      if (_homeScrollController.hasClients &&
          _homeScrollController.offset > 0) {
        _homeScrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 500),
          curve: Curves.easeOutCubic,
        );
      }
      return;
    }
    setState(() {
      _selectedTab = index;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = M3ETheme.of(context);
    final colorScheme = Theme.of(context).colorScheme;
    final accent = context.select<MusicPlayerController, Color>(
      (c) => c.dynamicAccentColor,
    );
    final hasActiveSong = context.select<MusicPlayerController, bool>(
      (c) => c.currentSong != null,
    );

    final screenWidth = MediaQuery.sizeOf(context).width;
    final isDesktop = screenWidth > 750;

    return Scaffold(
      backgroundColor: theme.colorScheme.surface,
      extendBody: true,
      body: IndexedStack(index: _selectedTab, children: _screens),
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (hasActiveSong)
            Padding(
              padding: EdgeInsets.fromLTRB(
                isDesktop ? 24 : 5,
                0,
                isDesktop ? 24 : 5,
                2,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 800),
                  child: const MiniPlayerPill(),
                ),
              ),
            ),
          Container(
            decoration: BoxDecoration(color: colorScheme.surfaceContainer),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: isDesktop ? 36 : 16,
                  vertical: 8,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 800),
                    child: GNav(
                      selectedIndex: _selectedTab,
                      onTabChange: _onTabSelected,
                      gap: 8,
                      activeColor: accent,
                      iconSize: 22,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      duration: const Duration(milliseconds: 350),
                      tabBackgroundColor: accent.withValues(alpha: 0.16),
                      color: colorScheme.onSurfaceVariant,
                      tabBorderRadius: 24,
                      textStyle: TextStyle(
                        color: accent,
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                      tabs: const <GButton>[
                        GButton(icon: Icons.home_rounded, text: 'Home'),
                        GButton(icon: Icons.search_rounded, text: 'Search'),
                        GButton(
                          icon: Icons.library_music_rounded,
                          text: 'Library',
                        ),
                        GButton(icon: Icons.settings_rounded, text: 'Settings'),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
