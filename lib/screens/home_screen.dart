import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_neumorphic_plus/flutter_neumorphic.dart';
import 'package:get/get.dart';
import '../api/seedr_api.dart';
import '../controllers/home_controller.dart';
import '../widgets/storage_bar.dart';
import '../widgets/media_tile.dart';
import 'home_dialogs.dart';
import 'login_screen.dart';

class _GoBackIntent extends Intent {
  const _GoBackIntent();
}

class HomeScreen extends StatelessWidget {
  final SeedrApi api;
  const HomeScreen({super.key, required this.api});

  // ─── Palette ───────────────────────────────────────────────────────────────
  static const _bgTop = Color.fromARGB(255, 26, 26, 26);
  static const _bgMid = Color.fromARGB(255, 21, 21, 21);
  static const _bgBottom = Color.fromARGB(255, 0, 0, 0);
  static const _accent = Color.fromARGB(255, 169, 23, 67);
  static const _textColor = Color(0xFFE0E0E0);

  static const _btnStyle = NeumorphicStyle(
    depth: 4,
    shape: NeumorphicShape.convex,
    intensity: 0.9,
    surfaceIntensity: 0.2,
    color: Color(0xFF121212),
    lightSource: LightSource.topLeft,
    shadowLightColor: Colors.white10,
    shadowDarkColor: Colors.black87,
  );

