import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:just_audio/just_audio.dart' as ja;
import 'package:palette_generator/palette_generator.dart';
import 'package:path_provider/path_provider.dart';

import '../../models/playback_state.dart';
import '../../models/playlist_model.dart';
import '../../models/song_model.dart';
import '../analytics/user_behavior_tracker.dart';
import '../auth/google_auth_service.dart';
import '../network/innertube_client.dart';
import '../network/lyrics_service.dart';
import '../offline/download_notification_service.dart';
import '../offline/offline_download_service.dart';
import '../playlist/playlist_service.dart';
import '../theme/app_font.dart';
import '../update/app_update_service.dart';
import 'audio_equalizer_preset.dart';
import 'audio_quality.dart';
import 'audio_route_service.dart';
import 'local_audio_proxy.dart';
import 'music_audio_handler.dart';
import 'po_token_service.dart';
import 'stream_extractor.dart';
import 'web_yt_player.dart';

/// Central controller managing playback state, queue orchestration, and dynamic art theming.
class MusicPlayerController extends ChangeNotifier {
  static const String _playerUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Safari/537.36';

  final ja.AndroidEqualizer _equalizerA = ja.AndroidEqualizer();
  final ja.AndroidLoudnessEnhancer _loudnessA = ja.AndroidLoudnessEnhancer();
  final ja.AndroidEqualizer _equalizerB = ja.AndroidEqualizer();
  final ja.AndroidLoudnessEnhancer _loudnessB = ja.AndroidLoudnessEnhancer();

  static ja.AudioPlayer _createAudioPlayer({
    required ja.AndroidLoudnessEnhancer loudness,
    required ja.AndroidEqualizer equalizer,
  }) {
    final bool useAndroidEffects = !kIsWeb && Platform.isAndroid;
    return ja.AudioPlayer(
      userAgent: _playerUserAgent,
      useProxyForRequestHeaders: false,
      audioPipeline: useAndroidEffects
          ? ja.AudioPipeline(
              androidAudioEffects: <ja.AndroidAudioEffect>[loudness, equalizer],
            )
          : null,
    );
  }

  /// Primary audio streaming engine A.
  late final ja.AudioPlayer _playerA = _createAudioPlayer(
    loudness: _loudnessA,
    equalizer: _equalizerA,
  );

  /// Secondary audio streaming engine B used for seamless equal-power crossfades.
  late final ja.AudioPlayer _playerB = _createAudioPlayer(
    loudness: _loudnessB,
    equalizer: _equalizerB,
  );

  /// Currently foregrounded audio player.
  late ja.AudioPlayer _activePlayer = _playerA;

  /// Active foreground player accessor.
  ja.AudioPlayer get _player => _activePlayer;

  /// Standby player used to preload and fade in the upcoming track.
  ja.AudioPlayer get _standbyPlayer =>
      identical(_activePlayer, _playerA) ? _playerB : _playerA;

  /// Extractor service for YouTube streams.
  final AudioStreamExtractor _extractor = AudioStreamExtractor();

  /// Loopback chunked proxy for AVPlayer on Apple platforms.
  final LocalAudioProxy _audioProxy = LocalAudioProxy();

  /// InnerTube client for search and recommendations.
  final InnerTubeClient innerTubeClient = InnerTubeClient();

  /// Service for fetching synchronized and plain lyrics.
  final LyricsService lyricsService = LyricsService();

  /// User dwell and engagement behavior analytics tracker.
  final UserBehaviorTracker behaviorTracker = UserBehaviorTracker();

  /// Background audio handler.
  final GoogleMusicAudioHandler? audioHandler;

  /// Active stream subscriptions across both player instances.
  final List<StreamSubscription<dynamic>> _playerSubscriptions =
      <StreamSubscription<dynamic>>[];

  /// Subscription to becoming noisy audio events (e.g. headphone unplug).
  StreamSubscription<void>? _noisySubscription;

  /// Subscription to audio interruption events (e.g. phone call).
  StreamSubscription<AudioInterruptionEvent>? _interruptionSubscription;

  /// Last observed audio route type to detect earphone/Bluetooth disconnects.
  AudioRouteType? _lastRouteType;

  /// Monotonic session counter to prevent race conditions during rapid track switching.
  int _sessionToken = 0;

  bool _isHandlingTrackCompletion = false;
  bool _pausedByInterruption = false;
  String? _retriedSongId;

  /// Currently loaded song track.
  SongModel? _currentSong;

  /// Last saved song track restored from previous session.
  SongModel? _lastSavedSong;

  /// Last saved playback position in milliseconds.
  Duration? _lastSavedPosition;

  /// Active track queue.
  List<SongModel> _queue = <SongModel>[];

  /// Index of currently playing track in queue.
  int _currentIndex = -1;

  /// Operational playback status.
  PlayerStatus _status = PlayerStatus.idle;

  /// Loop mode setting.
  LoopMode _loopMode = LoopMode.off;

  /// Whether shuffle playback is enabled.
  bool _isShuffle = false;

  /// Dynamic primary seed color extracted from current album art.
  Color _dynamicAccentColor = const Color(0xFFFF4E4E);

  /// Dynamic background gradient colors.
  List<Color> _dynamicGradient = const <Color>[
    Color(0xFF1E2028),
    Color(0xFF0F0F13),
  ];

  /// Extracted artwork palette colors for fluid liquid mesh canvas.
  List<Color> _dynamicPaletteColors = const <Color>[];

  /// Active application theme mode.
  ThemeMode _themeMode = ThemeMode.system;

  /// Liked songs list.
  final List<SongModel> _likedSongs = <SongModel>[];

  /// Playback history.
  final List<SongModel> _history = <SongModel>[];

  /// Storage file handle for persisting liked songs.
  File? _likedSongsFile;

  /// Storage file handle for persisting listening history.
  File? _historyFile;

  /// Recent search history tracks.
  final List<SongModel> _recentSearches = <SongModel>[];

  /// Storage file handle for persisting recent search history.
  File? _recentSearchesFile;

  /// Storage file handle for persisting behavioral analytics.
  File? _behaviorFile;

  /// Storage file handle for persisting general app settings.
  File? _settingsFile;

  /// Debounce timer for saving behavioral analytics to reduce unnecessary disk writes.
  Timer? _behaviorDebounceTimer;

  /// Flag indicating whether persistent user data has completed loading.
  bool _isUserDataLoaded = false;

  /// Whether persistent user data has completed loading from disk.
  bool get isUserDataLoaded => _isUserDataLoaded;

  /// Current playback position.
  Duration _position = Duration.zero;

  /// Total duration of currently active track.
  Duration _duration = Duration.zero;

  /// Buffered duration.
  Duration _bufferedPosition = Duration.zero;

  /// Fine-grained playback position notifier for UI seekbars without rebuilding entire widget trees.
  final ValueNotifier<Duration> positionNotifier = ValueNotifier<Duration>(
    Duration.zero,
  );

  /// Fine-grained buffered duration notifier for UI progress indicators without rebuilding entire widget trees.
  final ValueNotifier<Duration> bufferedPositionNotifier =
      ValueNotifier<Duration>(Duration.zero);

  /// Active sleep timer target timestamp.
  DateTime? _sleepTimerTarget;

  /// Whether sleep timer is configured to stop playback at end of current track.
  bool _sleepTimerEndOfTrack = false;

  /// Underlying sleep timer instance.
  Timer? _sleepTimer;

  /// One-second interval ticker for updating sleep timer remaining duration.
  Timer? _sleepTicker;

  /// Fine-grained notifier broadcasting remaining sleep timer duration.
  final ValueNotifier<Duration?> sleepTimerRemainingNotifier =
      ValueNotifier<Duration?>(null);

  /// Target timestamp when active sleep timer will trigger.
  DateTime? get sleepTimerTarget => _sleepTimerTarget;

  /// Whether sleep timer is currently active.
  bool get isSleepTimerActive =>
      _sleepTimerTarget != null || _sleepTimerEndOfTrack;

  /// Whether active sleep timer pauses at end of current track.
  bool get isSleepTimerEndOfTrack => _sleepTimerEndOfTrack;

  /// Error message when playback fails.
  String? _errorMessage;

  /// Whether an autoplay recommendation fetch is currently in flight.
  bool _isFetchingAutoplay = false;

  /// Whether current playback queue is bound strictly to a playlist without autoplay expansion.
  bool _isPlaylistQueue = false;

  /// Whether autoplay continuous recommendation is enabled.
  bool _isAutoplayEnabled = true;

  /// Whether developer beta mode is unlocked via 5-tap gesture.
  bool _isDeveloperModeEnabled = false;

  /// Whether beta channel updates are enabled.
  bool _isBetaChannelEnabled = false;

  /// Active streaming audio quality preference.
  AudioQuality _audioQuality = AudioQuality.high;

  /// Active application typography family preference.
  AppFontFamily _appFont = AppFontFamily.plusJakartaSans;

  /// Whether in-app equalizer & loudness boost are active.
  bool _isEqualizerEnabled = false;

  /// Active equalizer preset.
  EqualizerPreset _eqPreset = EqualizerPreset.flat;

  /// Current 5-band decibel gains.
  List<double> _eqBandGains = List<double>.filled(5, 0.0);

  /// Center frequencies in Hz for each equalizer band.
  List<double> _eqBandFrequenciesHz = const <double>[60, 230, 910, 3600, 14000];

  /// Minimum supported EQ band gain in decibels.
  double _eqMinDb = -15.0;

  /// Maximum supported EQ band gain in decibels.
  double _eqMaxDb = 15.0;

  /// Extra loudness boost in decibels (0.0 = Off, up to 10.0 dB).
  double _loudnessBoostDb = 0.0;

  /// Crossfade duration in seconds (0 = Off, up to 12s; defaults to 3s).
  int _crossfadeSeconds = 3;

  /// Next song currently preloaded on the standby player for crossfade.
  SongModel? _preloadedNextSong;

  /// Whether a standby preload is currently in flight.
  bool _isPreloadingNext = false;

  /// Whether an active crossfade volume curve transition is running.
  bool _isCrossfading = false;

  /// Outgoing player currently fading out during an active crossfade.
  ja.AudioPlayer? _fadingOutPlayer;

  /// Periodic ticker driving equal-power volume interpolation.
  Timer? _crossfadeTimer;

  /// Monotonic guard for standby preload cancellation.
  int _preloadToken = 0;

  /// Backing instance for offline download service.
  OfflineDownloadService? _offlineService;

  /// Service managing offline song downloads and storage.
  OfflineDownloadService get offlineService {
    if (_offlineService == null) {
      final s = OfflineDownloadService();
      _offlineService = s;
      unawaited(s.initialize());
      s.addListener(notifyListeners);
    }
    _initOfflineServiceCallbacks();
    return _offlineService!;
  }

  /// Backing instance for playlist service.
  PlaylistService? _playlistService;

  /// Service managing custom user playlists and persistence.
  PlaylistService get playlistService {
    if (_playlistService == null) {
      final p = PlaylistService();
      _playlistService = p;
      unawaited(p.initialize());
      p.addListener(notifyListeners);
    }
    return _playlistService!;
  }

  /// Creates music player controller and wires audio handler events.
  MusicPlayerController({
    this.audioHandler,
    OfflineDownloadService? offlineService,
    PlaylistService? playlistService,
  }) {
    _offlineService = offlineService;
    _playlistService = playlistService;
    _initHandlerCallbacks();
    _initPlayerListeners();
    _initAudioSessionListeners();
    _initOfflineServiceCallbacks();
    this.offlineService.addListener(notifyListeners);
    this.playlistService.addListener(notifyListeners);
    if (!kIsWeb &&
        (Platform.isIOS || Platform.isMacOS) &&
        !Platform.environment.containsKey('FLUTTER_TEST')) {
      unawaited(_audioProxy.warmUp());
    }
    PoTokenService.instance.warmUp();
    unawaited(initialize());
  }

  /// Cached initialization future to prevent duplicate disk loading.
  Future<void>? _initFuture;

  /// Initializes controller by loading all persisted user data from disk.
  Future<void> initialize() {
    if (_isUserDataLoaded) return Future<void>.value();
    return _initFuture ??= _initializeInternal();
  }

