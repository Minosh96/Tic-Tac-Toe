import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../../../core/services/app_services.dart';
import '../../../core/services/call_controller.dart';
import '../../../domain/models/social_models.dart';
import '../../core/app_theme.dart';
import '../../core/widgets/live_user_avatar.dart';
import 'friend_chat_screen.dart';
import 'voice_call_screen.dart';

/// WhatsApp-Style Real-Time 1-to-1 Video Call Screen (v4.1.0):
/// - Dedicated Outgoing Video Call interface with local preview (zero video sent until accepted).
/// - Full-screen remote video with draggable corner local camera preview that snaps to corners.
/// - Tap corner preview to swap local/remote video views; tap screen to auto-hide/restore controls.
/// - Supports Android Picture-in-Picture (PiP), Minimize Call (into MinimizedCallBar + FloatingVideoPreview),
///   Switch Camera (front/rear), Camera On/Off, Mute/Unmute, Audio Output selector, Video Quality selector,
///   Switch to Voice-Only, Open Conversation, and End Call.
class VideoCallScreen extends StatefulWidget {
  const VideoCallScreen.outgoing({
    super.key,
    required this.services,
    required String calleeUid,
    required String calleeName,
    required String calleeAvatar,
    required String callerName,
    required String callerAvatar,
    String? roomId,
  })  : _mode = _VideoCallLaunchMode.outgoing,
        _peerUid = calleeUid,
        _peerName = calleeName,
        _peerAvatar = calleeAvatar,
        _myName = callerName,
        _myAvatar = callerAvatar,
        _roomId = roomId,
        _incomingSession = null;

  VideoCallScreen.incoming({
    super.key,
    required this.services,
    required VoiceCallSession session,
  })  : _mode = _VideoCallLaunchMode.incoming,
        _peerUid = session.callerUid,
        _peerName = session.callerName,
        _peerAvatar = session.callerAvatar,
        _myName = session.calleeName,
        _myAvatar = session.calleeAvatar,
        _roomId = session.roomId,
        _incomingSession = session;

  const VideoCallScreen.active({
    super.key,
    required this.services,
  })  : _mode = _VideoCallLaunchMode.restoreActive,
        _peerUid = '',
        _peerName = '',
        _peerAvatar = 'fox',
        _myName = '',
        _myAvatar = 'astro',
        _roomId = null,
        _incomingSession = null;

  final AppServices services;
  final _VideoCallLaunchMode _mode;
  final String _peerUid;
  final String _peerName;
  final String _peerAvatar;
  final String _myName;
  final String _myAvatar;
  final String? _roomId;
  final VoiceCallSession? _incomingSession;

  @override
  State<VideoCallScreen> createState() => _VideoCallScreenState();
}

enum _VideoCallLaunchMode { outgoing, incoming, restoreActive }

class _VideoCallScreenState extends State<VideoCallScreen> {
  bool _popping = false;
  bool _controlsVisible = true;
  bool _swappedViews = false;
  Timer? _autoHideTimer;

  // Draggable local preview position (top-right by default, initialized on layout)
  Offset? _previewOffset;

  CallController get _ctrl => widget.services.callController;

  @override
  void initState() {
    super.initState();
    _ctrl.setCallScreenVisible(true);
    _ctrl.addListener(_onControllerChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _initSession());
  }

