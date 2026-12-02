import 'package:flutter/material.dart';

import '../../../core/services/app_services.dart';
import '../../../core/services/call_controller.dart';
import '../../../domain/models/group_models.dart';
import '../../core/app_theme.dart';
import '../../core/widgets/live_user_avatar.dart';
import 'group_detail_screen.dart';
import 'group_video_call_screen.dart';

/// Multi-Participant Group Voice Call Screen (up to 5 members in a single call),
/// powered by the centralized `CallController`:
/// - Supports Minimize Call (collapses into the persistent top `MinimizedCallBar` across all tabs & games).
/// - Supports Open Group Chat button during the active group call.
/// - Displays live profile cards for all members currently in the call (plus ringing status for others).
/// - Highlights each member's profile card in glowing neon green whenever they speak.
class GroupVoiceCallScreen extends StatefulWidget {
  const GroupVoiceCallScreen({
    super.key,
    required this.services,
    required this.groupId,
    required this.myName,
    required this.myAvatar,
    this.incomingAlertCallId,
  });

  final AppServices services;
  final String groupId;
  final String myName;
  final String myAvatar;
  final String? incomingAlertCallId;

  @override
  State<GroupVoiceCallScreen> createState() => _GroupVoiceCallScreenState();
}

class _GroupVoiceCallScreenState extends State<GroupVoiceCallScreen> {
  bool _popping = false;
  bool _dismissedVideoUpgradePrompt = false;

  CallController get _ctrl => widget.services.callController;

  @override
  void initState() {
    super.initState();
    _ctrl.setCallScreenVisible(true);
    _ctrl.addListener(_onControllerChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _initGroupCall());
  }

  Future<void> _initGroupCall() async {
    if (_ctrl.hasActiveSession &&
        _ctrl.isGroupCall &&
        _ctrl.groupId == widget.groupId) {
      _ctrl.expandCall();
      return;
    }
    await _ctrl.startOrJoinGroupCall(
      groupId: widget.groupId,
      myName: widget.myName,
      myAvatar: widget.myAvatar,
      incomingAlertCallId: widget.incomingAlertCallId,
      defaultSpeaker: widget.services.preferences.defaultCallSpeaker,
    );
  }

  void _onControllerChanged() {
    if (!mounted || _popping) return;
    if (!_ctrl.hasActiveSession && _ctrl.state == CallLifecycleState.idle) {
      _popping = true;
      Navigator.maybePop(context);
    }
  }

  @override
  void dispose() {
    _ctrl.setCallScreenVisible(false);
    _ctrl.removeListener(_onControllerChanged);
    super.dispose();
  }

