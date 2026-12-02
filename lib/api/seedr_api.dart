import 'dart:io';
import 'dart:math';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart';
import '../utils/storage.dart' as AppStorage;

// ─── Generic Cache ───────────────────────────────────────────────────────────
class _Cache<T> {
  T? _data;
  DateTime? _fetchedAt;
  final Duration duration;

  _Cache({this.duration = const Duration(seconds: 10)});

  bool get isValid =>
      _data != null &&
      _fetchedAt != null &&
      DateTime.now().difference(_fetchedAt!) < duration;

  T? get data => isValid ? _data : null;

  void set(T value) {
    _data = value;
    _fetchedAt = DateTime.now();
  }

  void invalidate() {
    _data = null;
    _fetchedAt = null;
  }
}

// ─── SeedrApi (official REST API v0.1, PAT auth) ──────────────────────────────
//
// Replaces the old email/password + cookie-jar login flow with a Personal
// Access Token (Bearer) flow against Seedr's official REST API.
//
// NOTE: /me/quota and progress field names on /tasks aren't documented with
// sample bodies, so a few spots check multiple likely key names defensively
// (marked // VERIFY:). If a call 400s, print e.response?.data and paste it
// back — Seedr's error bodies usually name the exact field they expected.
class SeedrApi {
  static const _base = 'https://www.seedr.cc/api/v0.1/p';

  final ValueNotifier<Map<String, double>> storageNotifier =
      ValueNotifier({'used': 0, 'max': 1});

  late final Dio _dio;
  String? _token;

  final _torrentsCache = _Cache<List<dynamic>>();
  final _storageCache = _Cache<Map<String, double>>(
    duration: const Duration(seconds: 30),
  );
  final Map<String, String> _shortUrlCache = {};

  SeedrApi._(this._dio);

  // ─── Factory ───────────────────────────────────────────────────────────────
  static Future<SeedrApi> create() async {
    final dio = Dio(BaseOptions(
      baseUrl: _base,
      connectTimeout: const Duration(seconds: 30),
      receiveTimeout: const Duration(seconds: 30),
      sendTimeout: const Duration(seconds: 30),
      headers: {
        HttpHeaders.userAgentHeader:
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
        HttpHeaders.acceptHeader: 'application/json',
      },
      validateStatus: (code) => code != null && code >= 200 && code < 500,
      followRedirects: true,
    ));

    if (kDebugMode) {
      (dio.httpClientAdapter as IOHttpClientAdapter).createHttpClient = () {
        final client = HttpClient();
        client.badCertificateCallback = (cert, host, port) => true;
        return client;
      };
    }

    final api = SeedrApi._(dio);

    final saved = await AppStorage.Storage.getApiToken();
    if (saved != null && saved.isNotEmpty) {
      api._applyToken(saved);
    }

    return api;
  }

  void _applyToken(String token) {
    _token = token;
    _dio.options.headers['Authorization'] = 'Bearer $token';
  }