  Future<void> _initSession() async {
    final prefs = widget.services.preferences;
    final startCameraOn = !prefs.joinVideoCameraOff;
    final frontCamera = prefs.defaultFrontCamera;
    final videoQuality = prefs.effectiveVideoQuality;
    final pipEnabled = prefs.pipEnabled;

    if (widget._mode == _VideoCallLaunchMode.outgoing) {
      await _ctrl.startOutgoingVideoCall(
        calleeUid: widget._peerUid,
        calleeName: widget._peerName,
        calleeAvatar: widget._peerAvatar,
        callerName: widget._myName,
        callerAvatar: widget._myAvatar,
        roomId: widget._roomId,
        startWithCameraOn: startCameraOn,
        frontCamera: frontCamera,
        videoQuality: videoQuality,
        pipEnabled: pipEnabled,
      );
    } else if (widget._mode == _VideoCallLaunchMode.incoming &&
        widget._incomingSession != null) {
      await _ctrl.acceptIncoming1on1Call(
        session: widget._incomingSession!,
        myName: widget._myName,
        myAvatar: widget._myAvatar,
        defaultSpeaker: true,
        startWithCameraOn: startCameraOn,
        frontCamera: frontCamera,
        videoQuality: videoQuality,
        pipEnabled: pipEnabled,
      );
    } else {
      _ctrl.expandCall();
    }
    _scheduleControlsAutoHide();
  }

