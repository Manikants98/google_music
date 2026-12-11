import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import 'audio_quality.dart';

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
      : YoutubeExplode();

  /// Active audio quality preference.
  AudioQuality _audioQuality = AudioQuality.high;

  /// Latest measured manifest extraction latency in milliseconds.
  int _lastExtractionMs = 0;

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
      await getCandidateStreamUrls(videoId);
    } catch (_) {}
  }

  /// Extracts multiple candidate stream URLs for a video, ordered by playback reliability.
  Future<List<String>> getCandidateStreamUrls(
    String videoId, {
    bool forceRefresh = false,
  }) async {
    if (videoId.isEmpty) return <String>[];

    if (forceRefresh) {
      _cache.remove(videoId);
    }

    final cached = _cache[videoId];
    if (cached != null && cached.isValid) {
      return cached.candidateUrls;
    }

    final inFlight = _inFlight[videoId];
    if (inFlight != null) {
      return inFlight;
    }

    final task = _extractCandidatesInternal(videoId);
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
  Future<List<String>> _extractCandidatesInternal(String videoId) async {
    await _refreshNetworkCondition();
    final sw = Stopwatch()..start();
    final bool isApple = !kIsWeb && (Platform.isIOS || Platform.isMacOS);

    /// Tier 1: On Apple devices prefer native iOS client (AAC/M4A for AVPlayer);
    /// elsewhere use fast-path default extraction with watch page bypass.
    try {
      final manifest = await _client.videos.streamsClient
          .getManifest(
            videoId,
            ytClients: isApple
                ? <YoutubeApiClient>[YoutubeApiClient.ios]
                : null,
            requireWatchPage: false,
          )
          .timeout(const Duration(seconds: 6));
      _lastExtractionMs = sw.elapsedMilliseconds;

      final candidates = _extractCandidateUrls(manifest);
      if (candidates.isNotEmpty) {
        _cache[videoId] = StreamCacheEntry(
          candidateUrls: candidates,
          extractedAt: DateTime.now(),
        );
        return candidates;
      }
    } catch (_) {}

    /// Tier 2: Android VR client (clean direct AAC/M4A streams without PO Token).
    try {
      final manifest = await _client.videos.streamsClient
          .getManifest(
            videoId,
            ytClients: <YoutubeApiClient>[YoutubeApiClient.androidVr],
            requireWatchPage: false,
          )
          .timeout(const Duration(seconds: 8));
      _lastExtractionMs = sw.elapsedMilliseconds;

      final candidates = _extractCandidateUrls(manifest);
      if (candidates.isNotEmpty) {
        _cache[videoId] = StreamCacheEntry(
          candidateUrls: candidates,
          extractedAt: DateTime.now(),
        );
        return candidates;
      }
    } catch (_) {}

    /// Tier 3: Standard web/default client extraction.
    try {
      final manifest = await _client.videos.streamsClient
          .getManifest(videoId)
          .timeout(const Duration(seconds: 10));
      _lastExtractionMs = sw.elapsedMilliseconds;

      final candidates = _extractCandidateUrls(manifest);
      if (candidates.isNotEmpty) {
        _cache[videoId] = StreamCacheEntry(
          candidateUrls: candidates,
          extractedAt: DateTime.now(),
        );
        return candidates;
      }
    } catch (_) {}

    /// Tier 4: Android client fallback.
    try {
      final manifest = await _client.videos.streamsClient
          .getManifest(
            videoId,
            ytClients: <YoutubeApiClient>[YoutubeApiClient.android],
          )
          .timeout(const Duration(seconds: 10));
      _lastExtractionMs = sw.elapsedMilliseconds;

      final candidates = _extractCandidateUrls(manifest);
      if (candidates.isNotEmpty) {
        _cache[videoId] = StreamCacheEntry(
          candidateUrls: candidates,
          extractedAt: DateTime.now(),
        );
        return candidates;
      }
    } catch (_) {}

    return <String>[];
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
    final results = <String>[];

    final aacStreams = manifest.audioOnly
        .where((s) => s.container.name.toLowerCase() == 'mp4')
        .toList();
    // AVFoundation (iOS / macOS) does not support WebM/Opus audio containers.
    final bool isApple = !kIsWeb && (Platform.isIOS || Platform.isMacOS);
    final opusStreams = isApple
        ? <AudioOnlyStreamInfo>[]
        : manifest.audioOnly
            .where((s) => s.container.name.toLowerCase() != 'mp4')
            .toList();

    final effectiveQuality = _resolveEffectiveQuality();
    switch (effectiveQuality) {
      case AudioQuality.low:
        // Prioritize lightweight streams (~50-96 kbps Opus/AAC)
        if (opusStreams.isNotEmpty) {
          final lowOpus = opusStreams.sortByBitrate().first.url.toString();
          results.add(lowOpus);
        }
        if (aacStreams.isNotEmpty) {
          final lowAac = aacStreams.sortByBitrate().first.url.toString();
          if (!results.contains(lowAac)) results.add(lowAac);
        }
        // Add higher bitrate as fallback
        if (aacStreams.isNotEmpty) {
          final bestAac = aacStreams.withHighestBitrate().url.toString();
          if (!results.contains(bestAac)) results.add(bestAac);
        }
        break;

      case AudioQuality.normal:
        // Prioritize standard 128-160 kbps AAC/Opus
        if (aacStreams.isNotEmpty) {
          final standardAac = aacStreams.sortByBitrate().first.url.toString();
          results.add(standardAac);
        }
        if (opusStreams.isNotEmpty) {
          final bestOpus = opusStreams.withHighestBitrate().url.toString();
          if (!results.contains(bestOpus)) results.add(bestOpus);
        }
        break;

      case AudioQuality.auto:
      case AudioQuality.high:
        // Prioritize highest bitrate available (AAC 256 / Opus high)
        if (aacStreams.isNotEmpty) {
          final bestAac = aacStreams.withHighestBitrate().url.toString();
          results.add(bestAac);
        }
        if (opusStreams.isNotEmpty) {
          final bestOpus = opusStreams.withHighestBitrate().url.toString();
          if (!results.contains(bestOpus)) results.add(bestOpus);
        }
        if (opusStreams.length > 1) {
          final fastLowOpus = opusStreams.sortByBitrate().first.url.toString();
          if (!results.contains(fastLowOpus)) results.add(fastLowOpus);
        }
        break;
    }

    /// Muxed MP4 video+audio fallback (extremely resilient against 403 errors).
    if (manifest.muxed.isNotEmpty) {
      final bestMuxed = manifest.muxed.sortByBitrate().last.url.toString();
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
  }
}
