import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../data/repositories/chat_repository.dart';
import '../../data/repositories/group_repository.dart';
import '../../data/repositories/voice_call_repository.dart';
import '../../domain/models/group_models.dart';
import '../../domain/models/social_models.dart';
import 'push_notification_service.dart';

/// Authoritative synchronized call states (Part A.7).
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
  failed,
  ended,
}

/// Centralized Call Controller (Part A.3 – A.9):
/// - Owns the active 1-on-1 or 5-person Group voice call session completely independently
///   of individual UI screens or game rooms.
/// - Supports minimizing the active call into the global `MinimizedCallBar` across
///   Home, Single Player, Multiplayer, Group Tournaments, Chats, Calls, Ranks, Profile & Settings.
/// - Starts the call duration timer ONLY after the voice connection is established (`connected`).
/// - Sends periodic heartbeats (every 4s) and monitors remote heartbeats + ringing timeout (45s)
///   + reconnection grace period (14s) so crashed/force-stopped peers never leave orphaned calls.
/// - Deduplicates `acceptIncomingCall` and tracks terminal call IDs so repeated Accept button taps
///   or delayed notifications can never revive an ended call or spawn duplicate sessions.
class CallController extends ChangeNotifier {
  CallController({
    required this.voiceCallRepository,
    required this.chatRepository,
    required this.groupRepository,
  }) {
    PushNotificationService.setOngoingCallNotificationCallbacks(
      onToggleMute: toggleMute,
      onEndCall: () => endCall(),
    );
  }

  final VoiceCallRepository voiceCallRepository;
  final ChatRepository chatRepository;
  final GroupRepository groupRepository;

  static const Duration ringingTimeout = Duration(seconds: 45);
  static const Duration heartbeatInterval = Duration(seconds: 4);
  static const Duration disconnectGracePeriod = Duration(seconds: 15);

  CallLifecycleState _state = CallLifecycleState.idle;
  bool _isMinimized = false;
  bool _isGroupCall = false;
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
  bool _speakerOn = true;
  String _audioRoute = 'speaker'; // 'speaker' | 'earpiece' | 'bluetooth'
  List<String> _availableRoutes = const ['speaker', 'earpiece'];
  int _elapsedSeconds = 0;
  DateTime? _connectedAt;
  String _statusLabel = '';
  int _connectionQuality = 3; // 3 = Good, 2 = Fair, 1 = Reconnecting

  ActiveVoiceCall? _active1on1Call;
  ActiveGroupVoiceCall? _activeGroupCall;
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
  bool get hasActiveSession =>
      _state != CallLifecycleState.idle &&
      _state != CallLifecycleState.ended &&
      _state != CallLifecycleState.declined &&
      _state != CallLifecycleState.cancelled &&
      _state != CallLifecycleState.missed &&
      _state != CallLifecycleState.failed;
  bool get isConnected =>
      _state == CallLifecycleState.connected ||
      _state == CallLifecycleState.reconnecting;
  bool get isMinimized => _isMinimized;
  bool get isGroupCall => _isGroupCall;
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
  bool get speakerOn => _speakerOn;
  String get audioRoute => _audioRoute;
  List<String> get availableRoutes => _availableRoutes;
  int get elapsedSeconds => _elapsedSeconds;
  String get statusLabel => _statusLabel;
  int get connectionQuality => _connectionQuality;

  ActiveVoiceCall? get active1on1Call => _active1on1Call;
  ActiveGroupVoiceCall? get activeGroupCall => _activeGroupCall;