  Future<void> _upgradeToGroupVideo({required bool enableMyCamera}) async {
    if (_popping) return;
    final prefs = widget.services.preferences;
    await _ctrl.requestGroupVideoUpgrade();
    await _ctrl.joinUpgradedGroupVideo(
      enableMyCamera: enableMyCamera,
      frontCamera: prefs.defaultFrontCamera,
      videoQuality: prefs.effectiveVideoQuality,
      pipEnabled: prefs.pipEnabled,
    );
    if (!mounted) return;
    _popping = true;
    await Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => GroupVideoCallScreen(
          services: widget.services,
          groupId: widget.groupId,
          myName: widget.myName,
          myAvatar: widget.myAvatar,
          initialCameraOnOverride: enableMyCamera,
        ),
      ),
    );
  }

  void _minimizeGroupCall() {
    if (_ctrl.hasActiveSession) {
      _ctrl.minimizeCall();
    }
    _popping = true;
    Navigator.maybePop(context);
  }

  void _openGroupConversation() {
    _ctrl.minimizeCall();
    _popping = true;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => GroupDetailScreen(
          services: widget.services,
          groupId: widget.groupId,
        ),
      ),
    );
  }

  Future<void> _leaveCall() async {
    if (_popping) return;
    _popping = true;
    await _ctrl.endCall(notifyRemote: true);
    if (mounted) Navigator.maybePop(context);
  }

  @override
  Widget build(BuildContext context) {
    final myUid = widget.services.game.currentUid;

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
          final call = _ctrl.activeGroupCall;

          return Scaffold(
            backgroundColor: AppTheme.darkBackground,
            appBar: AppBar(
              backgroundColor: Colors.transparent,
              foregroundColor: Colors.white,
              leading: IconButton(
                icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30),
                tooltip: 'Minimize Group Call',
                onPressed: _minimizeGroupCall,
              ),
              title: const Text(
                '🎙️ Group Voice Call',
                style: TextStyle(
                  color: AppTheme.cyanAccent,
                  fontWeight: FontWeight.w900,
                  fontSize: 16,
                ),
              ),
              centerTitle: true,
              actions: [
                IconButton(
                  tooltip: 'Open Group Chat & Fixtures',
                  icon: const Icon(Icons.forum_outlined),
                  onPressed: _openGroupConversation,
                ),
              ],
            ),
            body: SafeArea(
              child: StreamBuilder<FriendGroup?>(
                stream: widget.services.groups.watchGroup(widget.groupId),
                builder: (context, groupSnap) {
                  final group = groupSnap.data;
                  final activeCallState = group?.activeCall;
                  final inCallUids = <String>{
                    ...?activeCallState?.activeMemberUids,
                    if (call != null) myUid,
                  }.toList(growable: false);
                  final allGroupMembers =
                      group?.memberUids ?? <String>[myUid];

                  return Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                    child: Column(
                      children: [
                        Text(
                          group?.name ?? 'Friend Group',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          call != null
                              ? '${inCallUids.length} of ${allGroupMembers.length} in call • ${_ctrl.formattedDuration}'
                              : (_ctrl.statusLabel.isNotEmpty
                                  ? _ctrl.statusLabel
                                  : 'Joining group voice call…'),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: call != null
                                ? Colors.greenAccent
                                : Colors.white.withValues(alpha: 0.8),
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 16),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.07),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Text(
                            inCallUids.length <= 1
                                ? '🔔 Ringing all group members… Anyone can join or rejoin at any time!'
                                : '🔊 Members in this call (${inCallUids.length}/5) — speak freely!',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),
                        Expanded(
                          child: call == null
                              ? const Center(
                                  child: CircularProgressIndicator(),
                                )
                              : ValueListenableBuilder<Set<String>>(
                                  valueListenable: call.speakingMemberUids,
                                  builder: (context, remoteSpeakers, _) {
                                    return ValueListenableBuilder<bool>(
                                      valueListenable: call.mySpeaking,
                                      builder: (context, iAmSpeaking, _) {
                                        final orderedUids = <String>[
                                          ...inCallUids,
                                          ...allGroupMembers.where(
                                            (u) => !inCallUids.contains(u),
                                          ),
                                        ];
                                        return GridView.builder(
                                          gridDelegate:
                                              const SliverGridDelegateWithFixedCrossAxisCount(
                                            crossAxisCount: 2,
                                            mainAxisSpacing: 12,
                                            crossAxisSpacing: 12,
                                            childAspectRatio: 1.05,
                                          ),
                                          itemCount: orderedUids.length,
                                          itemBuilder: (context, index) {
                                            final memberUid =
                                                orderedUids[index];
                                            final isMe = memberUid == myUid;
                                            final isJoined = inCallUids
                                                .contains(memberUid);
                                            final isSpeaking = isJoined &&
                                                (isMe
                                                    ? (iAmSpeaking &&
                                                        !_ctrl.muted)
                                                    : remoteSpeakers.contains(
                                                        memberUid));
                                            final fallbackName = isMe
                                                ? widget.myName
                                                : (group?.memberNames[
                                                        memberUid] ??
                                                    'Member');
                                            final fallbackAvatar = isMe
                                                ? widget.myAvatar
                                                : (group?.memberAvatars[
                                                        memberUid] ??
                                                    'fox');

                                            return AnimatedContainer(
                                              duration: const Duration(
                                                  milliseconds: 200),
                                              padding:
                                                  const EdgeInsets.all(12),
                                              decoration: BoxDecoration(
                                                color: isJoined
                                                    ? const Color(0xFF1F2242)
                                                    : Colors.white.withValues(
                                                        alpha: 0.04),
                                                borderRadius:
                                                    BorderRadius.circular(22),
                                                border: Border.all(
                                                  color: isSpeaking
                                                      ? Colors.greenAccent
                                                      : (isJoined
                                                          ? AppTheme.cyanAccent
                                                              .withValues(
                                                                  alpha: 0.7)
                                                          : Colors.white24),
                                                  width:
                                                      isSpeaking ? 2.5 : 1.3,
                                                ),
                                                boxShadow: isSpeaking
                                                    ? [
                                                        BoxShadow(
                                                          color: Colors
                                                              .greenAccent
                                                              .withValues(
                                                                  alpha: 0.35),
                                                          blurRadius: 18,
                                                          spreadRadius: 2,
                                                        ),
                                                      ]
                                                    : null,
                                              ),
                                              child: Column(
                                                mainAxisAlignment:
                                                    MainAxisAlignment.center,
                                                children: [
                                                  LiveUserAvatar(
                                                    services: widget.services,
                                                    uid: memberUid,
                                                    fallbackAvatarId:
                                                        fallbackAvatar,
                                                    size: 56,
                                                    borderColor: isSpeaking
                                                        ? Colors.greenAccent
                                                        : (isJoined
                                                            ? AppTheme
                                                                .cyanAccent
                                                            : Colors.white38),
                                                  ),
                                                  const SizedBox(height: 8),
                                                  LiveUserProfileBuilder(
                                                    services: widget.services,
                                                    uid: memberUid,
                                                    builder: (context,
                                                        liveProfile) {
                                                      final name = (liveProfile
                                                                  ?.nickname
                                                                  .isNotEmpty ??
                                                              false)
                                                          ? liveProfile!
                                                              .nickname
                                                          : fallbackName;
                                                      return Text(
                                                        isMe
                                                            ? '$name (You)'
                                                            : name,
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        textAlign:
                                                            TextAlign.center,
                                                        style: TextStyle(
                                                          color: isJoined
                                                              ? Colors.white
                                                              : Colors.white60,
                                                          fontWeight:
                                                              FontWeight.w800,
                                                          fontSize: 13,
                                                        ),
                                                      );
                                                    },
                                                  ),
                                                  const SizedBox(height: 4),
                                                  Container(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                      horizontal: 8,
                                                      vertical: 2,
                                                    ),
                                                    decoration: BoxDecoration(
                                                      color: isSpeaking
                                                          ? Colors.greenAccent
                                                              .withValues(
                                                                  alpha: 0.2)
                                                          : (isJoined
                                                              ? AppTheme
                                                                  .cyanAccent
                                                                  .withValues(
                                                                      alpha:
                                                                          0.16)
                                                              : Colors.white10),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              10),
                                                    ),
                                                    child: Text(
                                                      !isJoined
                                                          ? '🔔 Ringing / Not in call'
                                                          : (isMe && _ctrl.muted
                                                              ? '🔇 Muted'
                                                              : (isSpeaking
                                                                  ? '🔊 Speaking…'
                                                                  : '✅ In Call')),
                                                      style: TextStyle(
                                                        fontSize: 10,
                                                        fontWeight:
                                                            FontWeight.w800,
                                                        color: isSpeaking
                                                            ? Colors.greenAccent
                                                            : (isJoined
                                                                ? AppTheme
                                                                    .cyanAccent
                                                                : Colors
                                                                    .white54),
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            );
                                          },
                                        );
                                      },
                                    );
                                  },
                                ),
                        ),
                        const SizedBox(height: 14),
                        if ((activeCallState?.isVideoCall ?? false) &&
                            !_dismissedVideoUpgradePrompt)
                          Container(
                            margin: const EdgeInsets.only(bottom: 12),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: AppTheme.darkSurface,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: AppTheme.purpleAccent,
                                width: 1.4,
                              ),
                            ),
                            child: Column(
                              children: [
                                const Text(
                                  '📹 Video upgrade requested — join with video or stay audio-only!',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 12.5,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    Expanded(
                                      child: OutlinedButton(
                                        onPressed: () => setState(
                                          () =>
                                              _dismissedVideoUpgradePrompt = true,
                                        ),
                                        child: const Text('Stay Audio'),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: FilledButton.icon(
                                        style: FilledButton.styleFrom(
                                          backgroundColor: Colors.green,
                                        ),
                                        onPressed: () => _upgradeToGroupVideo(
                                          enableMyCamera: !widget.services
                                              .preferences.joinVideoCameraOff,
                                        ),
                                        icon: const Icon(
                                          Icons.videocam_rounded,
                                          size: 16,
                                        ),
                                        label: const Text('Join Video'),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            _GroupCallControlButton(
                              icon: _ctrl.muted
                                  ? Icons.mic_off_rounded
                                  : Icons.mic_rounded,
                              label: _ctrl.muted ? 'Unmute' : 'Mute',
                              active: _ctrl.muted,
                              onTap: _ctrl.toggleMute,
                            ),
                            _GroupCallControlButton(
                              icon: _ctrl.speakerOn
                                  ? Icons.volume_up_rounded
                                  : Icons.phone_in_talk_rounded,
                              label: _ctrl.speakerOn ? 'Speaker' : 'Earpiece',
                              active: _ctrl.speakerOn,
                              onTap: _ctrl.toggleSpeaker,
                            ),
                            _GroupCallControlButton(
                              icon: Icons.videocam_rounded,
                              label: 'Video',
                              active: activeCallState?.isVideoCall ?? false,
                              onTap: () => _upgradeToGroupVideo(
                                enableMyCamera: !widget
                                    .services.preferences.joinVideoCameraOff,
                              ),
                            ),
                            _GroupCallControlButton(
                              icon: Icons.forum_rounded,
                              label: 'Chat',
                              active: false,
                              onTap: _openGroupConversation,
                            ),
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                SizedBox(
                                  width: 58,
                                  height: 58,
                                  child: FilledButton(
                                    style: FilledButton.styleFrom(
                                      backgroundColor: Colors.redAccent,
                                      shape: const CircleBorder(),
                                      padding: EdgeInsets.zero,
                                    ),
                                    onPressed: _leaveCall,
                                    child: const Icon(
                                      Icons.call_end_rounded,
                                      color: Colors.white,
                                      size: 28,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                const Text(
                                  'Leave',
                                  style: TextStyle(
                                    color: Colors.white70,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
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
        },
      ),
    );
  }
}

class _GroupCallControlButton extends StatelessWidget {
  const _GroupCallControlButton({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 58,
          height: 58,
          child: IconButton.filledTonal(
            style: IconButton.styleFrom(
              backgroundColor: active
                  ? AppTheme.cyanAccent.withValues(alpha: 0.25)
                  : Colors.white.withValues(alpha: 0.12),
              foregroundColor: active ? AppTheme.cyanAccent : Colors.white,
            ),
            onPressed: onTap,
            icon: Icon(icon, size: 26),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          label,
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}
