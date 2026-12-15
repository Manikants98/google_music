import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import '../auth/youtube_cookie_service.dart';
import 'audio_quality.dart';
import 'webview_stream_resolver.dart';

class _AuthenticatedYoutubeClient extends http.BaseClient {
  final http.Client _inner = http.Client();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final host = request.url.host.toLowerCase();
    final isYoutube =
        host == 'youtube.com' ||
        host.endsWith('.youtube.com') ||
        host == 'youtu.be';
    if (isYoutube && YouTubeCookieService.instance.hasSession) {
      bool attachBrowserAuth = true;
      if (request is http.Request && request.method.toUpperCase() == 'POST') {
        final body = request.body;
        if (body.contains('"clientName":"ANDROID') ||
            body.contains('"clientName": "ANDROID') ||
            body.contains('"clientName":"IOS"') ||
            body.contains('"clientName": "IOS"')) {
          attachBrowserAuth = false;
        }
      }
      if (attachBrowserAuth) {
        final cookie = YouTubeCookieService.instance.cookieHeader;
        if (cookie != null && cookie.isNotEmpty) {
          request.headers['Cookie'] = cookie;
        }
        final auth = YouTubeCookieService.instance.buildSapisidHash();
        if (auth != null) {
          request.headers['Authorization'] = auth;
          request.headers['Origin'] = 'https://www.youtube.com';
          request.headers['X-Origin'] = 'https://www.youtube.com';
          request.headers['X-Goog-AuthUser'] = '0';
        }
      }
    }
    if (host.endsWith('googlevideo.com')) {
      final client = request.url.queryParameters['c']?.toUpperCase();
      if (client != null && client.startsWith('ANDROID')) {
        request.headers['User-Agent'] =
            'com.google.android.youtube/20.10.38 (Linux; U; Android 11) gzip';
      } else if (client == 'IOS') {
        request.headers['User-Agent'] =
            'com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)';
      }
    }
    return _inner.send(request);
  }

  @override
  void close() {
    _inner.close();
  }
}

class _WebYoutubeProxyClient extends http.BaseClient {
  final http.Client _inner = http.Client();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final String host = request.url.host.toLowerCase();
    final bool isYoutube =
        host == 'youtube.com' ||
        host.endsWith('.youtube.com') ||
        host == 'youtu.be';
    if (!isYoutube) {
      if (host.endsWith('googlevideo.com')) {
      final client = request.url.queryParameters['c']?.toUpperCase();
      if (client != null && client.startsWith('ANDROID')) {
        request.headers['User-Agent'] =
            'com.google.android.youtube/20.10.38 (Linux; U; Android 11) gzip';
      } else if (client == 'IOS') {
        request.headers['User-Agent'] =
            'com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)';
      }
    }
    return _inner.send(request);
    }

    String? bodyText;
    if (request is http.Request) {
      bodyText = request.body;
    } else {
      final List<int> bytes = await request.finalize().toBytes();
      if (bytes.isNotEmpty) {
        bodyText = utf8.decode(bytes, allowMalformed: true);
      }
    }

    final http.Request proxyReq = http.Request(
      'POST',
      Uri.parse('/api/web_fetch'),
    );
    proxyReq.headers['Content-Type'] = 'application/json';
    proxyReq.body = jsonEncode(<String, dynamic>{
      'url': request.url.toString(),
      'method': request.method,
      'headers': request.headers,
      'body': bodyText,
    });
    return _inner.send(proxyReq);
  }

  @override
  void close() {
    _inner.close();
  }
}

/// Cache entry holding stream URL candidates and extraction timestamp.
class StreamCacheEntry {
  /// Ordered list of candidate stream URLs (highest quality audio first, muxed fallback last).
  final List<String> candidateUrls;

  /// Timestamp when URLs were extracted.
  final DateTime extractedAt;

  /// Creates cache record.
  const StreamCacheEntry({
    required this.candidateUrls,
    required this.extractedAt,
  });

  /// Primary direct playable audio URL.
  String get url => candidateUrls.isNotEmpty ? candidateUrls.first : '';

  /// Whether the cached stream URL is still valid (under 5 hours old).
  bool get isValid =>
      candidateUrls.isNotEmpty &&
      DateTime.now().difference(extractedAt).inHours < 5;
}

/// Extractor service retrieving direct high-bitrate audio streams.
class AudioStreamExtractor {
  static const MethodChannel _networkChannel = MethodChannel(
    'com.mkx.google_music/download_notification',
  );