  String get formattedDuration {
    final m = (_elapsedSeconds ~/ 60).toString().padLeft(2, '0');
    final s = (_elapsedSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  bool isCallIdTerminal(String id) => _terminalCallIds.contains(id);

  void minimizeCall() {
    if (!hasActiveSession) return;
    _isMinimized = true;
    notifyListeners();
  }

  void expandCall() {
    if (!hasActiveSession) return;
    _isMinimized = false;
    notifyListeners();
  }

  /// Starts an outgoing 1-on-1 voice call managed centrally.
  Future<void> startOutgoing1on1Call({
    required String calleeUid,
    required String calleeName,
    required String calleeAvatar,
    required String callerName,
    required String callerAvatar,
    String? roomId,
    bool defaultSpeaker = true,
  }) async {
    if (_acceptInFlight) return;
    if (hasActiveSession && !_isGroupCall && _peerUid == calleeUid) {
      _isMinimized = false;
      notifyListeners();
      return;
    }
    if (hasActiveSession) {
      await endCall(notifyRemote: true);
    }

    _isGroupCall = false;
    _isOutgoing = true;
    _isMinimized = false;
    _peerUid = calleeUid;
    _peerName = calleeName;
    _peerAvatar = calleeAvatar;
    _myName = callerName;
    _myAvatar = callerAvatar;
    _roomId = roomId;
    _muted = false;
    _speakerOn = defaultSpeaker;
    _audioRoute = defaultSpeaker ? 'speaker' : 'earpiece';
    _elapsedSeconds = 0;
    _connectedAt = null;
    _callLogged = false;
    _connectionQuality = 3;
    _state = CallLifecycleState.initiated;
    _statusLabel = 'Calling $calleeName…';
    notifyListeners();

    try {
      _availableRoutes = await voiceCallRepository.getAvailableAudioRoutes();
      final handle = await voiceCallRepository.startVoiceCall(
        calleeUid: calleeUid,
        calleeName: calleeName,
        callerName: callerName,
        callerAvatar: callerAvatar,
        roomId: roomId,
      );
      _active1on1Call = handle;
      _callId = handle.callId;
      _state = CallLifecycleState.ringing;
      _statusLabel = 'Ringing $calleeName…';
      if (!defaultSpeaker) {
        await handle.setSpeakerphone(false);
      }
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

  /// Accepts an incoming 1-on-1 voice call with full idempotency and crash protection.
  Future<void> acceptIncoming1on1Call({
    required VoiceCallSession session,
    String? myName,
    String? myAvatar,
    bool defaultSpeaker = true,
  }) async {
    if (_acceptInFlight) return;
    if (_terminalCallIds.contains(session.callId) || session.isTerminal) {
      return;
    }
    if (hasActiveSession && _callId == session.callId) {
      _isMinimized = false;
      notifyListeners();
      return;
    }

    _acceptInFlight = true;
    try {
      await PushNotificationService.cancelCallNotification(session.callId);
      if (hasActiveSession && _callId != session.callId) {
        await endCall(notifyRemote: true);
      }

      _isGroupCall = false;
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
      _speakerOn = defaultSpeaker;
      _audioRoute = defaultSpeaker ? 'speaker' : 'earpiece';
      _elapsedSeconds = 0;
      _connectedAt = null;
      _callLogged = false;
      _connectionQuality = 3;
      _state = CallLifecycleState.accepted;
      _statusLabel = 'Connecting audio…';
      notifyListeners();

      _availableRoutes = await voiceCallRepository.getAvailableAudioRoutes();
      final handle = await voiceCallRepository.answerVoiceCall(session);
      _active1on1Call = handle;
      _state = CallLifecycleState.connecting;
      if (!defaultSpeaker) {
        await handle.setSpeakerphone(false);
      }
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
    bool defaultSpeaker = true,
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

  void _attach1on1Listeners(ActiveVoiceCall handle) {
    _lastPeerActivityAt = DateTime.now();
    handle.audioState.addListener(_on1on1AudioStateChanged);
    handle.transportMode.addListener(_on1on1AudioStateChanged);
    handle.peerSpeaking.addListener(_onPeerSpeakingChanged);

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

      if (session.status == 'declined') {
        _terminateWithReason(
          CallLifecycleState.declined,
          'Call declined',
          logSummary: '📞 Declined voice call',
          notifyRemote: false,
        );
      } else if (session.status == 'cancelled') {
        _terminateWithReason(
          CallLifecycleState.cancelled,
          'Call cancelled',
          logSummary: '📞 Missed voice call',
          notifyRemote: false,
        );
      } else if (session.status == 'missed') {
        _terminateWithReason(
          CallLifecycleState.missed,
          'No answer',
          logSummary: '📞 Missed voice call',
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
        _statusLabel = 'Connecting audio…';
        notifyListeners();
      }
    });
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
          logSummary: '📞 Missed voice call',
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
    PushNotificationService.showOngoingCallNotification(
      callId: id,
      participantName: _peerName,
      isMuted: _muted,
      connectedAtMs:
          (_connectedAt ?? DateTime.now()).millisecondsSinceEpoch,
      isGroupCall: _isGroupCall,
      groupId: _groupId,
    );
  }

  void toggleMute() {
    _muted = !_muted;
    _active1on1Call?.setMuted(_muted);
    _activeGroupCall?.setMuted(_muted);
    _syncOngoingCallNotification();
    notifyListeners();
  }

  Future<void> toggleSpeaker() async {
    _speakerOn = !_speakerOn;
    _audioRoute = _speakerOn ? 'speaker' : 'earpiece';
    await _active1on1Call?.setSpeakerphone(_speakerOn);
    await _activeGroupCall?.setSpeakerphone(_speakerOn);
    await voiceCallRepository.setAudioRoute(_audioRoute);
    notifyListeners();
  }

  Future<void> selectAudioRoute(String route) async {
    _audioRoute = route;
    _speakerOn = route == 'speaker';
    await _active1on1Call?.setSpeakerphone(_speakerOn);
    await _activeGroupCall?.setSpeakerphone(_speakerOn);
    await voiceCallRepository.setAudioRoute(route);
    notifyListeners();
  }

  Future<void> _writeCallLogIfCaller(String? customSummary) async {
    if (_callLogged || !_isOutgoing || _isGroupCall || _peerUid.isEmpty) return;
    _callLogged = true;
    final summary = customSummary ??
        (_elapsedSeconds > 0 || (_active1on1Call?.everConnected ?? false)
            ? '📞 Voice call • $formattedDuration'
            : '📞 Missed voice call');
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
      await _writeCallLogIfCaller('📞 Cancelled voice call');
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

    final c1 = _active1on1Call;
    _active1on1Call = null;
    if (c1 != null) {
      c1.audioState.removeListener(_on1on1AudioStateChanged);
      c1.transportMode.removeListener(_on1on1AudioStateChanged);
      c1.peerSpeaking.removeListener(_onPeerSpeakingChanged);
      await c1.hangUp(notifyRemote: notifyRemote);
    }

    final cg = _activeGroupCall;
    _activeGroupCall = null;
    if (cg != null) {
      await cg.leaveCall(notifyRemote: notifyRemote);
    }

    _state = CallLifecycleState.idle;
    _isMinimized = false;
    _callId = null;
    _groupId = null;
    _elapsedSeconds = 0;
    _connectedAt = null;
    _statusLabel = '';
    notifyListeners();
  }
}