  void _onControllerChanged() {
    if (!mounted || _popping) return;
    if (!_ctrl.hasActiveSession && _ctrl.state == CallLifecycleState.idle) {
      _popping = true;
      Navigator.maybePop(context);
      return;
    }
    // If downgraded to voice-only while viewing video screen, smoothly switch to VoiceCallScreen
    if (_ctrl.hasActiveSession && !_ctrl.isVideoCall && !_ctrl.isGroupCall) {
      _popping = true;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => VoiceCallScreen.active(services: widget.services),
        ),
      );
    }
  }

  void _scheduleControlsAutoHide() {
    _autoHideTimer?.cancel();
    if (!_ctrl.isConnected) return;
    _autoHideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && _ctrl.isConnected && _controlsVisible) {
        setState(() => _controlsVisible = false);
      }
    });
  }

  void _toggleControls() {
    setState(() => _controlsVisible = !_controlsVisible);
    if (_controlsVisible) {
      _scheduleControlsAutoHide();
    } else {
      _autoHideTimer?.cancel();
    }
  }

  @override
  void dispose() {
    _autoHideTimer?.cancel();
    _ctrl.setCallScreenVisible(false);
    _ctrl.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _minimizeCall() {
    if (_ctrl.hasActiveSession) {
      _ctrl.minimizeCall();
    }
    _popping = true;
    Navigator.maybePop(context);
  }

  void _openConversationDuringCall() {
    final peerUid = _ctrl.peerUid.isNotEmpty ? _ctrl.peerUid : widget._peerUid;
    final peerName =
        _ctrl.peerName.isNotEmpty ? _ctrl.peerName : widget._peerName;
    final peerAvatar =
        _ctrl.peerAvatar.isNotEmpty ? _ctrl.peerAvatar : widget._peerAvatar;
    if (peerUid.isEmpty) return;

    _ctrl.minimizeCall();
    _popping = true;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => FriendChatScreen(
          services: widget.services,
          friendUid: peerUid,
          friendName: peerName,
          friendAvatar: peerAvatar,
        ),
      ),
    );
  }

  void _showAudioOutputPicker() {
    final routes = _ctrl.availableRoutes;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.darkSurface,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '🔊 Select Audio Output',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 10),
              ListTile(
                leading: const Icon(
                  Icons.volume_up_rounded,
                  color: AppTheme.cyanAccent,
                ),
                title: const Text(
                  'Speakerphone',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                trailing: _ctrl.audioRoute == 'speaker'
                    ? const Icon(
                        Icons.check_circle_rounded,
                        color: Colors.greenAccent,
                      )
                    : null,
                onTap: () {
                  Navigator.pop(ctx);
                  _ctrl.selectAudioRoute('speaker');
                },
              ),
              ListTile(
                leading: const Icon(
                  Icons.hearing_rounded,
                  color: AppTheme.cyanAccent,
                ),
                title: const Text(
                  'Phone Earpiece',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                trailing: _ctrl.audioRoute == 'earpiece'
                    ? const Icon(
                        Icons.check_circle_rounded,
                        color: Colors.greenAccent,
                      )
                    : null,
                onTap: () {
                  Navigator.pop(ctx);
                  _ctrl.selectAudioRoute('earpiece');
                },
              ),
              if (routes.contains('bluetooth'))
                ListTile(
                  leading: const Icon(
                    Icons.bluetooth_audio_rounded,
                    color: AppTheme.cyanAccent,
                  ),
                  title: const Text(
                    'Bluetooth Headset',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  trailing: _ctrl.audioRoute == 'bluetooth'
                      ? const Icon(
                          Icons.check_circle_rounded,
                          color: Colors.greenAccent,
                        )
                      : null,
                  onTap: () {
                    Navigator.pop(ctx);
                    _ctrl.selectAudioRoute('bluetooth');
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _showQualityPicker() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.darkSurface,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '📹 Video Call Quality',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 8),
              for (final opt in const [
                ('auto', 'Auto (Balanced 480p)', 'Adapts smoothly to network'),
                ('data_saver', 'Data Saver (240p)', 'Uses less mobile data'),
                ('high', 'High Quality (720p HD)', 'Best clarity on Wi-Fi'),
              ])
                ListTile(
                  leading: Icon(
                    opt.$1 == 'high'
                        ? Icons.hd_rounded
                        : (opt.$1 == 'data_saver'
                            ? Icons.data_saver_on_rounded
                            : Icons.auto_awesome_rounded),
                    color: AppTheme.cyanAccent,
                  ),
                  title: Text(
                    opt.$2,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  subtitle: Text(
                    opt.$3,
                    style: const TextStyle(color: Colors.white60, fontSize: 12),
                  ),
                  trailing: _ctrl.videoQuality == opt.$1
                      ? const Icon(
                          Icons.check_circle_rounded,
                          color: Colors.greenAccent,
                        )
                      : null,
                  onTap: () {
                    Navigator.pop(ctx);
                    _ctrl.setVideoQuality(opt.$1);
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAvatarBackdrop({
    required String uid,
    required String name,
    required String avatar,
    required String subtitle,
    bool compact = false,
  }) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xFF141831),
            Color(0xFF0A0D1E),
          ],
        ),
      ),
      child: Center(
        child: Padding(
          padding: EdgeInsets.all(compact ? 8 : 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              LiveUserAvatar(
                services: widget.services,
                uid: uid,
                fallbackAvatarId: avatar,
                size: compact ? 48 : 112,
                borderColor: AppTheme.cyanAccent,
              ),
              SizedBox(height: compact ? 6 : 16),
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: compact ? 12 : 24,
                  fontWeight: FontWeight.w900,
                ),
              ),
              if (subtitle.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white70,
                    fontSize: compact ? 10 : 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, _) {
        if (_ctrl.hasActiveSession) {
          _ctrl.minimizeCall();
        }
      },
      child: ListenableBuilder(
        listenable: _ctrl,
        builder: (context, _) {
          final handle = _ctrl.active1on1Call;
          final isConnected = _ctrl.isConnected;
          final isReconnecting = _ctrl.state == CallLifecycleState.reconnecting;
          final isOutgoingRinging = !isConnected && _ctrl.isOutgoing;
          final peerUid =
              _ctrl.peerUid.isNotEmpty ? _ctrl.peerUid : widget._peerUid;
          final peerName =
              _ctrl.peerName.isNotEmpty ? _ctrl.peerName : widget._peerName;
          final peerAvatar = _ctrl.peerAvatar.isNotEmpty
              ? _ctrl.peerAvatar
              : widget._peerAvatar;

          final canShowRemoteVideo = handle != null &&
              isConnected &&
              _ctrl.remoteCameraOn &&
              (handle.remoteHasVideo.value ||
                  handle.remoteRenderer.srcObject != null) &&
              !_ctrl.videoFallbackAudioOnly;
          final canShowLocalVideo =
              handle != null && _ctrl.cameraOn && !_ctrl.videoFallbackAudioOnly;
          final mediaLabel = _ctrl.mediaState.label;

          // Native Android PiP compact layout
          if (_ctrl.isInPipMode) {
            return Scaffold(
              backgroundColor: Colors.black,
              body: Stack(
                fit: StackFit.expand,
                children: [
                  if (canShowRemoteVideo)
                    RTCVideoView(
                      handle.remoteRenderer,
                      objectFit:
                          RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                    )
                  else
                    _buildAvatarBackdrop(
                      uid: peerUid,
                      name: peerName,
                      avatar: peerAvatar,
                      subtitle:
                          isConnected ? _ctrl.formattedDuration : _ctrl.statusLabel,
                      compact: true,
                    ),
                  Positioned(
                    left: 6,
                    right: 6,
                    bottom: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.6),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '$peerName • ${_ctrl.formattedDuration}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          }

          return Scaffold(
            backgroundColor: Colors.black,
            body: LayoutBuilder(
              builder: (context, constraints) {
                final screenW = constraints.maxWidth;
                final screenH = constraints.maxHeight;
                const previewW = 114.0;
                const previewH = 162.0;
                final topSafe = MediaQuery.of(context).padding.top;
                final bottomSafe = MediaQuery.of(context).padding.bottom;

                final defaultOffset = Offset(
                  (screenW - previewW - 14).clamp(12.0, screenW),
                  (topSafe + 74).clamp(12.0, screenH - previewH - 120),
                );
                final currentOffset = _previewOffset ?? defaultOffset;

                Widget buildRemoteSurface() {
                  if (canShowRemoteVideo) {
                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        RTCVideoView(
                          handle.remoteRenderer,
                          key: ValueKey('remote_vid_${handle.callId}'),
                          objectFit:
                              RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                        ),
                        if (!handle.remoteVideoDecoding.value)
                          Positioned.fill(
                            child: IgnorePointer(
                              child: Center(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.65),
                                    borderRadius: BorderRadius.circular(18),
                                  ),
                                  child: Text(
                                    mediaLabel,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    );
                  }
                  return _buildAvatarBackdrop(
                    uid: peerUid,
                    name: peerName,
                    avatar: peerAvatar,
                    subtitle: !isConnected
                        ? (_ctrl.statusLabel.isNotEmpty
                            ? _ctrl.statusLabel
                            : 'Calling…')
                        : (_ctrl.videoFallbackAudioOnly
                            ? 'Video unavailable • Audio-only mode'
                            : (!_ctrl.remoteCameraOn
                                ? '$peerName’s camera is off'
                                : mediaLabel)),
                  );
                }

                Widget buildLocalSurface({required bool fullScreen}) {
                  if (canShowLocalVideo) {
                    return RTCVideoView(
                      handle.localRenderer,
                      key: ValueKey('local_vid_${handle.callId}'),
                      mirror: _ctrl.isFrontCamera,
                      objectFit:
                          RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                    );
                  }
                  return Container(
                    color: const Color(0xFF171B2E),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.videocam_off_rounded,
                            color: Colors.white54,
                            size: fullScreen ? 46 : 24,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Camera Off',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: fullScreen ? 14 : 10,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                final Widget fullScreenLayer;
                if (isOutgoingRinging) {
                  // Outgoing ringing screen: full-screen local camera preview (NOT transmitted yet!)
                  fullScreenLayer = canShowLocalVideo
                      ? Stack(
                          fit: StackFit.expand,
                          children: [
                            buildLocalSurface(fullScreen: true),
                            Container(
                              color: Colors.black.withValues(alpha: 0.42),
                            ),
                            Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  LiveUserAvatar(
                                    services: widget.services,
                                    uid: peerUid,
                                    fallbackAvatarId: peerAvatar,
                                    size: 108,
                                    borderColor: AppTheme.cyanAccent,
                                  ),
                                  const SizedBox(height: 16),
                                  Text(
                                    peerName,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 26,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 6,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.black.withValues(alpha: 0.55),
                                      borderRadius: BorderRadius.circular(18),
                                    ),
                                    child: Text(
                                      _ctrl.statusLabel.isNotEmpty
                                          ? _ctrl.statusLabel
                                          : 'Ringing…',
                                      style: const TextStyle(
                                        color: AppTheme.cyanAccent,
                                        fontWeight: FontWeight.w800,
                                        fontSize: 14,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    '🔒 Video preview is private until $peerName answers',
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        )
                      : _buildAvatarBackdrop(
                          uid: peerUid,
                          name: peerName,
                          avatar: peerAvatar,
                          subtitle: _ctrl.statusLabel.isNotEmpty
                              ? _ctrl.statusLabel
                              : 'Ringing…',
                        );
                } else {
                  fullScreenLayer = _swappedViews
                      ? buildLocalSurface(fullScreen: true)
                      : buildRemoteSurface();
                }

                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: isConnected ? _toggleControls : null,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      fullScreenLayer,

                      // Draggable corner preview (shown once connected and not in audio-only fallback)
                      if (isConnected && !_ctrl.videoFallbackAudioOnly)
                        Positioned(
                          left: currentOffset.dx
                              .clamp(12.0, screenW - previewW - 12.0),
                          top: currentOffset.dy
                              .clamp(topSafe + 12.0, screenH - previewH - bottomSafe - 12.0),
                          child: GestureDetector(
                            onTap: () =>
                                setState(() => _swappedViews = !_swappedViews),
                            onPanUpdate: (details) {
                              setState(() {
                                final base = _previewOffset ?? defaultOffset;
                                _previewOffset = Offset(
                                  (base.dx + details.delta.dx)
                                      .clamp(12.0, screenW - previewW - 12.0),
                                  (base.dy + details.delta.dy).clamp(
                                    topSafe + 12.0,
                                    screenH - previewH - bottomSafe - 12.0,
                                  ),
                                );
                              });
                            },
                            onPanEnd: (_) {
                              // Snap cleanly to nearest corner
                              final pos = _previewOffset ?? defaultOffset;
                              final snapLeft = pos.dx < (screenW - previewW) / 2
                                  ? 14.0
                                  : (screenW - previewW - 14.0);
                              final snapTop = pos.dy < (screenH - previewH) / 2
                                  ? (topSafe + 74.0)
                                  : (screenH - previewH - bottomSafe - 134.0);
                              setState(() {
                                _previewOffset = Offset(snapLeft, snapTop);
                              });
                            },
                            child: Container(
                              width: previewW,
                              height: previewH,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.7),
                                  width: 2,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.5),
                                    blurRadius: 12,
                                  ),
                                ],
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  _swappedViews
                                      ? buildRemoteSurface()
                                      : buildLocalSurface(fullScreen: false),
                                  Positioned(
                                    right: 6,
                                    bottom: 6,
                                    child: Container(
                                      padding: const EdgeInsets.all(4),
                                      decoration: BoxDecoration(
                                        color:
                                            Colors.black.withValues(alpha: 0.55),
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(
                                        Icons.swap_horiz_rounded,
                                        color: Colors.white,
                                        size: 14,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),

                      // Top bar (Participant info, Minimize, PiP, Quality, Open Chat)
                      AnimatedOpacity(
                        opacity: (_controlsVisible || !isConnected) ? 1.0 : 0.0,
                        duration: const Duration(milliseconds: 220),
                        child: IgnorePointer(
                          ignoring: !(_controlsVisible || !isConnected),
                          child: Align(
                            alignment: Alignment.topCenter,
                            child: Container(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    Colors.black.withValues(alpha: 0.78),
                                    Colors.transparent,
                                  ],
                                ),
                              ),
                              padding: EdgeInsets.fromLTRB(
                                8,
                                topSafe + 6,
                                8,
                                16,
                              ),
                              child: Row(
                                children: [
                                  IconButton(
                                    tooltip: 'Minimize Video Call',
                                    icon: const Icon(
                                      Icons.keyboard_arrow_down_rounded,
                                      color: Colors.white,
                                      size: 30,
                                    ),
                                    onPressed: _minimizeCall,
                                  ),
                                  Expanded(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          peerName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.w900,
                                            fontSize: 16,
                                          ),
                                        ),
                                        Row(
                                          children: [
                                            Icon(
                                              isReconnecting
                                                  ? Icons.signal_cellular_connected_no_internet_0_bar_rounded
                                                  : Icons.videocam_rounded,
                                              size: 14,
                                              color: isReconnecting
                                                  ? Colors.amberAccent
                                                  : (isConnected
                                                      ? Colors.greenAccent
                                                      : AppTheme.cyanAccent),
                                            ),
                                            const SizedBox(width: 4),
                                            Text(
                                              isReconnecting
                                                  ? 'Reconnecting • ${_ctrl.formattedDuration}'
                                                  : (isConnected
                                                      ? _ctrl.formattedDuration
                                                      : _ctrl.statusLabel),
                                              style: TextStyle(
                                                color: isReconnecting
                                                    ? Colors.amberAccent
                                                    : Colors.white70,
                                                fontSize: 12,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (isConnected)
                                    IconButton(
                                      tooltip: 'Video Quality',
                                      icon: const Icon(
                                        Icons.hd_outlined,
                                        color: Colors.white,
                                      ),
                                      onPressed: _showQualityPicker,
                                    ),
                                  if (isConnected &&
                                      widget.services.preferences.pipEnabled)
                                    IconButton(
                                      tooltip: 'Picture-in-Picture',
                                      icon: const Icon(
                                        Icons.picture_in_picture_alt_rounded,
                                        color: Colors.white,
                                      ),
                                      onPressed: () => _ctrl.enterPipMode(),
                                    ),
                                  IconButton(
                                    tooltip: 'Open Conversation',
                                    icon: const Icon(
                                      Icons.chat_bubble_outline_rounded,
                                      color: Colors.white,
                                    ),
                                    onPressed: _openConversationDuringCall,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),

                      // Remote participant status badges (mic muted / camera off / audio-only fallback)
                      if (isConnected &&
                          (_ctrl.remoteMicMuted ||
                              !_ctrl.remoteCameraOn ||
                              _ctrl.videoFallbackAudioOnly))
                        Positioned(
                          left: 16,
                          right: 16,
                          top: topSafe + 74,
                          child: Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              if (_ctrl.remoteMicMuted)
                                _StatusPill(
                                  icon: Icons.mic_off_rounded,
                                  label: '$peerName muted mic',
                                  color: Colors.orangeAccent,
                                ),
                              if (!_ctrl.remoteCameraOn &&
                                  !_ctrl.videoFallbackAudioOnly)
                                _StatusPill(
                                  icon: Icons.videocam_off_rounded,
                                  label: '$peerName turned camera off',
                                  color: Colors.white70,
                                ),
                              if (_ctrl.videoFallbackAudioOnly)
                                const _StatusPill(
                                  icon: Icons.wifi_tethering_error_rounded,
                                  label: 'Audio-only fallback active',
                                  color: Colors.amberAccent,
                                ),
                            ],
                          ),
                        ),

                      // Bottom call controls bar
                      AnimatedOpacity(
                        opacity: (_controlsVisible || !isConnected) ? 1.0 : 0.0,
                        duration: const Duration(milliseconds: 220),
                        child: IgnorePointer(
                          ignoring: !(_controlsVisible || !isConnected),
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: Container(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.bottomCenter,
                                  end: Alignment.topCenter,
                                  colors: [
                                    Colors.black.withValues(alpha: 0.86),
                                    Colors.transparent,
                                  ],
                                ),
                              ),
                              padding: EdgeInsets.fromLTRB(
                                12,
                                20,
                                12,
                                bottomSafe + 18,
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (isConnected)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 12),
                                      child: Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          TextButton.icon(
                                            style: TextButton.styleFrom(
                                              foregroundColor: Colors.white,
                                              backgroundColor: Colors.white
                                                  .withValues(alpha: 0.14),
                                            ),
                                            onPressed: () {
                                              _scheduleControlsAutoHide();
                                              _ctrl.switchToVoiceOnly();
                                            },
                                            icon: const Icon(
                                              Icons.phone_in_talk_rounded,
                                              size: 16,
                                            ),
                                            label: const Text(
                                              'Voice Only',
                                              style: TextStyle(fontSize: 12),
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          TextButton.icon(
                                            style: TextButton.styleFrom(
                                              foregroundColor: Colors.white,
                                              backgroundColor: Colors.white
                                                  .withValues(alpha: 0.14),
                                            ),
                                            onPressed: () {
                                              _scheduleControlsAutoHide();
                                              _showAudioOutputPicker();
                                            },
                                            icon: Icon(
                                              _ctrl.audioRoute == 'bluetooth'
                                                  ? Icons.bluetooth_audio_rounded
                                                  : (_ctrl.speakerOn
                                                      ? Icons.volume_up_rounded
                                                      : Icons.hearing_rounded),
                                              size: 16,
                                            ),
                                            label: Text(
                                              _ctrl.audioRoute == 'bluetooth'
                                                  ? 'Bluetooth'
                                                  : (_ctrl.speakerOn
                                                      ? 'Speaker'
                                                      : 'Earpiece'),
                                              style:
                                                  const TextStyle(fontSize: 12),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceEvenly,
                                    children: [
                                      _VideoControlButton(
                                        icon: _ctrl.muted
                                            ? Icons.mic_off_rounded
                                            : Icons.mic_rounded,
                                        label: _ctrl.muted ? 'Unmute' : 'Mute',
                                        active: _ctrl.muted,
                                        onTap: () {
                                          _scheduleControlsAutoHide();
                                          _ctrl.toggleMute();
                                        },
                                      ),
                                      _VideoControlButton(
                                        icon: _ctrl.cameraOn &&
                                                !_ctrl.videoFallbackAudioOnly
                                            ? Icons.videocam_rounded
                                            : Icons.videocam_off_rounded,
                                        label: _ctrl.videoFallbackAudioOnly
                                            ? 'Audio Only'
                                            : (_ctrl.cameraOn
                                                ? 'Cam On'
                                                : 'Cam Off'),
                                        active: !_ctrl.cameraOn &&
                                            !_ctrl.videoFallbackAudioOnly,
                                        disabled: _ctrl.videoFallbackAudioOnly,
                                        onTap: () {
                                          _scheduleControlsAutoHide();
                                          _ctrl.toggleCamera();
                                        },
                                      ),
                                      _VideoControlButton(
                                        icon: Icons.cameraswitch_rounded,
                                        label: 'Flip',
                                        disabled: !_ctrl.cameraOn ||
                                            _ctrl.videoFallbackAudioOnly,
                                        onTap: () {
                                          _scheduleControlsAutoHide();
                                          _ctrl.switchCamera();
                                        },
                                      ),
                                      _VideoControlButton(
                                        icon: Icons.call_end_rounded,
                                        label: isOutgoingRinging
                                            ? 'Cancel'
                                            : 'End',
                                        danger: true,
                                        onTap: () async {
                                          _popping = true;
                                          await _ctrl.endCall(
                                            notifyRemote: true,
                                          );
                                          if (context.mounted) {
                                            Navigator.maybePop(context);
                                          }
                                        },
                                      ),
                                    ],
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
              },
            ),
          );
        },
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({
    required this.icon,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _VideoControlButton extends StatelessWidget {
  const _VideoControlButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
    this.danger = false,
    this.disabled = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;
  final bool danger;
  final bool disabled;

  @override
  Widget build(BuildContext context) {
    final bg = danger
        ? Colors.redAccent
        : disabled
            ? Colors.white12
            : active
                ? AppTheme.purpleAccent
                : Colors.white.withValues(alpha: 0.2);
    return Opacity(
      opacity: disabled ? 0.45 : 1.0,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            customBorder: const CircleBorder(),
            onTap: disabled ? null : onTap,
            child: Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
              child: Icon(icon, color: Colors.white, size: 25),
            ),
          ),
          const SizedBox(height: 5),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}
