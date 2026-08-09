import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_neumorphic_plus/flutter_neumorphic.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:file_picker/file_picker.dart';
import '../api/seedr_api.dart';
import '../controllers/home_controller.dart';
import '../utils/snack.dart';

/// Dialog and bottom-sheet builders extracted from HomeScreen so that file
/// can stay focused on layout. All methods are static and take the
/// context/controller/api they need explicitly.
class HomeDialogs {
  static const bgTop = Color.fromARGB(255, 26, 26, 26);
  static const bgMid = Color.fromARGB(255, 21, 21, 21);
  static const bgBottom = Color.fromARGB(255, 0, 0, 0);
  static const accent = Color.fromARGB(255, 169, 23, 67);
  static const textColor = Color(0xFFE0E0E0);

  static const btnStyle = NeumorphicStyle(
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
    colors: [bgTop, bgMid, bgBottom],
    stops: [0.0, 0.45, 1.0],
  );

  // Phone-width dialog — no desktop breakpoints needed.
  static double _dialogWidth(BuildContext context) {
    return MediaQuery.of(context).size.width * 0.9;
  }

  // NOTE: this dialog is the single point where delete confirmation is
  // shown to the user. Callers should pass onConfirm as the direct delete
  // action (e.g. ctrl.deleteTorrent(item)) — do NOT wrap another
  // confirmDelete call around it, or the user will have to confirm twice
  // (see home_screen.dart's onDelete callbacks, which call ctrl.deleteX
  // directly for exactly this reason).

  // Reusable tappable "button" built on a plain GestureDetector instead of
  // NeumorphicButton. NeumorphicButton's internal press-depth animation
  // relies on its own Listener/GestureDetector stack, and inside a
  // freshly-opened Get.dialog the first tap sometimes only registers the
  // "press" state (arming the animation) without firing onPressed — so the
  // user has to tap a second time before the callback actually runs. Using
  // an opaque GestureDetector directly around a static Neumorphic container
  // removes that ambiguity: there's exactly one gesture recognizer and it
  // fires onTap on the very first tap, every time.
  static Widget _tapButton({
    required VoidCallback onTap,
    required Widget child,
    required NeumorphicStyle style,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Neumorphic(
        style: style,
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: child,
      ),
    );
  }

  // ─── Add Magnet ────────────────────────────────────────────────────────────
  static void showAddMagnet(BuildContext context, HomeController ctrl) {
    final magnetCtrl = TextEditingController();

    void submitMagnet() {
      if (ctrl.isAddingMagnet.value) return;
      final magnet = magnetCtrl.text.trim();
      if (magnet.isEmpty || !magnet.startsWith('magnet:')) {
        AppSnack.error('Please enter a valid magnet link');
        return;
      }
      Get.back();
      ctrl.addMagnet(magnet);
    }

    // Opens the OS file picker restricted to .torrent files and, once one
    // is chosen, closes this dialog and hands the path straight to
    // HomeController.addTorrentFile() — that method (and the underlying
    // SeedrApi.addTorrentFile()) is already implemented and wired up to
    // the same "adding" loading state / snackbars as addMagnet.
    Future<void> pickAndUploadTorrentFile() async {
      if (ctrl.isAddingMagnet.value) return;
      try {
        final result = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['torrent'],
          withData: false,
        );
        final path = result?.files.single.path;
        if (path == null) return; // user cancelled the picker
        Get.back();
        await ctrl.addTorrentFile(path);
      } catch (_) {
        AppSnack.error('Could not read that .torrent file. Please try again.');
      }
    }

    void cancelDialog() {
      if (!ctrl.isAddingMagnet.value) Get.back();
    }

