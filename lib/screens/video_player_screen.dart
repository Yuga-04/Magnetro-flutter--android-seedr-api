import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:screen_brightness/screen_brightness.dart';
import 'package:volume_controller/volume_controller.dart';

// ── Aspect Ratio Options ──────────────────────────────────────────────────────
enum _AspectRatioOption {
  bestFit,
  fitToScreen;

  String get label {
    switch (this) {
      case bestFit:
        return 'Best Fit';
      case fitToScreen:
        return 'Fit Screen';
    }
  }

  _AspectRatioOption get next {
    final values = _AspectRatioOption.values;
    return values[(index + 1) % values.length];
  }
}

// Which axis was locked for the current pan gesture
enum _DragAxis { none, horizontal, vertical }

class VideoPlayerScreen extends StatefulWidget {
  final String url;
  final String title;

  const VideoPlayerScreen({super.key, required this.url, required this.title});

  @override
  State<VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

class _VideoPlayerScreenState extends State<VideoPlayerScreen>
    with TickerProviderStateMixin {
  // ── Core ──────────────────────────────────────────────────────────────────
  late final Player _player;
  late final VideoController _controller;

  // ── UI State ──────────────────────────────────────────────────────────────
  bool _showControls = true;
  bool _isBuffering = false;
  bool _isPlaying = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;

  // ── Lock State ────────────────────────────────────────────────────────────
  bool _isLocked = false;
  bool _showUnlockButton = true;
  Timer? _hideUnlockTimer;

  // ── Tracks ────────────────────────────────────────────────────────────────
  List<AudioTrack> _audioTracks = [];
  List<SubtitleTrack> _subtitleTracks = [];
  AudioTrack? _selectedAudio;
  SubtitleTrack _selectedSubtitle = SubtitleTrack.no();
  bool _subtitlesEnabled = false;

  // ── Aspect Ratio ──────────────────────────────────────────────────────────
  _AspectRatioOption _aspectRatio = _AspectRatioOption.bestFit;

  // ── Time Display ──────────────────────────────────────────────────────────
  bool _showRemainingTime = false;

  // ── Overlay Feedback ──────────────────────────────────────────────────────
  bool _showSeekLeft = false;
  bool _showSeekRight = false;
  bool _showPlayPause = false;
  IconData _playPauseIcon = Icons.play_arrow_rounded;

  // ── Brightness / Volume ───────────────────────────────────────────────────
  double _brightness = 0.5;
  double _volume = 0.5;
  bool _showBrightnessOverlay = false;
  bool _showVolumeOverlay = false;
  bool _isSettingVolume = false;

  // ── Swipe Seek ────────────────────────────────────────────────────────────
  bool _isSwipeSeeking = false;
  double _swipeSeekDragValue = 0;
  Duration _swipeSeekPosition = Duration.zero;

  // ── Tap Timing ────────────────────────────────────────────────────────────
  int _leftTapCount = 0;
  int _rightTapCount = 0;

  // ── Slider Seek (bottom bar) ──────────────────────────────────────────────
  bool _isDraggingSeek = false;
  double _seekDragValue = 0;

  // ── Gesture Direction Lock ────────────────────────────────────────────────
  _DragAxis _leftDragAxis = _DragAxis.none;
  _DragAxis _rightDragAxis = _DragAxis.none;
  Offset _leftDragStart = Offset.zero;
  Offset _rightDragStart = Offset.zero;
  double _leftDragStartValue = 0;
  double _rightDragStartValue = 0;
  Duration _swipeSeekBasePosition = Duration.zero;

  // ── Timers ────────────────────────────────────────────────────────────────
  Timer? _hideControlsTimer;
  Timer? _feedbackTimer;
  Timer? _seekLeftFeedbackTimer;
  Timer? _seekRightFeedbackTimer;

  // ── Animations ────────────────────────────────────────────────────────────
  late AnimationController _controlsFadeAnim;
  late AnimationController _seekLeftAnim;
  late AnimationController _seekRightAnim;
  late AnimationController _playPauseAnim;
  AnimationController? _unlockButtonAnim;

  // ── Subscriptions ─────────────────────────────────────────────────────────
  final List<StreamSubscription> _subs = [];

  static const double _swipeSeekPixelsForFullScrub = 700.0;
  static const double _axisLockThreshold = 10.0;

  @override
  void initState() {
    super.initState();
    _initAnimations();
    _player = Player();
    _controller = VideoController(_player);
    Future.microtask(_initPlayer);
    _initSystemUi();
    _loadBrightnessAndVolume();
  }

  void _initAnimations() {
    _controlsFadeAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 250),
      value: 1.0,
    );
    _seekLeftAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    );
    _seekRightAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    );
    _playPauseAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    _unlockButtonAnim ??= AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
      value: 1.0,
    );
  }

  void _initPlayer() {
    _subs.addAll([
      _player.stream.playing.listen((v) => setState(() => _isPlaying = v)),
      _player.stream.buffering.listen((v) => setState(() => _isBuffering = v)),
      _player.stream.position.listen((v) {
        if (!_isDraggingSeek && !_isSwipeSeeking) {
          setState(() => _position = v);
        }
      }),
      _player.stream.duration.listen((v) => setState(() => _duration = v)),
      _player.stream.tracks.listen((tracks) {
        if (!mounted) return;
        setState(() {
          _audioTracks = tracks.audio;
          _subtitleTracks = tracks.subtitle;
        });
      }),
      _player.stream.track.listen((track) {
        if (!mounted) return;
        setState(() {
          _selectedAudio = track.audio;
          _selectedSubtitle = track.subtitle;
        });
      }),
    ]);

    _player.open(Media(widget.url));
    _player.setSubtitleTrack(SubtitleTrack.no());
    _startHideControlsTimer();
  }

  void _initSystemUi() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
  }

  Future<void> _loadBrightnessAndVolume() async {
    try {
      _brightness = await ScreenBrightness().current;
    } catch (_) {
      _brightness = 0.5;
    }
    try {
      VolumeController().showSystemUI = false;
      VolumeController().listener((v) {
        if (mounted) setState(() => _volume = v);
      });
      _volume = await VolumeController().getVolume();
    } catch (_) {
      _volume = 0.5;
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    for (final s in _subs) s.cancel();
    _player.dispose();
    _controlsFadeAnim.dispose();
    _seekLeftAnim.dispose();
    _seekRightAnim.dispose();
    _playPauseAnim.dispose();
    _unlockButtonAnim?.dispose();
    _hideControlsTimer?.cancel();
    _feedbackTimer?.cancel();
    _seekLeftFeedbackTimer?.cancel();
    _seekRightFeedbackTimer?.cancel();
    _hideUnlockTimer?.cancel();
    VolumeController().removeListener();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    super.dispose();
  }

  // ── Lock / Unlock ─────────────────────────────────────────────────────────
  void _lockControls() {
    _hideControlsTimer?.cancel();
    _controlsFadeAnim.reverse();
    setState(() {
      _isLocked = true;
      _showControls = false;
      _showUnlockButton = true;
    });
    _unlockButtonAnim?.forward(from: 0);
    _startHideUnlockButtonTimer();
  }

  void _unlockControls() {
    _hideUnlockTimer?.cancel();
    setState(() {
      _isLocked = false;
      _showUnlockButton = false;
    });
    _showControlsTemporarily();
  }

  /// While locked, a single tap anywhere briefly shows the unlock button again.
  void _onLockedTap() {
    _hideUnlockTimer?.cancel();
    _unlockButtonAnim?.forward(from: 0);
    setState(() => _showUnlockButton = true);
    _startHideUnlockButtonTimer();
  }

  void _startHideUnlockButtonTimer() {
    _hideUnlockTimer?.cancel();
    _hideUnlockTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _isLocked) {
        _unlockButtonAnim?.reverse();
        setState(() => _showUnlockButton = false);
      }
    });
  }

  // ── Controls Visibility ───────────────────────────────────────────────────
  void _startHideControlsTimer() {
    _hideControlsTimer?.cancel();
    _hideControlsTimer = Timer(const Duration(seconds: 3), () {
      if (_isPlaying && mounted && !_isLocked) {
        _controlsFadeAnim.reverse();
        setState(() => _showControls = false);
      }
    });
  }

  void _showControlsTemporarily() {
    if (_isLocked) return;
    _controlsFadeAnim.forward();
    setState(() => _showControls = true);
    _startHideControlsTimer();
  }

  void _toggleControls() {
    if (_isLocked) return;
    if (_showControls) {
      _controlsFadeAnim.reverse();
      setState(() => _showControls = false);
      _hideControlsTimer?.cancel();
    } else {
      _showControlsTemporarily();
    }
  }

  // ── Play / Pause ──────────────────────────────────────────────────────────
  void _togglePlayPause() {
    if (_isLocked) return;
    _player.playOrPause();
    if (!_showControls) {
      setState(() {
        _playPauseIcon = _isPlaying
            ? Icons.pause_rounded
            : Icons.play_arrow_rounded;
        _showPlayPause = true;
      });
      _playPauseAnim.forward(from: 0);
      _feedbackTimer?.cancel();
      _feedbackTimer = Timer(const Duration(milliseconds: 600), () {
        if (mounted) setState(() => _showPlayPause = false);
      });
    }
  }

  // ── Double-tap Seek ───────────────────────────────────────────────────────
  void _seekLeft() {
    if (_isLocked) return;
    final targetMs = (_position.inMilliseconds - 10000).clamp(
      0,
      _duration.inMilliseconds,
    );
    _player.seek(Duration(milliseconds: targetMs));
    setState(() => _showSeekLeft = true);
    _seekLeftAnim.forward(from: 0);
    _seekLeftFeedbackTimer?.cancel();
    _seekLeftFeedbackTimer = Timer(const Duration(milliseconds: 800), () {
      if (mounted) setState(() => _showSeekLeft = false);
    });
  }

  void _seekRight() {
    if (_isLocked) return;
    final targetMs = (_position.inMilliseconds + 10000).clamp(
      0,
      _duration.inMilliseconds,
    );
    _player.seek(Duration(milliseconds: targetMs));
    setState(() => _showSeekRight = true);
    _seekRightAnim.forward(from: 0);
    _seekRightFeedbackTimer?.cancel();
    _seekRightFeedbackTimer = Timer(const Duration(milliseconds: 800), () {
      if (mounted) setState(() => _showSeekRight = false);
    });
  }

  // ── Aspect Ratio ──────────────────────────────────────────────────────────
  void _cycleAspectRatio() {
    setState(() => _aspectRatio = _aspectRatio.next);
    _showControlsTemporarily();
  }

  BoxFit get _videoFit {
    switch (_aspectRatio) {
      case _AspectRatioOption.bestFit:
        return BoxFit.contain;
      case _AspectRatioOption.fitToScreen:
        return BoxFit.cover;
    }
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // UNIFIED PAN HANDLERS
  // ═══════════════════════════════════════════════════════════════════════════

  void _onPanStart(DragStartDetails d, bool isLeftHalf) {
    if (_isLocked) return;
    if (isLeftHalf) {
      _leftDragAxis = _DragAxis.none;
      _leftDragStart = d.globalPosition;
      _leftDragStartValue = _brightness;
    } else {
      _rightDragAxis = _DragAxis.none;
      _rightDragStart = d.globalPosition;
      _rightDragStartValue = _volume;
    }
    _swipeSeekBasePosition = _position;
  }

  void _onPanUpdate(
    DragUpdateDetails d,
    bool isLeftHalf,
    double screenWidth,
    double screenHeight,
  ) {
    if (_isLocked) return;
    final startPos = isLeftHalf ? _leftDragStart : _rightDragStart;
    final currentAxis = isLeftHalf ? _leftDragAxis : _rightDragAxis;
    final delta = d.globalPosition - startPos;

    if (currentAxis == _DragAxis.none) {
      if (delta.distance < _axisLockThreshold) return;
      final axis = delta.dx.abs() > delta.dy.abs()
          ? _DragAxis.horizontal
          : _DragAxis.vertical;
      if (isLeftHalf) {
        _leftDragAxis = axis;
      } else {
        _rightDragAxis = axis;
      }
      if (axis == _DragAxis.vertical) {
        setState(() {
          if (isLeftHalf)
            _showBrightnessOverlay = true;
          else
            _showVolumeOverlay = true;
        });
      } else {
        setState(() => _isSwipeSeeking = true);
        _hideControlsTimer?.cancel();
      }
      return;
    }

    if (currentAxis == _DragAxis.vertical) {
      final vertDelta = (startPos.dy - d.globalPosition.dy) / screenHeight;
      if (isLeftHalf) {
        final newVal = (_leftDragStartValue + vertDelta).clamp(0.0, 1.0);
        setState(() => _brightness = newVal);
        ScreenBrightness().setScreenBrightness(newVal);
      } else {
        final newVal = (_rightDragStartValue + vertDelta).clamp(0.0, 1.0);
        setState(() => _volume = newVal);
        if (!_isSettingVolume) {
          _isSettingVolume = true;
          VolumeController().setVolume(newVal);
          Future.delayed(
            const Duration(milliseconds: 50),
            () => _isSettingVolume = false,
          );
        }
      }
      return;
    }

    if (currentAxis == _DragAxis.horizontal) {
      if (_duration.inMilliseconds == 0) return;
      final horizDelta = d.globalPosition.dx - startPos.dx;
      final fractionDelta = horizDelta / _swipeSeekPixelsForFullScrub;
      final newProgress =
          (_swipeSeekBasePosition.inMilliseconds / _duration.inMilliseconds +
                  fractionDelta)
              .clamp(0.0, 1.0);
      final newMs = (newProgress * _duration.inMilliseconds).round();
      setState(() {
        _isSwipeSeeking = true;
        _swipeSeekDragValue = newProgress;
        _swipeSeekPosition = Duration(milliseconds: newMs);
      });
    }
  }

  void _onPanEnd(DragEndDetails d, bool isLeftHalf) {
    if (_isLocked) return;
    final axis = isLeftHalf ? _leftDragAxis : _rightDragAxis;

    if (axis == _DragAxis.vertical) {
      Future.delayed(const Duration(seconds: 1), () {
        if (mounted) {
          setState(() {
            if (isLeftHalf)
              _showBrightnessOverlay = false;
            else
              _showVolumeOverlay = false;
          });
        }
      });
    }

    if (axis == _DragAxis.horizontal) {
      if (_duration.inMilliseconds > 0 && _isSwipeSeeking) {
        final ms = (_swipeSeekDragValue * _duration.inMilliseconds).round();
        _player.seek(Duration(milliseconds: ms));
        setState(() {
          _position = Duration(milliseconds: ms);
          _isSwipeSeeking = false;
        });
        _showControlsTemporarily();
      }
    }

    if (isLeftHalf) {
      _leftDragAxis = _DragAxis.none;
    } else {
      _rightDragAxis = _DragAxis.none;
    }
  }

  // ── Track Sheets ──────────────────────────────────────────────────────────
  void _openSheet(Widget sheet) {
    _hideControlsTimer?.cancel();
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => sheet,
    ).whenComplete(_showControlsTemporarily);
  }

  bool _isRealAudioTrack(AudioTrack t) => t.id != 'no' && t.id != 'auto';
  bool _isRealSubtitleTrack(SubtitleTrack t) => t.id != 'no' && t.id != 'auto';

  void _showAudioSheet() {
    final firstRealTrack = _audioTracks.where(_isRealAudioTrack).isNotEmpty
        ? _audioTracks.where(_isRealAudioTrack).first
        : null;
    final bool isOff = _selectedAudio?.id == 'no';
    final bool isAuto = _selectedAudio == null || _selectedAudio?.id == 'auto';

    _openSheet(
      _TrackSheet(
        title: 'Audio Track',
        icon: Icons.music_note_rounded,
        items: [
          _TrackItem(
            label: 'Off',
            isSelected: isOff,
            onTap: () {
              _player.setAudioTrack(AudioTrack.no());
              setState(() => _selectedAudio = AudioTrack.no());
              Navigator.pop(context);
            },
          ),
          ..._audioTracks.where(_isRealAudioTrack).map((t) {
            final isSelected = isAuto
                ? t.id == firstRealTrack?.id
                : _selectedAudio?.id == t.id;
            return _TrackItem(
              label: _audioLabel(t),
              isSelected: isSelected,
              onTap: () {
                _player.setAudioTrack(t);
                setState(() => _selectedAudio = t);
                Navigator.pop(context);
              },
            );
          }),
        ],
        emptyMessage: 'No audio tracks found',
      ),
    );
  }

  void _showSubtitleSheet() => _openSheet(
    _TrackSheet(
      title: 'Subtitles',
      icon: Icons.subtitles_rounded,
      items: [
        _TrackItem(
          label: 'Off',
          isSelected: !_subtitlesEnabled,
          onTap: () {
            _player.setSubtitleTrack(SubtitleTrack.no());
            setState(() {
              _subtitlesEnabled = false;
              _selectedSubtitle = SubtitleTrack.no();
            });
            Navigator.pop(context);
          },
        ),
        ..._subtitleTracks.where(_isRealSubtitleTrack).map((t) {
          final isSelected = _subtitlesEnabled && t.id == _selectedSubtitle.id;
          return _TrackItem(
            label: _subtitleLabel(t),
            isSelected: isSelected,
            onTap: () {
              _player.setSubtitleTrack(t);
              setState(() {
                _subtitlesEnabled = true;
                _selectedSubtitle = t;
              });
              Navigator.pop(context);
            },
          );
        }),
      ],
      emptyMessage: 'No subtitle tracks found',
    ),
  );

  String _audioLabel(AudioTrack t) {
    final parts = <String>[];
    if (t.language != null && t.language!.isNotEmpty)
      parts.add(t.language!.toUpperCase());
    if (t.title != null && t.title!.isNotEmpty) parts.add(t.title!);
    if (parts.isEmpty) parts.add('Track ${t.id}');
    return parts.isEmpty ? 'Unknown' : parts.join(' — ');
  }

  String _subtitleLabel(SubtitleTrack t) {
    final parts = <String>[];
    if (t.language != null && t.language!.isNotEmpty)
      parts.add(t.language!.toUpperCase());
    if (t.title != null && t.title!.isNotEmpty) parts.add(t.title!);
    if (parts.isEmpty) parts.add('Track ${t.id}');
    return parts.isEmpty ? 'Unknown' : parts.join(' — ');
  }

  String _fmt(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final w = size.width;
    final h = size.height;
    final half = w / 2;

    final Widget rawVideo = Video(
      controller: _controller,
      controls: NoVideoControls,
      fill: Colors.black,
      fit: _videoFit,
    );
    final Widget videoWidget = _aspectRatio == _AspectRatioOption.fitToScreen
        ? ClipRect(child: rawVideo)
        : rawVideo;

    final displayPosition = _isSwipeSeeking ? _swipeSeekPosition : _position;

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          // ── Video ────────────────────────────────────────────────────────
          Positioned.fill(child: videoWidget),

          // ── Gesture Layer (disabled when locked) ─────────────────────────
          if (!_isLocked) ...[
            // Left half
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: half,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: () {
                  _leftTapCount++;
                  final thisTap = _leftTapCount;
                  Future.delayed(const Duration(milliseconds: 300), () {
                    if (!mounted) return;
                    if (_leftTapCount == thisTap) {
                      _leftTapCount = 0;
                      _toggleControls();
                    }
                  });
                },
                onDoubleTap: () {
                  _leftTapCount++;
                  _seekLeft();
                },
                onPanStart: (d) => _onPanStart(d, true),
                onPanUpdate: (d) => _onPanUpdate(d, true, w, h),
                onPanEnd: (d) => _onPanEnd(d, true),
              ),
            ),

            // Right half
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              width: half,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: () {
                  _rightTapCount++;
                  final thisTap = _rightTapCount;
                  Future.delayed(const Duration(milliseconds: 300), () {
                    if (!mounted) return;
                    if (_rightTapCount == thisTap) {
                      _rightTapCount = 0;
                      _toggleControls();
                    }
                  });
                },
                onDoubleTap: () {
                  _rightTapCount++;
                  _seekRight();
                },
                onPanStart: (d) => _onPanStart(d, false),
                onPanUpdate: (d) => _onPanUpdate(d, false, w, h),
                onPanEnd: (d) => _onPanEnd(d, false),
              ),
            ),

            // Centre tap zone (play/pause)
            Align(
              alignment: Alignment.center,
              child: SizedBox(
                width: 80,
                height: h,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: _togglePlayPause,
                ),
              ),
            ),
          ],

          // ── Locked: full-screen absorber + tap to show unlock button ─────
          if (_isLocked)
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _onLockedTap,
                onPanStart: (_) => _onLockedTap(),
                child: const SizedBox.expand(),
              ),
            ),

          // ── Swipe Seek Overlay ────────────────────────────────────────────
          if (_isSwipeSeeking)
            Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.6),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: () {
                  final deltaMs =
                      _swipeSeekPosition.inMilliseconds -
                      _swipeSeekBasePosition.inMilliseconds;
                  final isForward = deltaMs >= 0;
                  final deltaDuration = Duration(milliseconds: deltaMs.abs());
                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        isForward
                            ? Icons.fast_forward_rounded
                            : Icons.fast_rewind_rounded,
                        color: Colors.white70,
                        size: 16,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${isForward ? "+" : "-"}${_fmt(deltaDuration)}',
                        style: const TextStyle(
                          fontFamily: 'UberMove',
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        _fmt(_swipeSeekPosition),
                        style: const TextStyle(
                          fontFamily: 'UberMove',
                          color: Colors.white54,
                          fontSize: 13,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ],
                  );
                }(),
              ),
            ),

          // ── Buffering ─────────────────────────────────────────────────────
          if (_isBuffering)
            const Center(
              child: SizedBox(
                width: 48,
                height: 48,
                child: CircularProgressIndicator(
                  color: Colors.white,
                  strokeWidth: 2.5,
                ),
              ),
            ),

          // ── Double-tap Seek Feedbacks ─────────────────────────────────────
          if (_showSeekLeft)
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: half,
              child: _SeekFeedback(
                isLeft: true,
                seconds: 10,
                anim: _seekLeftAnim,
              ),
            ),
          if (_showSeekRight)
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              width: half,
              child: _SeekFeedback(
                isLeft: false,
                seconds: 10,
                anim: _seekRightAnim,
              ),
            ),

          // ── Play/Pause Feedback ───────────────────────────────────────────
          if (_showPlayPause)
            Center(
              child: ScaleTransition(
                scale: CurvedAnimation(
                  parent: _playPauseAnim,
                  curve: Curves.elasticOut,
                ),
                child: FadeTransition(
                  opacity: ReverseAnimation(
                    CurvedAnimation(
                      parent: _playPauseAnim,
                      curve: const Interval(0.6, 1.0),
                    ),
                  ),
                  child: Container(
                    width: 72,
                    height: 72,
                    decoration: BoxDecoration(
                      color: Colors.black.withOpacity(0.55),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(_playPauseIcon, color: Colors.white, size: 38),
                  ),
                ),
              ),
            ),

          // ── Brightness Overlay ────────────────────────────────────────────
          if (_showBrightnessOverlay)
            Positioned(
              left: 24,
              top: h * 0.2,
              bottom: h * 0.2,
              child: _SliderOverlay(
                icon: Icons.brightness_6_rounded,
                value: _brightness,
              ),
            ),

          // ── Volume Overlay ────────────────────────────────────────────────
          if (_showVolumeOverlay)
            Positioned(
              right: 24,
              top: h * 0.2,
              bottom: h * 0.2,
              child: _SliderOverlay(
                icon: Icons.volume_up_rounded,
                value: _volume,
              ),
            ),

          // ── Controls Overlay (hidden when locked) ─────────────────────────
          if (!_isLocked)
            FadeTransition(
              opacity: _controlsFadeAnim,
              child: _showControls
                  ? _ControlsOverlay(
                      title: widget.title,
                      isPlaying: _isPlaying,
                      position: displayPosition,
                      duration: _duration,
                      isDraggingSeek: _isDraggingSeek,
                      seekDragValue: _seekDragValue,
                      subtitlesEnabled: _subtitlesEnabled,
                      showRemainingTime: _showRemainingTime,
                      aspectRatio: _aspectRatio,
                      onPlayPause: _togglePlayPause,
                      onBack: () => Navigator.of(context).pop(),
                      onAudio: _showAudioSheet,
                      onSubtitle: _showSubtitleSheet,
                      onAspectRatio: _cycleAspectRatio,
                      onToggleTimeDisplay: () => setState(
                        () => _showRemainingTime = !_showRemainingTime,
                      ),
                      onLock: _lockControls,
                      onSeekChanged: (v) => setState(() {
                        _isDraggingSeek = true;
                        _seekDragValue = v;
                      }),
                      onSeekEnd: (v) {
                        final ms = (v * _duration.inMilliseconds).round();
                        _player.seek(Duration(milliseconds: ms));
                        setState(() => _isDraggingSeek = false);
                        _showControlsTemporarily();
                      },
                      fmt: _fmt,
                    )
                  : const SizedBox.shrink(),
            ),

          // ── Unlock Button (shown when locked) ─────────────────────────────
          if (_isLocked && _showUnlockButton)
            Positioned(
              top: 14,
              right: 20,
              child: FadeTransition(
                opacity: _unlockButtonAnim ?? const AlwaysStoppedAnimation(1.0),
                child: GestureDetector(
                  onTap: _unlockControls,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withOpacity(0.35),
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: Colors.white24, width: 1),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: const [
                        Icon(
                          Icons.lock_rounded,
                          color: Colors.white,
                          size: 15,
                        ),
                        SizedBox(width: 6),
                        Text(
                          'Unlock',
                          style: TextStyle(
                            fontFamily: 'UberMove',
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Controls Overlay
// ─────────────────────────────────────────────────────────────────────────────
class _ControlsOverlay extends StatelessWidget {
  final String title;
  final bool isPlaying;
  final Duration position;
  final Duration duration;
  final bool isDraggingSeek;
  final double seekDragValue;
  final bool subtitlesEnabled;
  final bool showRemainingTime;
  final _AspectRatioOption aspectRatio;
  final VoidCallback onPlayPause;
  final VoidCallback onBack;
  final VoidCallback onAudio;
  final VoidCallback onSubtitle;
  final VoidCallback onAspectRatio;
  final VoidCallback onToggleTimeDisplay;
  final VoidCallback onLock;
  final ValueChanged<double> onSeekChanged;
  final ValueChanged<double> onSeekEnd;
  final String Function(Duration) fmt;

  const _ControlsOverlay({
    required this.title,
    required this.isPlaying,
    required this.position,
    required this.duration,
    required this.isDraggingSeek,
    required this.seekDragValue,
    required this.subtitlesEnabled,
    required this.showRemainingTime,
    required this.aspectRatio,
    required this.onPlayPause,
    required this.onBack,
    required this.onAudio,
    required this.onSubtitle,
    required this.onAspectRatio,
    required this.onToggleTimeDisplay,
    required this.onLock,
    required this.onSeekChanged,
    required this.onSeekEnd,
    required this.fmt,
  });

  double get _progress {
    if (isDraggingSeek) return seekDragValue;
    if (duration.inMilliseconds == 0) return 0;
    return position.inMilliseconds / duration.inMilliseconds;
  }

  Duration get _currentPosition => isDraggingSeek
      ? Duration(
          milliseconds: (seekDragValue * duration.inMilliseconds).round(),
        )
      : position;

  Duration get _remainingTime => duration - _currentPosition;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        // Top gradient
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: 120,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.black.withOpacity(0.75), Colors.transparent],
              ),
            ),
          ),
        ),
        // Bottom gradient
        Positioned(
          bottom: 0,
          left: 0,
          right: 0,
          height: 140,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.topCenter,
                colors: [Colors.black.withOpacity(0.8), Colors.transparent],
              ),
            ),
          ),
        ),

        // Top bar
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: Row(
              children: [
                IconButton(
                  icon: const Icon(
                    Icons.arrow_back_ios_new_rounded,
                    color: Colors.white,
                    size: 20,
                  ),
                  onPressed: onBack,
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontFamily: 'UberMove',
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 20),
                _TopBarButton(
                  icon: Icons.aspect_ratio_rounded,
                  label: aspectRatio.label,
                  onTap: onAspectRatio,
                  active: aspectRatio != _AspectRatioOption.bestFit,
                ),
                const SizedBox(width: 10),
                _TopBarButton(
                  icon: Icons.music_note_rounded,
                  label: 'Audio',
                  onTap: onAudio,
                  active: false,
                ),
                const SizedBox(width: 10),
                _TopBarButton(
                  icon: Icons.subtitles_rounded,
                  label: 'CC',
                  onTap: onSubtitle,
                  active: subtitlesEnabled,
                ),
                const SizedBox(width: 10),
                // ── Lock Button ─────────────────────────────────────────────
                _TopBarButton(
                  icon: Icons.lock_open_rounded,
                  label: 'Lock',
                  onTap: onLock,
                  active: false,
                ),
                const SizedBox(width: 4),
              ],
            ),
          ),
        ),

        // Centre play/pause
        Center(
          child: GestureDetector(
            onTap: onPlayPause,
            child: Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.45),
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white24, width: 1.5),
              ),
              child: Icon(
                isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                color: Colors.white,
                size: 34,
              ),
            ),
          ),
        ),

        // Bottom bar
        Positioned(
          bottom: 0,
          left: 0,
          right: 0,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        fmt(_currentPosition),
                        style: const TextStyle(
                          fontFamily: 'UberMove',
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      GestureDetector(
                        onTap: onToggleTimeDisplay,
                        behavior: HitTestBehavior.opaque,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 2,
                          ),
                          child: Text(
                            showRemainingTime
                                ? '-${fmt(_remainingTime)}'
                                : fmt(duration),
                            style: const TextStyle(
                              fontFamily: 'UberMove',
                              color: Colors.white60,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                SliderTheme(
                  data: SliderThemeData(
                    trackHeight: 3,
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 7,
                    ),
                    overlayShape: const RoundSliderOverlayShape(
                      overlayRadius: 16,
                    ),
                    activeTrackColor: Colors.white,
                    inactiveTrackColor: Colors.white24,
                    thumbColor: Colors.white,
                    overlayColor: Colors.white24,
                  ),
                  child: Slider(
                    value: _progress.clamp(0.0, 1.0),
                    onChanged: onSeekChanged,
                    onChangeEnd: onSeekEnd,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Top Bar Button
// ─────────────────────────────────────────────────────────────────────────────
class _TopBarButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  static const _accent = Color(0xFFA91743);

  const _TopBarButton({
    required this.icon,
    required this.label,
    required this.onTap,
    required this.active,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, color: active ? _accent : Colors.white70, size: 20),
                const SizedBox(height: 2),
                Text(
                  label,
                  style: TextStyle(
                    fontFamily: 'UberMove',
                    color: active ? _accent : Colors.white70,
                    fontSize: 9,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            if (active)
              Positioned(
                top: -3,
                right: -3,
                child: Container(
                  width: 7,
                  height: 7,
                  decoration: const BoxDecoration(
                    color: _accent,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Track Bottom Sheet
// ─────────────────────────────────────────────────────────────────────────────
class _TrackSheet extends StatelessWidget {
  final String title;
  final IconData icon;
  final List<_TrackItem> items;
  final String emptyMessage;

  static const _bg = Color(0xFF181818);
  static const _accent = Color(0xFFA91743);

  const _TrackSheet({
    required this.title,
    required this.icon,
    required this.items,
    required this.emptyMessage,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.55,
      ),
      decoration: BoxDecoration(
        color: _bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        border: Border.all(color: Colors.white.withOpacity(0.07)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 36,
            height: 4,
            margin: const EdgeInsets.only(top: 12, bottom: 4),
            decoration: BoxDecoration(
              color: Colors.white24,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            child: Row(
              children: [
                Icon(icon, color: _accent, size: 20),
                const SizedBox(width: 10),
                Text(
                  title,
                  style: const TextStyle(
                    fontFamily: 'UberMove',
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          const Divider(color: Colors.white12, height: 1),
          items.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(28),
                  child: Text(
                    emptyMessage,
                    style: const TextStyle(
                      fontFamily: 'UberMove',
                      color: Colors.white38,
                      fontSize: 13,
                    ),
                  ),
                )
              : Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemCount: items.length,
                    separatorBuilder: (_, __) =>
                        const Divider(color: Colors.white12, height: 1),
                    itemBuilder: (_, i) => items[i],
                  ),
                ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Track Item Row
// ─────────────────────────────────────────────────────────────────────────────
class _TrackItem extends StatelessWidget {
  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  static const _accent = Color(0xFFA91743);

  const _TrackItem({
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      splashColor: Colors.white.withOpacity(0.05),
      highlightColor: Colors.white.withOpacity(0.03),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        child: Row(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: 3,
              height: 18,
              margin: const EdgeInsets.only(right: 14),
              decoration: BoxDecoration(
                color: isSelected ? _accent : Colors.transparent,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontFamily: 'UberMove',
                  color: isSelected ? Colors.white : Colors.white70,
                  fontSize: 13,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w400,
                ),
              ),
            ),
            if (isSelected)
              const Icon(Icons.check_rounded, color: _accent, size: 18),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Seek Feedback Widget (double-tap)
// ─────────────────────────────────────────────────────────────────────────────
class _SeekFeedback extends StatelessWidget {
  final bool isLeft;
  final int seconds;
  final AnimationController anim;

  const _SeekFeedback({
    required this.isLeft,
    required this.seconds,
    required this.anim,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: anim,
      builder: (_, __) {
        final opacity = anim.value < 0.6
            ? 1.0
            : 1.0 - ((anim.value - 0.6) / 0.4);
        return Opacity(
          opacity: opacity.clamp(0.0, 1.0),
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: isLeft ? Alignment.centerLeft : Alignment.centerRight,
                end: isLeft ? Alignment.centerRight : Alignment.centerLeft,
                colors: [Colors.black, Colors.transparent],
                stops: const [0.0, 0.75],
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  isLeft
                      ? Icons.fast_rewind_rounded
                      : Icons.fast_forward_rounded,
                  color: Colors.white,
                  size: 40,
                ),
                const SizedBox(height: 8),
                Text(
                  '$seconds seconds',
                  style: const TextStyle(
                    fontFamily: 'UberMove',
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Slider Overlay (Brightness / Volume)
// ─────────────────────────────────────────────────────────────────────────────
class _SliderOverlay extends StatelessWidget {
  final IconData icon;
  final double value;

  const _SliderOverlay({required this.icon, required this.value});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, color: Colors.white, size: 18),
          const SizedBox(height: 8),
          Expanded(
            child: RotatedBox(
              quarterTurns: -1,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: value,
                  backgroundColor: Colors.white24,
                  valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                  minHeight: 4,
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '${(value * 100).round()}%',
            style: const TextStyle(
              fontFamily: 'UberMove',
              color: Colors.white,
              fontSize: 10,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}