  /// Internal initialization worker executed once per controller lifecycle.
  Future<void> _initializeInternal() async {
    if (kIsWeb) {
      WebYtPlayer.instance.configure(
        onProgress: (Duration pos, Duration dur) {
          _position = pos;
          positionNotifier.value = pos;
          if (dur > Duration.zero) {
            _duration = dur;
          }
        },
        onState: (bool isPlaying, bool isBuffering) {
          if (isPlaying) {
            _status = PlayerStatus.playing;
          } else if (isBuffering) {
            _status = PlayerStatus.loading;
          } else if (_status == PlayerStatus.playing ||
              _status == PlayerStatus.loading) {
            _status = PlayerStatus.paused;
          }
          notifyListeners();
        },
        onEnded: _onTrackCompleted,
        onError: (int errorCode) {
          _status = PlayerStatus.error;
          _errorMessage = 'Web player error ($errorCode).';
          notifyListeners();
        },
      );
      _isUserDataLoaded = true;
      notifyListeners();
      return;
    }
    try {
      final docDir = await getApplicationDocumentsDirectory();
      _activeAccountKey = GoogleAuthService.instance.activeStorageKey;
      final accountDir = await _ensureAccountDir(docDir, _activeAccountKey);
      await _migrateLegacyAccountFile(
        File('${docDir.path}/liked_songs.json'),
        File('${accountDir.path}/liked_songs.json'),
      );
      await _migrateLegacyAccountFile(
        File('${docDir.path}/playback_history.json'),
        File('${accountDir.path}/playback_history.json'),
      );
      await _migrateLegacyAccountFile(
        File('${docDir.path}/recent_searches.json'),
        File('${accountDir.path}/recent_searches.json'),
      );
      await _migrateLegacyAccountFile(
        File('${docDir.path}/user_behavior.json'),
        File('${accountDir.path}/user_behavior.json'),
      );
      _assignAccountFiles(accountDir);
      _settingsFile = File('${docDir.path}/app_settings.json');

      await Future.wait<void>(<Future<void>>[
        _loadLikedSongs(),
        _loadHistory(),
        _loadRecentSearches(),
        _loadBehavior(),
        _loadSettings(),
      ]);

      unawaited(
        AppUpdateService.syncPreferences(includeBeta: _isBetaChannelEnabled),
      );
      unawaited(_initEqualizerParameters());

      if (_currentSong == null) {
        final songToRestore = _getFallbackRestoreSong();
        if (songToRestore != null) {
          _restoreSongState(songToRestore, isPlaying: _player.playing);
        }
      }

      behaviorTracker.onDataChanged = _queuePersistBehavior;
      _isUserDataLoaded = true;
      notifyListeners();
    } catch (e) {
      debugPrint('[MusicPlayerController] Initialization error: $e');
    }
  }

  /// Retrieves the most recent song to restore from settings, history, or active media item.
  SongModel? _getFallbackRestoreSong() {
    if (_lastSavedSong != null) return _lastSavedSong;
    if (_history.isNotEmpty) return _history.first;
    final item = audioHandler?.mediaItem.value;
    if (item != null && item.id.isNotEmpty) {
      return _likedSongs.cast<SongModel?>().firstWhere(
            (s) => s?.id == item.id,
            orElse: () => null,
          ) ??
          SongModel(
            id: item.id,
            title: item.title,
            artist: item.artist ?? 'Unknown Artist',
            thumbnailUrl: item.artUri?.toString() ?? '',
            duration: item.duration != null
                ? '${item.duration!.inMinutes}:${(item.duration!.inSeconds % 60).toString().padLeft(2, '0')}'
                : '0:00',
          );
    }
    return null;
  }

  /// Restores track metadata, queue, and UI player status from previous session.
  void _restoreSongState(SongModel songToRestore, {bool isPlaying = false}) {
    _currentSong = songToRestore;
    _queue = _history.isNotEmpty
        ? List<SongModel>.from(_history)
        : <SongModel>[songToRestore];
    _currentIndex = _queue.indexWhere((s) => s.id == songToRestore.id);
    if (_currentIndex == -1) _currentIndex = 0;
    _duration = songToRestore.parsedDuration ?? Duration.zero;
    _extractDynamicColors(songToRestore.thumbnailUrl);
    _status = isPlaying ? PlayerStatus.playing : PlayerStatus.paused;
    if (isPlaying) {
      _position = _player.position;
      positionNotifier.value = _player.position;
      if (_player.duration != null && _player.duration! > Duration.zero) {
        _duration = _player.duration!;
      }
    } else if (_lastSavedPosition != null &&
        _lastSavedPosition! > Duration.zero) {
      _position = _lastSavedPosition!;
      positionNotifier.value = _lastSavedPosition!;
    }
    audioHandler?.setTrackMetadata(
      id: songToRestore.id,
      title: songToRestore.title,
      artist: songToRestore.artist,
      artUri: songToRestore.thumbnailUrl,
      duration: _duration > Duration.zero ? _duration : null,
    );
    _syncAudioNotification();
  }

  /// Current song track.
  SongModel? get currentSong => _currentSong;

  /// Active queue of songs.
  List<SongModel> get queue => List<SongModel>.unmodifiable(_queue);

  /// Current index in queue.
  int get currentIndex => _currentIndex;

  /// Player operational status.
  PlayerStatus get status => _status;

  /// Loop mode.
  LoopMode get loopMode => _loopMode;

  /// Whether shuffle is enabled.
  bool get isShuffle => _isShuffle;

  /// Whether an autoplay recommendation fetch is currently in flight.
  bool get isFetchingAutoplay => _isFetchingAutoplay;

  /// Whether current playback queue is strictly bounded to a playlist.
  bool get isPlaylistQueue => _isPlaylistQueue;

  /// Dynamic accent color.
  Color get dynamicAccentColor => _dynamicAccentColor;

  /// Returns a calibrated accent color with guaranteed WCAG contrast against light or dark surfaces.
  Color getLegibleAccentColor(bool isDark) {
    final hsl = HSLColor.fromColor(_dynamicAccentColor);
    if (isDark) {
      final lightness = hsl.lightness < 0.60
          ? 0.65
          : hsl.lightness.clamp(0.60, 0.88);
      final saturation = hsl.saturation < 0.55 ? 0.65 : hsl.saturation;
      return hsl.withLightness(lightness).withSaturation(saturation).toColor();
    } else {
      final lightness = hsl.lightness > 0.40
          ? 0.35
          : hsl.lightness.clamp(0.20, 0.40);
      final saturation = hsl.saturation < 0.65 ? 0.75 : hsl.saturation;
      return hsl.withLightness(lightness).withSaturation(saturation).toColor();
    }
  }

  /// Dynamic gradient colors for immersive player background.
  List<Color> get dynamicGradient => _dynamicGradient;

  /// Extracted palette colors for liquid mesh canvas background.
  List<Color> get dynamicPaletteColors => _dynamicPaletteColors;

  /// Returns light or dark dynamic gradient based on active brightness.
  List<Color> getDynamicGradient(bool isDark) {
    if (isDark) {
      return _dynamicGradient;
    }
    return <Color>[
      Color.alphaBlend(
        _dynamicAccentColor.withValues(alpha: 0.16),
        const Color(0xFFFFFFFF),
      ),
      Color.alphaBlend(
        _dynamicAccentColor.withValues(alpha: 0.05),
        const Color(0xFFF4F5F9),
      ),
    ];
  }

  /// Current theme mode.
  ThemeMode get themeMode => _themeMode;

  /// Sets the application theme mode and persists choice.
  void setThemeMode(ThemeMode mode) {
    if (_themeMode != mode) {
      _themeMode = mode;
      unawaited(_persistSettings());
      notifyListeners();
    }
  }

  /// Toggles between light and dark theme mode based on context brightness and persists choice.
  void toggleThemeMode(BuildContext context) {
    final currentIsDark =
        _themeMode == ThemeMode.dark ||
        (_themeMode == ThemeMode.system &&
            MediaQuery.platformBrightnessOf(context) == Brightness.dark);
    _themeMode = currentIsDark ? ThemeMode.light : ThemeMode.dark;
    unawaited(_persistSettings());
    notifyListeners();
  }

  /// Whether autoplay continuous recommendation is enabled.
  bool get isAutoplayEnabled => _isAutoplayEnabled;

  /// Sets autoplay continuous playback mode and persists choice.
  void setAutoplayEnabled(bool enabled) {
    if (_isAutoplayEnabled != enabled) {
      _isAutoplayEnabled = enabled;
      unawaited(_persistSettings());
      notifyListeners();
    }
  }

  /// Whether developer beta mode is unlocked.
  bool get isDeveloperModeEnabled => _isDeveloperModeEnabled;

  /// Sets developer mode state and persists choice.
  void setDeveloperMode(bool enabled) {
    if (_isDeveloperModeEnabled != enabled) {
      _isDeveloperModeEnabled = enabled;
      if (!enabled) {
        _isBetaChannelEnabled = false;
        unawaited(AppUpdateService.syncPreferences(includeBeta: false));
      }
      unawaited(_persistSettings());
      notifyListeners();
    }
  }

  /// Whether beta channel update check is enabled.
  bool get isBetaChannelEnabled => _isBetaChannelEnabled;

  /// Sets beta channel updates toggle and persists choice.
  void setBetaChannel(bool enabled) {
    if (_isBetaChannelEnabled != enabled) {
      _isBetaChannelEnabled = enabled;
      unawaited(AppUpdateService.syncPreferences(includeBeta: enabled));
      unawaited(_persistSettings());
      notifyListeners();
    }
  }

  /// Active streaming audio quality preference.
  AudioQuality get audioQuality => _audioQuality;

  /// Active application typography family preference.
  AppFontFamily get appFont => _appFont;

  /// Sets active application typography family and persists choice.
  void setAppFont(AppFontFamily font) {
    if (_appFont != font) {
      _appFont = font;
      unawaited(_persistSettings());
      notifyListeners();
    }
  }

  /// Sets active streaming audio quality preference, syncs to extractor, and persists choice.
  void setAudioQuality(AudioQuality quality) {
    if (_audioQuality != quality) {
      _audioQuality = quality;
      _extractor.audioQuality = quality;
      unawaited(_persistSettings());
      notifyListeners();
    }
  }

  /// Whether the in-app equalizer is enabled.
  bool get isEqualizerEnabled => _isEqualizerEnabled;

  /// Active equalizer preset.
  EqualizerPreset get eqPreset => _eqPreset;

  /// Unmodifiable copy of current band gains in decibels.
  List<double> get eqBandGains => List<double>.unmodifiable(_eqBandGains);

  /// Unmodifiable copy of equalizer center frequencies in Hz.
  List<double> get eqBandFrequenciesHz =>
      List<double>.unmodifiable(_eqBandFrequenciesHz);

  /// Minimum decibel gain supported by the equalizer.
  double get eqMinDb => _eqMinDb;

  /// Maximum decibel gain supported by the equalizer.
  double get eqMaxDb => _eqMaxDb;

  /// Active loudness boost gain in decibels (0.0..10.0).
  double get loudnessBoostDb => _loudnessBoostDb;

  /// Toggles the in-app equalizer and syncs both audio pipelines.
  void setEqualizerEnabled(bool enabled) {
    if (_isEqualizerEnabled != enabled) {
      _isEqualizerEnabled = enabled;
      unawaited(_syncEqualizerEffects());
      unawaited(_persistSettings());
      notifyListeners();
    }
  }

  /// Applies a built-in [preset] across all equalizer bands.
  void setEqualizerPreset(EqualizerPreset preset) {
    _eqPreset = preset;
    if (preset != EqualizerPreset.custom) {
      final presetGains = preset.gainsDb;
      _eqBandGains = List<double>.generate(
        _eqBandFrequenciesHz.length,
        (i) => (i < presetGains.length ? presetGains[i] : 0.0).clamp(
          _eqMinDb,
          _eqMaxDb,
        ),
      );
    }
    unawaited(_syncEqualizerEffects());
    unawaited(_persistSettings());
    notifyListeners();
  }

  /// Updates an individual EQ band [index] to [gainDb] and marks preset as custom.
  void setEqualizerBandGain(int index, double gainDb) {
    if (index < 0 || index >= _eqBandGains.length) return;
    final clamped = gainDb.clamp(_eqMinDb, _eqMaxDb);
    final updated = List<double>.from(_eqBandGains);
    updated[index] = clamped;
    _eqBandGains = updated;
    _eqPreset = EqualizerPreset.custom;
    unawaited(_syncEqualizerEffects());
    unawaited(_persistSettings());
    notifyListeners();
  }

  /// Sets loudness boost gain in decibels (0.0..10.0).
  void setLoudnessBoostDb(double gainDb) {
    final clamped = gainDb.clamp(0.0, 10.0);
    if ((_loudnessBoostDb - clamped).abs() >= 0.05) {
      _loudnessBoostDb = clamped;
      unawaited(_syncEqualizerEffects());
      unawaited(_persistSettings());
      notifyListeners();
    }
  }