  /// YoutubeExplode instance for parsing media manifests.
  final YoutubeExplode _client = kIsWeb
      ? YoutubeExplode(httpClient: YoutubeHttpClient(_WebYoutubeProxyClient()))
      : YoutubeExplode(
          httpClient: YoutubeHttpClient(_AuthenticatedYoutubeClient()),
        );

  /// Direct HTTP client for fast Innertube player requests (bypasses
  /// youtube_explode_dart's unauthenticated HEAD pre-check that triggers 403).
  final http.Client _directHttp =
      kIsWeb ? _WebYoutubeProxyClient() : http.Client();

  /// Active audio quality preference.
  AudioQuality _audioQuality = AudioQuality.high;

  /// Latest measured manifest extraction latency in milliseconds.
  int _lastExtractionMs = 0;

  /// Latest extraction error message when all client tiers fail.
  String? _lastExtractionError;

  /// Whether any tier in the latest extraction hit a YouTube bot-check or 403 wall.
  bool _sawAuthOrBotError = false;

  /// Remembered per-session preference to skip failing c=ANDROID URLs after a 403 fallback.
  bool _preferWebViewForSession = false;

  /// Latest extraction error message, if any.
  String? get lastExtractionError => _lastExtractionError;

  /// Whether the latest extraction error indicates a YouTube bot-check or auth wall.
  bool get lastErrorRequiresYouTubeSignIn => _sawAuthOrBotError;

  /// Cached Android network condition ('wifi', 'cellular', 'slow', 'unknown').
  String _cachedNetworkCondition = 'unknown';

  /// Timestamp of last native network condition check.
  DateTime _lastNetworkCheck = DateTime.fromMillisecondsSinceEpoch(0);

  /// Active audio quality preference.
  AudioQuality get audioQuality => _audioQuality;

  /// Sets active audio quality preference and invalidates cache if changed.
  set audioQuality(AudioQuality quality) {
    if (_audioQuality != quality) {
      _audioQuality = quality;
      clearCache();
    }
  }

  /// In-memory cache mapping video ID to cached stream entries.
  final Map<String, StreamCacheEntry> _cache = <String, StreamCacheEntry>{};

  /// In-flight de-duplication map for ongoing stream extraction tasks.
  final Map<String, Future<List<String>>> _inFlight =
      <String, Future<List<String>>>{};

  /// Clears in-memory stream URL cache and extracted manifests.
  void clearCache() {
    _cache.clear();
    _inFlight.clear();
  }

  /// Invalidates cached URL for a video (useful after 403 or network errors).
  void invalidate(String videoId) {
    _cache.remove(videoId);
    _inFlight.remove(videoId);
  }

  /// Returns cached candidate URLs synchronously if available and still valid.
  List<String>? getCachedCandidateUrls(String videoId) {
    final cached = _cache[videoId];
    if (cached != null && cached.isValid) {
      return cached.candidateUrls;
    }
    return null;
  }

  /// Silently pre-fetches and caches direct stream URLs for upcoming tracks in queue.
  Future<void> prefetch(String videoId) async {
    if (videoId.isEmpty) return;
    final cached = _cache[videoId];
    if (cached != null && cached.isValid) return;
    if (_inFlight.containsKey(videoId)) return;
    try {
      await getCandidateStreamUrls(videoId, allowWebView: false);
    } catch (_) {}
  }

  /// Extracts multiple candidate stream URLs for a video, ordered by playback reliability.
  Future<List<String>> getCandidateStreamUrls(
    String videoId, {
    bool forceRefresh = false,
    bool preferWebView = false,
    bool allowWebView = true,
  }) async {
    if (videoId.isEmpty) return <String>[];

    if (forceRefresh || preferWebView) {
      _cache.remove(videoId);
    }

    final cached = _cache[videoId];
    if (cached != null && cached.isValid) {
      return cached.candidateUrls;
    }

    if (!preferWebView) {
      final inFlight = _inFlight[videoId];
      if (inFlight != null) {
        return inFlight;
      }
    }

    final task = _extractCandidatesInternal(
      videoId,
      preferWebView: preferWebView,
      allowWebView: allowWebView,
    );
    _inFlight[videoId] = task;
    try {
      final result = await task;
      return result;
    } finally {
      _inFlight.remove(videoId);
    }
  }

  /// Refreshes native network condition on Android (throttled to every 15s).
  Future<void> _refreshNetworkCondition() async {
    if (kIsWeb || !Platform.isAndroid) return;
    if (DateTime.now().difference(_lastNetworkCheck).inSeconds < 15) return;
    _lastNetworkCheck = DateTime.now();
    try {
      final result = await _networkChannel
          .invokeMethod<String>('getNetworkCondition')
          .timeout(const Duration(milliseconds: 400));
      if (result != null && result.isNotEmpty) {
        _cachedNetworkCondition = result;
      }
    } catch (_) {}
  }

