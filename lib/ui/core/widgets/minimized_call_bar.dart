import 'package:flutter/material.dart';

import '../../../core/services/app_services.dart';
import '../../features/chat/voice_call_screen.dart';
import '../../features/groups/group_voice_call_screen.dart';

/// Persistent WhatsApp-style Minimized Call Control Bar (Part A.4).
/// Stays visible at the top of the app across ALL screens (Home, Single Player,
/// Multiplayer Room, Group Tournaments, Friends, Chats, Calls, Ranks, Profile, Settings)
/// whenever a 1-on-1 or Group voice call is active and minimized.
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
    ctrl.expandCall();
    if (ctrl.isGroupCall && ctrl.groupId != null) {
      nav.push(
        MaterialPageRoute(
          builder: (_) => GroupVoiceCallScreen(
            services: services,
            groupId: ctrl.groupId!,
            myName: ctrl.myName,
            myAvatar: ctrl.myAvatar,
          ),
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
            : const Color(0xFF059669);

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
                      ctrl.isGroupCall
                          ? Icons.groups_rounded
                          : Icons.phone_in_talk_rounded,
                      color: Colors.white,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${ctrl.peerName} • ${ctrl.isConnected ? ctrl.formattedDuration : ctrl.statusLabel}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w900,
                          fontSize: 13,
                        ),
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
                      tooltip: 'End Call',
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