    Get.dialog(
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.75),
      Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        child: Builder(
          builder: (context) {
            return Container(
              width: _dialogWidth(context),
              decoration: BoxDecoration(
                gradient: _bgGradient,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.6),
                    blurRadius: 24,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.add_link_rounded, color: accent, size: 22),
                      SizedBox(width: 10),
                      Text(
                        'Add Magnet',
                        style: TextStyle(
                          color: textColor,
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                          fontFamily: 'UberMove',
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Obx(
                    () => Neumorphic(
                      style: NeumorphicStyle(
                        depth: 4,
                        intensity: 0.9,
                        color: const Color(0xFF0E0E0E),
                        lightSource: LightSource.topLeft,
                        shadowLightColor: Colors.white12,
                        shadowDarkColor: Colors.black87,
                        boxShape: NeumorphicBoxShape.roundRect(BorderRadius.circular(12)),
                      ),
                      child: TextField(
                        controller: magnetCtrl,
                        autofocus: true,
                        enabled: !ctrl.isAddingMagnet.value,
                        minLines: 4,
                        maxLines: 6,
                        keyboardType: TextInputType.text,
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => submitMagnet(),
                        style: const TextStyle(
                          color: textColor,
                          fontSize: 13,
                          fontFamily: 'UberMove',
                        ),
                        decoration: const InputDecoration(
                          hintText: 'Paste magnet link here...',
                          hintStyle: TextStyle(
                            color: Colors.grey,
                            fontSize: 13,
                            fontFamily: 'UberMove',
                          ),
                          border: InputBorder.none,
                          contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  // ── Upload .torrent — full-width row of its own so it
                  // never has to compete for space with Cancel/Add on a
                  // narrow phone screen.
                  Obx(
                    () => SizedBox(
                      width: double.infinity,
                      child: ctrl.isAddingMagnet.value
                          ? Neumorphic(
                              style: btnStyle.copyWith(
                                color: const Color(0xFF2A2A2A),
                                boxShape: NeumorphicBoxShape.roundRect(BorderRadius.circular(8)),
                              ),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                mainAxisSize: MainAxisSize.min,
                                children: const [
                                  Icon(Icons.upload_file_rounded, size: 16, color: Colors.grey),
                                  SizedBox(width: 6),
                                  Text(
                                    'Upload .torrent file',
                                    style: TextStyle(
                                      color: Colors.grey,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                      fontFamily: 'UberMove',
                                    ),
                                  ),
                                ],
                              ),
                            )
                          : _tapButton(
                              onTap: pickAndUploadTorrentFile,
                              style: btnStyle.copyWith(
                                color: const Color(0xFF2A2A2A),
                                boxShape: NeumorphicBoxShape.roundRect(BorderRadius.circular(8)),
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                mainAxisSize: MainAxisSize.min,
                                children: const [
                                  Icon(Icons.upload_file_rounded, size: 16, color: Colors.white),
                                  SizedBox(width: 6),
                                  Text(
                                    'Upload .torrent file',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                      fontFamily: 'UberMove',
                                    ),
                                  ),
                                ],
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: Obx(
                          () => _tapButton(
                            onTap: ctrl.isAddingMagnet.value ? () {} : cancelDialog,
                            style: btnStyle.copyWith(
                              color: const Color(0xFFD53B30),
                              boxShape: NeumorphicBoxShape.roundRect(BorderRadius.circular(8)),
                            ),
                            child: const Center(
                              child: Text(
                                'Cancel',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: Colors.white,
                                  fontFamily: 'UberMove',
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Obx(
                          () => _tapButton(
                            onTap: ctrl.isAddingMagnet.value ? () {} : submitMagnet,
                            style: btnStyle.copyWith(
                              boxShape: NeumorphicBoxShape.roundRect(BorderRadius.circular(8)),
                            ),
                            child: Center(
                              child: Text(
                                ctrl.isAddingMagnet.value ? 'Adding...' : 'Add',
                                style: TextStyle(
                                  color: ctrl.isAddingMagnet.value ? Colors.grey : Colors.white,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                  fontFamily: 'UberMove',
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  // ─── Delete confirmation (works for a torrent OR a single file) ────────────
  static void confirmDelete(
    BuildContext context, {
    required String name,
    required VoidCallback onConfirm,
  }) {
    // Guards against a double-fire (e.g. a stray double-tap or overlapping
    // gesture) triggering onConfirm/Get.back() twice, which could otherwise
    // pop a screen that isn't this dialog.
    bool handled = false;

    void doDelete() {
      if (handled) return;
      handled = true;
      Get.back();
      onConfirm();
    }

    void cancelDelete() {
      if (handled) return;
      handled = true;
      Get.back();
    }

    Get.dialog(
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.75),
      Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        child: Builder(
          builder: (context) {
            return Container(
              width: _dialogWidth(context),
              decoration: BoxDecoration(
                gradient: _bgGradient,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.6),
                    blurRadius: 24,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.delete_outline_rounded, color: Color(0xFFFF6B6B), size: 22),
                      SizedBox(width: 10),
                      Text(
                        'Delete',
                        style: TextStyle(
                          color: textColor,
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                          fontFamily: 'UberMove',
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Are you sure you want to permanently delete:',
                    style: TextStyle(color: Colors.grey, fontSize: 12, fontFamily: 'UberMove'),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.04),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.05)),
                    ),
                    child: Text(
                      name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        fontFamily: 'UberMove',
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Expanded(
                        child: _tapButton(
                          onTap: cancelDelete,
                          style: btnStyle.copyWith(
                            boxShape: NeumorphicBoxShape.roundRect(BorderRadius.circular(8)),
                          ),
                          child: const Center(
                            child: Text(
                              'Cancel',
                              style: TextStyle(
                                fontSize: 13,
                                color: Colors.white,
                                fontFamily: 'UberMove',
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _tapButton(
                          onTap: doDelete,
                          style: btnStyle.copyWith(
                            color: const Color(0xFFD53B30),
                            boxShape: NeumorphicBoxShape.roundRect(BorderRadius.circular(8)),
                          ),
                          child: const Center(
                            child: Text(
                              'Delete',
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                                fontFamily: 'UberMove',
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  // ─── Download link bottom sheet (single file) ───────────────────────────────
  static Future<void> showDownloadLink(
    BuildContext context,
    SeedrApi api,
    String fileId,
  ) async {
    try {
      final url = await api.getFileDownload(fileId);
      _showDownloadSheet(context, api, url);
    } catch (e) {
      AppSnack.error(e.toString().replaceAll('Exception: ', ''));
    }
  }

  // ─── Download link bottom sheet (whole folder, as an archive/zip) ──────────
  // Backed by GET /download/archive/{uniq}, where uniq is the folder's id.
  // Shares the exact same bottom-sheet UI as showDownloadLink so folders and
  // files look and behave identically apart from how the URL is resolved.
  static Future<void> showFolderDownloadLink(
    BuildContext context,
    SeedrApi api,
    String folderId,
  ) async {
    try {
      final url = await api.getFolderArchiveDownload(folderId);
      _showDownloadSheet(context, api, url);
    } catch (e) {
      AppSnack.error(e.toString().replaceAll('Exception: ', ''));
    }
  }

  static void _showDownloadSheet(BuildContext context, SeedrApi api, String url) {
    Get.bottomSheet(
      FractionallySizedBox(
        widthFactor: 1.0,
        child: Container(
          width: double.infinity,
          decoration: BoxDecoration(
            gradient: _bgGradient,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
            border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.6),
                blurRadius: 24,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        margin: const EdgeInsets.only(bottom: 16),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                    const Row(
                      children: [
                        Icon(Icons.link_rounded, color: accent, size: 22),
                        SizedBox(width: 10),
                        Text(
                          'Download Link',
                          style: TextStyle(
                            color: textColor,
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                            fontFamily: 'UberMove',
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      child: Neumorphic(
                        style: NeumorphicStyle(
                          depth: 4,
                          intensity: 0.9,
                          color: const Color(0xFF0E0E0E),
                          lightSource: LightSource.topLeft,
                          shadowLightColor: Colors.white10,
                          shadowDarkColor: Colors.black87,
                          boxShape: NeumorphicBoxShape.roundRect(BorderRadius.circular(12)),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: SelectableText(
                            url,
                            style: const TextStyle(color: Colors.grey, fontSize: 12, fontFamily: 'UberMove'),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: _tapButton(
                            onTap: () {
                              Clipboard.setData(ClipboardData(text: url));
                              Get.back();
                              AppSnack.success('Link copied to clipboard');
                            },
                            style: btnStyle.copyWith(
                              boxShape: NeumorphicBoxShape.roundRect(BorderRadius.circular(6)),
                            ),
                            child: const Center(
                              child: Text(
                                'Copy Link',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontFamily: 'UberMove',
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _tapButton(
                            onTap: () async {
                              Get.back();
                              try {
                                final short = await api.shortUrl(url);
                                Clipboard.setData(ClipboardData(text: short));
                                AppSnack.success('Short URL copied');
                              } catch (_) {
                                AppSnack.error('URL shortening failed');
                              }
                            },
                            style: btnStyle.copyWith(
                              boxShape: NeumorphicBoxShape.roundRect(BorderRadius.circular(6)),
                            ),
                            child: const Center(
                              child: Text(
                                'Short & Copy',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontFamily: 'UberMove',
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: _tapButton(
                        onTap: () async {
                          Get.back();
                          final uri = Uri.parse(url);
                          if (await canLaunchUrl(uri)) {
                            await launchUrl(uri, mode: LaunchMode.externalApplication);
                          } else {
                            AppSnack.error('Could not open link');
                          }
                        },
                        style: btnStyle.copyWith(
                          color: accent,
                          boxShape: NeumorphicBoxShape.roundRect(BorderRadius.circular(6)),
                        ),
                        child: const Center(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.open_in_browser_rounded, color: Colors.white, size: 16),
                              SizedBox(width: 8),
                              Text(
                                'Download',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontFamily: 'UberMove',
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      ignoreSafeArea: false,
    );
  }
}