  /// Resolves [AudioQuality.auto] to a concrete tier using network type and latency.
  AudioQuality _resolveEffectiveQuality() {
    if (_audioQuality != AudioQuality.auto) {
      return _audioQuality;
    }
    if (_cachedNetworkCondition == 'slow' || _lastExtractionMs > 2500) {
      return AudioQuality.low;
    }
    if (_cachedNetworkCondition == 'cellular' || _lastExtractionMs > 1100) {
      return AudioQuality.normal;
    }
    return AudioQuality.high;
  }

  /// Internal tiered manifest extraction pipeline.
  Future<List<String>> _extractCandidatesInternal(
    String videoId, {
    bool preferWebView = false,
    bool allowWebView = true,
  }) async {
    await _refreshNetworkCondition();
    final sw = Stopwatch()..start();
    _lastExtractionError = null;
    _sawAuthOrBotError = false;

    final bool useWebViewFirst =
        allowWebView &&
        (preferWebView ||
            (_preferWebViewForSession &&
                !kIsWeb &&
                Platform.isAndroid &&
                YouTubeCookieService.instance.hasSession));

    if (useWebViewFirst && !kIsWeb && Platform.isAndroid) {
      debugPrint(
        '[StreamExtractor] $videoId trying webview_auth '
        '(hasSession=${YouTubeCookieService.instance.hasSession})',
      );
      final webUrl = await WebViewStreamResolver.instance.resolveStreamUrl(
        videoId,
      );
      if (webUrl != null && webUrl.isNotEmpty) {
        if (preferWebView) {
          _preferWebViewForSession = true;
        }
        _lastExtractionMs = sw.elapsedMilliseconds;
        debugPrint(
          '[StreamExtractor] $videoId resolved via webview_auth (fallback) '
          'in ${_lastExtractionMs}ms',
        );
        final candidates = <String>[webUrl];
        _cache[videoId] = StreamCacheEntry(
          candidateUrls: candidates,
          extractedAt: DateTime.now(),
        );
        return candidates;
      }
      final wvErr = WebViewStreamResolver.instance.lastError;
      if (wvErr != null && wvErr.isNotEmpty) {
        _lastExtractionError = 'webview_auth: $wvErr';
        if (wvErr.contains('LOGIN_REQUIRED')) {
          _sawAuthOrBotError = true;
        }
        debugPrint('[StreamExtractor] $videoId webview_auth failed: $wvErr');
      }
      if (preferWebView) {
        return <String>[];
      }
    }

    final bool isApple = !kIsWeb && (Platform.isIOS || Platform.isMacOS);

    final directClients = isApple
        ? <YoutubeApiClient>[
            YoutubeApiClient.ios,
            YoutubeApiClient.androidSdkless,
          ]
        : <YoutubeApiClient>[
            YoutubeApiClient.androidSdkless,
            YoutubeApiClient.ios,
          ];
    for (final ytClient in directClients) {
      final candidates = await _fetchInnertubeCandidates(
        videoId,
        ytClient,
        timeout: const Duration(seconds: 6),
      );
      if (candidates.isNotEmpty) {
        _lastExtractionMs = sw.elapsedMilliseconds;
        _cache[videoId] = StreamCacheEntry(
          candidateUrls: candidates,
          extractedAt: DateTime.now(),
        );
        return candidates;
      }
    }

    final tiers =
        <
          ({
            String label,
            List<YoutubeApiClient> clients,
            bool requireWatchPage,
            Duration timeout,
          })
        >[
          (
            label: 'androidVr',
            clients: <YoutubeApiClient>[YoutubeApiClient.androidVr],
            requireWatchPage: false,
            timeout: const Duration(seconds: 6),
          ),
        ];

    for (final tier in tiers) {
      try {
        final manifest = await _client.videos.streamsClient
            .getManifest(
              videoId,
              ytClients: tier.clients,
              requireWatchPage: tier.requireWatchPage,
            )
            .timeout(tier.timeout);
        _lastExtractionMs = sw.elapsedMilliseconds;

        final candidates = _extractCandidateUrls(manifest);
        if (candidates.isNotEmpty) {
          debugPrint(
            '[StreamExtractor] $videoId resolved via ${tier.label} '
            '(${candidates.length} URLs in ${_lastExtractionMs}ms)',
          );
          _cache[videoId] = StreamCacheEntry(
            candidateUrls: candidates,
            extractedAt: DateTime.now(),
          );
          return candidates;
        }
        _lastExtractionError = '${tier.label}: empty manifest';
        debugPrint(
          '[StreamExtractor] $videoId ${tier.label} returned empty manifest',
        );
      } catch (e) {
        _lastExtractionError = '${tier.label}: $e';
        final lower = e.toString().toLowerCase();
        if (lower.contains('sign in to confirm') ||
            lower.contains('login_required') ||
            lower.contains('not a bot') ||
            lower.contains('403')) {
          _sawAuthOrBotError = true;
        }
        debugPrint('[StreamExtractor] $videoId ${tier.label} failed: $e');
      }
    }

    if (!kIsWeb &&
        Platform.isAndroid &&
        YouTubeCookieService.instance.hasSession) {
      final webUrl = await WebViewStreamResolver.instance.resolveStreamUrl(
        videoId,
      );
      if (webUrl != null && webUrl.isNotEmpty) {
        _lastExtractionMs = sw.elapsedMilliseconds;
        debugPrint(
          '[StreamExtractor] $videoId resolved via webview_auth '
          'in ${_lastExtractionMs}ms',
        );
        final candidates = <String>[webUrl];
        _cache[videoId] = StreamCacheEntry(
          candidateUrls: candidates,
          extractedAt: DateTime.now(),
        );
        return candidates;
      }
      final wvErr = WebViewStreamResolver.instance.lastError;
      if (wvErr != null && wvErr.isNotEmpty) {
        _lastExtractionError = 'webview_auth: $wvErr';
        if (wvErr.contains('LOGIN_REQUIRED')) {
          _sawAuthOrBotError = true;
        }
        debugPrint('[StreamExtractor] $videoId webview_auth failed: $wvErr');
      }
    }

    return <String>[];
  }