  /// Resets equalizer bands to Flat (0 dB) and loudness boost to 0 dB.
  void resetEqualizer() {
    _eqPreset = EqualizerPreset.flat;
    _eqBandGains = List<double>.filled(_eqBandFrequenciesHz.length, 0.0);
    _loudnessBoostDb = 0.0;
    unawaited(_syncEqualizerEffects());
    unawaited(_persistSettings());
    notifyListeners();
  }

  /// Reads device equalizer band bounds/frequencies once Android pipelines activate.
  Future<void> _initEqualizerParameters() async {
    if (kIsWeb || !Platform.isAndroid) return;
    await _syncEqualizerEffects();
    for (final eq in <ja.AndroidEqualizer>[_equalizerA, _equalizerB]) {
      unawaited(
        eq.parameters
            .then((params) {
              if (params.bands.isNotEmpty) {
                _eqMinDb = params.minDecibels;
                _eqMaxDb = params.maxDecibels;
                _eqBandFrequenciesHz = params.bands
                    .map((b) => b.centerFrequency)
                    .toList();
                if (_eqBandGains.length != params.bands.length) {
                  _eqBandGains = List<double>.generate(
                    params.bands.length,
                    (i) => i < _eqBandGains.length ? _eqBandGains[i] : 0.0,
                  );
                }
                notifyListeners();
              }
              return _applyGainsToEqualizer(eq, params);
            })
            .catchError((_) {}),
      );
    }
  }

  /// Applies active gains, enabled flags, and loudness boost to both players.
  Future<void> _syncEqualizerEffects() async {
    if (kIsWeb || !Platform.isAndroid) return;
    for (final eq in <ja.AndroidEqualizer>[_equalizerA, _equalizerB]) {
      try {
        await eq.setEnabled(_isEqualizerEnabled);
        final params = await eq.parameters.timeout(
          const Duration(milliseconds: 50),
        );
        await _applyGainsToEqualizer(eq, params);
      } catch (_) {}
    }
    for (final loudness in <ja.AndroidLoudnessEnhancer>[
      _loudnessA,
      _loudnessB,
    ]) {
      try {
        final active = _isEqualizerEnabled && _loudnessBoostDb > 0.05;
        await loudness.setEnabled(active);
        await loudness.setTargetGain(
          _isEqualizerEnabled ? _loudnessBoostDb : 0,
        );
      } catch (_) {}
    }
  }

  /// Writes band gains from [_eqBandGains] onto [params.bands].
  Future<void> _applyGainsToEqualizer(
    ja.AndroidEqualizer eq,
    ja.AndroidEqualizerParameters params,
  ) async {
    for (int i = 0; i < params.bands.length; i++) {
      final gain = i < _eqBandGains.length ? _eqBandGains[i] : 0.0;
      await params.bands[i].setGain(
        gain.clamp(params.minDecibels, params.maxDecibels),
      );
    }
  }

  /// Configured crossfade duration in seconds (0 = Off, 1..12).
  int get crossfadeSeconds => _crossfadeSeconds;

  /// Sets crossfade duration in seconds (clamped 0..12) and persists choice.
  void setCrossfadeSeconds(int seconds) {
    final clamped = seconds.clamp(0, 12);
    if (_crossfadeSeconds != clamped) {
      _crossfadeSeconds = clamped;
      if (clamped == 0) {
        unawaited(_cancelCrossfade(stopFadingOut: true));
      }
      unawaited(_persistSettings());
      notifyListeners();
    }
  }

  /// Clears playback history and persists empty state.
  void clearHistory() {
    _history.clear();
    onHistoryCleared?.call();
    unawaited(_persistHistory());
    notifyListeners();
  }

  /// Checks whether a track is present in the persistent liked songs library.
  bool isSongLiked(String songId) {
    return _likedSongs.any((SongModel s) => s.id == songId);
  }

  /// Clears in-memory stream extractor cache and refreshes state.
  void clearStreamCache() {
    _extractor.clearCache();
    notifyListeners();
  }

  /// Liked songs list.
  List<SongModel> get likedSongs => List<SongModel>.unmodifiable(_likedSongs);

  /// Playback history.
  List<SongModel> get history => List<SongModel>.unmodifiable(_history);

  /// Recent search history tracks.
  List<SongModel> get recentSearches =>
      List<SongModel>.unmodifiable(_recentSearches);

  /// Returns the user's most played songs for Speed Dials.
  List<SongModel> getSpeedDialSongs({
    int limit = 5,
    List<SongModel>? fallbackTracks,
  }) {
    for (final song in _likedSongs) {
      if (!behaviorTracker.hasPlayedSong(song.id)) {
        behaviorTracker.registerPlayedTrack(song, count: 2);
      }
    }
    for (final song in _history) {
      if (!behaviorTracker.hasPlayedSong(song.id)) {
        behaviorTracker.registerPlayedTrack(song);
      }
    }
    return behaviorTracker.getMostPlayedSongs(
      limit: limit,
      fallbackTracks: fallbackTracks,
    );
  }

  /// Current position.
  Duration get position => _position;

  /// Total track duration. Falls back to song metadata duration if player stream duration is not yet resolved.
  Duration get duration {
    if (_duration > Duration.zero) {
      return _duration;
    }
    return _currentSong?.parsedDuration ?? Duration.zero;
  }

  /// Buffered position.
  Duration get bufferedPosition => _bufferedPosition;

  /// Error message if any.
  String? get errorMessage => _errorMessage;

  /// Whether a song is currently playing.
  bool get isPlaying => _status == PlayerStatus.playing;

  /// Connects audio handler events to controller methods.
  void _initHandlerCallbacks() {
    if (audioHandler == null) return;
    audioHandler!.onPlay = resume;
    audioHandler!.onPause = pause;
    audioHandler!.onSkipToNext = playNext;
    audioHandler!.onSkipToPrevious = playPrevious;
    audioHandler!.onSeek = seek;
    audioHandler!.onStop = stop;
  }

  /// Wires offline download service callbacks for separate native download notifications.
  void _initOfflineServiceCallbacks() {
    final s = _offlineService;
    if (s == null) return;
    s.onDownloadProgressUpdated =
        (SongModel song, int percent, bool isComplete) {
          if (isComplete) {
            DownloadNotificationService.showComplete(
              id: song.id,
              title: song.title,
            );
          } else {
            DownloadNotificationService.showProgress(
              id: song.id,
              title: song.title,
              percent: percent,
            );
          }
        };

    s.onDownloadCancelled = (SongModel song) {
      DownloadNotificationService.cancel(id: song.id);
    };

    s.onAllDownloadsFinished = () {
      DownloadNotificationService.cancelAll();
    };
  }

  /// Listens to internal player stream updates across both dual-engine players.
  void _initPlayerListeners() {
    _attachListenersToPlayer(_playerA);
    _attachListenersToPlayer(_playerB);
  }

  /// Attaches reactive state, position, duration, and buffer listeners to [player].
  void _attachListenersToPlayer(ja.AudioPlayer player) {
    _playerSubscriptions.add(
      player.playerStateStream.listen((state) {
        if (!identical(player, _activePlayer)) return;
        if (_currentSong == null && state.playing) {
          final song = _getFallbackRestoreSong();
          if (song != null) {
            _restoreSongState(song, isPlaying: true);
            notifyListeners();
          }
        }

        if (_status == PlayerStatus.loading) {
          if (state.processingState == ja.ProcessingState.ready) {
            _status = state.playing
                ? PlayerStatus.playing
                : PlayerStatus.paused;
            _syncAudioNotification();
            notifyListeners();
          } else if (state.processingState == ja.ProcessingState.idle &&
              _currentSong != null) {
            _status = PlayerStatus.loading;
            _syncAudioNotification();
            notifyListeners();
          }
          return;
        }

        switch (state.processingState) {
          case ja.ProcessingState.idle:
            if (_currentSong != null) {
              _status = PlayerStatus.paused;
            } else {
              _status = PlayerStatus.idle;
            }
            break;
          case ja.ProcessingState.loading:
          case ja.ProcessingState.buffering:
            _status = PlayerStatus.loading;
            break;
          case ja.ProcessingState.ready:
            _status = state.playing
                ? PlayerStatus.playing
                : PlayerStatus.paused;
            break;
          case ja.ProcessingState.completed:
            _onTrackCompleted();
            break;
        }
        _syncAudioNotification();
        notifyListeners();
      }),
    );

    _playerSubscriptions.add(
      player.positionStream.listen((pos) {
        if (!identical(player, _activePlayer)) return;
        _position = pos;
        positionNotifier.value = pos;
        if (_duration == Duration.zero &&
            _currentSong?.parsedDuration != null) {
          _duration = _currentSong!.parsedDuration!;
        }
        if (_currentSong != null) {
          behaviorTracker.recordSongPlaybackProgress(
            _currentSong!,
            pos,
            duration,
          );
        }
        if (pos.inSeconds > 0 && pos.inSeconds % 5 == 0) {
          _syncAudioNotification();
          unawaited(_persistSettings());
        }
        if (_duration > Duration.zero &&
            (_duration - pos).inSeconds <= 35 &&
            pos.inSeconds % 10 == 0) {
          if (!_isPlaylistQueue) {
            unawaited(ensureAutoplayQueue());
          }
          _prefetchUpcomingStreams();
        }

        _evaluateCrossfadeWindow(pos);
      }),
    );

    _playerSubscriptions.add(
      player.durationStream.listen((dur) {
        if (!identical(player, _activePlayer)) return;
        if (dur != null && dur > Duration.zero) {
          _duration = dur;
          if (_currentSong != null) {
            audioHandler?.setTrackMetadata(
              id: _currentSong!.id,
              title: _currentSong!.title,
              artist: _currentSong!.artist,
              artUri: _currentSong!.thumbnailUrl,
              duration: dur,
            );
          }
          _syncAudioNotification();
          notifyListeners();
        }
      }),
    );

    _playerSubscriptions.add(
      player.bufferedPositionStream.listen((buf) {
        if (!identical(player, _activePlayer)) return;
        _bufferedPosition = buf;
        bufferedPositionNotifier.value = buf;
      }),
    );

    _playerSubscriptions.add(
      player.playingStream.listen((playing) {
        if (!identical(player, _activePlayer)) return;
        if (_currentSong == null && playing) {
          final song = _getFallbackRestoreSong();
          if (song != null) {
            _restoreSongState(song, isPlaying: true);
            notifyListeners();
          }
        }
        if (!playing && _status == PlayerStatus.playing) {
          _status = PlayerStatus.paused;
          _syncAudioNotification();
          notifyListeners();
        } else if (playing && _status != PlayerStatus.playing) {
          _status = PlayerStatus.playing;
          _syncAudioNotification();
          notifyListeners();
        }
      }),
    );

    _playerSubscriptions.add(
      player.playbackEventStream.listen(
        (_) {},
        onError: (Object error, StackTrace stackTrace) {
          if (!identical(player, _activePlayer)) return;
          final SongModel? failedSong = _currentSong;
          if (failedSong == null) return;
          debugPrint(
            '[MusicPlayerController] Player stream error for ${failedSong.title}: $error',
          );
          failedSong.audioStreamUrl = null;
          if (_retriedSongId != failedSong.id) {
            _retriedSongId = failedSong.id;
            unawaited(playSong(failedSong, initialPosition: _position));
          } else if (_queue.length > 1) {
            unawaited(playNext());
          }
        },
      ),
    );
  }

  /// Listens to system audio session events such as headphone disconnects and interruptions.
  void _initAudioSessionListeners() {
    AudioSession.instance
        .then((session) {
          _noisySubscription = session.becomingNoisyEventStream.listen((_) {
            if (isPlaying) {
              pause();
            }
          });

          _interruptionSubscription = session.interruptionEventStream.listen((
            event,
          ) {
            if (event.begin) {
              switch (event.type) {
                case AudioInterruptionType.duck:
                  _player.setVolume(0.5);
                  break;
                case AudioInterruptionType.pause:
                case AudioInterruptionType.unknown:
                  if (isPlaying) {
                    _pausedByInterruption = true;
                    pause();
                  }
                  break;
              }
            } else {
              switch (event.type) {
                case AudioInterruptionType.duck:
                  _player.setVolume(1.0);
                  break;
                case AudioInterruptionType.pause:
                case AudioInterruptionType.unknown:
                  if (_pausedByInterruption) {
                    _pausedByInterruption = false;
                    unawaited(resume());
                  }
                  break;
              }
            }
          });
        })
        .catchError((dynamic err) {
          debugPrint(
            '[MusicPlayerController] AudioSession listener error: $err',
          );
        });

    _lastRouteType = AudioRouteService.instance.currentRouteNotifier.value.type;
    AudioRouteService.instance.currentRouteNotifier.addListener(
      _handleAudioRouteChanged,
    );
  }

