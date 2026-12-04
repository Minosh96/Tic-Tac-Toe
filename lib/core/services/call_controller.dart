import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../data/repositories/chat_repository.dart';
import '../../data/repositories/group_repository.dart';
import '../../data/repositories/group_video_call_engine.dart';
import '../../data/repositories/voice_call_repository.dart';
import '../../domain/models/group_models.dart';
import '../../domain/models/social_models.dart';
import 'push_notification_service.dart';

/// Authoritative synchronized call states (Part A.7 + Video Calling v4.1.0).
enum CallLifecycleState {
  idle,
  initiated,
  ringing,
  accepted,
  connecting,
  connected,
  reconnecting,
  declined,
  cancelled,
  missed,
  busy,
  failed,
  ended,
}

/// Centralized Call Controller (Voice & 1-to-1 Video Calling):
/// - Owns the active 1-on-1 voice/video or 5-person Group voice call session
///   completely independently of individual UI screens or game rooms.
/// - Supports minimizing active calls into the global `MinimizedCallBar` (and
///   draggable `FloatingVideoPreview` for video calls) across all screens & games.
/// - Supports Native Android Picture-in-Picture (PiP) when leaving Melow during a video call.
/// - Supports live Voice <-> Video upgrade/downgrade within the same call session.
/// - Starts the call duration timer ONLY after the connection is established (`connected`).
class CallController extends ChangeNotifier {
  CallController({
    required this.voiceCallRepository,
    required this.chatRepository,
    required this.groupRepository,
  }) {
    PushNotificationService.setOngoingCallNotificationCallbacks(
      onToggleMute: toggleMute,
      onToggleCamera: toggleCamera,
      onEndCall: () => endCall(),
      onPipModeChanged: _onPipModeChanged,
    );
  }

  final VoiceCallRepository voiceCallRepository;
  final ChatRepository chatRepository;
  final GroupRepository groupRepository;

  static const Duration ringingTimeout = Duration(seconds: 45);
  static const Duration heartbeatInterval = Duration(seconds: 4);
  static const Duration disconnectGracePeriod = Duration(seconds: 15);

  CallLifecycleState _state = CallLifecycleState.idle;
  CallMediaConnectionState _mediaState = CallMediaConnectionState.ended;
  bool _isMinimized = false;
  bool _isCallScreenVisible = false;
  bool _isGroupCall = false;
  bool _isVideoCall = false;
  bool _isOutgoing = false;
  String? _callId;
  String? _groupId;
  String _peerUid = '';
  String _peerName = '';
  String _peerAvatar = 'fox';
  String _myName = 'Player';
  String _myAvatar = 'astro';
  String? _roomId;

  bool _muted = false;
  bool _cameraOn = false;
  bool _remoteCameraOn = false;
  bool _remoteMicMuted = false;
  bool _isFrontCamera = true;
  String _videoQuality = 'auto';
  String _videoUpgradeState = 'none'; // 'none' | 'requested' | 'accepted' | 'declined'
  String? _videoUpgradeRequesterUid;
  bool _isInPipMode = false;
  bool _pipEnabled = true;
  bool _videoFallbackAudioOnly = false;
  bool _speakerOn = false;
  String _audioRoute = 'earpiece'; // 'speaker' | 'earpiece' | 'bluetooth'
  List<String> _availableRoutes = const ['speaker', 'earpiece'];
  int _elapsedSeconds = 0;
  DateTime? _connectedAt;
  String _statusLabel = '';
  int _connectionQuality = 3; // 3 = Good, 2 = Fair, 1 = Reconnecting

  ActiveVoiceCall? _active1on1Call;
  ActiveGroupVoiceCall? _activeGroupCall;
  ActiveGroupVideoCall? _activeGroupVideoCall;
  int _groupConnectedCount = 0;
  bool _groupEverHadMultiplePeers = false;
  int? _soloWaitSecondsRemaining;
  Timer? _soloWaitTimer;
  StreamSubscription<VoiceCallSession?>? _callDocSub;
  StreamSubscription<FriendGroup?>? _groupDocSub;
  Timer? _durationTimer;
  Timer? _ringingTimeoutTimer;
  Timer? _heartbeatTimer;
  DateTime? _lastPeerActivityAt;

  bool _acceptInFlight = false;
  bool _callLogged = false;
  final Set<String> _terminalCallIds = <String>{};

  CallLifecycleState get state => _state;
  CallMediaConnectionState get mediaState => _mediaState;
  bool get isCallScreenVisible => _isCallScreenVisible;
  void setCallScreenVisible(bool visible) {
    _isCallScreenVisible = visible;
  }
  bool get hasActiveSession =>
      _state != CallLifecycleState.idle &&
      _state != CallLifecycleState.ended &&
      _state != CallLifecycleState.declined &&
      _state != CallLifecycleState.cancelled &&
      _state != CallLifecycleState.missed &&
      _state != CallLifecycleState.busy &&
      _state != CallLifecycleState.failed;
  bool get isConnected =>
      _state == CallLifecycleState.connected ||
      _state == CallLifecycleState.reconnecting;
  bool get isMinimized => _isMinimized;
  bool get isGroupCall => _isGroupCall;
  bool get isVideoCall => _isVideoCall;
  bool get isOutgoing => _isOutgoing;
  String? get callId => _callId;
  String? get groupId => _groupId;
  String get peerUid => _peerUid;
  String get peerName => _peerName;
  String get peerAvatar => _peerAvatar;
  String get myName => _myName;
  String get myAvatar => _myAvatar;
  String? get roomId => _roomId;
  bool get muted => _muted;
  bool get cameraOn => _cameraOn;
  bool get remoteCameraOn => _remoteCameraOn;
  bool get remoteMicMuted => _remoteMicMuted;
  bool get isFrontCamera => _isFrontCamera;
  String get videoQuality => _videoQuality;
  String get videoUpgradeState => _videoUpgradeState;
  String? get videoUpgradeRequesterUid => _videoUpgradeRequesterUid;
  bool get hasIncomingVideoUpgradeRequest =>
      _videoUpgradeState == 'requested' &&
      _videoUpgradeRequesterUid != null &&
      _videoUpgradeRequesterUid != _active1on1Call?.myUid;
  bool get isWaitingVideoUpgradeApproval =>
      _videoUpgradeState == 'requested' &&
      _videoUpgradeRequesterUid != null &&
      _videoUpgradeRequesterUid == _active1on1Call?.myUid;
  bool get isInPipMode => _isInPipMode;
  bool get videoFallbackAudioOnly => _videoFallbackAudioOnly;
  bool get speakerOn => _speakerOn;
  String get audioRoute => _audioRoute;
  List<String> get availableRoutes => _availableRoutes;
  int get elapsedSeconds => _elapsedSeconds;
  String get statusLabel => _statusLabel;
  int get connectionQuality => _connectionQuality;