  /// Fetches and ranks stream URLs directly from Innertube `/youtubei/v1/player`.
  Future<List<String>> _fetchInnertubeCandidates(
    String videoId,
    YoutubeApiClient ytClient, {
    required Duration timeout,
  }) async {
    try {
      final clientMap =
          ytClient.payload['context']?['client'] as Map<String, dynamic>?;
      final userAgent = clientMap?['userAgent'] as String?;
      final headers = <String, String>{
        'Content-Type': 'application/json',
        ...ytClient.headers,
        if (userAgent != null && userAgent.isNotEmpty) 'User-Agent': userAgent,
      };
      final body = jsonEncode(<String, dynamic>{
        ...ytClient.payload,
        'videoId': videoId,
      });

      final response = await _directHttp
          .post(Uri.parse(ytClient.apiUrl), headers: headers, body: body)
          .timeout(timeout);
      if (response.statusCode != 200) return <String>[];

      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) return <String>[];
      final streamingData = decoded['streamingData'];
      if (streamingData is! Map<String, dynamic>) return <String>[];

      final aacStreams = <_StreamCandidate>[];
      final opusStreams = <_StreamCandidate>[];
      final muxedStreams = <_StreamCandidate>[];

      final adaptive = streamingData['adaptiveFormats'];
      if (adaptive is List) {
        for (final item in adaptive) {
          if (item is! Map<String, dynamic>) continue;
          final url = item['url'] as String?;
          final mime = (item['mimeType'] as String? ?? '').toLowerCase();
          if (url == null || url.isEmpty || !mime.startsWith('audio/')) {
            continue;
          }
          final bitrate = (item['bitrate'] as num?)?.toInt() ?? 0;
          final candidate = _StreamCandidate(url: url, bitrate: bitrate);
          if (mime.contains('audio/mp4')) {
            aacStreams.add(candidate);
          } else {
            opusStreams.add(candidate);
          }
        }
      }

      final formats = streamingData['formats'];
      if (formats is List) {
        for (final item in formats) {
          if (item is! Map<String, dynamic>) continue;
          final url = item['url'] as String?;
          if (url == null || url.isEmpty) continue;
          final bitrate = (item['bitrate'] as num?)?.toInt() ?? 0;
          muxedStreams.add(_StreamCandidate(url: url, bitrate: bitrate));
        }
      }

      return _rankCandidateUrls(
        aacStreams: aacStreams,
        opusStreams: opusStreams,
        muxedStreams: muxedStreams,
      );
    } catch (_) {
      return <String>[];
    }
  }

  /// Extracts the direct audio playback URL for a YouTube video ID.
  Future<String?> getAudioStreamUrl(
    String videoId, {
    bool forceRefresh = false,
  }) async {
    final candidates = await getCandidateStreamUrls(
      videoId,
      forceRefresh: forceRefresh,
    );
    return candidates.isNotEmpty ? candidates.first : null;
  }

  /// Extracts candidate playback URLs ordered by quality preference and buffer responsiveness.
  List<String> _extractCandidateUrls(StreamManifest manifest) {
    final aacStreams = manifest.audioOnly
        .where((s) => s.container.name.toLowerCase() == 'mp4')
        .map(
          (s) => _StreamCandidate(
            url: s.url.toString(),
            bitrate: s.bitrate.bitsPerSecond,
          ),
        )
        .toList();
    final opusStreams = manifest.audioOnly
        .where((s) => s.container.name.toLowerCase() != 'mp4')
        .map(
          (s) => _StreamCandidate(
            url: s.url.toString(),
            bitrate: s.bitrate.bitsPerSecond,
          ),
        )
        .toList();
    final muxedStreams = manifest.muxed
        .map(
          (s) => _StreamCandidate(
            url: s.url.toString(),
            bitrate: s.bitrate.bitsPerSecond,
          ),
        )
        .toList();

    return _rankCandidateUrls(
      aacStreams: aacStreams,
      opusStreams: opusStreams,
      muxedStreams: muxedStreams,
    );
  }

  /// Ranks candidate audio/muxed streams by active quality tier and platform support.
  List<String> _rankCandidateUrls({
    required List<_StreamCandidate> aacStreams,
    required List<_StreamCandidate> opusStreams,
    required List<_StreamCandidate> muxedStreams,
  }) {
    final results = <String>[];

    // AVFoundation (iOS / macOS) does not support WebM/Opus audio containers.
    final bool isApple = !kIsWeb && (Platform.isIOS || Platform.isMacOS);
    final sortedAac = List<_StreamCandidate>.from(aacStreams)
      ..sort((a, b) => a.bitrate.compareTo(b.bitrate));
    final sortedOpus = isApple
        ? <_StreamCandidate>[]
        : (List<_StreamCandidate>.from(opusStreams)
            ..sort((a, b) => a.bitrate.compareTo(b.bitrate)));
    final sortedMuxed = List<_StreamCandidate>.from(muxedStreams)
      ..sort((a, b) => a.bitrate.compareTo(b.bitrate));

    final effectiveQuality = _resolveEffectiveQuality();
    switch (effectiveQuality) {
      case AudioQuality.low:
        // Prioritize lightweight streams (~50-96 kbps Opus/AAC)
        if (sortedOpus.isNotEmpty) {
          results.add(sortedOpus.first.url);
        }
        if (sortedAac.isNotEmpty) {
          final lowAac = sortedAac.first.url;
          if (!results.contains(lowAac)) results.add(lowAac);
        }
        if (sortedAac.isNotEmpty) {
          final bestAac = sortedAac.last.url;
          if (!results.contains(bestAac)) results.add(bestAac);
        }
        break;

      case AudioQuality.normal:
        // Prioritize standard 128-160 kbps AAC/Opus
        if (sortedAac.isNotEmpty) {
          results.add(sortedAac.first.url);
        }
        if (sortedOpus.isNotEmpty) {
          final bestOpus = sortedOpus.last.url;
          if (!results.contains(bestOpus)) results.add(bestOpus);
        }
        break;

      case AudioQuality.auto:
      case AudioQuality.high:
        // Prioritize highest bitrate available (AAC 256 / Opus high)
        if (sortedAac.isNotEmpty) {
          results.add(sortedAac.last.url);
          if (sortedAac.length > 1) {
            final lowAac = sortedAac.first.url;
            if (!results.contains(lowAac)) results.add(lowAac);
          }
        }
        if (sortedOpus.isNotEmpty) {
          final bestOpus = sortedOpus.last.url;
          if (!results.contains(bestOpus)) results.add(bestOpus);
        }
        if (sortedOpus.length > 1) {
          final fastLowOpus = sortedOpus.first.url;
          if (!results.contains(fastLowOpus)) results.add(fastLowOpus);
        }
        break;
    }

    /// Muxed MP4 video+audio fallback (extremely resilient against 403 errors).
    if (sortedMuxed.isNotEmpty) {
      final bestMuxed = sortedMuxed.last.url;
      if (!results.contains(bestMuxed)) {
        results.add(bestMuxed);
      }
    }

    if (kIsWeb) {
      return results
          .map(
            (String u) =>
                '/api/audio_stream?url=${Uri.encodeQueryComponent(u)}',
          )
          .toList();
    }
    return results;
  }

  /// Closes internal network resources.
  void close() {
    _client.close();
    _directHttp.close();
  }
}

class _StreamCandidate {
  final String url;
  final int bitrate;

  const _StreamCandidate({required this.url, required this.bitrate});
}