  /// Handles audio output route changes to pause playback when external devices disconnect.
  void _handleAudioRouteChanged() {
    final currentRoute = AudioRouteService.instance.currentRouteNotifier.value;
    if (_lastRouteType != null &&
        _lastRouteType != AudioRouteType.speaker &&
        currentRoute.type == AudioRouteType.speaker) {
      if (isPlaying) {
        pause();
      }
    }
    _lastRouteType = currentRoute.type;
  }

  /// Handles automatic track advancement upon completion.
  void _onTrackCompleted() async {
    if (_isHandlingTrackCompletion) return;
    _isHandlingTrackCompletion = true;
    try {
      if (_currentSong != null) {
        behaviorTracker.recordSongCompleted(_currentSong!);
      }

      if (_sleepTimerEndOfTrack) {
        _cancelSleepTimerInternal();
        await pause();
        notifyListeners();
        return;
      }

      if (_loopMode == LoopMode.one) {
        await seek(Duration.zero);
        await resume();
        return;
      }

      if (_currentIndex + 1 >= _queue.length && _loopMode != LoopMode.all) {
        if (!_isPlaylistQueue) {
          await ensureAutoplayQueue(force: true);
        }
      }

      if (_currentIndex + 1 < _queue.length || _loopMode == LoopMode.all) {
        await playNext();
      } else {
        _status = PlayerStatus.paused;
        await seek(Duration.zero);
        _syncAudioNotification();
        notifyListeners();
      }
    } finally {
      _isHandlingTrackCompletion = false;
    }
  }

  /// Plays a given song with monotonic token verification to prevent track mismatch.
  Future<void> playSong(
    SongModel song, {
    List<SongModel>? newQueue,
    bool? isPlaylistQueue,
    Duration? initialPosition,
  }) async {
    final currentSession = ++_sessionToken;

    if (isPlaylistQueue != null) {
      _isPlaylistQueue = isPlaylistQueue;
    } else if (newQueue != null) {
      _isPlaylistQueue = false;
    }

    /// Register early skip if active track was interrupted during playback.
    if (_currentSong != null && _position > Duration.zero) {
      behaviorTracker.recordSongSkipped(_currentSong!, _position, _duration);
    }
    behaviorTracker.recordSongPlayStart(song);

    if (newQueue != null && newQueue.isNotEmpty) {
      _queue = List<SongModel>.from(newQueue);
      _currentIndex = _queue.indexWhere((s) => s.id == song.id);
      if (_currentIndex == -1) {
        _queue.insert(0, song);
        _currentIndex = 0;
      }
    } else if (_queue.isEmpty) {
      _queue = <SongModel>[song];
      _currentIndex = 0;
    } else {
      final existingIndex = _queue.indexWhere((s) => s.id == song.id);
      if (existingIndex != -1) {
        _currentIndex = existingIndex;
      } else {
        _queue.add(song);
        _currentIndex = _queue.length - 1;
      }
    }

    _pausedByInterruption = false;
    if (_retriedSongId != song.id) {
      _retriedSongId = null;
    }
    song.isLiked = isSongLiked(song.id);
    _currentSong = song;
    unawaited(_persistSettings());
    _history.removeWhere((s) => s.id == song.id);
    _history.insert(0, song);
    if (_history.length > 150) {
      _history.removeRange(150, _history.length);
    }
    unawaited(_persistHistory());

    _status = PlayerStatus.loading;
    _errorMessage = null;
    _position = initialPosition ?? Duration.zero;
    positionNotifier.value = initialPosition ?? Duration.zero;
    _bufferedPosition = Duration.zero;
    bufferedPositionNotifier.value = Duration.zero;
    _duration = song.parsedDuration ?? Duration.zero;
    notifyListeners();

    audioHandler?.setTrackMetadata(
      id: song.id,
      title: song.title,
      artist: song.artist,
      artUri: song.thumbnailUrl,
      duration: _duration > Duration.zero ? _duration : null,
    );
    _syncAudioNotification();
    _extractDynamicColors(song.thumbnailUrl);

    if (kIsWeb) {
      WebYtPlayer.instance.loadAndPlay(song.id, startAt: initialPosition);
      _retriedSongId = null;
      _status = PlayerStatus.loading;
      notifyListeners();
      unawaited(ensureAutoplayQueue());
      return;
    }

    try {
      // Kick off stream URL extraction immediately so network resolution
      // overlaps with player stop/reset teardown.
      final bool needsExtraction =
          !offlineService.isDownloaded(song.id) &&
          (song.audioStreamUrl == null || song.audioStreamUrl!.isEmpty);
      final Future<List<String>>? candidatesFuture = needsExtraction
          ? _extractor.getCandidateStreamUrls(song.id)
          : null;

      await _cancelCrossfade(stopFadingOut: true, clearPreload: true);
      await Future.wait<void>(<Future<void>>[
        _player.stop().then((_) => _player.setVolume(1.0)),
        if (_standbyPlayer.playing || _standbyPlayer.audioSource != null)
          _standbyPlayer
              .stop()
              .then((_) => _standbyPlayer.setVolume(1.0))
              .catchError((_) {}),
      ]);

      final loaded = await _loadTrackIntoPlayer(
        targetPlayer: _player,
        song: song,
        isCancelled: () => currentSession != _sessionToken,
        initialPosition: initialPosition,
        prefetchedCandidatesFuture: candidatesFuture,
      );

      if (currentSession != _sessionToken) {
        return;
      }

      if (!loaded) {
        song.audioStreamUrl = null;
        if (_retriedSongId != song.id) {
          _retriedSongId = song.id;
          await playSong(song, initialPosition: initialPosition);
          return;
        }
        _status = PlayerStatus.error;
        _errorMessage = 'Could not load audio stream.';
        notifyListeners();
        return;
      }

      _retriedSongId = null;
      await _player.play();
      _status = PlayerStatus.playing;
      _syncAudioNotification();
      notifyListeners();
      unawaited(ensureAutoplayQueue());
      _prefetchUpcomingStreams();
      unawaited(_preloadNextOnStandby());
    } catch (e) {
      if (currentSession != _sessionToken) return;
      _status = PlayerStatus.error;
      _errorMessage = 'Playback failure: $e';
      notifyListeners();
    }
  }

  /// Returns HTTP headers matching the YouTube client embedded in [streamUrl].
  Map<String, String>? _headersForStreamUrl(String streamUrl) {
    final client = Uri.tryParse(streamUrl)?.queryParameters['c']?.toUpperCase();
    if (client == 'ANDROID_VR') {
      return null;
    }
    if (client != null && client.startsWith('ANDROID')) {
      return const <String, String>{
        'User-Agent':
            'com.google.android.youtube/20.10.38 (Linux; U; Android 11) gzip',
      };
    }
    if (client == 'IOS') {
      return const <String, String>{
        'User-Agent': 'com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)',
      };
    }
    if (client == 'MWEB') {
      return const <String, String>{
        'User-Agent':
            'Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1',
        'Referer': 'https://m.youtube.com/',
      };
    }
    return const <String, String>{
      'User-Agent': _playerUserAgent,
      'Referer': 'https://www.youtube.com/',
    };
  }

  /// Builds an [AudioSource] for a remote stream URL, routing through the
  /// chunked loopback proxy on Apple platforms to avoid CDN >1 MB range 403s.
  Future<ja.AudioSource> _buildNetworkAudioSource(String streamUrl) async {
    final upstreamHeaders = _headersForStreamUrl(streamUrl);
    if (!kIsWeb && (Platform.isIOS || Platform.isMacOS)) {
      final proxyUri = await _audioProxy.register(
        streamUrl,
        headers: upstreamHeaders,
      );
      return ja.AudioSource.uri(proxyUri);
    }
    return ja.AudioSource.uri(Uri.parse(streamUrl), headers: upstreamHeaders);
  }

  /// Resolves and loads offline or streaming audio for [song] into [targetPlayer].
  Future<bool> _loadTrackIntoPlayer({
    required ja.AudioPlayer targetPlayer,
    required SongModel song,
    required bool Function() isCancelled,
    Duration? initialPosition,
    Future<List<String>>? prefetchedCandidatesFuture,
  }) async {
    Object? lastError;

    if (offlineService.isDownloaded(song.id)) {
      final localPath = offlineService.getLocalAudioPath(song.id);
      if (localPath != null && File(localPath).existsSync()) {
        try {
          final audioSource = ja.AudioSource.uri(
            Uri.file(localPath),
            tag: song,
          );
          await targetPlayer.setAudioSource(
            audioSource,
            preload: true,
            initialPosition: initialPosition,
          );
          return true;
        } catch (_) {
          offlineService.removeDownload(song.id).ignore();
        }
      }
    }

    List<String> candidates =
        (song.audioStreamUrl != null && song.audioStreamUrl!.isNotEmpty)
        ? <String>[song.audioStreamUrl!]
        : await (prefetchedCandidatesFuture ??
              _extractor.getCandidateStreamUrls(song.id));

    if (isCancelled()) return false;

    for (final candidateUrl in candidates) {
      if (isCancelled()) return false;
      try {
        final audioSource = await _buildNetworkAudioSource(candidateUrl);
        await targetPlayer
            .setAudioSource(
              audioSource,
              preload: true,
              initialPosition: initialPosition,
            )
            .timeout(const Duration(seconds: 12));
        song.audioStreamUrl = candidateUrl;
        return true;
      } catch (candidateErr) {
        lastError = candidateErr;
      }
    }

    _extractor.invalidate(song.id);
    song.audioStreamUrl = null;
    final freshCandidates = await _extractor.getCandidateStreamUrls(
      song.id,
      forceRefresh: true,
    );
    if (isCancelled()) return false;

    for (final freshUrl in freshCandidates) {
      if (isCancelled()) return false;
      try {
        final freshSource = await _buildNetworkAudioSource(freshUrl);
        await targetPlayer
            .setAudioSource(
              freshSource,
              preload: true,
              initialPosition: initialPosition,
            )
            .timeout(const Duration(seconds: 12));
        song.audioStreamUrl = freshUrl;
        return true;
      } catch (freshErr) {
        lastError = freshErr;
      }
    }

    if (lastError != null) {
      throw lastError;
    }
    return false;
  }

  /// Returns the next song eligible for crossfade without mutating queue index.
  SongModel? _peekNextSongForCrossfade() {
    if (_queue.isEmpty) return null;
    if (_currentIndex + 1 < _queue.length) {
      return _queue[_currentIndex + 1];
    }
    if (_loopMode == LoopMode.all) {
      return _queue.first;
    }
    return null;
  }

  /// Evaluates playback position to preload standby audio or trigger equal-power crossfade.
  void _evaluateCrossfadeWindow(Duration pos) {
    if (_sleepTimerEndOfTrack ||
        _loopMode == LoopMode.one ||
        _status != PlayerStatus.playing ||
        _isCrossfading) {
      return;
    }

    final total = _duration;
    if (total <= const Duration(seconds: 6)) {
      return;
    }

    final remainingMs = (total - pos).inMilliseconds;
    if (remainingMs <= 0) return;

    final preloadThresholdMs = (_crossfadeSeconds + 15) * 1000;
    if (remainingMs <= preloadThresholdMs &&
        !_isPreloadingNext &&
        _preloadedNextSong == null) {
      unawaited(_preloadNextOnStandby());
    }

    if (_crossfadeSeconds <= 0 ||
        total <= Duration(seconds: _crossfadeSeconds + 4)) {
      return;
    }

    final triggerThresholdMs = _crossfadeSeconds * 1000;
    if (remainingMs <= triggerThresholdMs &&
        pos > const Duration(seconds: 2) &&
        _preloadedNextSong != null) {
      final expectedNext = _peekNextSongForCrossfade();
      if (expectedNext != null && expectedNext.id == _preloadedNextSong!.id) {
        unawaited(_startCrossfadeTransition(_preloadedNextSong!));
      } else {
        _preloadedNextSong = null;
      }
    }
  }