  // ─── Centralized Error Handler ─────────────────────────────────────────────
  Future<T> _request<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on DioException catch (e) {
      throw Exception(_messageForDioException(e));
    } catch (_) {
      throw Exception('Something went wrong. Please try again.');
    }
  }

  String _messageForDioException(DioException e) {
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return 'Connection timed out. Check your internet and try again.';
      case DioExceptionType.connectionError:
        return 'Cannot connect to Seedr. Check your connection or try a VPN.';
      case DioExceptionType.cancel:
        return 'Request cancelled.';
      case DioExceptionType.badCertificate:
        return 'Could not verify Seedr\'s connection security.';
      case DioExceptionType.badResponse:
        return _messageForStatus(e.response?.statusCode, e.response?.data);
      case DioExceptionType.unknown:
        return 'Network error. Please check your connection and try again.';
    }
  }

  String _messageForStatus(int? status, dynamic data) {
    final serverDesc = (data is Map)
        ? (data['error_description'] ?? data['error'])?.toString()
        : null;

    switch (status) {
      case 400:
        return serverDesc != null
            ? 'Request rejected: $serverDesc'
            : 'That request wasn\'t valid. Please try again.';
      case 401:
        return 'Your session has expired. Please sign in again.';
      case 403:
        return 'You don\'t have permission to do that.';
      case 404:
        return 'That item couldn\'t be found — it may have already been removed.';
      case 409:
        return 'That action conflicts with the current state. Please refresh and try again.';
      case 413:
        return 'That file is too large for this action.';
      case 422:
        return serverDesc ?? 'Seedr couldn\'t process that request.';
      case 429:
        return 'Too many requests. Please wait a moment and try again.';
      case 500:
      case 502:
      case 503:
      case 504:
        return 'Seedr is having trouble right now. Please try again shortly.';
      default:
        return serverDesc != null
            ? 'Seedr error: $serverDesc'
            : 'Something went wrong${status != null ? ' (code $status)' : ''}. Please try again.';
    }
  }

  // ─── Retry with Exponential Backoff ───────────────────────────────────────
  Future<Response> _retryGet(
    String path, {
    int maxRetries = 3,
    Options? options,
  }) async {
    int attempt = 0;
    while (true) {
      try {
        return await _dio.get(path, options: options);
      } on DioException catch (e) {
        attempt++;
        final retryable = e.type == DioExceptionType.connectionTimeout ||
            e.type == DioExceptionType.receiveTimeout ||
            e.type == DioExceptionType.connectionError;
        if (!retryable || attempt >= maxRetries) rethrow;
        await Future.delayed(Duration(seconds: attempt * 2));
      }
    }
  }

  // ─── Auth (Personal Access Token) ─────────────────────────────────────────
  bool get isLoggedIn => _token != null && _token!.isNotEmpty;

  /// Store and apply a Personal Access Token generated from the Seedr
  /// dashboard (API Console → Personal Access Tokens → Manage Tokens →
  /// create a non-expiring token).
  Future<void> loginWithToken(String token) async {
    final trimmed = token.trim();
    if (trimmed.isEmpty) throw Exception('Please enter a token.');

    _applyToken(trimmed);

    await _request(() async {
      final r = await _dio.get('/user');
      if (r.statusCode == 200) return;
      _token = null;
      _dio.options.headers.remove('Authorization');
      if (r.statusCode == 401 || r.statusCode == 403) {
        throw Exception('That token is invalid or has expired.');
      }
      throw Exception(_messageForStatus(r.statusCode, r.data));
    });

    await AppStorage.Storage.saveApiToken(trimmed);
  }

  Future<void> ensureLogin() async {
    if (isLoggedIn) return;
    final saved = await AppStorage.Storage.getApiToken();
    if (saved != null && saved.isNotEmpty) {
      _applyToken(saved);
      return;
    }
    throw Exception(
        'You\'re not logged in. Add a Seedr Personal Access Token in settings.');
  }

  Future<void> logout() async {
    _token = null;
    _dio.options.headers.remove('Authorization');
    _torrentsCache.invalidate();
    _storageCache.invalidate();
    await AppStorage.Storage.clearApiToken();
    storageNotifier.value = {'used': 0, 'max': 1};
  }

  // ─── Torrents / Tasks ──────────────────────────────────────────────────────

  Future<dynamic> addMagnet(String magnet, {String folderId = '0'}) async {
    await ensureLogin();
    return _request(() async {
      final r = await _dio.post(
        '/tasks',
        data: {
          'torrent_magnet': magnet,
          'folder_id': folderId,
        },
        options: Options(
          headers: {HttpHeaders.contentTypeHeader: 'application/json'},
        ),
      );
      _torrentsCache.invalidate();

      if (r.statusCode == 200 || r.statusCode == 201) return r.data;
      throw Exception(_messageForStatus(r.statusCode, r.data));
    });
  }

  Future<dynamic> addTorrentFile(String filePath,
      {String folderId = '0'}) async {
    await ensureLogin();
    return _request(() async {
      final fileName = filePath.split(Platform.pathSeparator).last;
      final formData = FormData.fromMap({
        'folder_id': folderId,
        'torrent_file':
            await MultipartFile.fromFile(filePath, filename: fileName),
      });

      final r = await _dio.post('/tasks', data: formData);
      _torrentsCache.invalidate();

      if (r.statusCode == 200 || r.statusCode == 201) return r.data;
      throw Exception(_messageForStatus(r.statusCode, r.data));
    });
  }

  /// Combined list of completed folders (/fs/root/contents) and active
  /// tasks (/tasks), tagged with '_kind': 'folder' | 'task'. Tasks that
  /// have already materialized into a matching folder are filtered out
  /// (and best-effort deleted server-side) so nothing shows twice.
  Future<List<dynamic>> listTorrents({bool forceRefresh = false}) async {
    await ensureLogin();

    if (!forceRefresh && _torrentsCache.isValid) {
      return _torrentsCache.data!;
    }

    return _request(() async {
      final rootRes = await _retryGet('/fs/root/contents');
      final tasksRes = await _retryGet('/tasks');

      List folders = [];
      if (rootRes.statusCode == 200 && rootRes.data is Map) {
        folders = ((rootRes.data as Map)['folders'] as List?) ?? [];
      }

      List tasks = [];
      if (tasksRes.statusCode == 200) {
        final d = tasksRes.data;
        if (d is List) {
          tasks = d;
        } else if (d is Map && d['tasks'] is List) {
          tasks = d['tasks'] as List;
        }
      }

      String looseKey(dynamic v) => (v ?? '')
          .toString()
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9]'), '');

      final folderNameKeys = folders
          .map((f) => looseKey((f as Map)['name'] ?? f['path']))
          .where((k) => k.isNotEmpty)
          .toSet();
      final folderHashKeys = folders
          .map((f) => looseKey(
              (f as Map)['hash'] ?? f['torrent_hash'] ?? f['info_hash']))
          .where((k) => k.isNotEmpty)
          .toSet();
      final folderIds = folders
          .map((f) => (f as Map)['id']?.toString())
          .where((id) => id != null && id.isNotEmpty)
          .toSet();

      final staleTaskIds = <String>[];
      tasks = tasks.where((t) {
        final map = t as Map;
        final nameKey = looseKey(map['name'] ?? map['path']);
        final hashKey =
            looseKey(map['hash'] ?? map['torrent_hash'] ?? map['info_hash']);
        final folderIdRef = map['folder_id']?.toString();

        final isDuplicate =
            (nameKey.isNotEmpty && folderNameKeys.contains(nameKey)) ||
                (hashKey.isNotEmpty && folderHashKeys.contains(hashKey)) ||
                (folderIdRef != null &&
                    folderIdRef.isNotEmpty &&
                    folderIds.contains(folderIdRef));

        if (isDuplicate) {
          final tid = map['id']?.toString();
          if (tid != null && tid.isNotEmpty) staleTaskIds.add(tid);
        }
        return !isDuplicate;
      }).toList();

      for (final tid in staleTaskIds) {
        _dio.delete('/tasks/$tid').catchError((_) => Response(
              requestOptions: RequestOptions(path: '/tasks/$tid'),
            ));
      }

      final combined = [
        ...folders
            .map((f) => {...Map<String, dynamic>.from(f), '_kind': 'folder'}),
        ...tasks
            .map((t) => {...Map<String, dynamic>.from(t), '_kind': 'task'}),
      ];
      _torrentsCache.set(combined);
      return combined;
    });
  }

  Future<Map<String, dynamic>> getTaskDetails(String taskId) async {
    await ensureLogin();
    return _request(() async {
      final r = await _dio.get('/tasks/$taskId');
      if (r.statusCode == 200 && r.data is Map) {
        return Map<String, dynamic>.from(r.data as Map);
      }
      throw Exception(_messageForStatus(r.statusCode, r.data));
    });
  }

  Future<void> pauseTask(String taskId) async {
    await ensureLogin();
    await _request(() async {
      final r = await _dio.post('/tasks/$taskId/pause');
      if (r.statusCode != 200 && r.statusCode != 204) {
        throw Exception(_messageForStatus(r.statusCode, r.data));
      }
    });
    _torrentsCache.invalidate();
  }

  Future<void> resumeTask(String taskId) async {
    await ensureLogin();
    await _request(() async {
      final r = await _dio.post('/tasks/$taskId/resume');
      if (r.statusCode != 200 && r.statusCode != 204) {
        throw Exception(_messageForStatus(r.statusCode, r.data));
      }
    });
    _torrentsCache.invalidate();
  }

  /// Lists files inside a completed folder or an in-progress task.
  Future<List<dynamic>> listFiles(String id, {bool? isTask}) async {
    await ensureLogin();
    return _request(() async {
      final path =
          isTask == true ? '/tasks/$id/contents' : '/fs/folder/$id/contents';
      final r = await _retryGet(path);
      if (r.statusCode == 200 && r.data is Map) {
        return ((r.data as Map)['files'] as List?) ?? [];
      }
      if (isTask == null && r.statusCode != 200) {
        final r2 = await _retryGet('/tasks/$id/contents');
        if (r2.statusCode == 200 && r2.data is Map) {
          return ((r2.data as Map)['files'] as List?) ?? [];
        }
      }
      throw Exception(_messageForStatus(r.statusCode, r.data));
    });
  }

  Future<String> getFileDownload(String fileId) async {
    await ensureLogin();
    return _request(() async {
      final r = await _dio.get('/download/file/$fileId/url');
      if (r.statusCode == 200) {
        final data = r.data;
        if (data is Map && data['url'] is String) return data['url'] as String;
        if (data is String) return data;
      }
      if (r.statusCode == 404) {
        throw Exception('That file is no longer available.');
      }
      throw Exception(_messageForStatus(r.statusCode, r.data));
    });
  }

  String _generateUuidV4() {
    final rnd = Random.secure();
    final bytes = List<int>.generate(16, (_) => rnd.nextInt(256));
    bytes[6] = (bytes[6] & 0x0F) | 0x40;
    bytes[8] = (bytes[8] & 0x3F) | 0x80;
    String hex(int start, int end) => bytes
        .sublist(start, end)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-${hex(10, 16)}';
  }

  /// Two-step archive download: PUT /download/archive/init/{uuid} to
  /// request the zip, then poll GET /download/archive/{uuid} for the
  /// redirect if the URL isn't returned immediately.
  Future<String> getFolderArchiveDownload(String folderId) async {
    await ensureLogin();
    final uuid = _generateUuidV4();

    return _request(() async {
      final initRes = await _dio.put(
        '/download/archive/init/$uuid',
        data: {
          'archive_arr': [
            {'type': 'folder', 'id': int.tryParse(folderId) ?? folderId},
          ],
        },
        options: Options(
          headers: {HttpHeaders.contentTypeHeader: 'application/json'},
        ),
      );

      if (initRes.statusCode != null &&
          initRes.statusCode! >= 200 &&
          initRes.statusCode! < 300) {
        final data = initRes.data;
        if (data is Map) {
          final url = data['url'] ?? data['download_url'] ?? data['signed_url'];
          if (url is String && url.isNotEmpty) return url;
        } else if (data is String && data.trim().startsWith('http')) {
          return data.trim();
        }
      } else {
        throw Exception(_messageForStatus(initRes.statusCode, initRes.data));
      }

      const maxAttempts = 5;
      for (var attempt = 0; attempt < maxAttempts; attempt++) {
        final r = await _dio.get(
          '/download/archive/$uuid',
          options: Options(
            followRedirects: false,
            validateStatus: (code) => code != null && code < 500,
          ),
        );

        final location = r.headers.value(HttpHeaders.locationHeader);
        if (location != null && location.isNotEmpty) return location;

        if (r.statusCode == 200) {
          final data = r.data;
          if (data is Map && data['url'] is String) return data['url'] as String;
          if (data is String && data.trim().startsWith('http')) {
            return data.trim();
          }
        }

        if (attempt < maxAttempts - 1) {
          await Future.delayed(Duration(milliseconds: 800 * (attempt + 1)));
        }
      }

      throw Exception(
          'The download archive is taking longer than usual. Please try again in a moment.');
    });
  }

  Future<dynamic> deleteFile(String fileId) async {
    await ensureLogin();
    return _request(() async {
      final r = await _dio.delete('/fs/file/$fileId');
      _torrentsCache.invalidate();
      _storageCache.invalidate();
      if (r.statusCode == 200 || r.statusCode == 204 || r.statusCode == 404) {
        return r.data;
      }
      throw Exception(_messageForStatus(r.statusCode, r.data));
    });
  }

  Future<dynamic> deleteFolder(String folderId, {String? name}) async {
    await ensureLogin();
    return _request(() async {
      final r = await _dio.delete('/fs/folder/$folderId');
      if (r.statusCode == 200 || r.statusCode == 204 || r.statusCode == 404) {
        _torrentsCache.invalidate();
        _storageCache.invalidate();
        if (name != null && name.trim().isNotEmpty) {
          await _deleteOrphanTasksByName(name);
        }
        return r.data;
      }
      throw Exception(_messageForStatus(r.statusCode, r.data));
    });
  }

  Future<void> _deleteOrphanTasksByName(String name) async {
    try {
      final tasksRes = await _dio.get('/tasks');
      if (tasksRes.statusCode != 200) return;

      final d = tasksRes.data;
      List tasks = [];
      if (d is List) {
        tasks = d;
      } else if (d is Map && d['tasks'] is List) {
        tasks = d['tasks'] as List;
      }
      if (tasks.isEmpty) return;

      String normalize(dynamic v) => (v ?? '').toString().trim().toLowerCase();
      final target = normalize(name);

      final matches = tasks.where((t) {
        final n = normalize((t as Map)['name'] ?? t['path']);
        return n.isNotEmpty && n == target;
      }).toList();

      if (matches.isEmpty) return;

      for (final t in matches) {
        final taskId = ((t as Map)['id'] ?? '').toString();
        if (taskId.isEmpty) continue;
        try {
          await _dio.delete('/tasks/$taskId');
        } catch (_) {}
      }
      _torrentsCache.invalidate();
    } catch (_) {}
  }

  Future<dynamic> deleteTask(String taskId) async {
    await ensureLogin();
    return _request(() async {
      final r = await _dio.delete('/tasks/$taskId');
      _torrentsCache.invalidate();
      if (r.statusCode == 200 || r.statusCode == 204 || r.statusCode == 404) {
        return r.data;
      }
      throw Exception(_messageForStatus(r.statusCode, r.data));
    });
  }

  // ─── Flat File List (chunked concurrency) ─────────────────────────────────
  Future<List<Map<String, dynamic>>> listAllFilesFlat({
    bool forceRefresh = false,
    int concurrency = 4,
  }) async {
    await ensureLogin();
    final torrents = await listTorrents(forceRefresh: forceRefresh);
    final out = <Map<String, dynamic>>[];

    for (var i = 0; i < torrents.length; i += concurrency) {
      final chunk = torrents.skip(i).take(concurrency);
      final results = await Future.wait(chunk.map((t) async {
        final tid = (t['id'] ?? t['folder_id']).toString();
        final tname = (t['path'] ?? t['name'] ?? 'Torrent').toString();
        final isTask = t['_kind'] == 'task';
        final files = await listFiles(tid, isTask: isTask);
        return files
            .map((f) => {
                  ...Map<String, dynamic>.from(f as Map),
                  'parent_id': tid,
                  'parent_name': tname,
                })
            .toList();
      }));
      for (final r in results) {
        out.addAll(r);
      }
    }

    return out;
  }

  // ─── Storage ───────────────────────────────────────────────────────────────
  Future<Map<String, double>> getStorageUsage({
    bool forceRefresh = false,
  }) async {
    await ensureLogin();

    if (!forceRefresh && _storageCache.isValid) {
      return Map<String, double>.from(_storageCache.data!);
    }

    return _request(() async {
      final r = await _dio.get('/me/quota');
      if (r.statusCode == 200 && r.data is Map) {
        final d = r.data as Map;
        final usedRaw =
            (d['used'] ?? d['space_used'] ?? d['storage_used'] ?? 0).toDouble();
        final maxRaw =
            (d['max'] ?? d['space_max'] ?? d['quota'] ?? d['limit'] ?? 1)
                .toDouble();

        final result = <String, double>{
          'used': usedRaw > 100000 ? usedRaw : usedRaw * 1024 * 1024,
          'max': maxRaw > 100000 ? maxRaw : maxRaw * 1024 * 1024,
        };
        _storageCache.set(result);
        return result;
      }
      throw Exception('Couldn\'t load your storage usage right now.');
    });
  }

  Future<void> refreshStorageUsage({bool forceRefresh = false}) async {
    try {
      final usage = await getStorageUsage(forceRefresh: forceRefresh);
      storageNotifier.value = usage;
    } catch (_) {}
  }

  // ─── URL Shortener (unrelated to Seedr auth, unchanged) ────────────────────
  