  static const _bgGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [_bgTop, _bgMid, _bgBottom],
    stops: [0.0, 0.45, 1.0],
  );

  @override
  Widget build(BuildContext context) {
    final ctrl = Get.put(HomeController(api));

    // Same back-navigation shortcut the desktop screen has (Esc/Backspace
    // close an opened folder). Harmless on Android — a hardware/gesture
    // back could later be wired to the same _GoBackIntent if desired.
    return Shortcuts(
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.escape): _GoBackIntent(),
        SingleActivator(LogicalKeyboardKey.backspace): _GoBackIntent(),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          _GoBackIntent: CallbackAction<_GoBackIntent>(
            onInvoke: (_) {
              if (ctrl.openFolder.value != null) {
                ctrl.closeFolderView();
              }
              return null;
            },
          ),
        },
        child: NeumorphicTheme(
          themeMode: ThemeMode.dark,
          darkTheme: const NeumorphicThemeData(
            baseColor: Color(0xFF222222),
            lightSource: LightSource.topLeft,
            depth: 4,
            intensity: 0.6,
          ),
          child: Scaffold(
            backgroundColor: Colors.transparent,
            body: Stack(
              children: [
                // ── Layer 1 : gradient background ─────────────────────────
                Container(
                  width: double.infinity,
                  height: double.infinity,
                  decoration: const BoxDecoration(gradient: _bgGradient),
                ),

                // ── Layer 2 : neumorphic concave surface ──────────────────
                Neumorphic(
                  style: const NeumorphicStyle(
                    shape: NeumorphicShape.concave,
                    depth: 0,
                    color: Colors.transparent,
                    surfaceIntensity: 0.15,
                    lightSource: LightSource.topLeft,
                    shadowDarkColor: Colors.transparent,
                    shadowLightColor: Colors.transparent,
                  ),
                  child: Container(
                    width: double.infinity,
                    height: double.infinity,
                    color: Colors.transparent,
                  ),
                ),

                // ── Layer 3 : main UI ─────────────────────────────────────
                SafeArea(
                  child: Column(
                    children: [
                      _buildHeader(context, ctrl),
                      _buildTabRow(context, ctrl),
                      const SizedBox(height: 4),
                      Expanded(child: _buildBody(context, ctrl)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ─── Tab Row ───────────────────────────────────────────────────────────────
  Widget _buildTabRow(BuildContext context, HomeController ctrl) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      child: Obx(() {
        final inFolder = ctrl.openFolder.value != null;
        return Row(
          children: [
            if (inFolder)
              Expanded(
                child: GestureDetector(
                  onTap: ctrl.closeFolderView,
                  child: Row(
                    children: [
                      const Icon(Icons.arrow_back_ios_new_rounded,
                          color: _accent, size: 16),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          "Folder",
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: _textColor,
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            fontFamily: 'UberMove',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              )
            else
              _TorrentsTab(accent: _accent),

            const Spacer(),

            if (!inFolder)
              GestureDetector(
                onTap: () => HomeDialogs.showAddMagnet(context, ctrl),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.add_rounded, color: _accent, size: 16),
                      SizedBox(width: 2),
                      Text(
                        'Add Magnet',
                        style: TextStyle(
                          color: _accent,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          fontFamily: 'UberMove',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      }),
    );
  }

  // ─── Header ────────────────────────────────────────────────────────────────
  Widget _buildHeader(BuildContext context, HomeController ctrl) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 16, 20, 0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          ValueListenableBuilder<Map<String, double>>(
            valueListenable: api.storageNotifier,
            builder: (_, storage, __) => StorageBar(
              used: storage['used'] ?? 0,
              max: storage['max'] ?? 1,
            ),
          ),
          const SizedBox(width: 8),
          const Text(
            'MAGNETRO',
            style: TextStyle(
              color: _textColor,
              fontWeight: FontWeight.w700,
              fontSize: 17,
              fontFamily: 'UberMove',
            ),
          ),
          const SizedBox(width: 8),
          _LogoButton(
            onTap: () => ctrl.loadTorrents(force: true),
            onLongPress: () => _logout(context, ctrl),
            accent: _accent,
            bg: Colors.transparent,
            btnStyle: _btnStyle,
          ),
        ],
      ),
    );
  }

  // ─── Body: torrent list OR opened folder's files ────────────────────────────
  Widget _buildBody(BuildContext context, HomeController ctrl) {
    return Obx(() {
      if (ctrl.openFolder.value != null) {
        return _buildFolderFiles(context, ctrl);
      }
      return _buildTorrentList(context, ctrl);
    });
  }

  Widget _buildTorrentList(BuildContext context, HomeController ctrl) {
    if (ctrl.isLoading.value) {
      return const Center(child: CircularProgressIndicator(color: _accent));
    }

    if (ctrl.torrents.isEmpty) {
      return _emptyState('No torrents yet', 'Tap + to add a magnet link');
    }

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(0, 4, 10, 10),
      itemCount: ctrl.torrents.length,
      itemBuilder: (_, i) {
        final item = ctrl.torrents[i];
        final isTask = item['_kind'] == 'task';
        final id = (item['id'] ?? item['folder_id'] ?? '').toString();

        // Active tasks don't read folderContents, so no Obx needed here.
        //
        // NOTE on onDelete below: MediaTile itself already shows the
        // "Are you sure?" confirmation dialog (via its internal
        // _confirmDelete -> HomeDialogs.confirmDelete) before it ever
        // calls widget.onDelete(). So onDelete here must be the *direct*
        // delete action — calling HomeDialogs.confirmDelete again here
        // would stack a second confirmation dialog on top of the first,
        // which is exactly why "Delete" used to need two taps: tap 1
        // closed dialog #1 and immediately opened dialog #2, tap 2 on
        // dialog #2 was what actually deleted.
        if (isTask) {
          return MediaTile(
            item: item,
            index: i,
            onTap: () => ctrl.openFolderView(item),
            onDelete: () async => ctrl.deleteTorrent(item),
          );
        }

        // Folder items read ctrl.folderContents[id], so this Obx is scoped
        // per-tile: the moment the background prefetch resolves for this
        // folder, only this tile rebuilds and flips from a folder tile to
        // a single playable-file tile.
        return Obx(() {
          final files = ctrl.folderContents[id];
          if (files != null && files.length == 1) {
            final f = files.first;
            final fileId = (f['id'] ?? '').toString();
            final fileName =
                (f['name'] ?? item['name'] ?? item['path'] ?? 'File').toString();
            final fileSize =
                (f['size'] as num? ?? item['size'] as num? ?? 0).toDouble();

            return MediaTile(
              item: {'name': fileName, 'size': fileSize},
              index: i,
              isFolder: false,
              fileId: fileId,
              api: api,
              onTap: () {},
              onDownload: () => HomeDialogs.showDownloadLink(context, api, fileId),
              onDelete: () async => ctrl.deleteTorrent(item),
            );
          }

          // Completed folder with zero or multiple files — tap opens it,
          // download pulls the whole folder as a single archive.
          return MediaTile(
            item: item,
            index: i,
            isFolder: true,
            onTap: () => ctrl.openFolderView(item),
            onDownload: id.isEmpty
                ? null
                : () => HomeDialogs.showFolderDownloadLink(context, api, id),
            onDelete: () async => ctrl.deleteTorrent(item),
          );
        });
      },
    );
  }

  Widget _buildFolderFiles(BuildContext context, HomeController ctrl) {
    if (ctrl.isLoadingFolder.value) {
      return const Center(child: CircularProgressIndicator(color: _accent));
    }

    if (ctrl.folderFiles.isEmpty) {
      return _emptyState('No files yet', 'This torrent has no files available');
    }

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(0, 4, 10, 10),
      itemCount: ctrl.folderFiles.length,
      itemBuilder: (_, i) {
        final f = ctrl.folderFiles[i];
        final id = (f['id'] ?? '').toString();
        final name = (f['name'] ?? 'File').toString();
        final size = (f['size'] as num? ?? 0).toDouble();

        // Same rule as above: MediaTile already confirms, so this calls
        // ctrl.deleteFile directly rather than re-showing the dialog.
        return MediaTile(
          item: {'name': name, 'size': size},
          index: i,
          isFolder: false,
          fileId: id,
          api: api,
          onTap: () {},
          onDownload: () => HomeDialogs.showDownloadLink(context, api, id),
          onDelete: () async => ctrl.deleteFile(id, name),
        );
      },
    );
  }

  Widget _emptyState(String title, String subtitle) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Neumorphic(
            style: _btnStyle.copyWith(boxShape: const NeumorphicBoxShape.circle()),
            child: const SizedBox(
              width: 80,
              height: 80,
              child: Center(
                child: Icon(Icons.cloud_upload_outlined, color: Colors.grey, size: 38),
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text(title, style: const TextStyle(color: Colors.grey, fontSize: 15, fontFamily: 'UberMove')),
          const SizedBox(height: 6),
          Text(subtitle, style: const TextStyle(color: Colors.grey, fontSize: 12, fontFamily: 'UberMove')),
        ],
      ),
    );
  }

  // ─── Logout ────────────────────────────────────────────────────────────────
  Future<void> _logout(BuildContext context, HomeController ctrl) async {
    await api.logout();
    Get.off(() => LoginScreen(api: api));
  }
}

// ─── Torrents Tab with half-underline (old screen's small scale) ─────────────
class _TorrentsTab extends StatelessWidget {
  final Color accent;
  const _TorrentsTab({required this.accent});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'Torrents',
          style: TextStyle(
            color: Color(0xFFE0E0E0),
            fontSize: 16,
            fontWeight: FontWeight.w700,
            fontFamily: 'UberMove',
          ),
        ),
        const SizedBox(height: 1),
        Container(
          width: 43,
          height: 2.5,
          decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(2)),
        ),
      ],
    );
  }
}

