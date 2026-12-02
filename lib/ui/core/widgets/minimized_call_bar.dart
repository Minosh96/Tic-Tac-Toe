import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../../../core/services/app_services.dart';
import '../../core/app_theme.dart';
import '../../features/chat/video_call_screen.dart';
import '../../features/chat/voice_call_screen.dart';
import '../../features/groups/group_video_call_screen.dart';
import '../../features/groups/group_voice_call_screen.dart';
import 'live_user_avatar.dart';

/// Persistent WhatsApp-style Minimized Call Control Bar (Voice, Video, Group Voice & Group Video).
/// Stays visible at the top of the app across ALL screens (Home, Single Player,
/// Multiplayer Room, Group Tournaments, Friends, Chats, Calls, Ranks, Profile, Settings).
class MinimizedCallBar extends StatelessWidget {
  const MinimizedCallBar({
    super.key,
    required this.services,
    required this.navigatorKey,
  });

  final AppServices services;
  final GlobalKey<NavigatorState> navigatorKey;

  void _restoreCallScreen() {
    final ctrl = services.callController;
    final nav = navigatorKey.currentState;
    if (!ctrl.hasActiveSession || nav == null) return;
    if (ctrl.isCallScreenVisible) {
      ctrl.expandCall();
      return;
    }
    ctrl.expandCall();
    if (ctrl.isGroupCall && ctrl.groupId != null) {
      nav.push(
        MaterialPageRoute(
          builder: (_) => ctrl.isVideoCall
              ? GroupVideoCallScreen(
                  services: services,
                  groupId: ctrl.groupId!,
                  myName: ctrl.myName,
                  myAvatar: ctrl.myAvatar,
                )
              : GroupVoiceCallScreen(
                  services: services,
                  groupId: ctrl.groupId!,
                  myName: ctrl.myName,
                  myAvatar: ctrl.myAvatar,
                ),
        ),
      );
    } else if (ctrl.isVideoCall) {
      nav.push(
        MaterialPageRoute(
          builder: (_) => VideoCallScreen.active(services: services),
        ),
      );
    } else {
      nav.push(
        MaterialPageRoute(
          builder: (_) => VoiceCallScreen.active(services: services),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: services.callController,
      builder: (context, _) {
        final ctrl = services.callController;
        if (!ctrl.hasActiveSession || !ctrl.isMinimized) {
          return const SizedBox.shrink();
        }

        final isReconnecting = ctrl.connectionQuality == 1;
        final bgColor = isReconnecting
            ? const Color(0xFFB45309)
            : (ctrl.isVideoCall
                ? const Color(0xFF0F766E)
                : const Color(0xFF059669));

        final groupCountStr = ctrl.isGroupCall && ctrl.groupConnectedCount > 0
            ? ' (${ctrl.groupConnectedCount}/5)'
            : '';

        return Material(
          color: bgColor,
          elevation: 6,
          child: SafeArea(
            bottom: false,
            child: InkWell(
              onTap: _restoreCallScreen,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: isReconnecting
                            ? Colors.amberAccent
                            : Colors.greenAccent,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.greenAccent.withValues(alpha: 0.7),
                            blurRadius: 6,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(
                      ctrl.isVideoCall
                          ? Icons.videocam_rounded
                          : (ctrl.isGroupCall
                              ? Icons.groups_rounded
                              : Icons.phone_in_talk_rounded),
                      color: Colors.white,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${ctrl.peerName}$groupCountStr • ${ctrl.isConnected ? ctrl.formattedDuration : ctrl.statusLabel}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w900,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    if (ctrl.isVideoCall)
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: ctrl.cameraOn
                            ? 'Turn Camera Off'
                            : 'Turn Camera On',
                        onPressed: ctrl.toggleCamera,
                        icon: Icon(
                          ctrl.cameraOn
                              ? Icons.videocam_rounded
                              : Icons.videocam_off_rounded,
                          color: ctrl.cameraOn
                              ? Colors.white
                              : Colors.amberAccent,
                          size: 20,
                        ),
                      ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: ctrl.muted ? 'Unmute' : 'Mute',
                      onPressed: ctrl.toggleMute,
                      icon: Icon(
                        ctrl.muted
                            ? Icons.mic_off_rounded
                            : Icons.mic_rounded,
                        color: ctrl.muted ? Colors.amberAccent : Colors.white,
                        size: 20,
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: ctrl.isGroupCall ? 'Leave Call' : 'End Call',
                      onPressed: () => ctrl.endCall(notifyRemote: true),
                      icon: const Icon(
                        Icons.call_end_rounded,
                        color: Color(0xFFFFCDD2),
                        size: 20,
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'Expand Call Screen',
                      onPressed: _restoreCallScreen,
                      icon: const Icon(
                        Icons.open_in_full_rounded,
                        color: Colors.white,
                        size: 18,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Movable in-app Floating Video Preview Overlay shown while a 1-on-1 or Group
/// video call is minimized, letting players continue games or chat while viewing
/// the remote participant or active group speaker. Tapping restores the full call screen.
class FloatingVideoPreview extends StatefulWidget {
  const FloatingVideoPreview({
    super.key,
    required this.services,
    required this.navigatorKey,
  });

  final AppServices services;
  final GlobalKey<NavigatorState> navigatorKey;

  @override
  State<FloatingVideoPreview> createState() => _FloatingVideoPreviewState();
}

class _FloatingVideoPreviewState extends State<FloatingVideoPreview> {
  Offset? _position;

  void _restoreVideoCall() {
    final ctrl = widget.services.callController;
    final nav = widget.navigatorKey.currentState;
    if (!ctrl.hasActiveSession || nav == null) return;
    if (ctrl.isCallScreenVisible) {
      ctrl.expandCall();
      return;
    }
    ctrl.expandCall();
    if (ctrl.isGroupCall && ctrl.groupId != null) {
      nav.push(
        MaterialPageRoute(
          builder: (_) => GroupVideoCallScreen(
            services: widget.services,
            groupId: ctrl.groupId!,
            myName: ctrl.myName,
            myAvatar: ctrl.myAvatar,
          ),
        ),
      );
    } else {
      nav.push(
        MaterialPageRoute(
          builder: (_) => VideoCallScreen.active(services: widget.services),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.services.callController,
      builder: (context, _) {
        final ctrl = widget.services.callController;
        if (!ctrl.hasActiveSession ||
            !ctrl.isMinimized ||
            !ctrl.isVideoCall ||
            ctrl.isInPipMode) {
          return const SizedBox.shrink();
        }

        final size = MediaQuery.sizeOf(context);
        final pad = MediaQuery.paddingOf(context);
        const w = 112.0;
        const h = 158.0;

        final defaultPos = Offset(
          (size.width - w - 12).clamp(10.0, size.width),
          (size.height - h - pad.bottom - 90).clamp(pad.top + 60, size.height),
        );
        final pos = _position ?? defaultPos;

        RTCVideoRenderer? activeRenderer;
        bool mirrorRenderer = false;
        String label = ctrl.isConnected ? ctrl.formattedDuration : ctrl.peerName;

        if (ctrl.isGroupCall) {
          final gv = ctrl.activeGroupVideoCall;
          if (gv != null) {
            final speakerUid = gv.activeSpeakerUid;
            final peer = (speakerUid != null ? gv.remotePeers[speakerUid] : null) ??
                gv.remotePeers.values.where((p) => p.hasVideo).firstOrNull;
            if (peer != null && (peer.hasVideo || peer.renderer.srcObject != null)) {
              activeRenderer = peer.renderer;
            } else if (gv.cameraOn && gv.localRenderer.srcObject != null) {
              activeRenderer = gv.localRenderer;
              mirrorRenderer = gv.isFrontCamera;
            }
          }
          label = '${ctrl.groupConnectedCount}/5 • ${ctrl.formattedDuration}';
        } else {
          final handle = ctrl.active1on1Call;
          if (handle != null &&
              ctrl.isConnected &&
              ctrl.remoteCameraOn &&
              (handle.remoteHasVideo.value ||
                  handle.remoteRenderer.srcObject != null) &&
              !ctrl.videoFallbackAudioOnly) {
            activeRenderer = handle.remoteRenderer;
          }
        }

        return Positioned(
          left: pos.dx.clamp(10.0, (size.width - w - 10.0).clamp(10.0, 9999.0)),
          top: pos.dy.clamp(
            pad.top + 56.0,
            (size.height - h - pad.bottom - 12.0)
                .clamp(pad.top + 56.0, 9999.0),
          ),
          child: GestureDetector(
            onTap: _restoreVideoCall,
            onPanUpdate: (details) {
              setState(() {
                final base = _position ?? defaultPos;
                _position = Offset(
                  (base.dx + details.delta.dx)
                      .clamp(10.0, size.width - w - 10.0),
                  (base.dy + details.delta.dy).clamp(
                    pad.top + 56.0,
                    size.height - h - pad.bottom - 12.0,
                  ),
                );
              });
            },
            child: Material(
              elevation: 10,
              borderRadius: BorderRadius.circular(18),
              clipBehavior: Clip.antiAlias,
              color: AppTheme.darkSurface,
              child: Container(
                width: w,
                height: h,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: AppTheme.cyanAccent.withValues(alpha: 0.85),
                    width: 2,
                  ),
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (activeRenderer != null)
                      RTCVideoView(
                        activeRenderer,
                        mirror: mirrorRenderer,
                        objectFit:
                            RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                      )
                    else
                      Container(
                        color: const Color(0xFF141831),
                        child: Center(
                          child: LiveUserAvatar(
                            services: widget.services,
                            uid: ctrl.peerUid,
                            fallbackAvatarId: ctrl.peerAvatar,
                            size: 52,
                            borderColor: AppTheme.cyanAccent,
                          ),
                        ),
                      ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.bottomCenter,
                            end: Alignment.topCenter,
                            colors: [
                              Colors.black.withValues(alpha: 0.82),
                              Colors.transparent,
                            ],
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            const Icon(
                              Icons.open_in_full_rounded,
                              color: Colors.white70,
                              size: 13,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
