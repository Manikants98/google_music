import 'dart:convert';

import 'package:http/http.dart' as http;

/// Service that discovers individual artist profiles, official avatars, and metadata.
class ArtistService {
  static final Map<String, String?> _avatarCache = <String, String?>{};

  /// Known music record labels or generic publisher entities to exclude from top artists list.
  static const Set<String> _excludedLabels = <String>{
    't-series',
    'tseries',
    'sony music',
    'sony music india',
    'zee music company',
    'zee music',
    'tips official',
    'tips',
    'speed records',
    'yrf',
    'yash raj films',
    'eros now',
    'saregama',
    'saregama music',
    'aditya music',
    'lahari music',
    'google music',
    'various artists',
  };

  /// Splits a raw multi-artist string into clean individual artist names.
  static List<String> parseIndividualArtists(String rawArtistString) {
    if (rawArtistString.trim().isEmpty) return <String>[];

    /// Delimiters: comma, ampersand, bullet, vertical bar, feat., ft., with, x, X
    final parts = rawArtistString.split(
      RegExp(
        r'[,&•|/]|\bfeat\.?\b|\bft\.?\b|\bwith\b|\s+[xX]\s+',
        caseSensitive: false,
      ),
    );

    final List<String> results = <String>[];
    for (final raw in parts) {
      final cleaned = raw.trim();
      final lower = cleaned.toLowerCase();
      if (cleaned.length < 2) continue;
      if (_excludedLabels.contains(lower)) continue;
      if (lower.startsWith('topic') || lower.endsWith('topic')) continue;
      if (!results.contains(cleaned)) {
        results.add(cleaned);
      }
    }

    return results.isEmpty ? <String>[rawArtistString.trim()] : results;
  }

  /// Fetches an artist portrait from Wikipedia REST API with Deezer fallback.
  /// Successful URLs are cached in memory.
  static Future<String?> fetchArtistAvatar(String artistName) async {
    final query = artistName.trim();
    if (query.isEmpty) return null;

    final lowerKey = query.toLowerCase();
    if (_avatarCache.containsKey(lowerKey) && _avatarCache[lowerKey] != null) {
      return _avatarCache[lowerKey];
    }

    try {
      final wikiSlug = Uri.encodeComponent(query.replaceAll(' ', '_'));
      final wikiUri = Uri.parse(
        'https://en.wikipedia.org/api/rest_v1/page/summary/$wikiSlug',
      );
      final wikiRes = await http
          .get(
            wikiUri,
            headers: const <String, String>{'User-Agent': 'GoogleMusic/1.0'},
          )
          .timeout(const Duration(seconds: 4));
      if (wikiRes.statusCode == 200) {
        final Map<String, dynamic> wikiData =
            json.decode(wikiRes.body) as Map<String, dynamic>;
        final dynamic thumb = wikiData['thumbnail'];
        if (thumb is Map) {
          final String? source = thumb['source']?.toString();
          if (source != null && source.isNotEmpty) {
            _avatarCache[lowerKey] = source;
            return source;
          }
        }
      }
    } catch (_) {}

    try {
      final uri = Uri.parse(
        'https://api.deezer.com/search/artist?q=${Uri.encodeComponent(query)}&limit=1',
      );
      final response = await http.get(uri).timeout(const Duration(seconds: 4));
      if (response.statusCode == 200) {
        final Map<String, dynamic> data =
            json.decode(response.body) as Map<String, dynamic>;
        final List<dynamic>? list = data['data'] as List<dynamic>?;
        if (list != null && list.isNotEmpty) {
          final first = list.first as Map<String, dynamic>;
          final String? picMedium = first['picture_medium']?.toString();
          final String? picBig = first['picture_big']?.toString();
          final avatarUrl = picBig ?? picMedium;
          if (avatarUrl != null && avatarUrl.isNotEmpty) {
            _avatarCache[lowerKey] = avatarUrl;
            return avatarUrl;
          }
        }
      }
    } catch (_) {}

    return null;
  }
}
