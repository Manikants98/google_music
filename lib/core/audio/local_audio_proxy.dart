import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

/// Local loopback HTTP proxy that serves YouTube audio streams in <=512 KB
/// byte-range chunks so Apple's `AVPlayer` avoids CDN HTTP 403 rejections
/// triggered by `HEAD` or large (>1 MB) single-range requests.
class LocalAudioProxy {
  static const int _initialChunkBytes = 256 * 1024;
  static const int _subsequentChunkBytes = 512 * 1024;
  static const int _maxEntries = 32;

  final http.Client _httpClient = http.Client();
  final Map<String, _ProxyTarget> _targets = <String, _ProxyTarget>{};
  HttpServer? _server;
  Future<HttpServer>? _starting;
  int _nextId = 0;

  /// Pre-binds the loopback HTTP server so the first song tap has zero bind delay.
  Future<void> warmUp() async {
    await _ensureStarted();
  }

  /// Registers [upstreamUrl] with optional [headers] and returns a local
  /// `http://127.0.0.1:<port>/audio/<id>` URI for `AVPlayer`.
  Future<Uri> register(
    String upstreamUrl, {
    Map<String, String>? headers,
  }) async {
    final server = await _ensureStarted();
    final id = '${++_nextId}';
    _targets[id] = _ProxyTarget(
      uri: Uri.parse(upstreamUrl),
      headers: headers ?? const <String, String>{},
    );
    while (_targets.length > _maxEntries) {
      _targets.remove(_targets.keys.first);
    }
    return Uri.parse('http://127.0.0.1:${server.port}/audio/$id');
  }

  Future<HttpServer> _ensureStarted() async {
    final existing = _server;
    if (existing != null) return existing;
    final inflight = _starting;
    if (inflight != null) return inflight;

    final completer = Completer<HttpServer>();
    _starting = completer.future;
    try {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen(_handleRequest);
      _server = server;
      completer.complete(server);
      return server;
    } catch (e, st) {
      _starting = null;
      completer.completeError(e, st);
      rethrow;
    }
  }

  Future<void> _handleRequest(HttpRequest req) async {
    final segments = req.uri.pathSegments;
    if (segments.length != 2 || segments[0] != 'audio') {
      req.response.statusCode = HttpStatus.notFound;
      await req.response.close().catchError((_) {});
      return;
    }

    final target = _targets[segments[1]];
    if (target == null) {
      req.response.statusCode = HttpStatus.notFound;
      await req.response.close().catchError((_) {});
      return;
    }

    var clientAborted = false;
    unawaited(
      req.response.done.catchError((_) {
        clientAborted = true;
      }),
    );

    try {
      final rangeHeader = req.headers.value(HttpHeaders.rangeHeader);
      var start = 0;
      int? requestedEnd;
      if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
        final parts = rangeHeader.substring(6).split('-');
        start = int.tryParse(parts[0]) ?? 0;
        if (parts.length > 1 && parts[1].isNotEmpty) {
          requestedEnd = int.tryParse(parts[1]);
        }
      }

      final firstEnd = requestedEnd != null
          ? (requestedEnd - start + 1 > _initialChunkBytes
                ? start + _initialChunkBytes - 1
                : requestedEnd)
          : (start + _initialChunkBytes - 1);

      final firstRes = await _sendRangeRequest(
        target,
        start: start,
        end: firstEnd,
      );
      if (firstRes.statusCode != 200 && firstRes.statusCode != 206) {
        req.response.statusCode = firstRes.statusCode;
        await firstRes.stream.drain<void>().catchError((_) {});
        await req.response.close().catchError((_) {});
        return;
      }

      final contentType = firstRes.headers['content-type'] ?? 'audio/mp4';
      int? totalLength;
      final cr = firstRes.headers['content-range'];
      if (cr != null && cr.contains('/')) {
        totalLength = int.tryParse(cr.split('/').last);
      }

      if (req.method == 'HEAD') {
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
        req.response.headers.set(HttpHeaders.contentTypeHeader, contentType);
        if (totalLength != null) {
          req.response.contentLength = totalLength;
        }
        await firstRes.stream.drain<void>().catchError((_) {});
        await req.response.close().catchError((_) {});
        return;
      }

      var resolvedEnd =
          requestedEnd ?? (totalLength != null ? totalLength - 1 : firstEnd);
      if (totalLength != null && resolvedEnd >= totalLength) {
        resolvedEnd = totalLength - 1;
      }
      final responseLength =
          resolvedEnd >= start ? (resolvedEnd - start + 1) : 0;

      req.response.statusCode =
          rangeHeader != null ? HttpStatus.partialContent : HttpStatus.ok;
      req.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      req.response.headers.set(HttpHeaders.contentTypeHeader, contentType);
      req.response.contentLength = responseLength;
      if (rangeHeader != null && totalLength != null) {
        req.response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-$resolvedEnd/$totalLength',
        );
      }

      var cursor = firstEnd + 1;
      Future<http.StreamedResponse>? nextFuture;
      if (!clientAborted && cursor <= resolvedEnd) {
        final nextEnd = (resolvedEnd - cursor + 1 > _subsequentChunkBytes)
            ? cursor + _subsequentChunkBytes - 1
            : resolvedEnd;
        nextFuture = _sendRangeRequest(target, start: cursor, end: nextEnd);
      }

      await for (final chunk in firstRes.stream) {
        if (clientAborted) break;
        req.response.add(chunk);
      }

      while (!clientAborted && cursor <= resolvedEnd && nextFuture != null) {
        final currentEnd = (resolvedEnd - cursor + 1 > _subsequentChunkBytes)
            ? cursor + _subsequentChunkBytes - 1
            : resolvedEnd;
        final nextRes = await nextFuture;
        cursor = currentEnd + 1;

        if (!clientAborted && cursor <= resolvedEnd) {
          final upcomingEnd = (resolvedEnd - cursor + 1 > _subsequentChunkBytes)
              ? cursor + _subsequentChunkBytes - 1
              : resolvedEnd;
          nextFuture = _sendRangeRequest(target, start: cursor, end: upcomingEnd);
        } else {
          nextFuture = null;
        }

        if (nextRes.statusCode != 200 && nextRes.statusCode != 206) {
          await nextRes.stream.drain<void>().catchError((_) {});
          break;
        }
        await for (final chunk in nextRes.stream) {
          if (clientAborted) break;
          req.response.add(chunk);
        }
      }

      await req.response.close().catchError((_) {});
    } catch (_) {
      try {
        await req.response.close();
      } catch (_) {}
    }
  }

  Future<http.StreamedResponse> _sendRangeRequest(
    _ProxyTarget target, {
    required int start,
    required int end,
  }) {
    final req = http.Request('GET', target.uri);
    req.headers.addAll(target.headers);
    req.headers[HttpHeaders.rangeHeader] = 'bytes=$start-$end';
    return _httpClient.send(req);
  }

  /// Shuts down the local proxy server and HTTP client.
  Future<void> dispose() async {
    _targets.clear();
    final server = _server;
    _server = null;
    _starting = null;
    if (server != null) {
      await server.close(force: true);
    }
    _httpClient.close();
  }
}

class _ProxyTarget {
  final Uri uri;
  final Map<String, String> headers;

  const _ProxyTarget({required this.uri, required this.headers});
}
