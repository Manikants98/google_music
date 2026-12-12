import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/js_challenge.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import 'audio_quality.dart';
import 'po_token_service.dart';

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

  /// Direct HTTP client for fast Innertube player requests (bypasses
  /// youtube_explode_dart's unauthenticated HEAD pre-check that triggers 403).
  final http.Client _directHttp =
      kIsWeb ? _WebYoutubeProxyClient() : http.Client();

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

  String? _cachedPlayerJsUrl;
  int? _cachedSts;
  DateTime _playerMetaFetchedAt = DateTime.fromMillisecondsSinceEpoch(0);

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
    unawaited(_refreshNetworkCondition());
    final sw = Stopwatch()..start();
    final bool isApple = !kIsWeb && (Platform.isIOS || Platform.isMacOS);

    /// Tier 0: MWEB with WebView BotGuard PO Token + EJS challenge solver.
    /// Plays full tracks past 1 MB without GVS 403 restrictions.
    if (!kIsWeb && (Platform.isIOS || Platform.isAndroid)) {
      final mwebCandidates = await _fetchMwebWithPoToken(videoId);
      if (mwebCandidates.isNotEmpty) {
        _lastExtractionMs = sw.elapsedMilliseconds;
        _cache[videoId] = StreamCacheEntry(
          candidateUrls: mwebCandidates,
          extractedAt: DateTime.now(),
        );
        return mwebCandidates;
      }
    }

    /// Tier 1: Direct Innertube /youtubei/v1/player (IOS / ANDROID_SDKless).
    /// Bypasses youtube_explode_dart's HEAD pre-check without User-Agent that
    /// YouTube CDN rejects with 403.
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
        timeout: const Duration(seconds: 4),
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

    /// Tier 2: Android VR client via youtube_explode_dart.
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

    /// Tier 4: TV client fallback.
    try {
      final manifest = await _client.videos.streamsClient
          .getManifest(
            videoId,
            ytClients: <YoutubeApiClient>[YoutubeApiClient.tv],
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

  /// Ensures cached `base.js` URL and `signatureTimestamp` (`STS`) for MWEB.
  Future<(String, int)?> _ensurePlayerMeta(String videoId) async {
    if (_cachedPlayerJsUrl != null &&
        _cachedSts != null &&
        DateTime.now().difference(_playerMetaFetchedAt).inHours < 6) {
      return (_cachedPlayerJsUrl!, _cachedSts!);
    }
    try {
      const mwebUa =
          'Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1';
      final pageRes = await _directHttp
          .get(
            Uri.parse('https://www.youtube.com/embed/$videoId'),
            headers: <String, String>{'User-Agent': mwebUa},
          )
          .timeout(const Duration(seconds: 5));
      if (pageRes.statusCode != 200) return null;

      final jsMatch = RegExp(r'"jsUrl":"([^"]+)"').firstMatch(pageRes.body);
      if (jsMatch == null) return null;
      final jsUrl = 'https://www.youtube.com${jsMatch.group(1)!}';

      int? sts;
      final stsMatch = RegExp(r'"STS":(\d+)').firstMatch(pageRes.body);
      if (stsMatch != null) {
        sts = int.tryParse(stsMatch.group(1)!);
      }
      if (sts == null) {
        final jsRes = await _directHttp
            .get(Uri.parse(jsUrl))
            .timeout(const Duration(seconds: 5));
        final sigMatch = RegExp(r'signatureTimestamp:(\d+)').firstMatch(jsRes.body);
        if (sigMatch != null) {
          sts = int.tryParse(sigMatch.group(1)!);
        }
      }
      if (sts == null) return null;

      _cachedPlayerJsUrl = jsUrl;
      _cachedSts = sts;
      _playerMetaFetchedAt = DateTime.now();
      return (jsUrl, sts);
    } catch (_) {
      return null;
    }
  }

  /// Extracts stream URLs using `MWEB` + BotGuard PO Token + WebView EJS solver.
  Future<List<String>> _fetchMwebWithPoToken(String videoId) async {
    try {
      final session = await PoTokenService.instance.getSession(
        timeout: const Duration(seconds: 6),
      );
      if (session == null || session.poToken.isEmpty) return <String>[];

      final meta = await _ensurePlayerMeta(videoId);
      if (meta == null) return <String>[];
      final (playerUrl, sts) = meta;

      const mwebUa =
          'Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1';
      final payload = <String, dynamic>{
        'context': <String, dynamic>{
          'client': <String, dynamic>{
            'clientName': 'MWEB',
            'clientVersion': '2.20250310.01.00',
            'hl': 'en',
            'gl': 'US',
            'timeZone': 'UTC',
            'utcOffsetMinutes': 0,
            if (session.visitorData.isNotEmpty)
              'visitorData': session.visitorData,
          },
        },
        'videoId': videoId,
        'playbackContext': <String, dynamic>{
          'contentPlaybackContext': <String, dynamic>{
            'signatureTimestamp': sts,
          },
        },
        'serviceIntegrityDimensions': <String, dynamic>{
          'poToken': session.poToken,
        },
        'contentCheckOk': true,
        'racyCheckOk': true,
      };

      final headers = <String, String>{
        'Content-Type': 'application/json',
        'User-Agent': mwebUa,
        if (session.visitorData.isNotEmpty)
          'X-Goog-Visitor-Id': session.visitorData,
      };

      final response = await _directHttp
          .post(
            Uri.parse('https://www.youtube.com/youtubei/v1/player?prettyPrint=false'),
            headers: headers,
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 5));
      if (response.statusCode != 200) return <String>[];

      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) return <String>[];
      final streamingData = decoded['streamingData'];
      if (streamingData is! Map<String, dynamic>) return <String>[];

      final rawItems = <({Map<String, dynamic> item, bool isMuxed})>[];
      final adaptive = streamingData['adaptiveFormats'];
      if (adaptive is List) {
        for (final item in adaptive) {
          if (item is Map<String, dynamic>) {
            final mime = (item['mimeType'] as String? ?? '').toLowerCase();
            if (mime.startsWith('audio/')) {
              rawItems.add((item: item, isMuxed: false));
            }
          }
        }
      }
      final formats = streamingData['formats'];
      if (formats is List) {
        for (final item in formats) {
          if (item is Map<String, dynamic>) {
            rawItems.add((item: item, isMuxed: true));
          }
        }
      }
      if (rawItems.isEmpty) return <String>[];

      // Collect sig and n challenges across formats for bulk WebView solving.
      final sigSet = <String>{};
      final nSet = <String>{};
      final parsedItems = <({
        Uri uri,
        String? sig,
        String sp,
        String? n,
        String mime,
        int bitrate,
        bool isMuxed,
      })>[];

      for (final entry in rawItems) {
        final item = entry.item;
        Uri? uri;
        String? sig;
        var sp = 'sig';
        final rawUrl = item['url'] as String?;
        final cipher = item['signatureCipher'] as String?;
        if (rawUrl != null && rawUrl.isNotEmpty) {
          uri = Uri.tryParse(rawUrl);
        } else if (cipher != null && cipher.isNotEmpty) {
          final params = Uri.splitQueryString(cipher);
          final baseUrl = params['url'];
          if (baseUrl != null && baseUrl.isNotEmpty) {
            uri = Uri.tryParse(baseUrl);
            sig = params['s'];
            sp = params['sp'] ?? 'sig';
          }
        }
        if (uri == null) continue;
        final n = uri.queryParameters['n'];
        if (sig != null && sig.isNotEmpty) sigSet.add(sig);
        if (n != null && n.isNotEmpty) nSet.add(n);
        parsedItems.add((
          uri: uri,
          sig: sig,
          sp: sp,
          n: n,
          mime: (item['mimeType'] as String? ?? '').toLowerCase(),
          bitrate: (item['bitrate'] as num?)?.toInt() ?? 0,
          isMuxed: entry.isMuxed,
        ));
      }
      if (parsedItems.isEmpty) return <String>[];

      final challengeRequests = <JSChallengeType, List<String>>{
        if (sigSet.isNotEmpty) JSChallengeType.sig: sigSet.toList(),
        if (nSet.isNotEmpty) JSChallengeType.n: nSet.toList(),
      };
      final solved = challengeRequests.isNotEmpty
          ? await PoTokenService.instance.ejsSolver.solveBulk(
              playerUrl,
              challengeRequests,
            )
          : const <String, String?>{};

      final aacStreams = <_StreamCandidate>[];
      final opusStreams = <_StreamCandidate>[];
      final muxedStreams = <_StreamCandidate>[];

      for (final p in parsedItems) {
        final qp = Map<String, String>.from(p.uri.queryParameters);
        if (p.sig != null) {
          final decodedSig = solved[p.sig];
          if (decodedSig == null || decodedSig.isEmpty) continue;
          qp[p.sp] = decodedSig;
        }
        if (p.n != null) {
          final decodedN = solved[p.n];
          if (decodedN != null && decodedN.isNotEmpty) {
            qp['n'] = decodedN;
          }
        }
        qp.putIfAbsent('pot', () => session.poToken);
        final finalUrl = p.uri.replace(queryParameters: qp).toString();
        final candidate = _StreamCandidate(url: finalUrl, bitrate: p.bitrate);
        if (p.isMuxed) {
          muxedStreams.add(candidate);
        } else if (p.mime.contains('audio/mp4')) {
          aacStreams.add(candidate);
        } else {
          opusStreams.add(candidate);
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