Future<String> shortUrl(String url) async {
  if (_shortUrlCache.containsKey(url)) {
    return _shortUrlCache[url]!;
  }

  return _request(() async {
    final options = Options(
      responseType: ResponseType.plain,
      sendTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 8),
    );

    final services = <Future<String?> Function()>[
      // 1. is.gd
      () async {
        final response = await _dio.get<String>(
          'https://is.gd/create.php',
          queryParameters: {
            'format': 'simple',
            'url': url,
          },
          options: options,
        );
        return response.data?.trim();
      },

      // 2. v.gd
      () async {
        final response = await _dio.get<String>(
          'https://v.gd/create.php',
          queryParameters: {
            'format': 'simple',
            'url': url,
          },
          options: options,
        );
        return response.data?.trim();
      },

      // 3. da.gd
      () async {
        final response = await _dio.get<String>(
          'https://da.gd/s',
          queryParameters: {
            'url': url,
          },
          options: options,
        );
        return response.data?.trim();
      },
    ];

    for (final service in services) {
      try {
        final shortened = await service();

        if (shortened == null || shortened.isEmpty) continue;

        final uri = Uri.tryParse(shortened);

        if (uri != null &&
            (uri.scheme == 'https' || uri.scheme == 'http') &&
            uri.host.isNotEmpty &&
            shortened.length < url.length) {
          _shortUrlCache[url] = shortened;
          return shortened;
        }
      } catch (_) {
        // Continue with the next service.
      }
    }

    throw Exception(
      'Couldn\'t shorten that link right now. Please try again.',
    );
  });
}
}