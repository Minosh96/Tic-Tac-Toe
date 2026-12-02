import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../../../core/services/app_services.dart';
import '../../../core/services/call_controller.dart';
import '../../../data/repositories/voice_call_repository.dart';
import '../../../domain/models/social_models.dart';
import '../../core/app_theme.dart';
import '../../core/widgets/live_user_avatar.dart';
import 'friend_chat_screen.dart';
import 'video_call_screen.dart';

/// WhatsApp-Style Real-Time Voice Call Screen (Part A.3 – A.9).
/// Driven by the centralized `CallController`:
/// - Supports Minimize Call (collapses into the persistent top `MinimizedCallBar` across all tabs & games).
/// - Supports Open Conversation button (minimizes call and opens the direct chat with the call participant).
/// - Displays Caller/Recipient name, live Profile Picture, Calling/Ringing/Connecting/Reconnecting status,
///   Connection Quality indicator, and active Call Duration (starts only once connected).
/// - Supports Microphone Mute/Unmute, Speaker/Earpiece toggle, Bluetooth & Audio Output selector, and End Call.
class VoiceCallScreen extends StatefulWidget {
  const VoiceCallScreen.outgoing({
    super.key,
    required this.services,
    required String calleeUid,
    required String calleeName,
    required String calleeAvatar,
    required String callerName,
    required String callerAvatar,
    String? roomId,
  })  : _mode = _VoiceCallLaunchMode.outgoing,
        _peerUid = calleeUid,
        _peerName = calleeName,
        _peerAvatar = calleeAvatar,
        _myName = callerName,
        _myAvatar = callerAvatar,
        _roomId = roomId,
        _incomingSession = null;

  VoiceCallScreen.incoming({
    super.key,
    required this.services,
    required VoiceCallSession session,
  })  : _mode = _VoiceCallLaunchMode.incoming,
        _peerUid = session.callerUid,
        _peerName = session.callerName,
        _peerAvatar = session.callerAvatar,
        _myName = session.calleeName,
        _myAvatar = session.calleeAvatar,
        _roomId = session.roomId,
        _incomingSession = session;

  const VoiceCallScreen.active({
    super.key,
    required this.services,
  })  : _mode = _VoiceCallLaunchMode.restoreActive,
        _peerUid = '',
        _peerName = '',
        _peerAvatar = 'fox',
        _myName = '',
        _myAvatar = 'astro',
        _roomId = null,
        _incomingSession = null;

  final AppServices services;
  final _VoiceCallLaunchMode _mode;
  final String _peerUid;
  final String _peerName;
  final String _peerAvatar;
  final String _myName;
  final String _myAvatar;
  final String? _roomId;
  final VoiceCallSession? _incomingSession;

  @override
  State<VoiceCallScreen> createState() => _VoiceCallScreenState();
}

enum _VoiceCallLaunchMode { outgoing, incoming, restoreActive }

class _VoiceCallScreenState extends State<VoiceCallScreen> {
  bool _popping = false;

  CallController get _ctrl => widget.services.callController;

  @override
  void initState() {
    super.initState();
    _ctrl.setCallScreenVisible(true);
    _ctrl.addListener(_onControllerChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _initSession());
  }

  Future<void> _initSession() async {
    final defaultSpeaker = widget.services.preferences.defaultCallSpeaker;
    if (widget._mode == _VoiceCallLaunchMode.outgoing) {
      await _ctrl.startOutgoing1on1Call(
        calleeUid: widget._peerUid,
        calleeName: widget._peerName,
        calleeAvatar: widget._peerAvatar,
        callerName: widget._myName,
        callerAvatar: widget._myAvatar,
        roomId: widget._roomId,
        defaultSpeaker: defaultSpeaker,
      );
    } else if (widget._mode == _VoiceCallLaunchMode.incoming &&
        widget._incomingSession != null) {
      await _ctrl.acceptIncoming1on1Call(
        session: widget._incomingSession!,
        myName: widget._myName,
        myAvatar: widget._myAvatar,
        defaultSpeaker: defaultSpeaker,
      );
    } else {
      _ctrl.expandCall();
    }
  }