  /// Preloads the upcoming track onto the standby player for zero-delay playback.
  Future<void> _preloadNextOnStandby() async {
    if (_isCrossfading ||
        _sleepTimerEndOfTrack ||
        _loopMode == LoopMode.one ||
        _status == PlayerStatus.idle ||
        _status == PlayerStatus.error) {
      return;
    }

    final nextSong = _peekNextSongForCrossfade();
    if (nextSong == null) return;
    if (_preloadedNextSong?.id == nextSong.id) return;
    if (_isPreloadingNext) return;

    final token = ++_preloadToken;
    _isPreloadingNext = true;
    try {
      final standby = _standbyPlayer;
      await standby.stop();
      await standby.setVolume(1.0);

      final loaded = await _loadTrackIntoPlayer(
        targetPlayer: standby,
        song: nextSong,
        isCancelled: () => token != _preloadToken,
      );

      if (token == _preloadToken && loaded) {
        _preloadedNextSong = nextSong;
      }
    } catch (_) {
      if (token == _preloadToken) {
        _preloadedNextSong = null;
      }
    } finally {
      if (token == _preloadToken) {
        _isPreloadingNext = false;
      }
    }
  }

  /// Updates active song metadata, history, analytics, and notifications for [incomingSong].
  void _transitionMetadataToSong(SongModel incomingSong, int nextIndex) {
    _currentIndex = nextIndex;
    incomingSong.isLiked = isSongLiked(incomingSong.id);
    _currentSong = incomingSong;

    _history.removeWhere((s) => s.id == incomingSong.id);
    _history.insert(0, incomingSong);
    if (_history.length > 150) {
      _history.removeRange(150, _history.length);
    }
    unawaited(_persistHistory());
    unawaited(_persistSettings());

    _position = Duration.zero;
    positionNotifier.value = Duration.zero;
    _bufferedPosition = Duration.zero;
    bufferedPositionNotifier.value = Duration.zero;
    _duration = incomingSong.parsedDuration ?? Duration.zero;
    _status = PlayerStatus.playing;

    audioHandler?.setTrackMetadata(
      id: incomingSong.id,
      title: incomingSong.title,
      artist: incomingSong.artist,
      artUri: incomingSong.thumbnailUrl,
      duration: _duration > Duration.zero ? _duration : null,
    );
    _syncAudioNotification();
    _extractDynamicColors(incomingSong.thumbnailUrl);
    notifyListeners();
  }

  /// Instantly swaps to the pre-buffered standby track with zero loading delay.
  Future<void> _activatePreloadedNext(SongModel incomingSong) async {
    ++_sessionToken;
    ++_preloadToken;
    _isPreloadingNext = false;
    _preloadedNextSong = null;

    final outgoingPlayer = _activePlayer;
    final incomingPlayer = _standbyPlayer;

    if (incomingPlayer.audioSource == null) {
      await playSong(incomingSong);
      return;
    }

    behaviorTracker.recordSongPlayStart(incomingSong);

    final nextIndex = (_currentIndex + 1 < _queue.length)
        ? _currentIndex + 1
        : 0;

    // Always halt the outgoing player before activating the incoming player
    // so the previous track never keeps playing in the background.
    await outgoingPlayer.stop().catchError((_) {});
    await outgoingPlayer.setVolume(1.0).catchError((_) {});

    _activePlayer = incomingPlayer;
    _transitionMetadataToSong(incomingSong, nextIndex);

    await incomingPlayer.setVolume(1.0);
    unawaited(
      incomingPlayer.play().catchError((Object err) {
        debugPrint('[MusicPlayer] Preloaded play() error: $err');
      }),
    );

    unawaited(ensureAutoplayQueue());
    _prefetchUpcomingStreams();
    unawaited(_preloadNextOnStandby());
  }

  /// Executes an equal-power (cos/sin) crossfade between active and standby players.
  Future<void> _startCrossfadeTransition(SongModel incomingSong) async {
    if (_isCrossfading) return;
    final outgoingPlayer = _activePlayer;
    final incomingPlayer = _standbyPlayer;
    if (incomingPlayer.audioSource == null) {
      _preloadedNextSong = null;
      return;
    }

    ++_sessionToken;
    ++_preloadToken;
    _isPreloadingNext = false;
    _isCrossfading = true;
    _preloadedNextSong = null;
    final outgoingSong = _currentSong;

    if (outgoingSong != null) {
      behaviorTracker.recordSongCompleted(outgoingSong);
    }
    behaviorTracker.recordSongPlayStart(incomingSong);

    final nextIndex = (_currentIndex + 1 < _queue.length)
        ? _currentIndex + 1
        : 0;

    _activePlayer = incomingPlayer;
    _fadingOutPlayer = outgoingPlayer;
    _transitionMetadataToSong(incomingSong, nextIndex);

    await incomingPlayer.setVolume(0.0);
    unawaited(incomingPlayer.play());

    const int tickMs = 50;
    final int totalSteps = (_crossfadeSeconds * 1000) ~/ tickMs;
    int step = 0;

    _crossfadeTimer?.cancel();
    _crossfadeTimer = Timer.periodic(const Duration(milliseconds: tickMs), (
      Timer timer,
    ) async {
      if (!_isCrossfading || !identical(_activePlayer, incomingPlayer)) {
        timer.cancel();
        return;
      }

      if (_status == PlayerStatus.paused && !incomingPlayer.playing) {
        return;
      }

      step++;
      final double t = (step / totalSteps).clamp(0.0, 1.0);

      /// Equal-power cosine/sine curve prevents midpoint loudness dip.
      final double outVol = cos(t * pi / 2);
      final double inVol = sin(t * pi / 2);

      unawaited(outgoingPlayer.setVolume(outVol));
      unawaited(incomingPlayer.setVolume(inVol));

      if (t >= 1.0) {
        timer.cancel();
        _isCrossfading = false;
        _fadingOutPlayer = null;
        await incomingPlayer.setVolume(1.0);
        await outgoingPlayer.stop();
        await outgoingPlayer.setVolume(1.0);
        unawaited(ensureAutoplayQueue());
        _prefetchUpcomingStreams();
        unawaited(_preloadNextOnStandby());
      }
    });
  }

  /// Cancels any pending preload or active crossfade transition cleanly.
  Future<void> _cancelCrossfade({
    bool stopFadingOut = true,
    bool clearPreload = true,
  }) async {
    if (clearPreload) {
      _preloadToken++;
      _isPreloadingNext = false;
      _preloadedNextSong = null;
    }
    _crossfadeTimer?.cancel();
    _crossfadeTimer = null;

    if (_isCrossfading) {
      _isCrossfading = false;
      await _activePlayer.setVolume(1.0);
    }

    final fading = _fadingOutPlayer;
    _fadingOutPlayer = null;
    if (fading != null && stopFadingOut) {
      await fading.stop();
      await fading.setVolume(1.0);
    } else if (stopFadingOut && clearPreload) {
      await _standbyPlayer.stop();
      await _standbyPlayer.setVolume(1.0);
    }
  }

  /// Toggles play / pause state.
  Future<void> togglePlayPause() async {
    if (_status == PlayerStatus.playing) {
      await pause();
    } else if (_status == PlayerStatus.paused) {
      if (!kIsWeb && _player.audioSource == null && _currentSong != null) {
        await playSong(
          _currentSong!,
          initialPosition: _position > Duration.zero ? _position : null,
        );
      } else {
        await resume();
      }
    } else if (_currentSong != null) {
      await playSong(_currentSong!);
    }
  }

  /// Resumes playback.
  Future<void> resume() async {
    if (kIsWeb) {
      WebYtPlayer.instance.play();
      _status = PlayerStatus.playing;
      notifyListeners();
      return;
    }
    if (_player.audioSource == null && _currentSong != null) {
      await playSong(
        _currentSong!,
        initialPosition: _position > Duration.zero ? _position : null,
      );
      return;
    }
    await _player.setVolume(1.0);
    unawaited(_player.play());
    _status = PlayerStatus.playing;
    _syncAudioNotification();
    notifyListeners();
  }

  /// Pauses playback.
  Future<void> pause() async {
    if (kIsWeb) {
      WebYtPlayer.instance.pause();
      _status = PlayerStatus.paused;
      notifyListeners();
      return;
    }
    await _cancelCrossfade(stopFadingOut: true, clearPreload: false);
    await _player.pause();
    _status = PlayerStatus.paused;
    _syncAudioNotification();
    unawaited(_persistSettings());
    notifyListeners();
  }

  /// Stops playback completely, resets position, and updates notification.
  Future<void> stop() async {
    if (kIsWeb) {
      WebYtPlayer.instance.stop();
      _status = PlayerStatus.idle;
      _position = Duration.zero;
      positionNotifier.value = Duration.zero;
      notifyListeners();
      return;
    }
    await _cancelCrossfade(stopFadingOut: true, clearPreload: true);
    await _player.stop();
    _status = PlayerStatus.idle;
    _position = Duration.zero;
    positionNotifier.value = Duration.zero;
    _syncAudioNotification();
    notifyListeners();
  }

  /// Plays next track in queue, using pre-buffered standby track for zero-delay transition when ready.
  Future<void> playNext() async {
    if (_queue.isEmpty) return;
    if (_isCrossfading) {
      await _cancelCrossfade(stopFadingOut: true, clearPreload: true);
    }

    final expectedNext = _peekNextSongForCrossfade();
    if (expectedNext != null && _preloadedNextSong?.id == expectedNext.id) {
      if (_currentSong != null && _position > Duration.zero) {
        behaviorTracker.recordSongSkipped(_currentSong!, _position, _duration);
      }
      await _activatePreloadedNext(_preloadedNextSong!);
      return;
    }

    if (_currentIndex + 1 < _queue.length) {
      await playSong(_queue[_currentIndex + 1]);
    } else {
      if (!_isPlaylistQueue) {
        await ensureAutoplayQueue(force: true);
      }
      if (_currentIndex + 1 < _queue.length) {
        await playSong(_queue[_currentIndex + 1]);
      } else if (_loopMode == LoopMode.all) {
        await playSong(_queue.first);
      }
    }
  }

  /// Plays previous track or restarts current track if elapsed past 3 seconds.
  Future<void> playPrevious() async {
    if (_position.inSeconds > 3) {
      await seek(Duration.zero);
      return;
    }
    if (_queue.isEmpty) return;
    if (_currentIndex > 0) {
      await playSong(_queue[_currentIndex - 1]);
    } else if (_loopMode == LoopMode.all) {
      await playSong(_queue.last);
    }
  }

  /// Seeks to a specific playback position.
  Future<void> seek(Duration target) async {
    if (kIsWeb) {
      _position = target;
      positionNotifier.value = target;
      notifyListeners();
      WebYtPlayer.instance.seekTo(target);
      return;
    }
    await _cancelCrossfade(stopFadingOut: true, clearPreload: false);
    _position = target;
    positionNotifier.value = target;
    _syncAudioNotification();
    notifyListeners();
    await _player.seek(target);
    _syncAudioNotification();
  }

  /// Cycles through repeat modes: off -> all -> one -> off.
  void cycleRepeatMode() {
    switch (_loopMode) {
      case LoopMode.off:
        _loopMode = LoopMode.all;
        break;
      case LoopMode.all:
        _loopMode = LoopMode.one;
        break;
      case LoopMode.one:
        _loopMode = LoopMode.off;
        break;
    }
    notifyListeners();
  }

  /// Toggles shuffle mode.
  void toggleShuffle() {
    _isShuffle = !_isShuffle;
    if (_isShuffle && _currentSong != null) {
      final current = _currentSong!;
      final others = _queue.where((s) => s.id != current.id).toList();
      others.shuffle();
      _queue = <SongModel>[current, ...others];
      _currentIndex = 0;
    }
    notifyListeners();
  }

  /// Toggles liked status for a track and persists updated library to disk.
  void toggleLike(SongModel song) {
    final idx = _likedSongs.indexWhere((s) => s.id == song.id);
    if (idx != -1) {
      _likedSongs.removeAt(idx);
      song.isLiked = false;
    } else {
      song.isLiked = true;
      _likedSongs.insert(0, song);
    }
    behaviorTracker.recordExplicitAction(song, isLike: song.isLiked);
    onLikedSongsChanged?.call();
    unawaited(_persistLikedSongs());
    notifyListeners();
  }

  /// Returns personalized ranking for candidate tracks using behavioral dwell analytics.
  List<SongModel> getPersonalizedTracks(
    List<SongModel> tracks, {
    String? language,
  }) {
    return behaviorTracker.rankTracks(tracks, activeLanguage: language);
  }

  /// Returns Instagram-style smart shuffle interleaving high-affinity tracks with discovery.
  List<SongModel> smartShuffleTracks(
    List<SongModel> tracks, {
    String? language,
  }) {
    return behaviorTracker.smartShuffle(tracks, activeLanguage: language);
  }

  /// Instantly queues up and starts playing a smart personalized mix tailored to user behavior.
  Future<void> playSmartPersonalizedQueue(
    List<SongModel> candidateTracks, {
    String? language,
  }) async {
    if (candidateTracks.isEmpty) return;
    final smartQueue = behaviorTracker.smartShuffle(
      candidateTracks,
      activeLanguage: language,
    );
    await playSong(smartQueue.first, newQueue: smartQueue);
  }

