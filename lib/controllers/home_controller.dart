import 'dart:async';
import 'package:get/get.dart';
import '../api/seedr_api.dart';
import '../utils/snack.dart';

class HomeController extends GetxController {
  final SeedrApi api;
  HomeController(this.api);

  // ── Top-level list: completed folders + active tasks ──────────────────────
  final torrents = <Map<String, dynamic>>[].obs;
  final isLoading = false.obs;
  final isAddingMagnet = false.obs;

  // Cache of folder id -> its file list, populated in the background so a
  // folder holding exactly one file can be rendered as that file directly
  // instead of requiring a tap to open it.
  final folderContents = <String, List<Map<String, dynamic>>>{}.obs;

  // ── Drill-down state: when non-null, the UI shows this folder's files ─────
  final openFolder = Rxn<Map<String, dynamic>>();
  final folderFiles = <Map<String, dynamic>>[].obs;
  final isLoadingFolder = false.obs;

  // IDs currently being deleted (torrent/folder ids, and file ids inside an
  // open folder). While an id sits in here, it is scrubbed out of any list
  // we assign from a server response — prevents the delete/reappear flicker
  // caused by a stale/racing server read landing after an optimistic remove.
  final Set<String> _pendingDeleteIds = {};

  Timer? _completionCheckTimer;