  void _onControllerChanged() {
    if (!mounted || _popping) return;
    if (!_ctrl.hasActiveSession && _ctrl.state == CallLifecycleState.idle) {
      _popping = true;
      Navigator.maybePop(context);
      return;
    }
    // If the active voice call upgraded to a video call, seamlessly switch to VideoCallScreen
    if (_ctrl.hasActiveSession && _ctrl.isVideoCall && !_ctrl.isGroupCall) {
      _popping = true;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => VideoCallScreen.active(services: widget.services),
        ),
      );
    }
  }

  @override
  void dispose() {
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
    final peerUid =
        _ctrl.peerUid.isNotEmpty ? _ctrl.peerUid : widget._peerUid;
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
                    ? const Icon(Icons.check_circle_rounded, color: Colors.greenAccent)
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
                    ? const Icon(Icons.check_circle_rounded, color: Colors.greenAccent)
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

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, _) {
        // Navigating back minimizes the active call instead of disconnecting it!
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
          final peerUid =
              _ctrl.peerUid.isNotEmpty ? _ctrl.peerUid : widget._peerUid;
          final peerName =
              _ctrl.peerName.isNotEmpty ? _ctrl.peerName : widget._peerName;
          final peerAvatar = _ctrl.peerAvatar.isNotEmpty
              ? _ctrl.peerAvatar
              : widget._peerAvatar;

          return Scaffold(
            backgroundColor: AppTheme.darkBackground,
            appBar: AppBar(
              backgroundColor: Colors.transparent,
              foregroundColor: Colors.white,
              leading: IconButton(
                tooltip: 'Minimize Call (Continue playing or chatting)',
                icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30),
                onPressed: _minimizeCall,
              ),
              title: const Text(
                '🎙️ Melow Voice Call',
                style: TextStyle(
                  color: AppTheme.cyanAccent,
                  fontWeight: FontWeight.w800,
                  fontSize: 15,
                  letterSpacing: 0.6,
                ),
              ),
              centerTitle: true,
              actions: [
                // Connection Quality Indicator
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Chip(
                    backgroundColor: Colors.white.withValues(alpha: 0.08),
                    visualDensity: VisualDensity.compact,
                    avatar: Icon(
                      isReconnecting
                          ? Icons.signal_cellular_connected_no_internet_0_bar_rounded
                          : Icons.network_cell_rounded,
                      size: 16,
                      color: isReconnecting
                          ? Colors.amberAccent
                          : (isConnected
                              ? Colors.greenAccent
                              : Colors.white54),
                    ),
                    label: Text(
                      isReconnecting
                          ? 'Reconnecting'
                          : (isConnected ? 'HD Audio' : 'Signaling'),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Open Conversation',
                  icon: const Icon(Icons.chat_bubble_outline_rounded),
                  onPressed: _openConversationDuringCall,
                ),
              ],
            ),
            body: SafeArea(
              child: Stack(
                children: [
                  if (handle != null &&
                      handle.transportMode.value !=
                          VoiceTransportMode.fullDuplexRelay)
                    Positioned(
                      left: 0,
                      top: 0,
                      width: 1,
                      height: 1,
                      child: Opacity(
                        opacity: 0.01,
                        child: RTCVideoView(handle.remoteRenderer),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
                    child: Column(
                      children: [
                        const Spacer(),
                        if (handle != null)
                          ValueListenableBuilder<bool>(
                            valueListenable: handle.peerSpeaking,
                            builder: (context, peerTalking, _) =>
                                AnimatedContainer(
                              duration: const Duration(milliseconds: 220),
                              padding: EdgeInsets.all(peerTalking ? 10 : 4),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                boxShadow: [
                                  BoxShadow(
                                    color: (peerTalking
                                            ? Colors.greenAccent
                                            : isConnected
                                                ? AppTheme.cyanAccent
                                                : AppTheme.purpleAccent)
                                        .withValues(
                                            alpha: peerTalking ? 0.6 : 0.25),
                                    blurRadius: peerTalking ? 34 : 16,
                                    spreadRadius: peerTalking ? 6 : 1,
                                  ),
                                ],
                              ),
                              child: LiveUserAvatar(
                                services: widget.services,
                                uid: peerUid,
                                fallbackAvatarId: peerAvatar,
                                size: 122,
                                borderColor: peerTalking
                                    ? Colors.greenAccent
                                    : isConnected
                                        ? AppTheme.cyanAccent
                                        : AppTheme.purpleAccent,
                              ),
                            ),
                          )
                        else
                          LiveUserAvatar(
                            services: widget.services,
                            uid: peerUid,
                            fallbackAvatarId: peerAvatar,
                            size: 122,
                            borderColor: AppTheme.purpleAccent,
                          ),
                        const SizedBox(height: 20),
                        LiveUserProfileBuilder(
                          services: widget.services,
                          uid: peerUid,
                          builder: (context, liveProfile) => Text(
                            (liveProfile?.nickname.isNotEmpty ?? false)
                                ? liveProfile!.nickname
                                : peerName,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 27,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        // Calling / Ringing / Connecting / Reconnecting / Duration status
                        Text(
                          isReconnecting
                              ? 'Reconnecting… (${_ctrl.formattedDuration})'
                              : (isConnected
                                  ? _ctrl.formattedDuration
                                  : (_ctrl.statusLabel.isNotEmpty
                                      ? _ctrl.statusLabel
                                      : 'Connecting…')),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: isReconnecting
                                ? Colors.amberAccent
                                : (isConnected
                                    ? Colors.greenAccent
                                    : Colors.white.withValues(alpha: 0.82)),
                            fontSize: isConnected ? 18 : 15,
                            fontWeight: FontWeight.w700,
                            letterSpacing: isConnected ? 1.2 : 0,
                          ),
                        ),
                        if (handle != null && isConnected) ...[
                          const SizedBox(height: 14),
                          ValueListenableBuilder<bool>(
                            valueListenable: handle.peerSpeaking,
                            builder: (context, peerTalking, _) {
                              return ValueListenableBuilder<bool>(
                                valueListenable: handle.mySpeaking,
                                builder: (context, iAmTalking, _) {
                                  final String cue;
                                  final Color cueColor;
                                  if (_ctrl.muted) {
                                    cue = '🔇 Microphone muted';
                                    cueColor = Colors.orangeAccent;
                                  } else if (isReconnecting) {
                                    cue =
                                        '🔄 Network interrupted • Restoring audio…';
                                    cueColor = Colors.amberAccent;
                                  } else if (peerTalking) {
                                    cue = '🔊 $peerName is speaking…';
                                    cueColor = Colors.greenAccent;
                                  } else if (iAmTalking) {
                                    cue = '🎙️ You are speaking…';
                                    cueColor = AppTheme.cyanAccent;
                                  } else {
                                    cue = 'Connected • Speak freely';
                                    cueColor = Colors.white70;
                                  }
                                  return Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 8,
                                    ),
                                    decoration: BoxDecoration(
                                      color:
                                          Colors.white.withValues(alpha: 0.08),
                                      borderRadius: BorderRadius.circular(20),
                                    ),
                                    child: Text(
                                      cue,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        color: cueColor,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  );
                                },
                              );
                            },
                          ),
                        ],
                        const Spacer(),
                        // Incoming Video Upgrade Request Consent Banner (never auto-enables camera)
                        if (_ctrl.hasIncomingVideoUpgradeRequest)
                          Container(
                            margin: const EdgeInsets.only(bottom: 16),
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: AppTheme.darkSurface,
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(
                                color: AppTheme.cyanAccent,
                                width: 1.4,
                              ),
                            ),
                            child: Column(
                              children: [
                                Row(
                                  children: [
                                    const Icon(
                                      Icons.videocam_rounded,
                                      color: AppTheme.cyanAccent,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        '$peerName wants to switch to a Video Call',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w800,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    Expanded(
                                      child: OutlinedButton(
                                        style: OutlinedButton.styleFrom(
                                          foregroundColor: Colors.redAccent,
                                        ),
                                        onPressed: _ctrl.declineVideoUpgrade,
                                        child: const Text('Decline'),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: FilledButton.icon(
                                        style: FilledButton.styleFrom(
                                          backgroundColor: Colors.green,
                                        ),
                                        onPressed: () => _ctrl.acceptVideoUpgrade(
                                          enableMyCamera: !widget.services
                                              .preferences.joinVideoCameraOff,
                                        ),
                                        icon: const Icon(
                                          Icons.videocam_rounded,
                                          size: 18,
                                        ),
                                        label: const Text('Accept'),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          )
                        else if (_ctrl.isWaitingVideoUpgradeApproval)
                          Container(
                            margin: const EdgeInsets.only(bottom: 14),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Text(
                              '📹 Waiting for $peerName to accept video upgrade…',
                              style: const TextStyle(
                                color: AppTheme.cyanAccent,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        // Action Row: Mute, Speaker/Bluetooth Output, Video Upgrade, Open Chat, End Call
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            _CallControlButton(
                              icon: _ctrl.muted
                                  ? Icons.mic_off_rounded
                                  : Icons.mic_rounded,
                              label: _ctrl.muted ? 'Unmute' : 'Mute',
                              active: _ctrl.muted,
                              onTap: _ctrl.toggleMute,
                            ),
                            _CallControlButton(
                              icon: _ctrl.audioRoute == 'bluetooth'
                                  ? Icons.bluetooth_audio_rounded
                                  : (_ctrl.speakerOn
                                      ? Icons.volume_up_rounded
                                      : Icons.hearing_rounded),
                              label: _ctrl.audioRoute == 'bluetooth'
                                  ? 'Bluetooth'
                                  : (_ctrl.speakerOn ? 'Speaker' : 'Earpiece'),
                              active: _ctrl.speakerOn ||
                                  _ctrl.audioRoute == 'bluetooth',
                              onTap: _ctrl.availableRoutes.length > 2
                                  ? _showAudioOutputPicker
                                  : _ctrl.toggleSpeaker,
                              onLongPress: _showAudioOutputPicker,
                            ),
                            if (isConnected)
                              _CallControlButton(
                                icon: Icons.videocam_rounded,
                                label: _ctrl.isWaitingVideoUpgradeApproval
                                    ? 'Waiting'
                                    : 'Video',
                                active: _ctrl.isWaitingVideoUpgradeApproval,
                                onTap: _ctrl.isWaitingVideoUpgradeApproval
                                    ? () {}
                                    : _ctrl.requestVideoUpgrade,
                              ),
                            _CallControlButton(
                              icon: Icons.chat_rounded,
                              label: 'Chat',
                              onTap: _openConversationDuringCall,
                            ),
                            _CallControlButton(
                              icon: Icons.call_end_rounded,
                              label: 'End',
                              danger: true,
                              onTap: () async {
                                _popping = true;
                                await _ctrl.endCall(notifyRemote: true);
                                if (context.mounted) {
                                  Navigator.maybePop(context);
                                }
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _CallControlButton extends StatelessWidget {
  const _CallControlButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.onLongPress,
    this.active = false,
    this.danger = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool active;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final bg = danger
        ? Colors.redAccent
        : active
            ? AppTheme.purpleAccent
            : AppTheme.darkSurfaceHigh;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          onLongPress: onLongPress,
          child: Container(
            width: 60,
            height: 60,
            decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
            child: Icon(icon, color: Colors.white, size: 26),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          label,
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}