  ActiveVoiceCall? get active1on1Call => _active1on1Call;
  ActiveGroupVoiceCall? get activeGroupCall => _activeGroupCall;
  ActiveGroupVideoCall? get activeGroupVideoCall => _activeGroupVideoCall;
  int get groupConnectedCount => _groupConnectedCount;
  int? get soloWaitSecondsRemaining => _soloWaitSecondsRemaining;

  String get formattedDuration {
    final m = (_elapsedSeconds ~/ 60).toString().padLeft(2, '0');
    final s = (_elapsedSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  bool isCallIdTerminal(String id) => _terminalCallIds.contains(id);

  void _onPipModeChanged(bool inPip) {
    _isInPipMode = inPip;
    notifyListeners();
  }

  void _syncNativePipState() {
    voiceCallRepository.setVideoCallPipState(
      active: _isVideoCall && hasActiveSession && !_isMinimized,
      enabled: _pipEnabled,
    );
  }

  void minimizeCall() {
    if (!hasActiveSession) return;
    _isMinimized = true;
    _syncNativePipState();
    notifyListeners();
  }

  void expandCall() {
    if (!hasActiveSession) return;
    _isMinimized = false;
    _active1on1Call?.rebindRenderers();
    _activeGroupVideoCall?.rebindRenderers();
    _syncNativePipState();
    notifyListeners();
  }

  Future<bool> enterPipMode() async {
    if (!_isVideoCall || !hasActiveSession) return false;
    return voiceCallRepository.enterPictureInPictureMode();
  }

  /// Starts an outgoing 1-on-1 voice or video call managed centrally.
  Future<void> startOutgoing1on1Call({
    required String calleeUid,
    required String calleeName,
    required String calleeAvatar,
    required String callerName,
    required String callerAvatar,
    String? roomId,
    bool defaultSpeaker = false,
    bool isVideoCall = false,
    bool startWithCameraOn = true,
    bool frontCamera = true,
    String videoQuality = 'auto',
    bool pipEnabled = true,
  }) async {
    if (_acceptInFlight) return;
    if (hasActiveSession &&
        !_isGroupCall &&
        _peerUid == calleeUid &&
        _isVideoCall == isVideoCall) {
      _isMinimized = false;
      _syncNativePipState();
      notifyListeners();
      return;
    }
    if (hasActiveSession) {
      await endCall(notifyRemote: true);
    }

    _isGroupCall = false;
    _isVideoCall = isVideoCall;
    _isOutgoing = true;
    _isMinimized = false;
    _peerUid = calleeUid;
    _peerName = calleeName;
    _peerAvatar = calleeAvatar;
    _myName = callerName;
    _myAvatar = callerAvatar;
    _roomId = roomId;
    _muted = false;
    _cameraOn = isVideoCall && startWithCameraOn;
    _remoteCameraOn = isVideoCall;
    _remoteMicMuted = false;
    _isFrontCamera = frontCamera;
    _videoQuality = videoQuality;
    _videoUpgradeState = 'none';
    _videoUpgradeRequesterUid = null;
    _videoFallbackAudioOnly = false;
    _pipEnabled = pipEnabled;
    _speakerOn = isVideoCall ? true : defaultSpeaker;
    _audioRoute = _speakerOn ? 'speaker' : 'earpiece';
    _elapsedSeconds = 0;
    _connectedAt = null;
    _callLogged = false;
    _connectionQuality = 3;
    _state = CallLifecycleState.initiated;
    _statusLabel = isVideoCall ? 'Video calling $calleeName…' : 'Calling $calleeName…';
    notifyListeners();

    try {
      // Prevent simultaneous calls to a user who is already in another active call.
      final peerBusy = await voiceCallRepository.isUserBusy(calleeUid);
      if (peerBusy) {
        _state = CallLifecycleState.busy;
        _statusLabel = '$calleeName is busy on another call';
        notifyListeners();
        await Future<void>.delayed(const Duration(seconds: 2));
        await _cleanupInternal(notifyRemote: false);
        return;
      }

      _availableRoutes = await voiceCallRepository.getAvailableAudioRoutes();
      final handle = await voiceCallRepository.startVoiceCall(
        calleeUid: calleeUid,
        calleeName: calleeName,
        callerName: callerName,
        callerAvatar: callerAvatar,
        roomId: roomId,
        defaultSpeaker: _speakerOn,
        isVideoCall: isVideoCall,
        initialCameraOn: startWithCameraOn,
        frontCamera: frontCamera,
        videoQuality: videoQuality,
      );
      _active1on1Call = handle;
      _callId = handle.callId;
      _cameraOn = handle.localCameraOn.value;
      _isFrontCamera = handle.isFrontCamera.value;
      _videoFallbackAudioOnly = handle.videoFallbackAudioOnly.value;
      _state = CallLifecycleState.ringing;
      _statusLabel = 'Ringing $calleeName…';
      if (!_speakerOn) {
        await handle.setSpeakerphone(false);
      }
      _syncNativePipState();
      notifyListeners();

      _attach1on1Listeners(handle);
      _startRingingTimeoutWatchdog(handle.callId);
    } catch (e) {
      _state = CallLifecycleState.failed;
      _statusLabel = e.toString().replaceFirst('Exception: ', '');
      notifyListeners();
      await Future<void>.delayed(const Duration(seconds: 2));
      await _cleanupInternal(notifyRemote: false);
    }
  }

  /// Convenience wrapper for initiating a 1-on-1 video call.
  Future<void> startOutgoingVideoCall({
    required String calleeUid,
    required String calleeName,
    required String calleeAvatar,
    required String callerName,
    required String callerAvatar,
    String? roomId,
    bool startWithCameraOn = true,
    bool frontCamera = true,
    String videoQuality = 'auto',
    bool pipEnabled = true,
  }) {
    return startOutgoing1on1Call(
      calleeUid: calleeUid,
      calleeName: calleeName,
      calleeAvatar: calleeAvatar,
      callerName: callerName,
      callerAvatar: callerAvatar,
      roomId: roomId,
      defaultSpeaker: true,
      isVideoCall: true,
      startWithCameraOn: startWithCameraOn,
      frontCamera: frontCamera,
      videoQuality: videoQuality,
      pipEnabled: pipEnabled,
    );
  }

  /// Accepts an incoming 1-on-1 voice or video call with full idempotency and crash protection.
  Future<void> acceptIncoming1on1Call({
    required VoiceCallSession session,
    String? myName,
    String? myAvatar,
    bool defaultSpeaker = false,
    bool startWithCameraOn = true,
    bool frontCamera = true,
    String videoQuality = 'auto',
    bool pipEnabled = true,
  }) async {
    if (_acceptInFlight) return;
    if (_terminalCallIds.contains(session.callId) || session.isTerminal) {
      return;
    }
    if (hasActiveSession && _callId == session.callId) {
      _isMinimized = false;
      _syncNativePipState();
      notifyListeners();
      return;
    }

    _acceptInFlight = true;
    try {
      await PushNotificationService.cancelCallNotification(session.callId);
      if (hasActiveSession && _callId != session.callId) {
        await endCall(notifyRemote: true);
      }

      final isVid = session.isVideoCall;
      _isGroupCall = false;
      _isVideoCall = isVid;
      _isOutgoing = false;
      _isMinimized = false;
      _callId = session.callId;
      _peerUid = session.callerUid;
      _peerName = session.callerName;
      _peerAvatar = session.callerAvatar;
      _myName = myName ?? session.calleeName;
      _myAvatar = myAvatar ?? session.calleeAvatar;
      _roomId = session.roomId;
      _muted = false;
      _cameraOn = isVid && startWithCameraOn;
      _remoteCameraOn = session.callerCameraOn;
      _remoteMicMuted = session.callerMicMuted;
      _isFrontCamera = frontCamera;
      _videoQuality = videoQuality;
      _videoUpgradeState = 'none';
      _videoUpgradeRequesterUid = null;
      _videoFallbackAudioOnly = false;
      _pipEnabled = pipEnabled;
      _speakerOn = isVid ? true : defaultSpeaker;
      _audioRoute = _speakerOn ? 'speaker' : 'earpiece';
      _elapsedSeconds = 0;
      _connectedAt = null;
      _callLogged = false;
      _connectionQuality = 3;
      _state = CallLifecycleState.accepted;
      _statusLabel = isVid ? 'Connecting video…' : 'Connecting audio…';
      notifyListeners();

      _availableRoutes = await voiceCallRepository.getAvailableAudioRoutes();
      final handle = await voiceCallRepository.answerVoiceCall(
        session,
        defaultSpeaker: _speakerOn,
        initialCameraOn: startWithCameraOn,
        frontCamera: frontCamera,
        videoQuality: videoQuality,
      );
      _active1on1Call = handle;
      _cameraOn = handle.localCameraOn.value;
      _isFrontCamera = handle.isFrontCamera.value;
      _videoFallbackAudioOnly = handle.videoFallbackAudioOnly.value;
      _state = CallLifecycleState.connecting;
      if (!_speakerOn) {
        await handle.setSpeakerphone(false);
      }
      _syncNativePipState();
      notifyListeners();

      _attach1on1Listeners(handle);
    } catch (e) {
      _terminalCallIds.add(session.callId);
      _state = CallLifecycleState.failed;
      _statusLabel = e.toString().replaceFirst('Exception: ', '');
      notifyListeners();
      await Future<void>.delayed(const Duration(seconds: 2));
      await _cleanupInternal(notifyRemote: false);
    } finally {
      _acceptInFlight = false;
    }
  }

  /// Starts or joins a 5-person Group Voice Call managed centrally.
  Future<void> startOrJoinGroupCall({
    required String groupId,
    required String myName,
    required String myAvatar,
    String? incomingAlertCallId,
    bool defaultSpeaker = false,
  }) async {
    if (_acceptInFlight) return;
    if (incomingAlertCallId != null &&
        _terminalCallIds.contains(incomingAlertCallId)) {
      return;
    }
    if (hasActiveSession && _isGroupCall && _groupId == groupId) {
      _isMinimized = false;
      notifyListeners();
      return;
    }

    _acceptInFlight = true;
    try {
      if (incomingAlertCallId != null && incomingAlertCallId.isNotEmpty) {
        await PushNotificationService.cancelCallNotification(
          incomingAlertCallId,
        );
      }
      if (hasActiveSession) {
        await endCall(notifyRemote: true);
      }

      final groupSnap = await groupRepository.watchGroup(groupId).first;
      if (groupSnap == null) {
        throw Exception('This group no longer exists.');
      }

      final wasAlreadyActive = groupSnap.activeCall?.isOngoing ?? false;

      _isGroupCall = true;
      _isOutgoing = !wasAlreadyActive;
      _isMinimized = false;
      _groupId = groupId;
      _callId = incomingAlertCallId ??
          groupSnap.activeCall?.callSessionId ??
          'gcall_$groupId';
      _peerUid = groupId;
      _peerName = groupSnap.name;
      _peerAvatar = 'astro';
      _myName = myName;
      _myAvatar = myAvatar;
      _muted = false;
      _speakerOn = defaultSpeaker;
      _audioRoute = defaultSpeaker ? 'speaker' : 'earpiece';
      _elapsedSeconds = 0;
      _connectedAt = DateTime.now();
      _connectionQuality = 3;
      _state = CallLifecycleState.connecting;
      _statusLabel = 'Joining ${groupSnap.name} voice call…';
      notifyListeners();

      _availableRoutes = await voiceCallRepository.getAvailableAudioRoutes();
      final handle = await voiceCallRepository.startOrJoinGroupVoiceCall(
        group: groupSnap,
        myName: myName,
        myAvatar: myAvatar,
        incomingAlertCallId: incomingAlertCallId,
        defaultSpeaker: defaultSpeaker,
      );

      if (!wasAlreadyActive) {
        try {
          await groupRepository.sendGroupMessage(
            groupId: groupId,
            senderName: myName,
            text:
                '📞 $myName started a Group Voice Call — tap Join Call to talk!',
          );
        } catch (_) {}
      }

      _activeGroupCall = handle;
      _state = CallLifecycleState.connected;
      _statusLabel = 'Connected • Group Voice Call';
      if (!defaultSpeaker) {
        await handle.setSpeakerphone(false);
      }
      _startConnectedTimers();
      _syncOngoingCallNotification();

      _groupDocSub?.cancel();
      _groupDocSub = groupRepository.watchGroup(groupId).listen((g) {
        if (g == null) {
          endCall(notifyRemote: false);
          return;
        }
        final active = g.activeCall;
        if (active != null && !active.isOngoing && _elapsedSeconds > 2) {
          endCall(notifyRemote: false);
        } else {
          notifyListeners();
        }
      });

      notifyListeners();
    } catch (e) {
      _state = CallLifecycleState.failed;
      _statusLabel = e.toString().replaceFirst('Exception: ', '');
      notifyListeners();
      await Future<void>.delayed(const Duration(seconds: 2));
      await _cleanupInternal(notifyRemote: false);
    } finally {
      _acceptInFlight = false;
    }
  }

  /// Starts or joins a 5-participant Group Video Call (adaptive WebRTC mesh) managed centrally.
  Future<void> startOrJoinGroupVideoCall({
    required String groupId,
    required String myName,
    required String myAvatar,
    List<String>? selectedInviteeUids,
    String? incomingAlertCallId,
    bool startWithCameraOn = true,
    bool frontCamera = true,
    String videoQuality = 'auto',
    bool pipEnabled = true,
  }) async {
    if (_acceptInFlight) return;
    if (incomingAlertCallId != null &&
        _terminalCallIds.contains(incomingAlertCallId)) {
      return;
    }
    if (hasActiveSession &&
        _isGroupCall &&
        _isVideoCall &&
        _groupId == groupId) {
      _isMinimized = false;
      _activeGroupVideoCall?.rebindRenderers();
      _syncNativePipState();
      notifyListeners();
      return;
    }

    _acceptInFlight = true;
    try {
      if (incomingAlertCallId != null && incomingAlertCallId.isNotEmpty) {
        await PushNotificationService.cancelCallNotification(
          incomingAlertCallId,
        );
      }
      if (hasActiveSession) {
        await endCall(notifyRemote: true);
      }

      final groupSnap = await groupRepository.watchGroup(groupId).first;
      if (groupSnap == null) {
        throw Exception('This group no longer exists.');
      }

      final wasAlreadyActive = groupSnap.activeCall?.isOngoing ?? false;

      _isGroupCall = true;
      _isVideoCall = true;
      _isOutgoing = !wasAlreadyActive;
      _isMinimized = false;
      _groupId = groupId;
      _callId = incomingAlertCallId ??
          groupSnap.activeCall?.callSessionId ??
          'gvcall_$groupId';
      _peerUid = groupId;
      _peerName = groupSnap.name;
      _peerAvatar = 'astro';
      _myName = myName;
      _myAvatar = myAvatar;
      _muted = false;
      _cameraOn = startWithCameraOn;
      _isFrontCamera = frontCamera;
      _videoQuality = videoQuality;
      _pipEnabled = pipEnabled;
      _speakerOn = true;
      _audioRoute = 'speaker';
      _elapsedSeconds = 0;
      _connectedAt = DateTime.now();
      _groupConnectedCount = 1;
      _groupEverHadMultiplePeers = false;
      _soloWaitSecondsRemaining = null;
      _connectionQuality = 3;
      _mediaState = CallMediaConnectionState.establishingVideo;
      _state = CallLifecycleState.connecting;
      _statusLabel = 'Joining ${groupSnap.name} video call…';
      notifyListeners();

      _availableRoutes = await voiceCallRepository.getAvailableAudioRoutes();
      final handle = await voiceCallRepository.startOrJoinGroupVideoCall(
        group: groupSnap,
        myName: myName,
        myAvatar: myAvatar,
        selectedInviteeUids: selectedInviteeUids,
        incomingAlertCallId: incomingAlertCallId,
        initialCameraOn: startWithCameraOn,
        frontCamera: frontCamera,
        videoQuality: videoQuality,
      );

      if (!wasAlreadyActive) {
        try {
          await groupRepository.sendGroupMessage(
            groupId: groupId,
            senderName: myName,
            text:
                '📹 $myName started a Group Video Call — tap Join Video to connect!',
          );
        } catch (_) {}
      }

      _activeGroupVideoCall = handle;
      _cameraOn = handle.cameraOn;
      _isFrontCamera = handle.isFrontCamera;
      handle.addListener(_onGroupVideoHandleChanged);
      _state = CallLifecycleState.connected;
      _mediaState = CallMediaConnectionState.videoConnected;
      _statusLabel = 'Connected • Group Video Call';
      _startConnectedTimers();
      _syncOngoingCallNotification();
      _syncNativePipState();

      _groupDocSub?.cancel();
      _groupDocSub = groupRepository.watchGroup(groupId).listen((g) {
        if (g == null) {
          endCall(notifyRemote: false);
          return;
        }
        final active = g.activeCall;
        if (active == null || (!active.isOngoing && _elapsedSeconds > 2)) {
          endCall(notifyRemote: false);
          return;
        }
        _groupConnectedCount = active.activeMemberUids.length;
        handle.syncParticipants(active.activeMemberUids);

        // Solo waiting auto-termination: if others joined and then all left,
        // wait 30 seconds for reconnect/rejoin before terminating automatically.
        if (_groupConnectedCount >= 2) {
          _groupEverHadMultiplePeers = true;
          _soloWaitTimer?.cancel();
          _soloWaitTimer = null;
          _soloWaitSecondsRemaining = null;
        } else if (_groupEverHadMultiplePeers &&
            _groupConnectedCount <= 1 &&
            _soloWaitTimer == null) {
          _startSoloWaitingCountdown();
        }
        _syncOngoingCallNotification();
        notifyListeners();
      });

      notifyListeners();
    } catch (e) {
      _state = CallLifecycleState.failed;
      _statusLabel = e.toString().replaceFirst('Exception: ', '');
      notifyListeners();
      await Future<void>.delayed(const Duration(seconds: 2));
      await _cleanupInternal(notifyRemote: false);
    } finally {
      _acceptInFlight = false;
    }
  }

  void _onGroupVideoHandleChanged() {
    final handle = _activeGroupVideoCall;
    if (handle == null) return;
    _cameraOn = handle.cameraOn;
    _isFrontCamera = handle.isFrontCamera;
    _muted = handle.muted;
    _syncOngoingCallNotification();
    notifyListeners();
  }

  void _startSoloWaitingCountdown() {
    _soloWaitTimer?.cancel();
    _soloWaitSecondsRemaining = 30;
    notifyListeners();
    _soloWaitTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!hasActiveSession || !_isGroupCall) {
        t.cancel();
        return;
      }
      final left = (_soloWaitSecondsRemaining ?? 1) - 1;
      if (left <= 0) {
        t.cancel();
        _soloWaitTimer = null;
        _soloWaitSecondsRemaining = null;
        endCall(notifyRemote: true);
      } else {
        _soloWaitSecondsRemaining = left;
        notifyListeners();
      }
    });
  }

  /// Requests upgrading an active Group Voice Call to Group Video on the SAME session!
  Future<void> requestGroupVideoUpgrade() async {
    final gid = _groupId;
    if (!_isGroupCall || gid == null) return;
    await voiceCallRepository.requestGroupVideoUpgrade(groupId: gid);
  }

  /// Transitions the current user from Group Voice Call into the upgraded Group Video Call
  /// keeping the exact same `callSessionId` and without forcing other members' cameras on!
  Future<void> joinUpgradedGroupVideo({
    required bool enableMyCamera,
    required bool frontCamera,
    required String videoQuality,
    required bool pipEnabled,
  }) async {
    final gid = _groupId;
    if (!_isGroupCall || gid == null) return;
    final prevGroupCall = _activeGroupCall;
    _activeGroupCall = null;
    if (prevGroupCall != null) {
      // Stop local full-duplex relay cleanly WITHOUT removing user from group activeCall!
      await prevGroupCall.leaveCall(notifyRemote: false);
    }
    await startOrJoinGroupVideoCall(
      groupId: gid,
      myName: _myName,
      myAvatar: _myAvatar,
      startWithCameraOn: enableMyCamera,
      frontCamera: frontCamera,
      videoQuality: videoQuality,
      pipEnabled: pipEnabled,
    );
  }

  Future<void> inviteGroupMemberToActiveCall(
    FriendGroup group,
    String targetUid,
  ) async {
    if (!_isGroupCall || !hasActiveSession) return;
    await voiceCallRepository.inviteMemberToGroupCall(
      group: group,
      targetUid: targetUid,
      myName: _myName,
      myAvatar: _myAvatar,
      isVideoCall: _isVideoCall,
    );
  }

  /// Authorized host ends an active group voice/video call for every participant.
  Future<void> endGroupCallForEveryone() async {
    final gid = _groupId;
    final elapsed = _elapsedSeconds;
    if (!_isGroupCall || gid == null) {
      await endCall(notifyRemote: true);
      return;
    }
    final gv = _activeGroupVideoCall;
    _activeGroupVideoCall = null;
    if (gv != null) {
      gv.removeListener(_onGroupVideoHandleChanged);
      await gv.leaveCall(notifyRemote: true, endForEveryone: true);
    } else {
      await voiceCallRepository.endGroupCallForEveryone(gid);
    }
    await voiceCallRepository.finishGroupCallHistory(
      groupId: gid,
      durationSeconds: elapsed,
    );
    await _cleanupInternal(notifyRemote: false);
  }

  void _attach1on1Listeners(ActiveVoiceCall handle) {
    _lastPeerActivityAt = DateTime.now();
    _mediaState = handle.mediaState.value;
    handle.audioState.addListener(_on1on1AudioStateChanged);
    handle.transportMode.addListener(_on1on1AudioStateChanged);
    handle.peerSpeaking.addListener(_onPeerSpeakingChanged);
    handle.localCameraOn.addListener(_on1on1VideoStateChanged);
    handle.remoteHasVideo.addListener(_on1on1VideoStateChanged);
    handle.remoteVideoDecoding.addListener(_on1on1VideoStateChanged);
    handle.remoteStreamRevision.addListener(_on1on1VideoStateChanged);
    handle.mediaState.addListener(_on1on1MediaStateChanged);
    handle.isFrontCamera.addListener(_on1on1VideoStateChanged);
    handle.videoFallbackAudioOnly.addListener(_on1on1VideoStateChanged);

    _callDocSub?.cancel();
    _callDocSub =
        voiceCallRepository.watchCall(handle.callId).listen((session) {
      if (session == null) {
        _terminateWithReason(
          CallLifecycleState.ended,
          'Call ended',
          notifyRemote: false,
        );
        return;
      }

      // Synchronize remote participant media states & voice -> video upgrade signaling
      final nextRemoteCam = session.peerCameraOnFor(handle.myUid);
      final nextRemoteMic = session.peerMicMutedFor(handle.myUid);
      final prevUpgradeState = _videoUpgradeState;
      final nextUpgradeState = session.videoUpgradeState;
      final nextUpgradeRequester = session.videoUpgradeRequesterUid;

      bool mediaChanged = false;
      if (nextRemoteCam != _remoteCameraOn) {
        _remoteCameraOn = nextRemoteCam;
        mediaChanged = true;
      }
      if (nextRemoteMic != _remoteMicMuted) {
        _remoteMicMuted = nextRemoteMic;
        mediaChanged = true;
      }
      if (nextUpgradeState != _videoUpgradeState ||
          nextUpgradeRequester != _videoUpgradeRequesterUid) {
        _videoUpgradeState = nextUpgradeState;
        _videoUpgradeRequesterUid = nextUpgradeRequester;
        mediaChanged = true;

        // If we requested a video upgrade and the peer accepted, enable our video track on the same session!
        if (prevUpgradeState == 'requested' &&
            nextUpgradeState == 'accepted' &&
            nextUpgradeRequester == handle.myUid) {
          _isVideoCall = true;
          handle.upgradeToVideo(
            enableMyCamera: true,
            frontCamera: _isFrontCamera,
            quality: _videoQuality,
          );
          _syncOngoingCallNotification();
          _syncNativePipState();
        }
      }
      if (session.isVideoCall && !_isVideoCall && nextUpgradeState == 'accepted') {
        _isVideoCall = true;
        _syncOngoingCallNotification();
        _syncNativePipState();
        mediaChanged = true;
      }
      if (mediaChanged) {
        notifyListeners();
      }

      final peerHb = session.peerHeartbeatFor(handle.myUid);
      if (peerHb != null) {
        _lastPeerActivityAt = DateTime.now();
        if (_state == CallLifecycleState.reconnecting) {
          _state = CallLifecycleState.connected;
          _connectionQuality = 3;
          _statusLabel = 'Connected';
          notifyListeners();
        }
      }

      final typeIcon = _isVideoCall ? '📹' : '📞';
      final typeWord = _isVideoCall ? 'video call' : 'voice call';

      if (session.status == 'declined') {
        _terminateWithReason(
          CallLifecycleState.declined,
          'Call declined',
          logSummary: '$typeIcon Declined $typeWord',
          notifyRemote: false,
        );
      } else if (session.status == 'busy') {
        _terminateWithReason(
          CallLifecycleState.busy,
          '$_peerName is busy',
          logSummary: '$typeIcon Missed $typeWord (busy)',
          notifyRemote: false,
        );
      } else if (session.status == 'cancelled') {
        _terminateWithReason(
          CallLifecycleState.cancelled,
          'Call cancelled',
          logSummary: '$typeIcon Missed $typeWord',
          notifyRemote: false,
        );
      } else if (session.status == 'missed') {
        _terminateWithReason(
          CallLifecycleState.missed,
          'No answer',
          logSummary: '$typeIcon Missed $typeWord',
          notifyRemote: false,
        );
      } else if (session.status == 'ended' || session.status == 'failed') {
        _terminateWithReason(
          CallLifecycleState.ended,
          'Call ended',
          notifyRemote: false,
        );
      } else if (session.status == 'active' &&
          _state == CallLifecycleState.ringing) {
        _ringingTimeoutTimer?.cancel();
        _state = CallLifecycleState.connecting;
        _statusLabel = _isVideoCall ? 'Connecting video…' : 'Connecting audio…';
        notifyListeners();
      }
    });
  }

  void _on1on1VideoStateChanged() {
    final handle = _active1on1Call;
    if (handle == null) return;
    _cameraOn = handle.localCameraOn.value;
    _isFrontCamera = handle.isFrontCamera.value;
    _videoFallbackAudioOnly = handle.videoFallbackAudioOnly.value;
    _syncOngoingCallNotification();
    notifyListeners();
  }

  void _on1on1MediaStateChanged() {
    final handle = _active1on1Call;
    if (handle == null) return;
    _mediaState = handle.mediaState.value;
    _statusLabel = handle.audioState.value;
    if (_mediaState == CallMediaConnectionState.reconnecting) {
      _connectionQuality = 1;
      if (_state == CallLifecycleState.connected) {
        _state = CallLifecycleState.reconnecting;
      }
    } else if (_mediaState == CallMediaConnectionState.videoConnected ||
        _mediaState == CallMediaConnectionState.audioConnected) {
      _connectionQuality = 3;
      if (_state == CallLifecycleState.reconnecting) {
        _state = CallLifecycleState.connected;
      }
    } else if (_mediaState == CallMediaConnectionState.videoUnavailable) {
      _connectionQuality = 2;
    }
    notifyListeners();
  }

  void _onPeerSpeakingChanged() {
    final handle = _active1on1Call;
    if (handle != null && handle.peerSpeaking.value) {
      _lastPeerActivityAt = DateTime.now();
      if (_state == CallLifecycleState.reconnecting) {
        _state = CallLifecycleState.connected;
        _connectionQuality = 3;
        _statusLabel = 'Connected';
      }
    }
    notifyListeners();
  }

  void _on1on1AudioStateChanged() {
    final handle = _active1on1Call;
    if (handle == null) return;
    final mode = handle.transportMode.value;
    if (mode == VoiceTransportMode.webrtcLive ||
        mode == VoiceTransportMode.fullDuplexRelay) {
      _ringingTimeoutTimer?.cancel();
      if (_state != CallLifecycleState.connected &&
          _state != CallLifecycleState.reconnecting) {
        _state = CallLifecycleState.connected;
        _connectedAt ??= DateTime.now();
        _lastPeerActivityAt = DateTime.now();
        _connectionQuality = 3;
        _statusLabel = 'Connected';
        _startConnectedTimers();
        _syncOngoingCallNotification();
      }
    } else {
      _statusLabel = handle.audioState.value;
    }
    notifyListeners();
  }

  void _startRingingTimeoutWatchdog(String callId) {
    _ringingTimeoutTimer?.cancel();
    _ringingTimeoutTimer = Timer(ringingTimeout, () async {
      if (_callId == callId &&
          (_state == CallLifecycleState.ringing ||
              _state == CallLifecycleState.initiated)) {
        await voiceCallRepository.updateCallStatus(callId, 'missed');
        await _terminateWithReason(
          CallLifecycleState.missed,
          'No answer',
          logSummary:
              _isVideoCall ? '📹 Missed video call' : '📞 Missed voice call',
          notifyRemote: false,
        );
      }
    });
  }

  void _startConnectedTimers() {
    _durationTimer?.cancel();
    _durationTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _elapsedSeconds++;
      notifyListeners();
    });

    _heartbeatTimer?.cancel();
    if (!_isGroupCall && _callId != null) {
      final activeId = _callId!;
      // Send initial heartbeat immediately upon connection
      voiceCallRepository.sendCallHeartbeat(
        callId: activeId,
        isCaller: _isOutgoing,
        durationSeconds: _elapsedSeconds,
      );
      _heartbeatTimer = Timer.periodic(heartbeatInterval, (_) async {
        if (!isConnected || _callId != activeId) return;
        await voiceCallRepository.sendCallHeartbeat(
          callId: activeId,
          isCaller: _isOutgoing,
          durationSeconds: _elapsedSeconds,
        );

        final lastPeer = _lastPeerActivityAt;
        if (lastPeer != null) {
          final silenceSec = DateTime.now().difference(lastPeer).inSeconds;
          if (silenceSec >= disconnectGracePeriod.inSeconds) {
            // Peer crashed, lost network beyond grace period, or force-stopped!
            await voiceCallRepository.updateCallStatus(activeId, 'ended');
            await _terminateWithReason(
              CallLifecycleState.ended,
              'Connection lost • Call ended',
              notifyRemote: false,
            );
          } else if (silenceSec >= 8) {
            if (_state != CallLifecycleState.reconnecting) {
              _state = CallLifecycleState.reconnecting;
              _connectionQuality = 1;
              _statusLabel = 'Reconnecting…';
              notifyListeners();
            }
          }
        }
      });
    }
  }

  void _syncOngoingCallNotification() {
    final id = _callId;
    if (id == null || !isConnected) return;
    final labelName = _isGroupCall && _groupConnectedCount > 0
        ? '$_peerName ($_groupConnectedCount/5)'
        : _peerName;
    PushNotificationService.showOngoingCallNotification(
      callId: id,
      participantName: labelName,
      isMuted: _muted,
      connectedAtMs:
          (_connectedAt ?? DateTime.now()).millisecondsSinceEpoch,
      isGroupCall: _isGroupCall,
      groupId: _groupId,
      isVideoCall: _isVideoCall,
      isCameraOff: !_cameraOn,
    );
  }

  void toggleMute() {
    _muted = !_muted;
    _active1on1Call?.setMuted(_muted);
    _activeGroupCall?.setMuted(_muted);
    _activeGroupVideoCall?.setMuted(_muted);
    _syncOngoingCallNotification();
    notifyListeners();
  }

  Future<void> toggleCamera() async {
    if (_isGroupCall && _activeGroupVideoCall != null) {
      final actual = await _activeGroupVideoCall!.setCameraEnabled(!_cameraOn);
      _cameraOn = actual;
      _syncOngoingCallNotification();
      notifyListeners();
      return;
    }
    final handle = _active1on1Call;
    if (handle == null || _isGroupCall) return;
    final desired = !_cameraOn;
    final actual = await handle.setCameraEnabled(desired);
    _cameraOn = actual;
    _videoFallbackAudioOnly = handle.videoFallbackAudioOnly.value;
    _syncOngoingCallNotification();
    notifyListeners();
  }

  Future<void> switchCamera() async {
    if (_isGroupCall && _activeGroupVideoCall != null) {
      if (!_cameraOn) return;
      await _activeGroupVideoCall!.switchCamera();
      _isFrontCamera = _activeGroupVideoCall!.isFrontCamera;
      notifyListeners();
      return;
    }
    final handle = _active1on1Call;
    if (handle == null || _isGroupCall || !_cameraOn) return;
    await handle.switchCamera();
    _isFrontCamera = handle.isFrontCamera.value;
    notifyListeners();
  }

  Future<void> setVideoQuality(String quality) async {
    if (quality != 'auto' && quality != 'data_saver' && quality != 'high') {
      return;
    }
    _videoQuality = quality;
    await _active1on1Call?.applyVideoQuality(quality);
    await _activeGroupVideoCall?.setVideoQuality(quality);
    if (_callId != null && !_isGroupCall) {
      await voiceCallRepository.updateCallMediaState(
        callId: _callId!,
        isCaller: _isOutgoing,
        videoQuality: quality,
      );
    }
    notifyListeners();
  }

  /// Requests switching an active 1-on-1 voice call into a video call (requires recipient approval).
  Future<void> requestVideoUpgrade() async {
    final handle = _active1on1Call;
    final id = _callId;
    if (handle == null || id == null || _isGroupCall || _isVideoCall) return;
    _videoUpgradeState = 'requested';
    _videoUpgradeRequesterUid = handle.myUid;
    notifyListeners();
    await voiceCallRepository.requestVideoUpgrade(
      callId: id,
      requesterUid: handle.myUid,
    );
  }

  /// Accepts an incoming voice -> video upgrade request on the same call session.
  Future<void> acceptVideoUpgrade({bool enableMyCamera = true}) async {
    final handle = _active1on1Call;
    final id = _callId;
    if (handle == null || id == null || _isGroupCall) return;
    _isVideoCall = true;
    _videoUpgradeState = 'accepted';
    notifyListeners();
    final camOk = await handle.upgradeToVideo(
      enableMyCamera: enableMyCamera,
      frontCamera: _isFrontCamera,
      quality: _videoQuality,
    );
    _cameraOn = camOk;
    await voiceCallRepository.respondVideoUpgrade(
      callId: id,
      accepted: true,
      isCaller: _isOutgoing,
      responderCameraOn: camOk,
    );
    _syncOngoingCallNotification();
    _syncNativePipState();
    notifyListeners();
  }

  /// Declines an incoming voice -> video upgrade request; voice call continues uninterrupted.
  Future<void> declineVideoUpgrade() async {
    final id = _callId;
    if (id == null || _isGroupCall) return;
    _videoUpgradeState = 'declined';
    _videoUpgradeRequesterUid = null;
    notifyListeners();
    await voiceCallRepository.respondVideoUpgrade(
      callId: id,
      accepted: false,
      isCaller: _isOutgoing,
      responderCameraOn: false,
    );
  }

  /// Downgrades a video call back to voice-only cleanly while preserving the audio call.
  Future<void> switchToVoiceOnly() async {
    final handle = _active1on1Call;
    if (handle == null || _isGroupCall) return;
    await handle.downgradeToVoiceOnly();
    _isVideoCall = false;
    _cameraOn = false;
    _videoUpgradeState = 'none';
    _videoUpgradeRequesterUid = null;
    _syncOngoingCallNotification();
    _syncNativePipState();
    notifyListeners();
  }

  Future<void> toggleSpeaker() async {
    _speakerOn = !_speakerOn;
    _audioRoute = _speakerOn ? 'speaker' : 'earpiece';
    await _active1on1Call?.setSpeakerphone(_speakerOn);
    await _activeGroupCall?.setSpeakerphone(_speakerOn);
    await _activeGroupVideoCall?.setSpeakerphone(_speakerOn);
    await voiceCallRepository.setAudioRoute(_audioRoute);
    notifyListeners();
  }

  Future<void> selectAudioRoute(String route) async {
    _audioRoute = route;
    _speakerOn = route == 'speaker';
    await _active1on1Call?.setSpeakerphone(_speakerOn);
    await _activeGroupCall?.setSpeakerphone(_speakerOn);
    await _activeGroupVideoCall?.setSpeakerphone(_speakerOn);
    await voiceCallRepository.setAudioRoute(route);
    notifyListeners();
  }

  Future<void> _writeCallLogIfCaller(String? customSummary) async {
    if (_callLogged || !_isOutgoing || _isGroupCall || _peerUid.isEmpty) return;
    _callLogged = true;
    final typeIcon = _isVideoCall ? '📹' : '📞';
    final typeLabel = _isVideoCall ? 'Video call' : 'Voice call';
    final missedLabel = _isVideoCall ? 'Missed video call' : 'Missed voice call';
    final summary = customSummary ??
        (_elapsedSeconds > 0 || (_active1on1Call?.everConnected ?? false)
            ? '$typeIcon $typeLabel • $formattedDuration'
            : '$typeIcon $missedLabel');
    await chatRepository.logCallInChat(
      friendUid: _peerUid,
      senderName: _myName,
      summary: summary,
    );
  }

  Future<void> _terminateWithReason(
    CallLifecycleState finalState,
    String label, {
    String? logSummary,
    required bool notifyRemote,
  }) async {
    if (_callId != null) {
      _terminalCallIds.add(_callId!);
    }
    _state = finalState;
    _statusLabel = label;
    notifyListeners();
    await _writeCallLogIfCaller(logSummary);
    await _cleanupInternal(notifyRemote: notifyRemote);
  }

  /// Ends or leaves the current call safely (idempotent even if called multiple times).
  Future<void> endCall({bool notifyRemote = true}) async {
    final currentId = _callId;
    if (currentId != null) {
      _terminalCallIds.add(currentId);
    }
    if (!_isGroupCall &&
        _isOutgoing &&
        (_state == CallLifecycleState.ringing ||
            _state == CallLifecycleState.initiated) &&
        currentId != null) {
      if (notifyRemote) {
        await voiceCallRepository.updateCallStatus(currentId, 'cancelled');
      }
      await _writeCallLogIfCaller(
        _isVideoCall ? '📹 Cancelled video call' : '📞 Cancelled voice call',
      );
      await _cleanupInternal(notifyRemote: false);
      return;
    }

    await _writeCallLogIfCaller(null);
    await _cleanupInternal(notifyRemote: notifyRemote);
  }

  Future<void> _cleanupInternal({required bool notifyRemote}) async {
    _durationTimer?.cancel();
    _durationTimer = null;
    _ringingTimeoutTimer?.cancel();
    _ringingTimeoutTimer = null;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;

    await _callDocSub?.cancel();
    _callDocSub = null;
    await _groupDocSub?.cancel();
    _groupDocSub = null;

    final activeId = _callId;
    if (activeId != null) {
      await PushNotificationService.cancelCallNotification(activeId);
    }
    await PushNotificationService.cancelOngoingCallNotification();
    await voiceCallRepository.setVideoCallPipState(
      active: false,
      enabled: false,
    );

    final finishedGroupId = _isGroupCall ? _groupId : null;
    final finishedElapsed = _elapsedSeconds;

    final c1 = _active1on1Call;
    _active1on1Call = null;
    final cg = _activeGroupCall;
    _activeGroupCall = null;
    final cgv = _activeGroupVideoCall;
    _activeGroupVideoCall = null;

    if (c1 != null) {
      c1.audioState.removeListener(_on1on1AudioStateChanged);
      c1.transportMode.removeListener(_on1on1AudioStateChanged);
      c1.peerSpeaking.removeListener(_onPeerSpeakingChanged);
      c1.localCameraOn.removeListener(_on1on1VideoStateChanged);
      c1.remoteHasVideo.removeListener(_on1on1VideoStateChanged);
      c1.remoteVideoDecoding.removeListener(_on1on1VideoStateChanged);
      c1.remoteStreamRevision.removeListener(_on1on1VideoStateChanged);
      c1.mediaState.removeListener(_on1on1MediaStateChanged);
      c1.isFrontCamera.removeListener(_on1on1VideoStateChanged);
      c1.videoFallbackAudioOnly.removeListener(_on1on1VideoStateChanged);
    }
    if (cgv != null) {
      cgv.removeListener(_onGroupVideoHandleChanged);
    }

    _soloWaitTimer?.cancel();
    _soloWaitTimer = null;
    _soloWaitSecondsRemaining = null;
    _groupConnectedCount = 0;
    _groupEverHadMultiplePeers = false;

    // Reset controller UI state and notify FIRST so VideoCallScreen / GroupVideoCallScreen
    // unmount all RTCVideoView widgets cleanly BEFORE native RTCVideoRenderer.dispose() runs!
    _state = CallLifecycleState.idle;
    _mediaState = CallMediaConnectionState.ended;
    _isMinimized = false;
    _isCallScreenVisible = false;
    _isVideoCall = false;
    _cameraOn = false;
    _remoteCameraOn = false;
    _remoteMicMuted = false;
    _videoUpgradeState = 'none';
    _videoUpgradeRequesterUid = null;
    _isInPipMode = false;
    _videoFallbackAudioOnly = false;
    _callId = null;
    _groupId = null;
    _elapsedSeconds = 0;
    _connectedAt = null;
    _statusLabel = '';
    notifyListeners();

    if (c1 != null) {
      await c1.hangUp(notifyRemote: notifyRemote);
    }
    if (cg != null) {
      await cg.leaveCall(notifyRemote: notifyRemote);
    }
    if (cgv != null) {
      await cgv.leaveCall(notifyRemote: notifyRemote);
    }
    if (finishedGroupId != null && finishedGroupId.isNotEmpty) {
      await voiceCallRepository.finishGroupCallHistory(
        groupId: finishedGroupId,
        durationSeconds: finishedElapsed,
      );
    }
  }
}