  @override
  void onInit() {
    super.onInit();
    loadTorrents();
    // Periodic silent check — NOT progress tracking. Just notices when an
    // active task finishes and becomes a completed folder, so the tile
    // flips over on its own. Runs every 5s, only while at least one active
    // task exists and the user isn't inside a folder.
    _completionCheckTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      final hasActiveTask = torrents.any((t) => t['_kind'] == 'task');
      if (hasActiveTask && openFolder.value == null) {
        loadTorrents(force: true, silent: true);
      }
    });
  }

  @override
  void onClose() {
    _completionCheckTimer?.cancel();
    super.onClose();
  }

  Future<void> loadTorrents({bool force = false, bool silent = false}) async {
    if (!silent) isLoading.value = true;
    try {
      final result = await api.listTorrents(forceRefresh: force);
      var mapped = result.map((t) => Map<String, dynamic>.from(t)).toList();

      if (_pendingDeleteIds.isNotEmpty) {
        mapped = mapped.where((t) {
          final id = (t['id'] ?? t['folder_id'] ?? '').toString();
          return !_pendingDeleteIds.contains(id);
        }).toList();
      }

      // Classify folders BEFORE publishing to `torrents` so a newly
      // completed single-file torrent renders as a FileTile immediately,
      // with no visible folder frame in between.
      await _prefetchFolderContents(mapped);

      torrents.assignAll(mapped);
      await api.refreshStorageUsage(forceRefresh: force);
    } catch (e) {
      if (!silent) AppSnack.error(_friendlyMessage(e));
    } finally {
      if (!silent) isLoading.value = false;
    }
  }

  Future<void> _prefetchFolderContents(List<Map<String, dynamic>> items) async {
    final folders = items.where((t) => t['_kind'] == 'folder').toList();
    const concurrency = 8;
    for (var i = 0; i < folders.length; i += concurrency) {
      final chunk = folders.skip(i).take(concurrency);
      await Future.wait(
        chunk.map((f) async {
          final id = (f['id'] ?? f['folder_id']).toString();
          if (folderContents.containsKey(id)) return;
          try {
            final files = await api.listFiles(id, isTask: false);
            folderContents[id] =
                files.map((x) => Map<String, dynamic>.from(x)).toList();
          } catch (_) {
            // Leave unresolved — falls back to showing as a regular folder.
          }
        }),
      );
    }
  }

  // ── Folder drill-down ──────────────────────────────────────────────────────
  Future<void> openFolderView(Map<String, dynamic> item) async {
    openFolder.value = item;
    folderFiles.clear();
    isLoadingFolder.value = true;
    try {
      final id = (item['id'] ?? item['folder_id']).toString();
      final isTask = item['_kind'] == 'task';
      final result = await api.listFiles(id, isTask: isTask);
      var files = result.map((f) => Map<String, dynamic>.from(f)).toList();
      if (_pendingDeleteIds.isNotEmpty) {
        files = files.where((f) {
          final fid = (f['id'] ?? '').toString();
          return !_pendingDeleteIds.contains(fid);
        }).toList();
      }
      folderFiles.assignAll(files);
    } catch (e) {
      AppSnack.error(_friendlyMessage(e));
    } finally {
      isLoadingFolder.value = false;
    }
  }

  void closeFolderView() {
    openFolder.value = null;
    folderFiles.clear();
  }

  // ── Add magnet ──────────────────────────────────────────────────────────────
  Future<void> addMagnet(String magnet) async {
    isAddingMagnet.value = true;
    try {
      final result = await api.addMagnet(magnet);

      if (result is Map &&
          result['reason_phrase'] == 'not_enough_space_added_to_wishlist') {
        AppSnack.info('Not enough space — added to your wishlist instead.');
        return;
      }

      AppSnack.success('Magnet added!');
      await loadTorrents(force: true, silent: true);
    } catch (e) {
      AppSnack.error(_friendlyMessage(e));
    } finally {
      isAddingMagnet.value = false;
    }
  }

  // ── Add torrent file (upload) ─────────────────────────────────────────────
  // NOTE (Android): `filePath` must be a real filesystem path. Android file
  // pickers often hand back a content:// URI instead of a path — resolve/
  // copy it to a temp file (e.g. file_picker with withData:true, or
  // path_provider + File.writeAsBytes) before calling this.
  Future<void> addTorrentFile(String filePath) async {
    isAddingMagnet.value = true;
    try {
      final result = await api.addTorrentFile(filePath);

      if (result is Map &&
          result['reason_phrase'] == 'not_enough_space_added_to_wishlist') {
        AppSnack.info('Not enough space — added to your wishlist instead.');
        return;
      }

      AppSnack.success('Torrent added!');
      await loadTorrents(force: true, silent: true);
    } catch (e) {
      AppSnack.error(_friendlyMessage(e));
    } finally {
      isAddingMagnet.value = false;
    }
  }

  // ── Pause / resume ───────────────────────────────────────────────────────────
  Future<void> pauseTask(String taskId) async {
    try {
      await api.pauseTask(taskId);
      await loadTorrents(force: true, silent: true);
    } catch (e) {
      AppSnack.error(_friendlyMessage(e));
    }
  }

  Future<void> resumeTask(String taskId) async {
    try {
      await api.resumeTask(taskId);
      await loadTorrents(force: true, silent: true);
    } catch (e) {
      AppSnack.error(_friendlyMessage(e));
    }
  }

  // ── Delete a top-level torrent (folder or active task) ──────────────────────
  Future<void> deleteTorrent(Map<String, dynamic> item) async {
    final id = (item['id'] ?? item['folder_id']).toString();
    final isTask = item['_kind'] == 'task';

    final isSingleFile = !isTask && (folderContents[id]?.length == 1);

    _pendingDeleteIds.add(id);
    torrents.removeWhere((t) => (t['id'] ?? t['folder_id']).toString() == id);
    folderContents.remove(id);

    try {
      if (isTask) {
        await api.deleteTask(id);
      } else {
        final name = (item['name'] ?? item['path'])?.toString();
        await api.deleteFolder(id, name: name);
      }
      await api.refreshStorageUsage(forceRefresh: true);

      AppSnack.success(
        isTask ? 'Download removed!' : (isSingleFile ? 'File deleted!' : 'Folder deleted!'),
      );
    } catch (e) {
      AppSnack.error(_friendlyMessage(e));
      _pendingDeleteIds.remove(id);
      await loadTorrents(force: true);
      return;
    }

    Future.delayed(const Duration(seconds: 8), () {
      _pendingDeleteIds.remove(id);
    });
  }

  // ── Delete a single file inside an opened folder ─────────────────────────────
  Future<void> deleteFile(String fileId, String name) async {
    _pendingDeleteIds.add(fileId);
    folderFiles.removeWhere((f) => (f['id'] ?? '').toString() == fileId);
    try {
      await api.deleteFile(fileId);
      AppSnack.success('File deleted!');
      await api.refreshStorageUsage(forceRefresh: true);
      Future.delayed(const Duration(seconds: 8), () {
        _pendingDeleteIds.remove(fileId);
      });
    } catch (e) {
      AppSnack.error(_friendlyMessage(e));
      _pendingDeleteIds.remove(fileId);
      if (openFolder.value != null) await openFolderView(openFolder.value!);
    }
  }

  // ── Error formatting ─────────────────────────────────────────────────────
  String _friendlyMessage(Object e) {
    final msg = e.toString().replaceFirst('Exception: ', '').trim();
    return msg.isEmpty ? 'Something went wrong. Please try again.' : msg;
  }
}