// ─── Logo Button (old screen's small scale) ─────────────────────────────────
class _LogoButton extends StatefulWidget {
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final Color accent;
  final Color bg;
  final NeumorphicStyle btnStyle;

  const _LogoButton({
    required this.onTap,
    required this.onLongPress,
    required this.accent,
    required this.bg,
    required this.btnStyle,
  });

  @override
  State<_LogoButton> createState() => _LogoButtonState();
}

class _LogoButtonState extends State<_LogoButton> {
  Timer? _holdTimer;
  bool _holding = false;

  void _onLongPressStart(LongPressStartDetails _) {
    setState(() => _holding = true);
    _holdTimer = Timer(const Duration(seconds: 3), () {
      if (_holding) widget.onLongPress();
    });
  }

  void _onLongPressEnd(LongPressEndDetails _) {
    _holdTimer?.cancel();
    setState(() => _holding = false);
  }

  void _onLongPressCancel() {
    _holdTimer?.cancel();
    setState(() => _holding = false);
  }

  @override
  void dispose() {
    _holdTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onLongPressStart: _onLongPressStart,
      onLongPressEnd: _onLongPressEnd,
      onLongPressCancel: _onLongPressCancel,
      child: AnimatedScale(
        scale: _holding ? 0.88 : 1.0,
        duration: const Duration(milliseconds: 150),
        child: SizedBox(
          width: 30,
          height: 30,
          child: Center(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 300),
              child: _holding
                  ? const Icon(Icons.logout_rounded, key: ValueKey('logout'), color: Colors.redAccent, size: 25)
                  : Image.asset(
                      key: const ValueKey('logo'),
                      'assets/images/logo.png',
                      width: 30,
                      height: 30,
                      fit: BoxFit.contain,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}