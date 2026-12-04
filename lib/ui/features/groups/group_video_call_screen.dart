import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../../../core/services/app_services.dart';
import '../../../core/services/call_controller.dart';
import '../../../data/repositories/group_video_call_engine.dart';
import '../../../domain/models/group_models.dart';
import '../../core/app_theme.dart';
import '../../core/widgets/live_user_avatar.dart';
import 'group_detail_screen.dart';

enum GroupVideoLayoutMode {
  activeSpeaker('Active Speaker'),
  equalGrid('Equal Grid'),
  pinned('Pinned');

  const GroupVideoLayoutMode(this.label);
  final String label;
}

/// Multi-Participant Group Video Call Screen (Maximum 5 Simultaneous Participants):
/// - Automatically adapts layout for 1, 2, 3, 4, and 5 participants (all 5 visible simultaneously).
/// - Supports Active Speaker, Equal Grid, and Pinned layouts (tap any tile to enlarge/unpin).
/// - Displays per-tile live video or avatar fallback, name, mic-muted, camera-off,
///   reconnecting badge, and active-speaker green highlight.
/// - Includes Participant List with independent states (invited/ringing/connecting/connected/
///   declined/missed/reconnecting/disconnected/left), Add Participant (disabled at 5/5),
///   Audio Output selector, Video Quality, Open Group Chat, Minimize, Android PiP,
///   Leave Call (with automatic host transfer), and End Call for Everyone (host only).
class GroupVideoCallScreen extends StatefulWidget {
  const GroupVideoCallScreen({
    super.key,
    required this.services,
    required this.groupId,
    required this.myName,
    required this.myAvatar,
    this.selectedInviteeUids,
    this.incomingAlertCallId,
    this.initialCameraOnOverride,
  });

  final AppServices services;
  final String groupId;
  final String myName;
  final String myAvatar;
  final List<String>? selectedInviteeUids;
  final String? incomingAlertCallId;
  final bool? initialCameraOnOverride;

  @override
  State<GroupVideoCallScreen> createState() => _GroupVideoCallScreenState();
}

class _GroupVideoCallScreenState extends State<GroupVideoCallScreen> {
  bool _popping = false;
  GroupVideoLayoutMode _layoutMode = GroupVideoLayoutMode.activeSpeaker;
  String? _pinnedUid;

  CallController get _ctrl => widget.services.callController;

  @override
  void initState() {
    super.initState();
    _ctrl.setCallScreenVisible(true);
    _ctrl.addListener(_onControllerChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _initGroupVideoCall());
  }

