import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/services/app_services.dart';
import '../../../core/services/push_notification_service.dart';
import '../../../domain/models/social_models.dart';
import '../../core/app_theme.dart';
import '../../core/widgets/live_user_avatar.dart';
import '../groups/group_video_call_screen.dart';
import '../groups/group_voice_call_screen.dart';
import 'video_call_screen.dart';
import 'voice_call_screen.dart';

/// Full-Screen Incoming Call Screen displayed when tapping an incoming Voice,
/// Video, Group Voice, or Group Video call notification (or from lock-screen
/// full-screen intent). Watches the Firestore session live so cancelled or
/// expired calls close automatically without ever stranding the user.
class IncomingCallScreen extends StatefulWidget {
  const IncomingCallScreen({
    super.key,
    required this.services,
    required this.session,
    this.myName,
    this.myAvatar,
  });

  final AppServices services;
  final VoiceCallSession session;
  final String? myName;
  final String? myAvatar;

  @override
  State<IncomingCallScreen> createState() => _IncomingCallScreenState();
}

class _IncomingCallScreenState extends State<IncomingCallScreen> {
  StreamSubscription<VoiceCallSession?>? _sub;
  bool _actionTaken = false;

  @override
  void initState() {
    super.initState();
    _sub = widget.services.voiceCall
        .watchCall(widget.session.callId)
        .listen((latest) {
      if (!mounted || _actionTaken) return;
      if (latest == null || latest.isTerminal) {
        _actionTaken = true;
        PushNotificationService.cancelCallNotification(widget.session.callId);
        final msg = latest?.status == 'cancelled'
            ? 'Call cancelled by ${widget.session.callerName}'
            : 'Call ended';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg)),
        );
        Navigator.maybePop(context);
      }
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _decline() async {
    if (_actionTaken) return;
    _actionTaken = true;
    await PushNotificationService.cancelCallNotification(widget.session.callId);
    await widget.services.voiceCall.declineCall(
      widget.session.callId,
      groupId: widget.session.groupId,
    );
    if (mounted) Navigator.maybePop(context);
  }

  Future<void> _accept() async {
    if (_actionTaken) return;
    _actionTaken = true;
    await PushNotificationService.cancelCallNotification(widget.session.callId);
    if (!mounted) return;
    final s = widget.session;
    final myName = widget.myName ?? s.calleeName;
    final myAvatar = widget.myAvatar ?? s.calleeAvatar;

    if (s.isGroupCall && s.groupId != null) {
      await Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => s.isVideoCall
              ? GroupVideoCallScreen(
                  services: widget.services,
                  groupId: s.groupId!,
                  myName: myName,
                  myAvatar: myAvatar,
                  incomingAlertCallId: s.callId,
                )
              : GroupVoiceCallScreen(
                  services: widget.services,
                  groupId: s.groupId!,
                  myName: myName,
                  myAvatar: myAvatar,
                  incomingAlertCallId: s.callId,
                ),
        ),
      );
    } else if (s.isVideoCall) {
      await Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => VideoCallScreen.incoming(
            services: widget.services,
            session: s,
          ),
        ),
      );
    } else {
      await Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => VoiceCallScreen.incoming(
            services: widget.services,
            session: s,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    final String callTypeTitle;
    if (s.isGroupCall && s.isVideoCall) {
      callTypeTitle = '📹 Incoming Group Video Call';
    } else if (s.isGroupCall) {
      callTypeTitle = '📞 Incoming Group Voice Call';
    } else if (s.isVideoCall) {
      callTypeTitle = '📹 Incoming Video Call';
    } else {
      callTypeTitle = '📞 Incoming Voice Call';
    }

    final displayTitle = s.isGroupCall
        ? (s.groupName ?? 'Friend Group')
        : s.callerName;
    final subtitle = s.isGroupCall
        ? 'Started by ${s.callerName}'
        : 'Melow Tic Tac Toe';

    return Scaffold(
      backgroundColor: AppTheme.darkBackground,
      body: SafeArea(
        child: Container(
          width: double.infinity,
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color(0xFF171C3B),
                Color(0xFF0A0D1E),
              ],
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 32),
          child: Column(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                decoration: BoxDecoration(
                  color: (s.isVideoCall
                          ? AppTheme.purpleAccent
                          : AppTheme.cyanAccent)
                      .withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(
                    color: s.isVideoCall
                        ? AppTheme.purpleAccent
                        : AppTheme.cyanAccent,
                  ),
                ),
                child: Text(
                  callTypeTitle,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                  ),
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: (s.isVideoCall
                              ? AppTheme.purpleAccent
                              : AppTheme.cyanAccent)
                          .withValues(alpha: 0.45),
                      blurRadius: 36,
                      spreadRadius: 8,
                    ),
                  ],
                ),
                child: LiveUserAvatar(
                  services: widget.services,
                  uid: s.callerUid,
                  fallbackAvatarId: s.callerAvatar,
                  size: 128,
                  borderColor: s.isVideoCall
                      ? AppTheme.purpleAccent
                      : AppTheme.cyanAccent,
                ),
              ),
              const SizedBox(height: 24),
              Text(
                displayTitle,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 28,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.78),
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      InkWell(
                        customBorder: const CircleBorder(),
                        onTap: _decline,
                        child: Container(
                          width: 72,
                          height: 72,
                          decoration: const BoxDecoration(
                            color: Colors.redAccent,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.call_end_rounded,
                            color: Colors.white,
                            size: 34,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        'Decline',
                        style: TextStyle(
                          color: Colors.white70,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      InkWell(
                        customBorder: const CircleBorder(),
                        onTap: _accept,
                        child: Container(
                          width: 72,
                          height: 72,
                          decoration: const BoxDecoration(
                            color: Colors.green,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            s.isVideoCall
                                ? Icons.videocam_rounded
                                : Icons.call_rounded,
                            color: Colors.white,
                            size: 34,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        s.isVideoCall ? 'Accept Video' : 'Accept',
                        style: const TextStyle(
                          color: Colors.greenAccent,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 20),
            ],
          ),
        ),
      ),
    );
  }
}