  /// Reorders items in current queue.
  void reorderQueue(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= _queue.length) return;
    if (newIndex < 0 || newIndex >= _queue.length) return;
    if (oldIndex == newIndex) return;

    final song = _queue.removeAt(oldIndex);
    _queue.insert(newIndex, song);

    if (_currentSong != null) {
      _currentIndex = _queue.indexWhere((s) => s.id == _currentSong!.id);
    }
    notifyListeners();
  }

  /// Removes an item from the queue with active playback and index preservation.
  void removeFromQueue(int index) {
    if (index < 0 || index >= _queue.length) return;

    if (index == _currentIndex) {
      if (_queue.length > 1) {
        if (_currentIndex + 1 < _queue.length) {
          final nextSong = _queue[_currentIndex + 1];
          _queue.removeAt(index);
          playSong(nextSong);
        } else {
          final prevSong = _queue[_currentIndex - 1];
          _queue.removeAt(index);
          _currentIndex = _queue.length - 1;
          playSong(prevSong);
        }
      } else {
        _queue.clear();
        _currentSong = null;
        _currentIndex = -1;
        _player.stop();
        _status = PlayerStatus.idle;
      }
    } else {
      _queue.removeAt(index);
      if (index < _currentIndex) {
        _currentIndex--;
      }
    }

    if (_queue.length - 1 - _currentIndex <= 3) {
      unawaited(ensureAutoplayQueue());
    }

    notifyListeners();
  }

  /// Cleans raw title by stripping movie tags, video tags, audio labels, and featured artists.
  static String _cleanSongTitle(String title) {
    var cleaned = title;
    cleaned = cleaned.split('|').first;
    cleaned = cleaned.split(':').last;
    cleaned = cleaned.replaceAll(RegExp(r'\[.*?\]'), '');
    cleaned = cleaned.replaceAll(RegExp(r'\(.*?\)'), '');
    cleaned = cleaned.replaceAll(
      RegExp(r'(8k|4k|hd|official|audio|video|lyric.*)', caseSensitive: false),
      '',
    );
    final trimmed = cleaned.trim();
    return trimmed.isNotEmpty ? trimmed : title;
  }

  /// Cleans raw artist name by stripping record labels and channel suffixes.
  static String _cleanArtistName(String artist) {
    var cleaned = artist;
    cleaned = cleaned.split('•').first;
    cleaned = cleaned.split(',').first;
    cleaned = cleaned.split('&').first;
    cleaned = cleaned.replaceAll(
      RegExp(r'(vevo|records|channel|music|series)', caseSensitive: false),
      '',
    );
    final trimmed = cleaned.trim();
    return trimmed.isNotEmpty ? trimmed : artist;
  }

  /// Ensures the queue has enough upcoming similar tracks for endless continuous playback.
  Future<void> ensureAutoplayQueue({bool force = false}) async {
    /// In playlist queue mode, strictly respect playlist boundary without autoplay expansion.
    if (_isPlaylistQueue) return;
    if (!_isAutoplayEnabled && !force) return;
    if (_isFetchingAutoplay) return;

    /// Calculate remaining tracks ahead of the current track.
    final remaining = _queue.length - 1 - _currentIndex;
    if (!force && remaining > 4) {
      return;
    }

    _isFetchingAutoplay = true;
    notifyListeners();

    try {
      /// Seed strictly from the active track or currently playing track.
      final seedSong =
          _currentSong ??
          ((_currentIndex >= 0 && _currentIndex < _queue.length)
              ? _queue[_currentIndex]
              : (_queue.isNotEmpty ? _queue.first : null));
      if (seedSong == null) {
        _isFetchingAutoplay = false;
        notifyListeners();
        return;
      }

      /// 1. Primary: Use YouTube's official watch-next recommendation engine.
      List<SongModel> candidates = await innerTubeClient
          .getWatchNextRecommendations(seedSong.id);

      /// 2. Fallback: If watch-next returned fewer than 6, search specifically by seed artist and title.
      if (candidates.length < 6) {
        final cleanTitle = _cleanSongTitle(seedSong.title);
        final cleanArtist = _cleanArtistName(seedSong.artist);

        final query1 = '$cleanTitle $cleanArtist song';
        final query2 = '$cleanArtist best hit songs';

        final candidateBatches = await Future.wait<List<SongModel>>(
          <Future<List<SongModel>>>[
            innerTubeClient.search(query1),
            innerTubeClient.search(query2),
          ],
        );

        for (final batch in candidateBatches) {
          candidates.addAll(batch);
        }
      }

      /// Deduplicate against current queue and playback history.
      final existingIds = _queue.map((s) => s.id).toSet();
      final existingFps = _queue
          .map((s) => SongModel.normalizeFingerprint(s.title))
          .toSet();

      for (final h in _history) {
        existingIds.add(h.id);
        final fp = SongModel.normalizeFingerprint(h.title);
        if (fp.isNotEmpty) {
          existingFps.add(fp);
        }
      }

      final List<SongModel> freshTracks = <SongModel>[];
      for (final candidate in candidates) {
        if (existingIds.contains(candidate.id)) continue;
        final fp = SongModel.normalizeFingerprint(candidate.title);
        if (fp.isNotEmpty && existingFps.contains(fp)) continue;

        freshTracks.add(candidate);
        existingIds.add(candidate.id);
        if (fp.isNotEmpty) {
          existingFps.add(fp);
        }

        if (freshTracks.length >= 15) break;
      }

      if (freshTracks.isNotEmpty) {
        _queue.addAll(freshTracks);
        _prefetchUpcomingStreams();
        unawaited(_preloadNextOnStandby());
      }
    } catch (e) {
      debugPrint('[Autoplay] Failed to fetch similar tracks: $e');
    } finally {
      _isFetchingAutoplay = false;
      notifyListeners();
    }
  }

  /// Silently pre-fetches and caches direct stream URLs for upcoming tracks in queue.
  void _prefetchUpcomingStreams() {
    if (_queue.isEmpty) return;
    final nextIndex = _currentIndex + 1;
    final count = min(2, _queue.length - nextIndex);
    for (int i = 0; i < count; i++) {
      final upcomingSong = _queue[nextIndex + i];
      if (upcomingSong.audioStreamUrl == null ||
          upcomingSong.audioStreamUrl!.isEmpty) {
        unawaited(_extractor.prefetch(upcomingSong.id));
      }
    }
  }

  /// Synchronizes background system audio notification state.
  void _syncAudioNotification() {
    if (audioHandler == null) return;

    AudioProcessingState processing;
    switch (_status) {
      case PlayerStatus.idle:
        processing = AudioProcessingState.idle;
        break;
      case PlayerStatus.loading:
        processing = AudioProcessingState.loading;
        break;
      case PlayerStatus.playing:
      case PlayerStatus.paused:
        processing = AudioProcessingState.ready;
        break;
      case PlayerStatus.error:
        processing = AudioProcessingState.error;
        break;
    }

    final bool isActuallyPlaying =
        _status == PlayerStatus.playing && _player.playing;

    audioHandler!.updateState(
      isPlaying: isActuallyPlaying,
      processingState: processing,
      position: _position,
      bufferedPosition: _bufferedPosition,
      speed: isActuallyPlaying ? 1.0 : 0.0,
    );
  }

  /// Extracts dominant and vibrant colors from song artwork asynchronously.
  Future<void> _extractDynamicColors(String imageUrl) async {
    try {
      final imageProvider = NetworkImage(imageUrl);
      final palette = await PaletteGenerator.fromImageProvider(
        imageProvider,
        maximumColorCount: 16,
      );

      Color baseColor =
          palette.darkVibrantColor?.color ??
          palette.darkMutedColor?.color ??
          palette.dominantColor?.color ??
          palette.vibrantColor?.color ??
          const Color(0xFFFF4E4E);

      if (HSLColor.fromColor(baseColor).saturation < 0.15) {
        final withChroma =
            palette.dominantColor?.color ??
            palette.vibrantColor?.color ??
            palette.lightVibrantColor?.color;
        if (withChroma != null &&
            HSLColor.fromColor(withChroma).saturation >= 0.15) {
          baseColor = withChroma;
        }
      }

      final hsl = HSLColor.fromColor(baseColor);

      final accentLightness = hsl.lightness < 0.45
          ? 0.54
          : hsl.lightness.clamp(0.48, 0.68);
      final accentSaturation = hsl.saturation < 0.45
          ? 0.75
          : hsl.saturation.clamp(0.60, 0.95);
      final vibrantAccent = hsl
          .withLightness(accentLightness)
          .withSaturation(accentSaturation)
          .toColor();

      final gradientBase = hsl
          .withLightness(hsl.lightness.clamp(0.12, 0.22))
          .withSaturation(hsl.saturation.clamp(0.45, 0.85))
          .toColor();

      // Extract up to 4 rich palette colors for liquid mesh canvas
      final paletteList = <Color>[];
      void addValidColor(Color? c) {
        if (c != null &&
            !paletteList.any(
              (existing) => existing.toARGB32() == c.toARGB32(),
            )) {
          paletteList.add(c);
        }
      }

      addValidColor(palette.vibrantColor?.color);
      addValidColor(palette.darkVibrantColor?.color);
      addValidColor(palette.dominantColor?.color);
      addValidColor(palette.mutedColor?.color);
      addValidColor(palette.lightVibrantColor?.color);
      addValidColor(palette.lightMutedColor?.color);

      _dynamicAccentColor = vibrantAccent;
      _dynamicPaletteColors = paletteList;
      _dynamicGradient = <Color>[
        gradientBase.withValues(alpha: 0.90),
        const Color(0xFF0F0F13),
      ];
      notifyListeners();
    } catch (_) {}
  }

  /// Downloads track for offline playback.
  Future<bool> downloadSong(SongModel song) {
    _initOfflineServiceCallbacks();
    return offlineService.downloadSong(song, _extractor);
  }

  /// Queues a collection of songs for sequential batch downloading.
  Future<void> downloadSongsBatch(List<SongModel> songs) {
    _initOfflineServiceCallbacks();
    return offlineService.downloadSongsBatch(songs, _extractor);
  }

  /// Cancels all queued batch downloads and ongoing downloads.
  void cancelAllBatchDownloads() => offlineService.cancelAllBatchDownloads();

  /// Removes offline storage for a list of songs simultaneously.
  Future<void> removeDownloadsBatch(List<String> songIds) =>
      offlineService.removeDownloadsBatch(songIds);

  /// Whether a song is downloading or waiting in the batch queue.
  bool isSongDownloadingOrQueued(String songId) =>
      offlineService.isDownloadingOrQueued(songId);

  /// Number of downloaded songs in a playlist.
  int getPlaylistDownloadedCount(List<SongModel> songs) =>
      songs.where((SongModel s) => isSongDownloaded(s.id)).length;

  /// Whether all songs in a playlist are downloaded offline.
  bool isPlaylistFullyDownloaded(List<SongModel> songs) =>
      songs.isNotEmpty && songs.every((SongModel s) => isSongDownloaded(s.id));

  /// Whether any songs in a playlist are currently downloading or queued.
  bool isPlaylistDownloading(List<SongModel> songs) =>
      songs.any((SongModel s) => isSongDownloadingOrQueued(s.id));

  /// Removes offline download for track.
  Future<bool> removeDownload(String songId) =>
      offlineService.removeDownload(songId);

  /// Whether a song is saved for offline listening.
  bool isSongDownloaded(String songId) => offlineService.isDownloaded(songId);

  /// Whether a song is actively downloading.
  bool isSongDownloading(String songId) => offlineService.isDownloading(songId);

  /// Active download progress (0.0 to 1.0).
  double? getSongDownloadProgress(String songId) =>
      offlineService.getDownloadProgress(songId);

  /// All downloaded songs.
  List<SongModel> get downloadedSongs => offlineService.downloadedSongs;

  /// List of all songs currently actively downloading.
  List<SongModel> get activeDownloadSongs => offlineService.activeDownloadSongs;

  /// Cancels an in-progress download for [songId].
  void cancelDownload(String songId) => offlineService.cancelDownload(songId);

  /// Clears all downloaded audio files from device storage.
  Future<void> clearAllDownloads() => offlineService.clearAllDownloads();

  /// Custom user playlists list.
  List<PlaylistModel> get playlists => playlistService.playlists;

  /// Creates a new user playlist with [name].
  Future<PlaylistModel> createPlaylist(String name) =>
      playlistService.createPlaylist(name);

  /// Renames an existing playlist.
  Future<bool> renamePlaylist(String id, String newName) =>
      playlistService.renamePlaylist(id, newName);

  /// Deletes a playlist by its [id].
  Future<bool> deletePlaylist(String id) => playlistService.deletePlaylist(id);

  /// Adds a song to a playlist.
  Future<bool> addSongToPlaylist(String playlistId, SongModel song) =>
      playlistService.addSongToPlaylist(playlistId, song);

  /// Removes a song from a playlist.
  Future<bool> removeSongFromPlaylist(String playlistId, String songId) =>
      playlistService.removeSongFromPlaylist(playlistId, songId);

  /// Plays a full custom playlist starting from [startIndex], with optional shuffle mode.
  void playPlaylist(
    PlaylistModel playlist, {
    int startIndex = 0,
    bool shuffle = false,
  }) {
    if (playlist.songs.isEmpty) return;
    _isPlaylistQueue = true;
    if (shuffle) {
      final shuffled = List<SongModel>.from(playlist.songs)..shuffle();
      _isShuffle = true;
      playSong(shuffled.first, newQueue: shuffled, isPlaylistQueue: true);
    } else {
      _isShuffle = false;
      final targetIndex = startIndex.clamp(0, playlist.songs.length - 1);
      playSong(
        playlist.songs[targetIndex],
        newQueue: playlist.songs,
        isPlaylistQueue: true,
      );
    }
  }

  /// Sets a sleep timer for [duration] with a gentle volume fade out before pausing.
  void setSleepTimer(Duration duration) {
    _cancelSleepTimerInternal();

    _sleepTimerTarget = DateTime.now().add(duration);
    sleepTimerRemainingNotifier.value = duration;

    _sleepTicker = Timer.periodic(const Duration(seconds: 1), (Timer timer) {
      final target = _sleepTimerTarget;
      if (target == null) {
        timer.cancel();
        return;
      }
      final remaining = target.difference(DateTime.now());
      if (remaining <= Duration.zero) {
        timer.cancel();
        sleepTimerRemainingNotifier.value = Duration.zero;
      } else {
        sleepTimerRemainingNotifier.value = remaining;
      }
    });

    final fadeDuration = duration > const Duration(seconds: 6)
        ? const Duration(seconds: 4)
        : Duration.zero;
    final delayBeforeFade = duration > fadeDuration
        ? duration - fadeDuration
        : Duration.zero;

    _sleepTimer = Timer(delayBeforeFade, () {
      _fadeOutAndPause();
    });

    notifyListeners();
  }

  /// Sets sleep timer to pause playback at the conclusion of the currently playing track.
  void setSleepTimerEndOfTrack() {
    _cancelSleepTimerInternal();
    _sleepTimerEndOfTrack = true;
    notifyListeners();
  }

  /// Cancels any active sleep timer and restores full audio volume.
  void cancelSleepTimer() {
    _cancelSleepTimerInternal();
    notifyListeners();
  }

  /// Gradually reduces volume to 0.0 before pausing to avoid startling the listener awake.
  Future<void> _fadeOutAndPause() async {
    try {
      const steps = 8;
      const stepInterval = Duration(milliseconds: 350);
      for (int i = steps - 1; i >= 0; i--) {
        if (!isSleepTimerActive) break;
        await _player.setVolume(i / steps);
        await Future<void>.delayed(stepInterval);
      }
      if (isSleepTimerActive) {
        await pause();
      }
    } catch (_) {
      await pause();
    } finally {
      _cancelSleepTimerInternal();
      try {
        await _player.setVolume(1.0);
      } catch (_) {}
      notifyListeners();
    }
  }

  /// Internal cleanup for active timers without triggering listeners.
  void _cancelSleepTimerInternal() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepTicker?.cancel();
    _sleepTicker = null;
    _sleepTimerTarget = null;
    _sleepTimerEndOfTrack = false;
    sleepTimerRemainingNotifier.value = null;
    try {
      _player.setVolume(1.0);
    } catch (_) {}
  }

  /// Loads persisted liked songs from disk into memory.
  Future<void> _loadLikedSongs() async {
    final file = _likedSongsFile;
    if (file == null || !await file.exists()) return;

    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return;

      final dynamic decoded = jsonDecode(raw);
      if (decoded is List) {
        _likedSongs.clear();
        for (final item in decoded) {
          if (item is Map<String, dynamic>) {
            final song = SongModel.fromMap(item);
            song.isLiked = true;
            _likedSongs.add(song);
          }
        }
      }
    } catch (e) {
      debugPrint('[MusicPlayerController] Error loading liked songs: $e');
    }
  }

  /// Persists liked songs list to disk atomically.
  Future<void> _persistLikedSongs() async {
    final file = _likedSongsFile;
    if (file == null) return;
    final list = _likedSongs.map((SongModel s) => s.toMap()).toList();
    await _writeJsonAtomically(file, list);
  }

  /// Loads persisted playback history from disk into memory.
  Future<void> _loadHistory() async {
    final file = _historyFile;
    if (file == null || !await file.exists()) return;

    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return;

      final dynamic decoded = jsonDecode(raw);
      if (decoded is List) {
        _history.clear();
        for (final item in decoded) {
          if (item is Map<String, dynamic>) {
            final song = SongModel.fromMap(item);
            _pausedByInterruption = false;
            if (_retriedSongId != song.id) {
              _retriedSongId = null;
            }
            song.isLiked = isSongLiked(song.id);
            _history.add(song);
          }
        }
      }
    } catch (e) {
      debugPrint('[MusicPlayerController] Error loading history: $e');
    }
  }

  /// Persists playback history list to disk atomically.
  Future<void> _persistHistory() async {
    final file = _historyFile;
    if (file == null) return;
    final list = _history.take(150).map((SongModel s) => s.toMap()).toList();
    await _writeJsonAtomically(file, list);
  }

  /// Loads persisted search history from disk.
  Future<void> _loadRecentSearches() async {
    final file = _recentSearchesFile;
    if (file == null || !await file.exists()) return;

    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return;

      final dynamic decoded = jsonDecode(raw);
      if (decoded is List) {
        _recentSearches.clear();
        for (final item in decoded) {
          if (item is Map<String, dynamic>) {
            final song = SongModel.fromMap(item);
            _pausedByInterruption = false;
            if (_retriedSongId != song.id) {
              _retriedSongId = null;
            }
            song.isLiked = isSongLiked(song.id);
            _recentSearches.add(song);
          }
        }
      }
    } catch (e) {
      debugPrint('[MusicPlayerController] Error loading recent searches: $e');
    }
  }

  /// Persists recent search tracks to disk.
  Future<void> _persistRecentSearches() async {
    final file = _recentSearchesFile;
    if (file == null) return;
    final list = _recentSearches
        .take(30)
        .map((SongModel s) => s.toMap())
        .toList();
    await _writeJsonAtomically(file, list);
  }

  /// Adds a song to recent search history.
  void addToRecentSearches(SongModel song) {
    _recentSearches.removeWhere((s) => s.id == song.id);
    _recentSearches.insert(0, song);
    if (_recentSearches.length > 30) {
      _recentSearches.removeRange(30, _recentSearches.length);
    }
    unawaited(_persistRecentSearches());
    notifyListeners();
  }

  /// Removes a song from recent search history.
  void removeFromRecentSearches(String songId) {
    _recentSearches.removeWhere((s) => s.id == songId);
    unawaited(_persistRecentSearches());
    notifyListeners();
  }

  /// Clears all recent searches.
  void clearRecentSearches() {
    _recentSearches.clear();
    unawaited(_persistRecentSearches());
    notifyListeners();
  }

  /// Plays a song selected from search results.
  /// Starts fresh queue with [song], adds it to recent searches, and triggers
  /// YouTube Music watch-next recommendations so next tracks match this song.
  Future<void> playSongFromSearch(SongModel song) async {
    addToRecentSearches(song);
    await playSong(song, newQueue: <SongModel>[song], isPlaylistQueue: false);
    unawaited(ensureAutoplayQueue(force: true));
  }

  /// Imports a remote YouTube Music playlist into the user's custom playlists.
  Future<PlaylistModel?> importRemotePlaylist(PlaylistModel playlist) async {
    final service = playlistService;
    final created = await service.importPlaylist(
      name: playlist.name,
      songs: playlist.songs,
      author: playlist.author,
      customThumbnailUrl: playlist.thumbnailUrl,
    );
    notifyListeners();
    return created;
  }

  /// Loads persisted behavior analytics from disk.
  Future<void> _loadBehavior() async {
    final file = _behaviorFile;
    if (file == null || !await file.exists()) return;

    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return;

      final dynamic decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        behaviorTracker.loadFromMap(decoded);
      }
    } catch (e) {
      debugPrint('[MusicPlayerController] Error loading behavior: $e');
    }
  }

  /// Debounces saving behavioral analytics to disk to avoid excessive disk I/O.
  void _queuePersistBehavior() {
    _behaviorDebounceTimer?.cancel();
    _behaviorDebounceTimer = Timer(const Duration(seconds: 2), () {
      final file = _behaviorFile;
      if (file != null) {
        unawaited(_writeJsonAtomically(file, behaviorTracker.toMap()));
      }
    });
  }

  /// Loads persisted application settings from disk.
  Future<void> _loadSettings() async {
    final bool isRunningBetaBuild = AppUpdateService.currentAppVersion
        .toLowerCase()
        .contains('beta');
    final file = _settingsFile;
    if (file == null || !await file.exists()) {
      if (isRunningBetaBuild) {
        _isBetaChannelEnabled = true;
        _isDeveloperModeEnabled = true;
      }
      return;
    }

    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) {
        if (isRunningBetaBuild) {
          _isBetaChannelEnabled = true;
          _isDeveloperModeEnabled = true;
        }
        return;
      }

      final dynamic decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        final modeName = decoded['themeMode'] as String?;
        if (modeName != null) {
          _themeMode = ThemeMode.values.firstWhere(
            (ThemeMode m) => m.name == modeName,
            orElse: () => ThemeMode.system,
          );
        }
        final devMode = decoded['isDeveloperModeEnabled'] as bool?;
        if (devMode != null) {
          _isDeveloperModeEnabled = devMode;
        }
        final beta = decoded['isBetaChannelEnabled'] as bool?;
        if (beta != null) {
          _isBetaChannelEnabled = beta;
        } else if (isRunningBetaBuild) {
          _isBetaChannelEnabled = true;
          _isDeveloperModeEnabled = true;
        }
        final qualityName = decoded['audioQuality'] as String?;
        if (qualityName != null) {
          _audioQuality = AudioQuality.values.firstWhere(
            (AudioQuality q) => q.name == qualityName,
            orElse: () => AudioQuality.high,
          );
          _extractor.audioQuality = _audioQuality;
        }
        final crossfade = decoded['crossfadeSeconds'] as int?;
        if (crossfade != null) {
          _crossfadeSeconds = crossfade.clamp(0, 12);
        }
        final fontName = decoded['appFont'] as String?;
        if (fontName != null) {
          _appFont = AppFontFamily.values.firstWhere(
            (AppFontFamily f) => f.name == fontName,
            orElse: () => AppFontFamily.plusJakartaSans,
          );
        }
        final eqEnabled = decoded['isEqualizerEnabled'] as bool?;
        if (eqEnabled != null) {
          _isEqualizerEnabled = eqEnabled;
        }
        final eqPresetName = decoded['eqPreset'] as String?;
        if (eqPresetName != null) {
          _eqPreset = EqualizerPreset.values.firstWhere(
            (EqualizerPreset p) => p.name == eqPresetName,
            orElse: () => EqualizerPreset.flat,
          );
        }
        final rawGains = decoded['eqBandGains'] as List<dynamic>?;
        if (rawGains != null && rawGains.isNotEmpty) {
          _eqBandGains = rawGains
              .map((e) => (e is num ? e.toDouble() : 0.0).clamp(-15.0, 15.0))
              .toList();
        }
        final loudnessDb = decoded['loudnessBoostDb'] as num?;
        if (loudnessDb != null) {
          _loudnessBoostDb = loudnessDb.toDouble().clamp(0.0, 10.0);
        }
        final lastSongMap = decoded['lastPlayedSong'] as Map<String, dynamic>?;
        if (lastSongMap != null) {
          final s = SongModel.fromMap(lastSongMap);
          s.isLiked = isSongLiked(s.id);
          _lastSavedSong = s;
        }
        final lastPosMs = decoded['lastPositionMs'] as int?;
        if (lastPosMs != null && lastPosMs > 0) {
          _lastSavedPosition = Duration(milliseconds: lastPosMs);
        }
      }
    } catch (e) {
      debugPrint('[MusicPlayerController] Error loading settings: $e');
    }
  }

  /// Persists application settings to disk atomically.
  Future<void> _persistSettings() async {
    final file = _settingsFile;
    if (file == null) return;
    final data = <String, Object>{
      'themeMode': _themeMode.name,
      'isAutoplayEnabled': _isAutoplayEnabled,
      'isDeveloperModeEnabled': _isDeveloperModeEnabled,
      'isBetaChannelEnabled': _isBetaChannelEnabled,
      'audioQuality': _audioQuality.name,
      'appFont': _appFont.name,
      'crossfadeSeconds': _crossfadeSeconds,
      'isEqualizerEnabled': _isEqualizerEnabled,
      'eqPreset': _eqPreset.name,
      'eqBandGains': _eqBandGains,
      'loudnessBoostDb': _loudnessBoostDb,
      if (_currentSong != null) ...<String, Object>{
        'lastPlayedSong': _currentSong!.toMap(),
        'lastPositionMs': _position.inMilliseconds,
      },
    };
    await _writeJsonAtomically(file, data);
  }

  /// Exports user-configurable app preferences for Cloud Firestore backup.
  Map<String, dynamic> exportSettingsMap() {
    return <String, dynamic>{
      'themeMode': _themeMode.name,
      'isDeveloperModeEnabled': _isDeveloperModeEnabled,
      'isBetaChannelEnabled': _isBetaChannelEnabled,
      'audioQuality': _audioQuality.name,
      'appFont': _appFont.name,
      'crossfadeSeconds': _crossfadeSeconds,
      'isEqualizerEnabled': _isEqualizerEnabled,
      'eqPreset': _eqPreset.name,
      'eqBandGains': _eqBandGains,
      'loudnessBoostDb': _loudnessBoostDb,
    };
  }

  /// Applies user preferences restored from Cloud Firestore and persists locally.
  Future<void> applyCloudSettings(Map<String, dynamic> data) async {
    final String? themeName = data['themeMode']?.toString();
    if (themeName != null) {
      _themeMode = ThemeMode.values.firstWhere(
        (ThemeMode m) => m.name == themeName,
        orElse: () => ThemeMode.system,
      );
    }
    final dynamic devMode = data['isDeveloperModeEnabled'];
    if (devMode is bool) {
      _isDeveloperModeEnabled = devMode;
    }
    final dynamic beta = data['isBetaChannelEnabled'];
    if (beta is bool) {
      _isBetaChannelEnabled = beta;
      unawaited(AppUpdateService.syncPreferences(includeBeta: beta));
    }
    final String? qualityName = data['audioQuality']?.toString();
    if (qualityName != null) {
      _audioQuality = AudioQuality.values.firstWhere(
        (AudioQuality q) => q.name == qualityName,
        orElse: () => AudioQuality.high,
      );
    }
    final String? fontName = data['appFont']?.toString();
    if (fontName != null) {
      _appFont = AppFontFamily.values.firstWhere(
        (AppFontFamily f) => f.name == fontName,
        orElse: () => AppFontFamily.plusJakartaSans,
      );
    }
    final dynamic crossfade = data['crossfadeSeconds'];
    if (crossfade is num) {
      _crossfadeSeconds = crossfade.toInt().clamp(0, 12);
    }
    final dynamic eqEnabled = data['isEqualizerEnabled'];
    if (eqEnabled is bool) {
      _isEqualizerEnabled = eqEnabled;
    }
    final String? eqPresetName = data['eqPreset']?.toString();
    if (eqPresetName != null) {
      _eqPreset = EqualizerPreset.values.firstWhere(
        (EqualizerPreset p) => p.name == eqPresetName,
        orElse: () => EqualizerPreset.flat,
      );
    }
    final dynamic rawGains = data['eqBandGains'];
    if (rawGains is List && rawGains.isNotEmpty) {
      _eqBandGains = rawGains
          .map(
            (dynamic e) => (e is num ? e.toDouble() : 0.0).clamp(-15.0, 15.0),
          )
          .toList();
    }
    final dynamic loudness = data['loudnessBoostDb'];
    if (loudness is num) {
      _loudnessBoostDb = loudness.toDouble().clamp(0.0, 10.0);
    }
    await _persistSettings();
    notifyListeners();
  }

  /// Writes JSON data atomically using a temporary file to prevent corruption on unexpected termination.
  Future<void> _writeJsonAtomically(File targetFile, Object data) async {
    try {
      final tempFile = File('${targetFile.path}.tmp');
      final content = jsonEncode(data);
      await tempFile.writeAsString(content, flush: true);
      if (await targetFile.exists()) {
        await targetFile.delete();
      }
      await tempFile.rename(targetFile.path);
    } catch (e) {
      debugPrint(
        '[MusicPlayerController] Atomic write error for ${targetFile.path}: $e',
      );
    }
  }

  /// Optional callback invoked when the user explicitly toggles a like locally.
  VoidCallback? onLikedSongsChanged;

  /// Optional callback invoked when the user explicitly clears playback history.
  VoidCallback? onHistoryCleared;

  /// Replaces the local liked songs list with [cloudSongs] (used when another
  /// device pushed newer changes including unlikes).
  Future<void> replaceLikedSongsFromCloud(List<SongModel> cloudSongs) async {
    _likedSongs
      ..clear()
      ..addAll(
        cloudSongs.map((SongModel s) {
          s.isLiked = true;
          return s;
        }),
      );
    final Set<String> likedIds = _likedSongs.map((SongModel s) => s.id).toSet();
    for (final SongModel s in _history) {
      s.isLiked = likedIds.contains(s.id);
    }
    for (final SongModel s in _queue) {
      s.isLiked = likedIds.contains(s.id);
    }
    if (_currentSong != null) {
      _currentSong!.isLiked = likedIds.contains(_currentSong!.id);
    }
    await _persistLikedSongs();
    notifyListeners();
  }

  /// Replaces local playback history with [cloudSongs], capped at 150 items.
  Future<void> replaceHistoryFromCloud(List<SongModel> cloudSongs) async {
    _history
      ..clear()
      ..addAll(cloudSongs.take(150));
    await _persistHistory();
    notifyListeners();
  }

  /// Merges [cloudSongs] into the local liked songs list without duplicating
  /// existing entries by [SongModel.id], persisting and notifying if changed.
  Future<bool> mergeCloudLikedSongs(List<SongModel> cloudSongs) async {
    final Set<String> existingIds = _likedSongs
        .map((SongModel s) => s.id)
        .toSet();
    final List<SongModel> missing = cloudSongs
        .where((SongModel s) => !existingIds.contains(s.id))
        .toList();
    if (missing.isEmpty) return false;

    _likedSongs.addAll(missing);
    await _persistLikedSongs();
    notifyListeners();
    return true;
  }

  /// Merges [cloudSongs] into the local listening history without duplicating
  /// existing entries by [SongModel.id], capped at 150 items.
  Future<bool> mergeCloudHistory(List<SongModel> cloudSongs) async {
    final Set<String> existingIds = _history.map((SongModel s) => s.id).toSet();
    final List<SongModel> missing = cloudSongs
        .where((SongModel s) => !existingIds.contains(s.id))
        .toList();
    if (missing.isEmpty) return false;

    _history.addAll(missing);
    if (_history.length > 150) {
      _history.removeRange(150, _history.length);
    }
    await _persistHistory();
    notifyListeners();
    return true;
  }

  String _activeAccountKey = 'guest';

  Future<Directory> _ensureAccountDir(
    Directory docDir,
    String accountKey,
  ) async {
    final dir = Directory('${docDir.path}/accounts/$accountKey');
    await dir.create(recursive: true);
    return dir;
  }

  Future<void> _migrateLegacyAccountFile(File legacy, File target) async {
    if (!await target.exists() && await legacy.exists()) {
      await legacy.rename(target.path);
    }
  }

  void _assignAccountFiles(Directory accountDir) {
    _likedSongsFile = File('${accountDir.path}/liked_songs.json');
    _historyFile = File('${accountDir.path}/playback_history.json');
    _recentSearchesFile = File('${accountDir.path}/recent_searches.json');
    _behaviorFile = File('${accountDir.path}/user_behavior.json');
  }

  /// Switches local library, history, recent searches, behavior stats, and
  /// playlists to [accountKey] without erasing other accounts' local caches.
  /// When [mergeGuestData] is true and switching from `'guest'`, guest liked
  /// songs, history, and playlists are migrated into the signed-in account.
  Future<void> switchAccountStorage(
    String accountKey, {
    bool mergeGuestData = false,
  }) async {
    if (_activeAccountKey == accountKey && _isUserDataLoaded) return;

    final bool shouldMigrateGuest =
        mergeGuestData && _activeAccountKey == 'guest' && accountKey != 'guest';
    List<SongModel> guestLiked = const <SongModel>[];
    List<SongModel> guestHistory = const <SongModel>[];
    List<PlaylistModel> guestPlaylists = const <PlaylistModel>[];

    _behaviorDebounceTimer?.cancel();
    final File? prevBehavior = _behaviorFile;
    if (prevBehavior != null) {
      await _writeJsonAtomically(prevBehavior, behaviorTracker.toMap());
    }

    final PlaylistService? ps = _playlistService;
    if (shouldMigrateGuest) {
      guestLiked = List<SongModel>.from(_likedSongs);
      guestHistory = List<SongModel>.from(_history);
      guestPlaylists = List<PlaylistModel>.from(
        ps?.playlists ?? const <PlaylistModel>[],
      );
      _likedSongs.clear();
      _history.clear();
      _recentSearches.clear();
      await _persistLikedSongs();
      await _persistHistory();
      await _persistRecentSearches();
      await ps?.clearAllPlaylists();
    }

    _activeAccountKey = accountKey;
    final docDir = await getApplicationDocumentsDirectory();
    final accountDir = await _ensureAccountDir(docDir, _activeAccountKey);
    _assignAccountFiles(accountDir);

    if (!shouldMigrateGuest) {
      await stop();
      _currentSong = null;
      _lastSavedSong = null;
      _queue.clear();
      _currentIndex = -1;
      _duration = Duration.zero;
      _bufferedPosition = Duration.zero;
      bufferedPositionNotifier.value = Duration.zero;
    }

    _likedSongs.clear();
    _history.clear();
    _recentSearches.clear();
    behaviorTracker.reset();

    await Future.wait<void>(<Future<void>>[
      _loadLikedSongs(),
      _loadHistory(),
      _loadRecentSearches(),
      _loadBehavior(),
      if (ps != null) ps.switchAccount(accountKey),
    ]);

    if (shouldMigrateGuest) {
      if (guestLiked.isNotEmpty) {
        await mergeCloudLikedSongs(guestLiked);
      }
      if (guestHistory.isNotEmpty) {
        await mergeCloudHistory(guestHistory);
      }
      if (ps != null && guestPlaylists.isNotEmpty) {
        for (final PlaylistModel pl in guestPlaylists) {
          await ps.upsertCloudPlaylist(pl);
        }
      }
    }

    notifyListeners();
  }

  /// Clears all user-scoped local library data (liked songs, history,
  /// playlists, and behavior stats) when switching to a different account.
  Future<void> clearLocalAccountData() async {
    _likedSongs.clear();
    _history.clear();
    await _persistLikedSongs();
    await _persistHistory();
    await _playlistService?.clearAllPlaylists();
    behaviorTracker.reset();
    final File? bFile = _behaviorFile;
    if (bFile != null) {
      await _writeJsonAtomically(bFile, behaviorTracker.toMap());
    }
    notifyListeners();
  }

  @override
  void dispose() {
    AudioRouteService.instance.currentRouteNotifier.removeListener(
      _handleAudioRouteChanged,
    );
    _noisySubscription?.cancel();
    _interruptionSubscription?.cancel();
    _crossfadeTimer?.cancel();
    for (final sub in _playerSubscriptions) {
      sub.cancel();
    }
    _playerSubscriptions.clear();
    _behaviorDebounceTimer?.cancel();
    final bFile = _behaviorFile;
    if (bFile != null) {
      _writeJsonAtomically(bFile, behaviorTracker.toMap());
    }
    _offlineService?.removeListener(notifyListeners);
    _playlistService?.removeListener(notifyListeners);
    _sleepTimer?.cancel();
    _sleepTicker?.cancel();
    sleepTimerRemainingNotifier.dispose();
    _playerA.dispose();
    _playerB.dispose();
    _extractor.close();
    unawaited(_audioProxy.dispose());
    positionNotifier.dispose();
    bufferedPositionNotifier.dispose();
    super.dispose();
  }
}