  Future<void> _initGroupVideoCall() async {
    if (_ctrl.hasActiveSession &&
        _ctrl.isGroupCall &&
        _ctrl.isVideoCall &&
        _ctrl.groupId == widget.groupId) {
      _ctrl.expandCall();
      return;
    }
    final prefs = widget.services.preferences;
    final startCam = widget.initialCameraOnOverride ?? !prefs.joinVideoCameraOff;
    await _ctrl.startOrJoinGroupVideoCall(
      groupId: widget.groupId,
      myName: widget.myName,
      myAvatar: widget.myAvatar,
      selectedInviteeUids: widget.selectedInviteeUids,
      incomingAlertCallId: widget.incomingAlertCallId,
      startWithCameraOn: startCam,
      frontCamera: prefs.defaultFrontCamera,
      videoQuality: prefs.effectiveVideoQuality,
      pipEnabled: prefs.pipEnabled,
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

  void _minimizeCall() {
    if (_ctrl.hasActiveSession) {
      _ctrl.minimizeCall();
    }
    _popping = true;
    Navigator.maybePop(context);
  }

  void _openGroupChat() {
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

  Future<void> _handleLeavePressed(FriendGroup? group) async {
    if (_popping) return;
    final myUid = widget.services.game.currentUid;
    final active = group?.activeCall;
    final isHost = active != null &&
        active.effectiveHostUid == myUid &&
        active.activeMemberUids.length > 1;

    if (!isHost) {
      _popping = true;
      await _ctrl.endCall(notifyRemote: true);
      if (mounted) Navigator.maybePop(context);
      return;
    }

    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppTheme.darkSurface,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 14, 16, 6),
              child: Text(
                'Leave Group Video Call',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w900,
                  fontSize: 16,
                ),
              ),
            ),
            ListTile(
              leading: const Icon(
                Icons.exit_to_app_rounded,
                color: AppTheme.cyanAccent,
              ),
              title: const Text(
                'Leave Call (Keep Call Active)',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ),
              ),
              subtitle: const Text(
                'Host control automatically transfers to another participant',
                style: TextStyle(color: Colors.white60, fontSize: 12),
              ),
              onTap: () => Navigator.pop(ctx, 'leave'),
            ),
            ListTile(
              leading: const Icon(
                Icons.call_end_rounded,
                color: Colors.redAccent,
              ),
              title: const Text(
                'End Call for Everyone',
                style: TextStyle(
                  color: Colors.redAccent,
                  fontWeight: FontWeight.w800,
                ),
              ),
              subtitle: const Text(
                'Disconnects all participants immediately',
                style: TextStyle(color: Colors.white60, fontSize: 12),
              ),
              onTap: () => Navigator.pop(ctx, 'end_all'),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    _popping = true;
    if (choice == 'end_all') {
      await _ctrl.endGroupCallForEveryone();
    } else {
      await _ctrl.endCall(notifyRemote: true);
    }
    if (mounted) Navigator.maybePop(context);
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
                '🔊 Audio Output',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 8),
              for (final opt in [
                ('speaker', 'Speakerphone', Icons.volume_up_rounded),
                ('earpiece', 'Phone Earpiece', Icons.hearing_rounded),
                if (routes.contains('bluetooth'))
                  ('bluetooth', 'Bluetooth Headset', Icons.bluetooth_audio_rounded),
              ])
                ListTile(
                  leading: Icon(opt.$3, color: AppTheme.cyanAccent),
                  title: Text(
                    opt.$2,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  trailing: _ctrl.audioRoute == opt.$1
                      ? const Icon(
                          Icons.check_circle_rounded,
                          color: Colors.greenAccent,
                        )
                      : null,
                  onTap: () {
                    Navigator.pop(ctx);
                    _ctrl.selectAudioRoute(opt.$1);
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
                '📹 Group Video Quality',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 8),
              for (final opt in const [
                ('auto', 'Auto Adaptive (Recommended)', 'Scales smoothly for 2–5 peers'),
                ('data_saver', 'Data Saver', 'Lowest bandwidth & battery usage'),
                ('high', 'High Quality', 'Best clarity on fast Wi-Fi'),
              ])
                ListTile(
                  leading: const Icon(Icons.hd_rounded, color: AppTheme.cyanAccent),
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

  void _showParticipantsSheet(FriendGroup group) {
    final active = group.activeCall;
    final inCall = active?.activeMemberUids ?? const <String>[];
    final isFull = inCall.length >= GroupActiveCall.maxParticipants;
    final myUid = widget.services.game.currentUid;

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.darkSurface,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '👥 Participants (${inCall.length}/${GroupActiveCall.maxParticipants} Connected)',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w900,
                        fontSize: 16,
                      ),
                    ),
                  ),
                  if (isFull)
                    const Chip(
                      label: Text('Full 5/5', style: TextStyle(fontSize: 11)),
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
              const SizedBox(height: 10),
              for (final memberUid in group.memberUids)
                Builder(
                  builder: (_) {
                    final isJoined = inCall.contains(memberUid);
                    final isHost = active?.effectiveHostUid == memberUid;
                    final state = active?.stateFor(memberUid) ?? 'invited';
                    final name = memberUid == myUid
                        ? '${widget.myName} (You)'
                        : (group.memberNames[memberUid] ?? 'Member');
                    final avatar = group.memberAvatars[memberUid] ?? 'fox';
                    final canInvite =
                        !isJoined && !isFull && memberUid != myUid;

                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: LiveUserAvatar(
                        services: widget.services,
                        uid: memberUid,
                        fallbackAvatarId: avatar,
                        size: 40,
                      ),
                      title: Row(
                        children: [
                          Expanded(
                            child: Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          if (isHost)
                            const Padding(
                              padding: EdgeInsets.only(left: 6),
                              child: Text(
                                '👑 Host',
                                style: TextStyle(
                                  color: Colors.amberAccent,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                        ],
                      ),
                      subtitle: Text(
                        isJoined ? 'Connected' : state.toUpperCase(),
                        style: TextStyle(
                          color: isJoined
                              ? Colors.greenAccent
                              : (state == 'declined'
                                  ? Colors.redAccent
                                  : Colors.white60),
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      trailing: canInvite
                          ? FilledButton.tonalIcon(
                              onPressed: () async {
                                Navigator.pop(ctx);
                                try {
                                  await _ctrl.inviteGroupMemberToActiveCall(
                                    group,
                                    memberUid,
                                  );
                                  if (mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text('Ringing $name…'),
                                      ),
                                    );
                                  }
                                } catch (e) {
                                  if (mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          e
                                              .toString()
                                              .replaceFirst('Exception: ', ''),
                                        ),
                                      ),
                                    );
                                  }
                                }
                              },
                              icon: const Icon(
                                Icons.person_add_alt_1_rounded,
                                size: 16,
                              ),
                              label: const Text('Add'),
                            )
                          : Icon(
                              isJoined
                                  ? Icons.check_circle_rounded
                                  : Icons.schedule_rounded,
                              color: isJoined
                                  ? Colors.greenAccent
                                  : Colors.white38,
                              size: 20,
                            ),
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildParticipantTile({
    required String uid,
    required String myUid,
    required FriendGroup? group,
    required ActiveGroupVideoCall handle,
    required bool isLarge,
  }) {
    final isMe = uid == myUid;
    final activeCall = group?.activeCall;
    final peer = isMe ? null : handle.remotePeers[uid];

    final name = isMe
        ? '${widget.myName} (You)'
        : (group?.memberNames[uid] ?? 'Member');
    final avatar = isMe
        ? widget.myAvatar
        : (group?.memberAvatars[uid] ?? 'fox');

    final remoteCamAllowed = activeCall == null ||
            !activeCall.cameraOnByUid.containsKey(uid)
        ? true
        : activeCall.cameraOnByUid[uid]!;
    final camOn = isMe
        ? handle.cameraOn
        : (remoteCamAllowed &&
            peer != null &&
            (peer.hasVideo || peer.renderer.srcObject != null));
    final micMuted = isMe
        ? handle.muted
        : (activeCall?.isMicMutedFor(uid) ?? false);
    final isSpeaking = isMe
        ? false
        : (peer?.isSpeaking == true || handle.activeSpeakerUid == uid);
    final isPinned = _pinnedUid == uid;
    final connState = isMe ? 'connected' : (peer?.connectionState ?? 'connecting');

    return GestureDetector(
      onTap: () {
        setState(() {
          if (_pinnedUid == uid) {
            _pinnedUid = null;
            _layoutMode = GroupVideoLayoutMode.activeSpeaker;
          } else {
            _pinnedUid = uid;
            _layoutMode = GroupVideoLayoutMode.pinned;
          }
        });
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        decoration: BoxDecoration(
          color: const Color(0xFF141831),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isSpeaking
                ? Colors.greenAccent
                : (isPinned
                    ? AppTheme.cyanAccent
                    : Colors.white.withValues(alpha: 0.16)),
            width: isSpeaking || isPinned ? 2.4 : 1.2,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (isMe && camOn)
              RTCVideoView(
                handle.localRenderer,
                mirror: handle.isFrontCamera,
                objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
              )
            else if (!isMe && camOn && peer != null)
              RTCVideoView(
                peer.renderer,
                key: ValueKey('grp_vid_$uid'),
                objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
              )
            else
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    LiveUserAvatar(
                      services: widget.services,
                      uid: uid,
                      fallbackAvatarId: avatar,
                      size: isLarge ? 74 : 46,
                      borderColor: isSpeaking
                          ? Colors.greenAccent
                          : AppTheme.cyanAccent,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      connState == 'connecting'
                          ? 'Connecting…'
                          : (connState == 'reconnecting'
                              ? 'Reconnecting…'
                              : 'Camera Off'),
                      style: TextStyle(
                        color: connState == 'reconnecting'
                            ? Colors.amberAccent
                            : Colors.white60,
                        fontSize: isLarge ? 12 : 10,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            // Top-right status indicators (pinned / reconnecting / cam off / mic muted)
            Positioned(
              top: 6,
              right: 6,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isPinned)
                    _TileBadge(
                      icon: Icons.push_pin_rounded,
                      color: AppTheme.cyanAccent,
                    ),
                  if (!isMe && connState == 'reconnecting')
                    const _TileBadge(
                      icon: Icons.sync_problem_rounded,
                      color: Colors.amberAccent,
                    ),
                  if (!camOn)
                    const _TileBadge(
                      icon: Icons.videocam_off_rounded,
                      color: Colors.white70,
                    ),
                  if (micMuted)
                    const _TileBadge(
                      icon: Icons.mic_off_rounded,
                      color: Colors.redAccent,
                    ),
                ],
              ),
            ),
            // Bottom name label
            Positioned(
              left: 8,
              right: 8,
              bottom: 6,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (isSpeaking) ...[
                      const Icon(
                        Icons.graphic_eq_rounded,
                        color: Colors.greenAccent,
                        size: 13,
                      ),
                      const SizedBox(width: 4),
                    ],
                    Expanded(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: isLarge ? 12 : 10.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Responsive 1–5 participant grid layout supporting Active Speaker, Equal Grid, and Pinned modes.
  Widget _buildResponsiveGrid({
    required List<String> participants,
    required String myUid,
    required FriendGroup? group,
    required ActiveGroupVideoCall handle,
    required bool isLandscape,
  }) {
    final count = participants.length;
    if (count == 0) {
      return const Center(child: CircularProgressIndicator());
    }

    // Pinned layout (or 1 participant)
    if (count == 1) {
      return _buildParticipantTile(
        uid: participants.first,
        myUid: myUid,
        group: group,
        handle: handle,
        isLarge: true,
      );
    }

    if (_layoutMode == GroupVideoLayoutMode.pinned &&
        _pinnedUid != null &&
        participants.contains(_pinnedUid)) {
      final others = participants.where((u) => u != _pinnedUid).toList();
      return Column(
        children: [
          Expanded(
            flex: 3,
            child: _buildParticipantTile(
              uid: _pinnedUid!,
              myUid: myUid,
              group: group,
              handle: handle,
              isLarge: true,
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 112,
            child: Row(
              children: [
                for (int i = 0; i < others.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(
                    child: _buildParticipantTile(
                      uid: others[i],
                      myUid: myUid,
                      group: group,
                      handle: handle,
                      isLarge: false,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      );
    }

    // Equal Grid mode
    if (_layoutMode == GroupVideoLayoutMode.equalGrid) {
      return GridView.builder(
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: isLandscape ? (count >= 4 ? 3 : count) : 2,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          childAspectRatio: isLandscape ? 1.25 : 0.85,
        ),
        itemCount: count,
        itemBuilder: (_, i) => _buildParticipantTile(
          uid: participants[i],
          myUid: myUid,
          group: group,
          handle: handle,
          isLarge: count <= 2,
        ),
      );
    }

    // Automatic Active-Speaker Responsive Layouts (2, 3, 4, 5 participants)
    if (count == 2) {
      final children = [
        Expanded(
          child: _buildParticipantTile(
            uid: participants[0],
            myUid: myUid,
            group: group,
            handle: handle,
            isLarge: true,
          ),
        ),
        const SizedBox(width: 8, height: 8),
        Expanded(
          child: _buildParticipantTile(
            uid: participants[1],
            myUid: myUid,
            group: group,
            handle: handle,
            isLarge: true,
          ),
        ),
      ];
      return isLandscape ? Row(children: children) : Column(children: children);
    }

    // Pick featured speaker (prefer active remote speaker, fallback to first remote)
    String featuredUid = participants.firstWhere(
      (u) => u == handle.activeSpeakerUid,
      orElse: () => participants.firstWhere(
        (u) => u != myUid,
        orElse: () => participants.first,
      ),
    );
    final rest = participants.where((u) => u != featuredUid).toList();

    if (count == 3) {
      // 1 large top panel + 2 smaller panels below
      return Column(
        children: [
          Expanded(
            flex: 3,
            child: _buildParticipantTile(
              uid: featuredUid,
              myUid: myUid,
              group: group,
              handle: handle,
              isLarge: true,
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            flex: 2,
            child: Row(
              children: [
                Expanded(
                  child: _buildParticipantTile(
                    uid: rest[0],
                    myUid: myUid,
                    group: group,
                    handle: handle,
                    isLarge: false,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildParticipantTile(
                    uid: rest[1],
                    myUid: myUid,
                    group: group,
                    handle: handle,
                    isLarge: false,
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }

    if (count == 4) {
      // Balanced 2 x 2 video grid
      return Column(
        children: [
          Expanded(
            child: Row(
              children: [
                Expanded(
                  child: _buildParticipantTile(
                    uid: participants[0],
                    myUid: myUid,
                    group: group,
                    handle: handle,
                    isLarge: false,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildParticipantTile(
                    uid: participants[1],
                    myUid: myUid,
                    group: group,
                    handle: handle,
                    isLarge: false,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: Row(
              children: [
                Expanded(
                  child: _buildParticipantTile(
                    uid: participants[2],
                    myUid: myUid,
                    group: group,
                    handle: handle,
                    isLarge: false,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildParticipantTile(
                    uid: participants[3],
                    myUid: myUid,
                    group: group,
                    handle: handle,
                    isLarge: false,
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }

    // 5 Participants: 1 larger active-speaker panel + 4 smaller panels in a 2 x 2 arrangement!
    return Column(
      children: [
        Expanded(
          flex: 5,
          child: _buildParticipantTile(
            uid: featuredUid,
            myUid: myUid,
            group: group,
            handle: handle,
            isLarge: true,
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          flex: 6,
          child: Column(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Expanded(
                      child: _buildParticipantTile(
                        uid: rest[0],
                        myUid: myUid,
                        group: group,
                        handle: handle,
                        isLarge: false,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _buildParticipantTile(
                        uid: rest[1],
                        myUid: myUid,
                        group: group,
                        handle: handle,
                        isLarge: false,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: Row(
                  children: [
                    Expanded(
                      child: _buildParticipantTile(
                        uid: rest[2],
                        myUid: myUid,
                        group: group,
                        handle: handle,
                        isLarge: false,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _buildParticipantTile(
                        uid: rest[3],
                        myUid: myUid,
                        group: group,
                        handle: handle,
                        isLarge: false,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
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
          final handle = _ctrl.activeGroupVideoCall;

          return StreamBuilder<FriendGroup?>(
            stream: widget.services.groups.watchGroup(widget.groupId),
            builder: (context, groupSnap) {
              final group = groupSnap.data;
              final active = group?.activeCall;
              final participants = <String>{
                ...?active?.activeMemberUids,
                if (handle != null) myUid,
              }.take(GroupActiveCall.maxParticipants).toList(growable: false);
              final groupName = group?.name ?? _ctrl.peerName;

              // Native Android PiP compact view
              if (_ctrl.isInPipMode && handle != null) {
                final speakerUid = handle.activeSpeakerUid ??
                    participants.firstWhere(
                      (u) => u != myUid,
                      orElse: () => myUid,
                    );
                return Scaffold(
                  backgroundColor: Colors.black,
                  body: Stack(
                    fit: StackFit.expand,
                    children: [
                      _buildParticipantTile(
                        uid: speakerUid,
                        myUid: myUid,
                        group: group,
                        handle: handle,
                        isLarge: false,
                      ),
                      Positioned(
                        top: 6,
                        left: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.65),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            '$groupName (${participants.length}/5)',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }

              final isLandscape =
                  MediaQuery.orientationOf(context) == Orientation.landscape;

              return Scaffold(
                backgroundColor: Colors.black,
                appBar: AppBar(
                  backgroundColor: Colors.transparent,
                  foregroundColor: Colors.white,
                  leading: IconButton(
                    tooltip: 'Minimize Group Video Call',
                    icon: const Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 30,
                    ),
                    onPressed: _minimizeCall,
                  ),
                  title: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        groupName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w900,
                          fontSize: 15,
                        ),
                      ),
                      Text(
                        '📹 ${participants.length}/5 Connected • ${_ctrl.formattedDuration}',
                        style: const TextStyle(
                          color: Colors.greenAccent,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  actions: [
                    IconButton(
                      tooltip: 'Switch Layout (${_layoutMode.label})',
                      icon: Icon(
                        _layoutMode == GroupVideoLayoutMode.equalGrid
                            ? Icons.grid_view_rounded
                            : Icons.view_quilt_rounded,
                      ),
                      onPressed: () {
                        setState(() {
                          if (_layoutMode == GroupVideoLayoutMode.activeSpeaker) {
                            _layoutMode = GroupVideoLayoutMode.equalGrid;
                            _pinnedUid = null;
                          } else {
                            _layoutMode = GroupVideoLayoutMode.activeSpeaker;
                            _pinnedUid = null;
                          }
                        });
                      },
                    ),
                    if (group != null)
                      IconButton(
                        tooltip: 'Participants & Invite',
                        icon: const Icon(Icons.group_add_rounded),
                        onPressed: () => _showParticipantsSheet(group),
                      ),
                    IconButton(
                      tooltip: 'Video Quality',
                      icon: const Icon(Icons.hd_outlined),
                      onPressed: _showQualityPicker,
                    ),
                    if (widget.services.preferences.pipEnabled)
                      IconButton(
                        tooltip: 'Picture-in-Picture',
                        icon: const Icon(Icons.picture_in_picture_alt_rounded),
                        onPressed: () => _ctrl.enterPipMode(),
                      ),
                    IconButton(
                      tooltip: 'Open Group Chat',
                      icon: const Icon(Icons.forum_outlined),
                      onPressed: _openGroupChat,
                    ),
                  ],
                ),
                body: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 4, 10, 12),
                    child: Column(
                      children: [
                        if (handle != null &&
                            active != null &&
                            participants.length <
                                (group?.memberUids.length ?? 0).clamp(1, 5))
                          Container(
                            width: double.infinity,
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              '🔔 ${participants.length} of ${(group?.memberUids.length ?? participants.length).clamp(1, 5)} members joined — waiting for others (up to 5 live video tiles)',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        if (_ctrl.soloWaitSecondsRemaining != null)
                          Container(
                            width: double.infinity,
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.amber.withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: Colors.amberAccent),
                            ),
                            child: Text(
                              '⏳ Waiting for another participant to reconnect… auto-ending in ${_ctrl.soloWaitSecondsRemaining}s',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Colors.amberAccent,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        Expanded(
                          child: handle == null
                              ? Center(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const CircularProgressIndicator(),
                                      const SizedBox(height: 12),
                                      Text(
                                        _ctrl.statusLabel.isNotEmpty
                                            ? _ctrl.statusLabel
                                            : 'Connecting group video…',
                                        style: const TextStyle(
                                          color: Colors.white70,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ],
                                  ),
                                )
                              : ListenableBuilder(
                                  listenable: handle,
                                  builder: (context, _) => _buildResponsiveGrid(
                                    participants: participants,
                                    myUid: myUid,
                                    group: group,
                                    handle: handle,
                                    isLandscape: isLandscape,
                                  ),
                                ),
                        ),
                        const SizedBox(height: 12),
                        // Bottom Control Bar
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            _GrpVidBtn(
                              icon: _ctrl.muted
                                  ? Icons.mic_off_rounded
                                  : Icons.mic_rounded,
                              label: _ctrl.muted ? 'Unmute' : 'Mute',
                              active: _ctrl.muted,
                              onTap: _ctrl.toggleMute,
                            ),
                            _GrpVidBtn(
                              icon: _ctrl.cameraOn
                                  ? Icons.videocam_rounded
                                  : Icons.videocam_off_rounded,
                              label: _ctrl.cameraOn ? 'Cam On' : 'Cam Off',
                              active: !_ctrl.cameraOn,
                              onTap: _ctrl.toggleCamera,
                            ),
                            _GrpVidBtn(
                              icon: Icons.cameraswitch_rounded,
                              label: 'Flip',
                              disabled: !_ctrl.cameraOn,
                              onTap: _ctrl.switchCamera,
                            ),
                            _GrpVidBtn(
                              icon: _ctrl.audioRoute == 'bluetooth'
                                  ? Icons.bluetooth_audio_rounded
                                  : (_ctrl.speakerOn
                                      ? Icons.volume_up_rounded
                                      : Icons.hearing_rounded),
                              label: _ctrl.audioRoute == 'bluetooth'
                                  ? 'BT'
                                  : (_ctrl.speakerOn ? 'Speaker' : 'Ear'),
                              active: _ctrl.speakerOn ||
                                  _ctrl.audioRoute == 'bluetooth',
                              onTap: _ctrl.availableRoutes.length > 2
                                  ? _showAudioOutputPicker
                                  : _ctrl.toggleSpeaker,
                            ),
                            _GrpVidBtn(
                              icon: Icons.call_end_rounded,
                              label: 'Leave',
                              danger: true,
                              onTap: () => _handleLeavePressed(group),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _TileBadge extends StatelessWidget {
  const _TileBadge({required this.icon, required this.color});

  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(left: 4),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.65),
        shape: BoxShape.circle,
      ),
      child: Icon(icon, size: 13, color: color),
    );
  }
}

class _GrpVidBtn extends StatelessWidget {
  const _GrpVidBtn({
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
              width: 52,
              height: 52,
              decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
              child: Icon(icon, color: Colors.white, size: 23),
            ),
          ),
          const SizedBox(height: 4),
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
