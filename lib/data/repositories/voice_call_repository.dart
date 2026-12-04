import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../../domain/models/group_models.dart';
import '../../domain/models/social_models.dart';
import 'group_video_call_engine.dart';

enum VoiceTransportMode { connecting, webrtcLive, fullDuplexRelay }

/// Granular, truthful media connection states derived from actual WebRTC
/// ICE/peer states, remote track reception, and RTP stats (never just Firestore status).
enum CallMediaConnectionState {
  ringing('Ringing…'),
  connecting('Connecting…'),
  establishingVideo('Establishing video connection…'),
  audioConnected('Audio connected'),
  videoConnected('Video connected'),
  reconnecting('Reconnecting…'),
  videoUnavailable('Video unavailable • Audio-only'),
  ended('Call ended');

  const CallMediaConnectionState(this.label);
  final String label;
}

/// Real-Time Hands-Free WhatsApp-Style Voice Call Manager:
/// 1. Tries direct P2P WebRTC first (verified fast STUN + optional Firestore `config/rtc` TURN).
/// 2. If mobile carrier CGNAT / symmetric NAT blocks direct P2P within 4 seconds,
///    automatically switches to our native **Full-Duplex Hands-Free Voice Stream**
///    (`AudioRecord` + Hardware AEC/NS/AGC + ITU-T G.711 u-law + continuous `AudioTrack`)
///    over Cloud Firestore HTTPS/443 — ZERO buttons to press, talk naturally like WhatsApp!
class VoiceCallRepository {
  VoiceCallRepository({
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
    String? databaseId,
  })  : _db = firestore ??
            (databaseId != null
                ? FirebaseFirestore.instanceFor(
                    app: Firebase.app(),
                    databaseId: databaseId,
                  )
                : FirebaseFirestore.instance),
        _auth = auth ?? FirebaseAuth.instance;

  final FirebaseFirestore _db;
  final FirebaseAuth _auth;

  static const MethodChannel _audioChannel = MethodChannel('melow/audio_call');

  /// Verified live STUN servers. Authenticated TURN servers configured in
  /// Firestore `config/rtc` (`iceServers` array, e.g. Metered.ca `global.relay.metered.ca`)
  /// are automatically loaded and prioritized ahead of these STUN servers for 4G/5G CGNAT traversal.
  static const List<Map<String, dynamic>> _defaultIceServers = [
    {'urls': 'stun:stun.l.google.com:19302'},
    {'urls': 'stun:stun1.l.google.com:19302'},
    {'urls': 'stun:stun.cloudflare.com:3478'},
    {'urls': 'stun:stun.relay.metered.ca:80'},
  ];

  static const Map<String, dynamic> _audioConstraints = {
    'audio': {
      'echoCancellation': true,
      'noiseSuppression': true,
      'autoGainControl': true,
    },
    'video': false,
  };

  String get currentUid {
    final uid = _auth.currentUser?.uid;
    if (uid == null) throw StateError('Not signed in');
    return uid;
  }

  /// Loads custom TURN/STUN servers from Firestore `config/rtc` (prioritized first)
  /// followed by verified default STUN + OpenRelay TURN servers for 4G/5G traversal.
  Future<Map<String, dynamic>> _loadRtcConfig() async {
    final iceServers = <Map<String, dynamic>>[];
    try {
      final snap = await _db.collection('config').doc('rtc').get();
      final custom = snap.data()?['iceServers'];
      if (custom is List) {
        for (final item in custom) {
          if (item is Map) {
            iceServers.add(Map<String, dynamic>.from(item));
          }
        }
      }
    } catch (_) {}
    iceServers.addAll(_defaultIceServers);
    return {
      'sdpSemantics': 'unified-plan',
      'iceTransportPolicy': 'all',
      'bundlePolicy': 'max-bundle',
      'rtcpMuxPolicy': 'require',
      'iceCandidatePoolSize': 8,
      'iceServers': iceServers,
    };
  }

  Stream<List<VoiceCallSession>> watchIncomingCalls(String uid) {
    return _db
        .collection('calls')
        .where('calleeUid', isEqualTo: uid)
        .snapshots()
        .map((snap) {
      final now = DateTime.now();
      return snap.docs
          .map(VoiceCallSession.fromFirestore)
          .where((c) =>
              c.isRinging &&
              (c.createdAt == null ||
                  now.difference(c.createdAt!).inMinutes < 3))
          .toList(growable: false);
    });
  }

  /// Watches the user's call history (both incoming and outgoing calls), sorted newest first.
  Stream<List<VoiceCallSession>> watchCallHistory(String uid) {
    final outgoingStream = _db
        .collection('calls')
        .where('callerUid', isEqualTo: uid)
        .limit(60)
        .snapshots();
    final incomingStream = _db
        .collection('calls')
        .where('calleeUid', isEqualTo: uid)
        .limit(60)
        .snapshots();

    late StreamController<List<VoiceCallSession>> controller;
    List<VoiceCallSession> outList = const [];
    List<VoiceCallSession> inList = const [];
    StreamSubscription<dynamic>? sub1;
    StreamSubscription<dynamic>? sub2;
    final deletedIds = _locallyDeletedCallIds;

    void emit() {
      final merged = <String, VoiceCallSession>{};
      for (final c in outList) {
        if (!deletedIds.contains(c.callId)) merged[c.callId] = c;
      }
      for (final c in inList) {
        if (!deletedIds.contains(c.callId)) merged[c.callId] = c;
      }
      final sorted = merged.values.toList(growable: true)
        ..sort(
          (a, b) => (b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0))
              .compareTo(
            a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0),
          ),
        );
      if (!controller.isClosed) {
        controller.add(sorted);
      }
    }

    controller = StreamController<List<VoiceCallSession>>.broadcast(
      onListen: () {
        sub1 = outgoingStream.listen((snap) {
          outList = snap.docs
              .map(VoiceCallSession.fromFirestore)
              .toList(growable: false);
          emit();
        });
        sub2 = incomingStream.listen((snap) {
          inList = snap.docs
              .map(VoiceCallSession.fromFirestore)
              .toList(growable: false);
          emit();
        });
      },
      onCancel: () async {
        await sub1?.cancel();
        await sub2?.cancel();
      },
    );
    return controller.stream;
  }

  final Set<String> _locallyDeletedCallIds = <String>{};

  Future<void> deleteCallHistoryEntry(String callId) async {
    _locallyDeletedCallIds.add(callId);
    try {
      await _db.collection('calls').doc(callId).delete();
    } catch (_) {}
  }

  Future<void> clearAllCallHistory(String uid) async {
    try {
      final outSnap = await _db
          .collection('calls')
          .where('callerUid', isEqualTo: uid)
          .get();
      final inSnap = await _db
          .collection('calls')
          .where('calleeUid', isEqualTo: uid)
          .get();
      for (final doc in [...outSnap.docs, ...inSnap.docs]) {
        _locallyDeletedCallIds.add(doc.id);
        try {
          await doc.reference.delete();
        } catch (_) {}
      }
    } catch (_) {}
  }

  /// Sends a periodic heartbeat timestamp for an active 1-on-1 call so the remote
  /// device can detect app crashes or force-stops within 15 seconds.
  Future<void> sendCallHeartbeat({
    required String callId,
    required bool isCaller,
    int? durationSeconds,
  }) async {
    try {
      await _db.collection('calls').doc(callId).update({
        if (isCaller)
          'callerHeartbeatAt': FieldValue.serverTimestamp()
        else
          'calleeHeartbeatAt': FieldValue.serverTimestamp(),
        if (durationSeconds != null && durationSeconds > 0)
          'durationSeconds': durationSeconds,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    } catch (_) {}
  }

  Future<List<String>> getAvailableAudioRoutes() async {
    try {
      final raw = await _audioChannel
          .invokeMethod<List<dynamic>>('getAvailableAudioRoutes');
      if (raw != null && raw.isNotEmpty) {
        return raw.map((e) => e.toString()).toList(growable: false);
      }
    } catch (_) {}
    return const ['speaker', 'earpiece'];
  }

  Future<void> setAudioRoute(String route) async {
    try {
      await _audioChannel.invokeMethod('setAudioRoute', {'route': route});
    } catch (_) {}
  }

  Future<bool> requestCameraPermission() async {
    try {
      return await _audioChannel
              .invokeMethod<bool>('requestCameraPermission') ??
          false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> isPictureInPictureSupported() async {
    try {
      return await _audioChannel
              .invokeMethod<bool>('isPictureInPictureSupported') ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> enterPictureInPictureMode() async {
    try {
      return await _audioChannel
              .invokeMethod<bool>('enterPictureInPictureMode') ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<void> setVideoCallPipState({
    required bool active,
    required bool enabled,
  }) async {
    try {
      await _audioChannel.invokeMethod('setVideoCallPipState', {
        'active': active,
        'enabled': enabled,
      });
    } catch (_) {}
  }

  /// Privacy guarantee: friends on an active call are shown as Online (never
  /// publicly exposing `in_call` status). Simultaneous incoming calls are still
  /// handled cleanly as busy on the recipient's own device via `MainShell`.
  Future<bool> isUserBusy(String uid) async {
    return false;
  }

  /// Updates live camera/mic/quality/callType metadata on the call document.
  Future<void> updateCallMediaState({
    required String callId,
    required bool isCaller,
    bool? cameraOn,
    bool? micMuted,
    String? callType,
    String? videoQuality,
  }) async {
    try {
      final updates = <String, dynamic>{
        'updatedAt': FieldValue.serverTimestamp(),
      };
      if (cameraOn != null) {
        updates[isCaller ? 'callerCameraOn' : 'calleeCameraOn'] = cameraOn;
      }
      if (micMuted != null) {
        updates[isCaller ? 'callerMicMuted' : 'calleeMicMuted'] = micMuted;
      }
      if (callType != null) {
        updates['callType'] = callType;
      }
      if (videoQuality != null) {
        updates['videoQuality'] = videoQuality;
      }
      await _db.collection('calls').doc(callId).update(updates);
    } catch (_) {}
  }

  /// Requests upgrading an active 1-on-1 voice call to a video call.
  Future<void> requestVideoUpgrade({
    required String callId,
    required String requesterUid,
  }) async {
    try {
      await _db.collection('calls').doc(callId).update({
        'videoUpgradeState': 'requested',
        'videoUpgradeRequesterUid': requesterUid,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    } catch (_) {}
  }

  /// Responds to an incoming voice -> video upgrade request on the same call session.
  Future<void> respondVideoUpgrade({
    required String callId,
    required bool accepted,
    required bool isCaller,
    required bool responderCameraOn,
  }) async {
    try {
      final updates = <String, dynamic>{
        'videoUpgradeState': accepted ? 'accepted' : 'declined',
        'updatedAt': FieldValue.serverTimestamp(),
      };
      if (accepted) {
        updates['callType'] = 'video';
        updates[isCaller ? 'callerCameraOn' : 'calleeCameraOn'] =
            responderCameraOn;
      }
      await _db.collection('calls').doc(callId).update(updates);
    } catch (_) {}
  }

  static Map<String, dynamic> _videoConstraintsFor(
    String quality,
    bool frontCamera,
  ) {
    final int width;
    final int height;
    final int fps;
    switch (quality) {
      case 'data_saver':
      case 'low':
        width = 320;
        height = 240;
        fps = 15;
        break;
      case 'high':
        width = 1280;
        height = 720;
        fps = 30;
        break;
      default:
        width = 640;
        height = 480;
        fps = 24;
        break;
    }
    return {
      'facingMode': frontCamera ? 'user' : 'environment',
      'width': {'ideal': width},
      'height': {'ideal': height},
      'frameRate': {'ideal': fps},
    };
  }

  Future<({MediaStream stream, bool cameraActive})> _openCallMediaStream({
    required bool wantVideo,
    required bool frontCamera,
    required String videoQuality,
    required bool defaultSpeaker,
  }) async {
    await _requestNativeMicPermission();

    bool useVideo = false;
    if (wantVideo) {
      useVideo = await requestCameraPermission();
    }

    if (useVideo) {
      try {
        final stream = await navigator.mediaDevices.getUserMedia({
          'audio': _audioConstraints['audio'],
          'video': _videoConstraintsFor(videoQuality, frontCamera),
        });
        for (final track in stream.getAudioTracks()) {
          track.enabled = true;
        }
        await _configureAndroidAudio(enabled: true, speaker: defaultSpeaker);
        return (stream: stream, cameraActive: stream.getVideoTracks().isNotEmpty);
      } catch (_) {
        // Camera unavailable or busy — fall back cleanly to audio-only!
      }
    }

    try {
      final stream = await navigator.mediaDevices.getUserMedia(_audioConstraints);
      for (final track in stream.getAudioTracks()) {
        track.enabled = true;
      }
      await _configureAndroidAudio(enabled: true, speaker: defaultSpeaker);
      return (stream: stream, cameraActive: false);
    } catch (_) {
      await _configureAndroidAudio(enabled: false);
      throw Exception(
        'Could not access microphone. Please check Android Microphone permission.',
      );
    }
  }

  /// Voice Note (Voice Message) Recording & Playback API.
  Future<void> startVoiceNoteRecording({
    required void Function(double amplitude, int elapsedMs) onWaveform,
  }) async {
    await _requestNativeMicPermission();
    _audioChannel.setMethodCallHandler((call) async {
      if (call.method == 'onVoiceNoteWaveform' && call.arguments is Map) {
        final map = call.arguments as Map;
        final amp = (map['amplitude'] as num?)?.toDouble() ?? 0.1;
        final ms = (map['elapsedMs'] as num?)?.toInt() ?? 0;
        onWaveform(amp, ms);
      }
    });
    await _audioChannel.invokeMethod('startVoiceNoteRecording');
  }

  Future<Map<String, dynamic>?> stopVoiceNoteRecording({
    bool cancel = false,
  }) async {
    try {
      final res = await _audioChannel.invokeMethod('stopVoiceNoteRecording', {
        'cancel': cancel,
      });
      if (res is Map) {
        return Map<String, dynamic>.from(res);
      }
    } catch (_) {}
    return null;
  }

  Future<void> playVoiceNote({
    required String audioBase64,
    double speed = 1.0,
    void Function(double progress)? onProgress,
    void Function()? onCompleted,
  }) async {
    _audioChannel.setMethodCallHandler((call) async {
      if (call.method == 'onVoiceNoteProgress') {
        final p = (call.arguments as num?)?.toDouble() ?? 0.0;
        onProgress?.call(p);
      } else if (call.method == 'onVoiceNoteCompleted') {
        onCompleted?.call();
      }
    });
    await _audioChannel.invokeMethod('playVoiceNote', {
      'audioBase64': audioBase64,
      'speed': speed,
    });
  }

  Future<void> stopVoiceNotePlayback() async {
    try {
      await _audioChannel.invokeMethod('stopVoiceNotePlayback');
    } catch (_) {}
  }

  Stream<VoiceCallSession?> watchCall(String callId) {
    return _db.collection('calls').doc(callId).snapshots().map((snap) {
      if (!snap.exists || snap.data() == null) return null;
      return VoiceCallSession.fromFirestore(snap);
    });
  }

  /// Fetches the authoritative latest call session directly from Firestore server
  /// (falling back to cache only if offline). Critical for cold-start / background
  /// notification taps so newly arrived calls never return stale null cache!
  Future<VoiceCallSession?> getCallById(String callId) async {
    if (callId.isEmpty) return null;
    try {
      final snap = await _db
          .collection('calls')
          .doc(callId)
          .get(const GetOptions(source: Source.server))
          .timeout(const Duration(seconds: 6));
      if (snap.exists && snap.data() != null) {
        return VoiceCallSession.fromFirestore(snap);
      }
      return null;
    } catch (_) {
      try {
        final fallback = await _db.collection('calls').doc(callId).get();
        if (fallback.exists && fallback.data() != null) {
          return VoiceCallSession.fromFirestore(fallback);
        }
      } catch (_) {}
      return null;
    }
  }

  Future<void> _requestNativeMicPermission() async {
    try {
      final granted = await _audioChannel
          .invokeMethod<bool>('requestMicrophonePermission');
      if (granted != true) {
        throw Exception(
          'Microphone permission denied. Please allow Microphone access for Melow Tic Tac Toe in Android Settings.',
        );
      }
    } on MissingPluginException {
      // Non-Android / test fallback.
    }
  }

  Future<void> _configureAndroidAudio({
    required bool enabled,
    bool speaker = false,
  }) async {
    try {
      if (enabled) {
        await Helper.setAndroidAudioConfiguration(
          AndroidAudioConfiguration.communication,
        );
      }
      await Helper.setSpeakerphoneOn(enabled && speaker);
    } catch (_) {}
    try {
      await _audioChannel.invokeMethod('setCommunicationAudio', {
        'enabled': enabled,
        'speaker': speaker,
      });
    } catch (_) {}
  }

  /// Creates an outgoing hands-free real-time 1-on-1 voice or video call.
  /// Privacy guarantee: for outgoing video calls, local preview runs immediately
  /// while video transmission is withheld until the recipient accepts the call.
  Future<ActiveVoiceCall> startVoiceCall({
    required String calleeUid,
    required String calleeName,
    required String callerName,
    required String callerAvatar,
    String? roomId,
    bool defaultSpeaker = false,
    bool isVideoCall = false,
    bool initialCameraOn = true,
    bool frontCamera = true,
    String videoQuality = 'auto',
  }) async {
    final callerUid = currentUid;
    final effectiveSpeaker = isVideoCall ? true : defaultSpeaker;
    final rtcConfig = await _loadRtcConfig();
    final media = await _openCallMediaStream(
      wantVideo: isVideoCall && initialCameraOn,
      frontCamera: frontCamera,
      videoQuality: videoQuality,
      defaultSpeaker: effectiveSpeaker,
    );
    final localStream = media.stream;
    final cameraActuallyOn = isVideoCall && initialCameraOn && media.cameraActive;

    final localRenderer = RTCVideoRenderer();
    await localRenderer.initialize();
    if (cameraActuallyOn) {
      localRenderer.srcObject = localStream;
    }

    final remoteRenderer = RTCVideoRenderer();
    await remoteRenderer.initialize();

    final callRef = _db.collection('calls').doc();
    final offerCandidates = callRef.collection('offerCandidates');
    final answerCandidates = callRef.collection('answerCandidates');

    final activeCall = ActiveVoiceCall._(
      callId: callRef.id,
      myUid: callerUid,
      isCaller: true,
      isVideoCall: isVideoCall,
      callRef: callRef,
      localStream: localStream,
      localRenderer: localRenderer,
      remoteRenderer: remoteRenderer,
      initialCameraOn: cameraActuallyOn,
      initialFrontCamera: frontCamera,
      initialSpeakerOn: effectiveSpeaker,
      videoQuality: videoQuality,
      initialStatus: 'Ringing $calleeName…',
      onEndRemote: () => updateCallStatus(callRef.id, 'ended'),
      onRestoreAudio: () => _configureAndroidAudio(enabled: false),
      onRequestCameraPermission: requestCameraPermission,
      onUpdateMediaState: ({cameraOn, micMuted, callType, quality}) =>
          updateCallMediaState(
        callId: callRef.id,
        isCaller: true,
        cameraOn: cameraOn,
        micMuted: micMuted,
        callType: callType,
        videoQuality: quality,
      ),
      onSetSpeaker: (speaker) async {
        try {
          await Helper.setSpeakerphoneOn(speaker);
        } catch (_) {}
        try {
          await _audioChannel
              .invokeMethod('setSpeakerphone', {'speaker': speaker});
        } catch (_) {}
      },
    );

    final pc = await createPeerConnection(rtcConfig);
    activeCall._attachPeerConnection(pc);

    for (final track in localStream.getAudioTracks()) {
      await pc.addTrack(track, localStream);
    }

    // Attach video track cleanly in Unified Plan so the SDP offer carries valid
    // video msid/ssrc/codecs (`VP8`/`H264`). No network path (ICE/DTLS) exists
    // until the recipient accepts and publishes their answer + ICE candidates!
    if (isVideoCall) {
      final videoTracks = localStream.getVideoTracks();
      if (cameraActuallyOn && videoTracks.isNotEmpty) {
        activeCall._videoSender =
            await pc.addTrack(videoTracks.first, localStream);
      } else {
        final transceiver = await pc.addTransceiver(
          kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
          init: RTCRtpTransceiverInit(
            direction: TransceiverDirection.SendRecv,
            streams: [localStream],
          ),
        );
        activeCall._videoSender = transceiver.sender;
      }
    }

    bool callDocCreated = false;
    final pendingLocalCandidates = <Map<String, dynamic>>[];

    Future<void> writeLocalCandidate(Map<String, dynamic> payload) async {
      try {
        await offerCandidates.add(payload);
      } catch (_) {}
    }

    pc.onIceCandidate = (RTCIceCandidate candidate) {
      if (candidate.candidate == null || candidate.candidate!.isEmpty) return;
      final payload = <String, dynamic>{
        'candidate': candidate.candidate!,
        'sdpMid': candidate.sdpMid,
        'sdpMLineIndex': candidate.sdpMLineIndex,
      };
      if (callDocCreated) {
        writeLocalCandidate(payload);
      } else {
        pendingLocalCandidates.add(payload);
      }
    };

    final offer = await pc.createOffer({
      'offerToReceiveAudio': true,
      'offerToReceiveVideo': isVideoCall,
    });
    await pc.setLocalDescription(offer);

    await callRef.set({
      'callerUid': callerUid,
      'calleeUid': calleeUid,
      'callerName': callerName,
      'callerAvatar': callerAvatar,
      'calleeName': calleeName,
      if (roomId != null && roomId.isNotEmpty) 'roomId': roomId,
      'status': 'ringing',
      'callType': isVideoCall ? 'video' : 'voice',
      'callerCameraOn': cameraActuallyOn,
      'calleeCameraOn': isVideoCall,
      'callerMicMuted': false,
      'calleeMicMuted': false,
      'videoUpgradeState': 'none',
      'videoQuality': videoQuality,
      'offer': {'sdp': offer.sdp, 'type': offer.type},
      'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    });

    callDocCreated = true;
    final toFlush = List<Map<String, dynamic>>.from(pendingLocalCandidates);
    pendingLocalCandidates.clear();
    for (final payload in toFlush) {
      await writeLocalCandidate(payload);
    }

    bool remoteSet = false;
    final pendingRemoteCandidates = <RTCIceCandidate>[];
    final seenAnswerCandidateIds = <String>{};

    activeCall._addSub(
      callRef.snapshots().listen((snap) async {
        final data = snap.data();
        if (data == null) return;
        final answer = data['answer'];
        if (!remoteSet && answer is Map) {
          remoteSet = true;
          final map = Map<String, dynamic>.from(answer);
          activeCall._onPeerAnswered();
          try {
            await pc.setRemoteDescription(
              RTCSessionDescription(
                map['sdp'] as String?,
                map['type'] as String?,
              ),
            );
            for (final cand in pendingRemoteCandidates) {
              try {
                await pc.addCandidate(cand);
              } catch (_) {}
            }
            pendingRemoteCandidates.clear();
            await activeCall.applyVideoQuality(videoQuality);
          } catch (_) {
            await activeCall.switchToFullDuplexRelay();
          }
        }
        await activeCall._handleRenegotiationSnapshot(data);
      }),
    );

    activeCall._addSub(
      answerCandidates.snapshots().listen((snap) async {
        for (final doc in snap.docs) {
          if (!seenAnswerCandidateIds.add(doc.id)) continue;
          final d = doc.data();
          if (d['candidate'] is String && (d['candidate'] as String).isNotEmpty) {
            final cand = RTCIceCandidate(
              d['candidate'] as String,
              d['sdpMid'] as String?,
              (d['sdpMLineIndex'] as num?)?.toInt(),
            );
            if (remoteSet) {
              try {
                await pc.addCandidate(cand);
              } catch (_) {}
            } else {
              pendingRemoteCandidates.add(cand);
            }
          }
        }
      }),
    );

    activeCall._startRelayChunkListener();
    return activeCall;
  }

  /// Answers an incoming hands-free real-time 1-on-1 voice or video call.
  Future<ActiveVoiceCall> answerVoiceCall(
    VoiceCallSession session, {
    bool defaultSpeaker = false,
    bool initialCameraOn = true,
    bool frontCamera = true,
    String videoQuality = 'auto',
  }) async {
    final offer = session.offer;
    if (offer == null) {
      throw Exception('Call offer is no longer available.');
    }

    final myUid = currentUid;
    final isVideo = session.isVideoCall;
    final effectiveSpeaker = isVideo ? true : defaultSpeaker;
    final rtcConfig = await _loadRtcConfig();
    final media = await _openCallMediaStream(
      wantVideo: isVideo && initialCameraOn,
      frontCamera: frontCamera,
      videoQuality: videoQuality,
      defaultSpeaker: effectiveSpeaker,
    );
    final localStream = media.stream;
    final cameraActuallyOn = isVideo && initialCameraOn && media.cameraActive;

    final localRenderer = RTCVideoRenderer();
    await localRenderer.initialize();
    if (cameraActuallyOn) {
      localRenderer.srcObject = localStream;
    }

    final remoteRenderer = RTCVideoRenderer();
    await remoteRenderer.initialize();

    final callRef = _db.collection('calls').doc(session.callId);
    final offerCandidates = callRef.collection('offerCandidates');
    final answerCandidates = callRef.collection('answerCandidates');

    final activeCall = ActiveVoiceCall._(
      callId: session.callId,
      myUid: myUid,
      isCaller: false,
      isVideoCall: isVideo,
      callRef: callRef,
      localStream: localStream,
      localRenderer: localRenderer,
      remoteRenderer: remoteRenderer,
      initialCameraOn: cameraActuallyOn,
      initialFrontCamera: frontCamera,
      initialSpeakerOn: effectiveSpeaker,
      videoQuality: videoQuality,
      initialStatus: isVideo ? 'Connecting video…' : 'Connecting audio…',
      onEndRemote: () => updateCallStatus(session.callId, 'ended'),
      onRestoreAudio: () => _configureAndroidAudio(enabled: false),
      onRequestCameraPermission: requestCameraPermission,
      onUpdateMediaState: ({cameraOn, micMuted, callType, quality}) =>
          updateCallMediaState(
        callId: session.callId,
        isCaller: false,
        cameraOn: cameraOn,
        micMuted: micMuted,
        callType: callType,
        videoQuality: quality,
      ),
      onSetSpeaker: (speaker) async {
        try {
          await Helper.setSpeakerphoneOn(speaker);
        } catch (_) {}
        try {
          await _audioChannel
              .invokeMethod('setSpeakerphone', {'speaker': speaker});
        } catch (_) {}
      },
    );

    final pc = await createPeerConnection(rtcConfig);
    activeCall._attachPeerConnection(pc);

    bool answerPublished = false;
    final pendingLocalCandidates = <Map<String, dynamic>>[];

    Future<void> writeLocalCandidate(Map<String, dynamic> payload) async {
      try {
        await answerCandidates.add(payload);
      } catch (_) {}
    }

    pc.onIceCandidate = (RTCIceCandidate candidate) {
      if (candidate.candidate == null || candidate.candidate!.isEmpty) return;
      final payload = <String, dynamic>{
        'candidate': candidate.candidate!,
        'sdpMid': candidate.sdpMid,
        'sdpMLineIndex': candidate.sdpMLineIndex,
      };
      if (answerPublished) {
        writeLocalCandidate(payload);
      } else {
        pendingLocalCandidates.add(payload);
      }
    };

    // CRITICAL Unified Plan order: apply caller's remote offer FIRST so local tracks
    // bind directly to the offer's existing audio & video transceivers via replaceTrack
    // (zero duplicate m-lines and zero Android `addTrack` transceiver collisions!).
    try {
      await pc.setRemoteDescription(
        RTCSessionDescription(
          offer['sdp'] as String?,
          offer['type'] as String?,
        ),
      );

      final transceivers = await pc.getTransceivers();
      RTCRtpTransceiver? existingAudio;
      RTCRtpTransceiver? existingVideo;
      for (final t in transceivers) {
        final kind = t.receiver.track?.kind ?? t.sender.track?.kind;
        if (kind == 'audio' && existingAudio == null) {
          existingAudio = t;
        } else if (kind == 'video' && existingVideo == null) {
          existingVideo = t;
        }
      }

      final audioTracks = localStream.getAudioTracks();
      if (audioTracks.isNotEmpty) {
        if (existingAudio != null) {
          await existingAudio.setDirection(TransceiverDirection.SendRecv);
          await existingAudio.sender.replaceTrack(audioTracks.first);
        } else {
          await pc.addTrack(audioTracks.first, localStream);
        }
      }

      if (isVideo) {
        final videoTracks = localStream.getVideoTracks();
        if (existingVideo != null) {
          await existingVideo.setDirection(TransceiverDirection.SendRecv);
          if (cameraActuallyOn && videoTracks.isNotEmpty) {
            await existingVideo.sender.replaceTrack(videoTracks.first);
          }
          activeCall._videoSender = existingVideo.sender;
        } else if (cameraActuallyOn && videoTracks.isNotEmpty) {
          activeCall._videoSender =
              await pc.addTrack(videoTracks.first, localStream);
        }
      }

      final answer = await pc.createAnswer({
        'offerToReceiveAudio': true,
        'offerToReceiveVideo': isVideo,
      });
      await pc.setLocalDescription(answer);

      await callRef.update({
        'status': 'active',
        'calleeCameraOn': cameraActuallyOn,
        'calleeMicMuted': false,
        'answer': {'sdp': answer.sdp, 'type': answer.type},
        'updatedAt': FieldValue.serverTimestamp(),
      });
    } catch (_) {
      await activeCall.hangUp(notifyRemote: false);
      rethrow;
    }

    activeCall._onPeerAnswered();
    await activeCall.applyVideoQuality(videoQuality);

    answerPublished = true;
    final toFlush = List<Map<String, dynamic>>.from(pendingLocalCandidates);
    pendingLocalCandidates.clear();
    for (final payload in toFlush) {
      await writeLocalCandidate(payload);
    }

    activeCall._addSub(
      callRef.snapshots().listen((snap) async {
        final data = snap.data();
        if (data == null) return;
        await activeCall._handleRenegotiationSnapshot(data);
      }),
    );

    final seenOfferCandidateIds = <String>{};
    activeCall._addSub(
      offerCandidates.snapshots().listen((snap) async {
        for (final doc in snap.docs) {
          if (!seenOfferCandidateIds.add(doc.id)) continue;
          final d = doc.data();
          if (d['candidate'] is String && (d['candidate'] as String).isNotEmpty) {
            try {
              await pc.addCandidate(
                RTCIceCandidate(
                  d['candidate'] as String,
                  d['sdpMid'] as String?,
                  (d['sdpMLineIndex'] as num?)?.toInt(),
                ),
              );
            } catch (_) {}
          }
        }
      }),
    );

    activeCall._startRelayChunkListener();
    return activeCall;
  }

  Future<void> declineCall(String callId, {String? groupId}) async {
    await updateCallStatus(callId, 'declined');
    if (groupId != null && groupId.isNotEmpty) {
      await markGroupParticipantState(groupId: groupId, state: 'declined');
    }
  }

  /// Updates the current user's independent participant state in an active group call
  /// (`declined`, `missed`, `reconnecting`, `connected`, `left`, etc.) without interrupting others.
  Future<void> markGroupParticipantState({
    required String groupId,
    required String state,
  }) async {
    try {
      final uid = currentUid;
      final groupRef = _db.collection('groups').doc(groupId);
      await _db.runTransaction((tx) async {
        final snap = await tx.get(groupRef);
        if (!snap.exists || snap.data() == null) return;
        final g = FriendGroup.fromFirestore(snap);
        final active = g.activeCall;
        if (active == null) return;
        final states = Map<String, String>.from(active.participantStates);
        states[uid] = state;
        tx.update(groupRef, {
          'activeCall': active.copyWith(participantStates: states).toMap(),
          'updatedAt': FieldValue.serverTimestamp(),
        });
      });
    } catch (_) {}
  }

  Future<void> updateGroupParticipantMedia({
    required String groupId,
    bool? cameraOn,
    bool? micMuted,
  }) async {
    try {
      final uid = currentUid;
      final groupRef = _db.collection('groups').doc(groupId);
      await _db.runTransaction((tx) async {
        final snap = await tx.get(groupRef);
        if (!snap.exists || snap.data() == null) return;
        final g = FriendGroup.fromFirestore(snap);
        final active = g.activeCall;
        if (active == null || !active.isOngoing) return;
        final cams = Map<String, bool>.from(active.cameraOnByUid);
        final mics = Map<String, bool>.from(active.micMutedByUid);
        if (cameraOn != null) cams[uid] = cameraOn;
        if (micMuted != null) mics[uid] = micMuted;
        tx.update(groupRef, {
          'activeCall': active
              .copyWith(cameraOnByUid: cams, micMutedByUid: mics)
              .toMap(),
          'updatedAt': FieldValue.serverTimestamp(),
        });
      });
    } catch (_) {}
  }

  /// Upgrades an ongoing group voice call to support video on the SAME `callSessionId`.
  Future<void> requestGroupVideoUpgrade({required String groupId}) async {
    final uid = currentUid;
    final groupRef = _db.collection('groups').doc(groupId);
    await _db.runTransaction((tx) async {
      final snap = await tx.get(groupRef);
      if (!snap.exists || snap.data() == null) return;
      final g = FriendGroup.fromFirestore(snap);
      final active = g.activeCall;
      if (active == null || !active.isOngoing) return;
      tx.update(groupRef, {
        'activeCall': active
            .copyWith(
              callType: 'video',
              videoUpgradeRequestedBy: uid,
            )
            .toMap(),
        'updatedAt': FieldValue.serverTimestamp(),
      });
    });
  }

  /// Invites an additional authorized group member while slots (< 5) remain.
  Future<void> inviteMemberToGroupCall({
    required FriendGroup group,
    required String targetUid,
    required String myName,
    required String myAvatar,
    required bool isVideoCall,
  }) async {
    final myUid = currentUid;
    if (!group.memberUids.contains(targetUid) || targetUid == myUid) return;
    final groupRef = _db.collection('groups').doc(group.id);
    await _db.runTransaction((tx) async {
      final snap = await tx.get(groupRef);
      if (!snap.exists || snap.data() == null) return;
      final g = FriendGroup.fromFirestore(snap);
      final active = g.activeCall;
      if (active == null || !active.isOngoing) return;
      if (active.isFull) {
        throw Exception('This group call already has 5/5 participants.');
      }
      final invited = <String>[
        ...active.invitedUids,
        if (!active.invitedUids.contains(targetUid)) targetUid,
      ];
      final states = Map<String, String>.from(active.participantStates);
      states[targetUid] = 'ringing';
      tx.update(groupRef, {
        'activeCall': active
            .copyWith(
              invitedUids: invited.take(5).toList(growable: false),
              participantStates: states,
            )
            .toMap(),
        'updatedAt': FieldValue.serverTimestamp(),
      });
    });

    final targetName = group.memberNames[targetUid] ?? 'Group Member';
    await _db.collection('calls').add({
      'callerUid': myUid,
      'calleeUid': targetUid,
      'callerName': myName,
      'callerAvatar': myAvatar,
      'calleeName': targetName,
      'groupId': group.id,
      'groupName': group.name,
      'callType': isVideoCall ? 'video' : 'voice',
      'status': 'ringing',
      'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  /// Starts or joins a 5-participant Group Video Call (adaptive WebRTC mesh).
  /// Enforces the 5-participant limit atomically via Firestore Transaction!
  Future<ActiveGroupVideoCall> startOrJoinGroupVideoCall({
    required FriendGroup group,
    required String myName,
    required String myAvatar,
    List<String>? selectedInviteeUids,
    String? incomingAlertCallId,
    bool initialCameraOn = true,
    bool frontCamera = true,
    String videoQuality = 'auto',
  }) async {
    final myUid = currentUid;
    if (!group.memberUids.contains(myUid)) {
      throw Exception('Only group members can join this group video call.');
    }

    final rtcConfig = await _loadRtcConfig();
    final media = await _openCallMediaStream(
      wantVideo: initialCameraOn,
      frontCamera: frontCamera,
      videoQuality: videoQuality == 'high' ? 'auto' : videoQuality,
      defaultSpeaker: true,
    );
    final localStream = media.stream;
    final cameraActuallyOn = initialCameraOn && media.cameraActive;

    final localRenderer = RTCVideoRenderer();
    await localRenderer.initialize();
    if (cameraActuallyOn) {
      localRenderer.srcObject = localStream;
    }

    final groupRef = _db.collection('groups').doc(group.id);
    bool shouldRingInvitees = false;
    late String sessionId;
    List<String> inviteesToRing = const <String>[];
    List<String> initialActiveUids = <String>[myUid];

    try {
      await _db.runTransaction((tx) async {
        final snap = await tx.get(groupRef);
        if (!snap.exists || snap.data() == null) {
          throw Exception('This group no longer exists.');
        }
        final g = FriendGroup.fromFirestore(snap);
        if (!g.memberUids.contains(myUid)) {
          throw Exception('You are not authorized to join this group call.');
        }
        final currentCall = g.activeCall;
        if (currentCall != null && currentCall.isOngoing) {
          if (!currentCall.activeMemberUids.contains(myUid) &&
              currentCall.activeMemberUids.length >=
                  GroupActiveCall.maxParticipants) {
            throw Exception(
              'This group video call is full (5/5 participants).',
            );
          }
          sessionId = currentCall.callSessionId;
          final nextMembers = <String>[
            ...currentCall.activeMemberUids,
            if (!currentCall.activeMemberUids.contains(myUid)) myUid,
          ];
          initialActiveUids = nextMembers;
          final states = Map<String, String>.from(currentCall.participantStates);
          states[myUid] = 'connected';
          final cams = Map<String, bool>.from(currentCall.cameraOnByUid);
          cams[myUid] = cameraActuallyOn;
          final mics = Map<String, bool>.from(currentCall.micMutedByUid);
          mics[myUid] = false;
          final updated = currentCall.copyWith(
            status: 'active',
            callType: 'video',
            activeMemberUids: nextMembers,
            participantStates: states,
            cameraOnByUid: cams,
            micMutedByUid: mics,
          );
          tx.update(groupRef, {
            'activeCall': updated.toMap(),
            'updatedAt': FieldValue.serverTimestamp(),
          });
        } else {
          shouldRingInvitees = true;
          sessionId = 'gvcall_${DateTime.now().millisecondsSinceEpoch}';
          final eligibleOthers = (selectedInviteeUids ?? g.memberUids)
              .where((u) => u != myUid && g.memberUids.contains(u))
              .take(GroupActiveCall.maxParticipants - 1)
              .toList(growable: false);
          inviteesToRing = eligibleOthers;
          final states = <String, String>{
            myUid: 'connected',
            for (final u in eligibleOthers) u: 'ringing',
          };
          final newCall = GroupActiveCall(
            callSessionId: sessionId,
            initiatorUid: myUid,
            initiatorName: myName,
            status: 'active',
            activeMemberUids: [myUid],
            callType: 'video',
            hostUid: myUid,
            invitedUids: [myUid, ...eligibleOthers],
            participantStates: states,
            cameraOnByUid: {myUid: cameraActuallyOn},
            micMutedByUid: {myUid: false},
          );
          initialActiveUids = [myUid];
          tx.update(groupRef, {
            'activeCall': newCall.toMap(),
            'updatedAt': FieldValue.serverTimestamp(),
          });
        }
      });
    } catch (e) {
      // Clean up opened media stream & renderer on failure (e.g. 5/5 full)
      try {
        localRenderer.srcObject = null;
        await localRenderer.dispose();
        for (final t in localStream.getTracks()) {
          await t.stop();
        }
        await localStream.dispose();
      } catch (_) {}
      await _configureAndroidAudio(enabled: false);
      rethrow;
    }

    if (incomingAlertCallId != null && incomingAlertCallId.isNotEmpty) {
      await updateCallStatus(incomingAlertCallId, 'active');
    } else if (!shouldRingInvitees) {
      await _markMyPendingGroupCallAlertActive(group.id, myUid);
    }

    if (shouldRingInvitees) {
      for (final memberUid in inviteesToRing) {
        final memberName = group.memberNames[memberUid] ?? 'Group Member';
        try {
          await _db.collection('calls').add({
            'callerUid': myUid,
            'calleeUid': memberUid,
            'callerName': myName,
            'callerAvatar': myAvatar,
            'calleeName': memberName,
            'groupId': group.id,
            'groupName': group.name,
            'callType': 'video',
            'callerCameraOn': cameraActuallyOn,
            'calleeCameraOn': true,
            'status': 'ringing',
            'createdAt': FieldValue.serverTimestamp(),
            'updatedAt': FieldValue.serverTimestamp(),
          });
        } catch (_) {}
      }
    }

    final handle = ActiveGroupVideoCall(
      groupId: group.id,
      callSessionId: sessionId,
      myUid: myUid,
      groupRef: groupRef,
      rtcConfig: rtcConfig,
      localStream: localStream,
      localRenderer: localRenderer,
      initialCameraOn: cameraActuallyOn,
      initialFrontCamera: frontCamera,
      videoQuality: videoQuality,
      onLeaveRemote: () => _leaveGroupCallRemote(group.id, myUid),
      onEndForEveryoneRemote: () => endGroupCallForEveryone(group.id),
      onRestoreAudio: () => _configureAndroidAudio(enabled: false),
      onRequestCameraPermission: requestCameraPermission,
      onUpdateParticipantMedia: ({cameraOn, micMuted}) =>
          updateGroupParticipantMedia(
        groupId: group.id,
        cameraOn: cameraOn,
        micMuted: micMuted,
      ),
      onSetSpeaker: (speaker) async {
        try {
          await Helper.setSpeakerphoneOn(speaker);
        } catch (_) {}
        try {
          await _audioChannel
              .invokeMethod('setSpeakerphone', {'speaker': speaker});
        } catch (_) {}
      },
    );
    await handle.syncParticipants(initialActiveUids);
    return handle;
  }

  /// Authorized host ends the group call for all participants immediately.
  Future<void> endGroupCallForEveryone(String groupId) async {
    final myUid = currentUid;
    final groupRef = _db.collection('groups').doc(groupId);
    try {
      await _db.runTransaction((tx) async {
        final snap = await tx.get(groupRef);
        if (!snap.exists || snap.data() == null) return;
        final g = FriendGroup.fromFirestore(snap);
        final currentCall = g.activeCall;
        if (currentCall == null) return;
        final states = Map<String, String>.from(currentCall.participantStates);
        for (final u in currentCall.activeMemberUids) {
          states[u] = 'left';
        }
        tx.update(groupRef, {
          'activeCall': currentCall
              .copyWith(
                status: 'ended',
                activeMemberUids: const <String>[],
                participantStates: states,
              )
              .toMap(),
          'updatedAt': FieldValue.serverTimestamp(),
        });
      });
    } catch (_) {}

    await _cancelPendingGroupRingingAlerts(groupId, myUid);
  }

  Future<void> _markMyPendingGroupCallAlertActive(
    String groupId,
    String uid,
  ) async {
    try {
      final incoming = await _db
          .collection('calls')
          .where('calleeUid', isEqualTo: uid)
          .get();
      for (final doc in incoming.docs) {
        final d = doc.data();
        if (d['groupId'] == groupId && d['status'] == 'ringing') {
          await doc.reference.update({
            'status': 'active',
            'updatedAt': FieldValue.serverTimestamp(),
          });
        }
      }
    } catch (_) {}
  }

  /// Finalizes group call history documents in `calls` so every completed Group
  /// Voice Call and Group Video Call appears in Recent Calls with accurate status
  /// and duration (never left stuck on "Ongoing").
  Future<void> finishGroupCallHistory({
    required String groupId,
    required int durationSeconds,
  }) async {
    final uid = _auth.currentUser?.uid;
    if (uid == null || groupId.isEmpty) return;
    final safeDuration = durationSeconds.clamp(0, 86400);
    try {
      final outDocs = await _db
          .collection('calls')
          .where('callerUid', isEqualTo: uid)
          .get();
      final inDocs = await _db
          .collection('calls')
          .where('calleeUid', isEqualTo: uid)
          .get();
      for (final doc in [...outDocs.docs, ...inDocs.docs]) {
        final d = doc.data();
        if (d['groupId'] != groupId) continue;
        final st = d['status'] as String? ?? '';
        if (st == 'active' || st == 'connecting' || st == 'reconnecting') {
          await doc.reference.update({
            'status': 'ended',
            if (safeDuration > 0) 'durationSeconds': safeDuration,
            'updatedAt': FieldValue.serverTimestamp(),
          });
        } else if (st == 'ringing' && d['callerUid'] == uid) {
          await doc.reference.update({
            'status': safeDuration > 0 ? 'ended' : 'missed',
            if (safeDuration > 0) 'durationSeconds': safeDuration,
            'updatedAt': FieldValue.serverTimestamp(),
          });
        }
      }
    } catch (_) {}
  }

  Future<void> _cancelPendingGroupRingingAlerts(
    String groupId,
    String uid,
  ) async {
    try {
      final ringingDocs = await _db
          .collection('calls')
          .where('callerUid', isEqualTo: uid)
          .get();
      for (final doc in ringingDocs.docs) {
        final d = doc.data();
        if (d['groupId'] == groupId && d['status'] == 'ringing') {
          await doc.reference.update({
            'status': 'missed',
            'updatedAt': FieldValue.serverTimestamp(),
          });
        }
      }
    } catch (_) {}
  }

  Future<void> updateCallStatus(String callId, String status) async {
    try {
      await _db.collection('calls').doc(callId).update({
        'status': status,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    } catch (_) {}
  }

  /// Starts or joins a multi-person Group Voice Call (up to 5 members in a single call).
  /// - If no call is currently ongoing in the group (`ringMembersIfStarting == true`),
  ///   rings all other group members simultaneously so their phones ring and show an Answer banner.
  /// - If a group call is already ongoing, or if a member previously left and taps "Rejoin Group Call",
  ///   adds the current member back into `activeCall.activeMemberUids`.
  Future<ActiveGroupVoiceCall> startOrJoinGroupVoiceCall({
    required FriendGroup group,
    required String myName,
    required String myAvatar,
    String? incomingAlertCallId,
    bool defaultSpeaker = false,
  }) async {
    final myUid = currentUid;
    await _requestNativeMicPermission();
    await _configureAndroidAudio(enabled: true, speaker: defaultSpeaker);

    final groupRef = _db.collection('groups').doc(group.id);
    bool shouldRingMembers = false;

    await _db.runTransaction((tx) async {
      final snap = await tx.get(groupRef);
      if (!snap.exists || snap.data() == null) {
        throw Exception('This group no longer exists.');
      }
      final g = FriendGroup.fromFirestore(snap);
      final currentCall = g.activeCall;
      if (currentCall != null && currentCall.isOngoing) {
        // Ongoing call -> add or re-add this member!
        final nextMembers = <String>[
          ...currentCall.activeMemberUids,
          if (!currentCall.activeMemberUids.contains(myUid)) myUid,
        ];
        final updatedCall = GroupActiveCall(
          callSessionId: currentCall.callSessionId,
          initiatorUid: currentCall.initiatorUid,
          initiatorName: currentCall.initiatorName,
          status: 'active',
          activeMemberUids: nextMembers.take(5).toList(growable: false),
        );
        tx.update(groupRef, {
          'activeCall': updatedCall.toMap(),
          'updatedAt': FieldValue.serverTimestamp(),
        });
      } else {
        // Brand new group call -> ring all other members in the group!
        shouldRingMembers = true;
        final sessionId =
            'gcall_${DateTime.now().millisecondsSinceEpoch}';
        final newCall = GroupActiveCall(
          callSessionId: sessionId,
          initiatorUid: myUid,
          initiatorName: myName,
          status: 'active',
          activeMemberUids: [myUid],
        );
        tx.update(groupRef, {
          'activeCall': newCall.toMap(),
          'updatedAt': FieldValue.serverTimestamp(),
        });
      }
    });

    // If answering from an incoming ringing alert doc, mark that ringing alert doc as active.
    if (incomingAlertCallId != null && incomingAlertCallId.isNotEmpty) {
      await updateCallStatus(incomingAlertCallId, 'active');
    } else if (!shouldRingMembers) {
      await _markMyPendingGroupCallAlertActive(group.id, myUid);
    }

    // Ring all other members in the group so their phones ring and show the incoming Group Call banner!
    if (shouldRingMembers) {
      for (final memberUid in group.memberUids) {
        if (memberUid == myUid) continue;
        final memberName = group.memberNames[memberUid] ?? 'Group Member';
        try {
          await _db.collection('calls').add({
            'callerUid': myUid,
            'calleeUid': memberUid,
            'callerName': myName,
            'callerAvatar': myAvatar,
            'calleeName': memberName,
            'groupId': group.id,
            'groupName': group.name,
            'callType': 'voice',
            'status': 'ringing',
            'createdAt': FieldValue.serverTimestamp(),
            'updatedAt': FieldValue.serverTimestamp(),
          });
        } catch (_) {}
      }
    }

    final handle = ActiveGroupVoiceCall._(
      groupId: group.id,
      myUid: myUid,
      groupRef: groupRef,
      initialSpeakerOn: defaultSpeaker,
      onLeaveRemote: () => _leaveGroupCallRemote(group.id, myUid),
      onRestoreAudio: () => _configureAndroidAudio(enabled: false),
      onSetSpeaker: (speaker) async {
        try {
          await Helper.setSpeakerphoneOn(speaker);
        } catch (_) {}
        try {
          await _audioChannel
              .invokeMethod('setSpeakerphone', {'speaker': speaker});
        } catch (_) {}
      },
    );
    await handle._start();
    return handle;
  }

  Future<void> _leaveGroupCallRemote(String groupId, String uid) async {
    final groupRef = _db.collection('groups').doc(groupId);
    bool callEndedCompletely = false;
    try {
      await _db.runTransaction((tx) async {
        final snap = await tx.get(groupRef);
        if (!snap.exists || snap.data() == null) return;
        final g = FriendGroup.fromFirestore(snap);
        final currentCall = g.activeCall;
        if (currentCall == null) return;
        final remaining = currentCall.activeMemberUids
            .where((m) => m != uid)
            .toList(growable: false);
        final states = Map<String, String>.from(currentCall.participantStates);
        states[uid] = 'left';
        final cams = Map<String, bool>.from(currentCall.cameraOnByUid)
          ..[uid] = false;
        if (remaining.isEmpty) {
          callEndedCompletely = true;
          tx.update(groupRef, {
            'activeCall': currentCall
                .copyWith(
                  status: 'ended',
                  activeMemberUids: const <String>[],
                  participantStates: states,
                  cameraOnByUid: cams,
                )
                .toMap(),
            'updatedAt': FieldValue.serverTimestamp(),
          });
        } else {
          // Host transfer: if the departing user was the host, transfer host to next member!
          final nextHost = currentCall.effectiveHostUid == uid
              ? remaining.first
              : currentCall.effectiveHostUid;
          tx.update(groupRef, {
            'activeCall': currentCall
                .copyWith(
                  status: 'active',
                  hostUid: nextHost,
                  activeMemberUids: remaining,
                  participantStates: states,
                  cameraOnByUid: cams,
                )
                .toMap(),
            'updatedAt': FieldValue.serverTimestamp(),
          });
        }
      });
    } catch (_) {}

    // If the last member left the group call, cancel any pending ringing alerts for this group.
    if (callEndedCompletely) {
      await _cancelPendingGroupRingingAlerts(groupId, uid);
    }
  }
}

/// Active hands-free real-time voice/video call handle (P2P WebRTC + automatic
/// native Full-Duplex Hands-Free audio fallback when carrier CGNAT blocks P2P).
class ActiveVoiceCall {
  ActiveVoiceCall._({
    required this.callId,
    required this.myUid,
    required this.isCaller,
    required this.isVideoCall,
    required this.callRef,
    required this.localStream,
    required this.localRenderer,
    required this.remoteRenderer,
    required bool initialCameraOn,
    required bool initialFrontCamera,
    required bool initialSpeakerOn,
    required String videoQuality,
    required String initialStatus,
    required this.onEndRemote,
    required this.onRestoreAudio,
    required this.onRequestCameraPermission,
    required this.onUpdateMediaState,
    required this.onSetSpeaker,
  })  : _videoQuality = videoQuality,
        _speakerOn = initialSpeakerOn,
        audioState = ValueNotifier<String>(initialStatus),
        transportMode = ValueNotifier<VoiceTransportMode>(
          VoiceTransportMode.connecting,
        ),
        mySpeaking = ValueNotifier<bool>(false),
        peerSpeaking = ValueNotifier<bool>(false),
        localCameraOn = ValueNotifier<bool>(initialCameraOn),
        remoteHasVideo = ValueNotifier<bool>(false),
        remoteVideoDecoding = ValueNotifier<bool>(false),
        remoteStreamRevision = ValueNotifier<int>(0),
        mediaState = ValueNotifier<CallMediaConnectionState>(
          isCaller
              ? CallMediaConnectionState.ringing
              : CallMediaConnectionState.connecting,
        ),
        isFrontCamera = ValueNotifier<bool>(initialFrontCamera),
        videoFallbackAudioOnly = ValueNotifier<bool>(false);

  static const MethodChannel _audioChannel = MethodChannel('melow/audio_call');

  final String callId;
  final String myUid;
  final bool isCaller;
  bool isVideoCall;
  final DocumentReference<Map<String, dynamic>> callRef;
  MediaStream? localStream;
  MediaStream? _remoteStream;
  final RTCVideoRenderer localRenderer;
  final RTCVideoRenderer remoteRenderer;
  final ValueNotifier<String> audioState;
  final ValueNotifier<VoiceTransportMode> transportMode;
  final ValueNotifier<bool> mySpeaking;
  final ValueNotifier<bool> peerSpeaking;
  final ValueNotifier<bool> localCameraOn;
  final ValueNotifier<bool> remoteHasVideo;
  final ValueNotifier<bool> remoteVideoDecoding;
  final ValueNotifier<int> remoteStreamRevision;
  final ValueNotifier<CallMediaConnectionState> mediaState;
  final ValueNotifier<bool> isFrontCamera;
  final ValueNotifier<bool> videoFallbackAudioOnly;
  final Future<void> Function() onEndRemote;
  final Future<void> Function() onRestoreAudio;
  final Future<bool> Function() onRequestCameraPermission;
  final Future<void> Function({
    bool? cameraOn,
    bool? micMuted,
    String? callType,
    String? quality,
  }) onUpdateMediaState;
  final Future<void> Function(bool speaker) onSetSpeaker;

  RTCPeerConnection? _pc;
  RTCRtpSender? _videoSender;
  String _videoQuality;
  String? _lastAppliedRenegOfferSdp;
  String? _lastAppliedRenegAnswerSdp;
  String? _myPublishedRenegOfferSdp;
  final List<StreamSubscription<dynamic>> _subs = [];
  Timer? _iceFallbackTimer;
  Timer? _iceDisconnectGraceTimer;
  Timer? _statsTimer;
  Timer? _peerSpeakingTimer;
  int _lastInboundVideoBytes = 0;
  final Set<String> _playedChunkIds = <String>{};

  bool _muted = false;
  bool _speakerOn;
  bool _disposed = false;
  bool _everConnected = false;
  bool _switchingToRelay = false;

  bool get muted => _muted;
  bool get speakerOn => _speakerOn;
  bool get everConnected => _everConnected;
  String get videoQuality => _videoQuality;

  void _addSub(StreamSubscription<dynamic> sub) => _subs.add(sub);

  /// Re-confirms renderer srcObject bindings (e.g., when restoring from minimize/PiP).
  void rebindRenderers() {
    if (_disposed) return;
    if (localCameraOn.value && localStream != null) {
      localRenderer.srcObject = localStream;
    }
    if (_remoteStream != null) {
      remoteRenderer.srcObject = _remoteStream;
      remoteStreamRevision.value++;
    }
  }

  /// Toggles the local camera ON or OFF cleanly without dropping audio or crashing Android renderers.
  Future<bool> setCameraEnabled(bool enabled) async {
    if (_disposed) return false;
    if (!enabled) {
      // Unmount local RTCVideoView first so Android SurfaceTexture detaches safely.
      localCameraOn.value = false;
      await Future<void>.delayed(const Duration(milliseconds: 90));
      if (_disposed) return false;
      try {
        localRenderer.srcObject = null;
      } catch (_) {}
      try {
        await _videoSender?.replaceTrack(null);
      } catch (_) {}
      final stream = localStream;
      if (stream != null) {
        for (final t in List<MediaStreamTrack>.from(stream.getVideoTracks())) {
          t.enabled = false;
          try {
            await t.stop();
            await stream.removeTrack(t);
          } catch (_) {}
        }
      }
      await onUpdateMediaState(cameraOn: false);
      return false;
    }

    // If WebRTC has fallen back to audio-only relay, never open a disconnected local-only camera.
    if (_pc == null ||
        transportMode.value == VoiceTransportMode.fullDuplexRelay ||
        videoFallbackAudioOnly.value) {
      localCameraOn.value = false;
      videoFallbackAudioOnly.value = true;
      await onUpdateMediaState(cameraOn: false);
      return false;
    }

    // Turning camera ON
    final granted = await onRequestCameraPermission();
    if (!granted || _disposed) {
      localCameraOn.value = false;
      videoFallbackAudioOnly.value = true;
      await onUpdateMediaState(cameraOn: false);
      return false;
    }

    try {
      final videoOnly = await navigator.mediaDevices.getUserMedia({
        'audio': false,
        'video': VoiceCallRepository._videoConstraintsFor(
          _videoQuality,
          isFrontCamera.value,
        ),
      });
      final newTrack = videoOnly.getVideoTracks().firstOrNull;
      if (newTrack == null || _disposed) {
        await videoOnly.dispose();
        return false;
      }

      final stream = localStream;
      if (stream != null) {
        for (final old in List<MediaStreamTrack>.from(stream.getVideoTracks())) {
          try {
            await old.stop();
            await stream.removeTrack(old);
          } catch (_) {}
        }
        await stream.addTrack(newTrack);
        localRenderer.srcObject = stream;
      } else {
        localStream = videoOnly;
        localRenderer.srcObject = videoOnly;
      }

      if (_videoSender != null && _pc != null) {
        await _videoSender!.replaceTrack(newTrack);
        await applyVideoQuality(_videoQuality);
      } else if (_pc != null) {
        _videoSender = await _pc!.addTrack(newTrack, localStream!);
        await _publishRenegotiationOffer();
      }

      localCameraOn.value = true;
      videoFallbackAudioOnly.value = false;
      await onUpdateMediaState(cameraOn: true);
      return true;
    } catch (_) {
      localCameraOn.value = false;
      videoFallbackAudioOnly.value = true;
      await onUpdateMediaState(cameraOn: false);
      return false;
    }
  }

  /// Switches between front and rear camera live during a video call.
  Future<void> switchCamera() async {
    if (_disposed || !localCameraOn.value) return;
    final videoTracks = localStream?.getVideoTracks() ?? const [];
    if (videoTracks.isEmpty) return;
    try {
      await Helper.switchCamera(videoTracks.first);
      isFrontCamera.value = !isFrontCamera.value;
    } catch (_) {
      // Fallback: reopen camera with toggled facingMode
      isFrontCamera.value = !isFrontCamera.value;
      await setCameraEnabled(false);
      await setCameraEnabled(true);
    }
  }

  /// Applies adaptive video quality bitrate limits (`data_saver`, `auto`, `high`).
  Future<void> applyVideoQuality(String quality) async {
    _videoQuality = quality;
    final sender = _videoSender;
    if (sender == null || _disposed) return;
    final int maxBitrate;
    switch (quality) {
      case 'data_saver':
      case 'low':
        maxBitrate = 250000;
        break;
      case 'high':
        maxBitrate = 1500000;
        break;
      default:
        maxBitrate = 650000;
        break;
    }
    try {
      final params = sender.parameters;
      if (params.encodings != null && params.encodings!.isNotEmpty) {
        for (final enc in params.encodings!) {
          enc.maxBitrate = maxBitrate;
        }
        await sender.setParameters(params);
      }
    } catch (_) {}
  }

  /// Upgrades an active voice call to video in-place (reuses the same callId & peer connection).
  Future<bool> upgradeToVideo({
    required bool enableMyCamera,
    required bool frontCamera,
    required String quality,
  }) async {
    if (_disposed) return false;
    isVideoCall = true;
    isFrontCamera.value = frontCamera;
    _videoQuality = quality;

    if (_pc == null ||
        transportMode.value == VoiceTransportMode.fullDuplexRelay) {
      videoFallbackAudioOnly.value = true;
      localCameraOn.value = false;
      await onUpdateMediaState(callType: 'video', cameraOn: false);
      return false;
    }

    if (enableMyCamera) {
      final ok = await setCameraEnabled(true);
      await onUpdateMediaState(callType: 'video', cameraOn: ok);
      return ok;
    } else {
      await onUpdateMediaState(callType: 'video', cameraOn: false);
      return true;
    }
  }

  /// Switches back from video to voice-only cleanly while keeping audio live.
  Future<void> downgradeToVoiceOnly() async {
    if (_disposed) return;
    await setCameraEnabled(false);
    isVideoCall = false;
    await onUpdateMediaState(callType: 'voice', cameraOn: false);
  }

  Future<void> _publishRenegotiationOffer() async {
    final pc = _pc;
    if (pc == null || _disposed) return;
    try {
      final offer = await pc.createOffer({
        'offerToReceiveAudio': true,
        'offerToReceiveVideo': true,
      });
      await pc.setLocalDescription(offer);
      _myPublishedRenegOfferSdp = offer.sdp;
      await callRef.update({
        'renegotiationOffer': {'sdp': offer.sdp, 'type': offer.type},
        'updatedAt': FieldValue.serverTimestamp(),
      });
    } catch (_) {}
  }

  Future<void> _handleRenegotiationSnapshot(Map<String, dynamic> data) async {
    final pc = _pc;
    if (pc == null || _disposed) return;

    final renegOffer = data['renegotiationOffer'];
    if (renegOffer is Map) {
      final sdp = renegOffer['sdp'] as String?;
      final type = renegOffer['type'] as String?;
      if (sdp != null &&
          sdp.isNotEmpty &&
          sdp != _myPublishedRenegOfferSdp &&
          sdp != _lastAppliedRenegOfferSdp) {
        _lastAppliedRenegOfferSdp = sdp;
        try {
          await pc.setRemoteDescription(RTCSessionDescription(sdp, type));
          final ans = await pc.createAnswer({
            'offerToReceiveAudio': true,
            'offerToReceiveVideo': true,
          });
          await pc.setLocalDescription(ans);
          await callRef.update({
            'renegotiationAnswer': {'sdp': ans.sdp, 'type': ans.type},
            'updatedAt': FieldValue.serverTimestamp(),
          });
        } catch (_) {}
      }
    }

    final renegAns = data['renegotiationAnswer'];
    if (renegAns is Map && _myPublishedRenegOfferSdp != null) {
      final sdp = renegAns['sdp'] as String?;
      final type = renegAns['type'] as String?;
      if (sdp != null &&
          sdp.isNotEmpty &&
          sdp != _lastAppliedRenegAnswerSdp) {
        _lastAppliedRenegAnswerSdp = sdp;
        try {
          await pc.setRemoteDescription(RTCSessionDescription(sdp, type));
        } catch (_) {}
      }
    }
  }

  void _attachPeerConnection(RTCPeerConnection pc) {
    _pc = pc;

    remoteRenderer.onFirstFrameRendered = () {
      if (_disposed) return;
      remoteHasVideo.value = true;
      remoteVideoDecoding.value = true;
      if (isVideoCall) {
        mediaState.value = CallMediaConnectionState.videoConnected;
        audioState.value = CallMediaConnectionState.videoConnected.label;
      }
      remoteStreamRevision.value++;
    };

    pc.onTrack = (RTCTrackEvent event) async {
      if (_disposed) return;
      // CRITICAL FIX: in Unified Plan WebRTC, `event.streams` can be EMPTY when
      // a track is added/replaced via transceiver! Always ensure a real MediaStream
      // holds the remote track and is assigned to `remoteRenderer.srcObject`.
      MediaStream targetStream;
      if (event.streams.isNotEmpty) {
        targetStream = event.streams.first;
      } else {
        _remoteStream ??= await createLocalMediaStream('remote_$callId');
        targetStream = _remoteStream!;
        final existing = targetStream
            .getTracks()
            .any((t) => t.id == event.track.id);
        if (!existing) {
          await targetStream.addTrack(event.track);
        }
      }
      _remoteStream = targetStream;

      if (event.track.kind == 'audio') {
        event.track.enabled = true;
        remoteRenderer.srcObject ??= targetStream;
        try {
          await Helper.setVolume(1.0, event.track);
        } catch (_) {}
      } else if (event.track.kind == 'video') {
        event.track.enabled = true;
        // Always re-bind remoteRenderer when a video track arrives so Android
        // SurfaceTextureRenderer attaches to the video sink immediately!
        remoteRenderer.srcObject = targetStream;
        remoteHasVideo.value = true;
        if (mediaState.value != CallMediaConnectionState.videoConnected) {
          mediaState.value = CallMediaConnectionState.establishingVideo;
          audioState.value = CallMediaConnectionState.establishingVideo.label;
        }
        remoteStreamRevision.value++;
      }
    };

    pc.onAddStream = (MediaStream stream) async {
      if (_disposed) return;
      _remoteStream = stream;
      remoteRenderer.srcObject = stream;
      for (final track in stream.getAudioTracks()) {
        track.enabled = true;
        try {
          await Helper.setVolume(1.0, track);
        } catch (_) {}
      }
      if (stream.getVideoTracks().isNotEmpty && !_disposed) {
        for (final vt in stream.getVideoTracks()) {
          vt.enabled = true;
        }
        remoteHasVideo.value = true;
        remoteStreamRevision.value++;
      }
    };

    pc.onConnectionState = (RTCPeerConnectionState state) {
      if (_disposed ||
          transportMode.value == VoiceTransportMode.fullDuplexRelay) {
        return;
      }
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        _iceDisconnectGraceTimer?.cancel();
        _markWebRtcConnected();
      } else if (state ==
          RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
        _beginIceDisconnectGrace();
      } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        switchToFullDuplexRelay();
      }
    };

    pc.onIceConnectionState = (RTCIceConnectionState state) {
      if (_disposed ||
          transportMode.value == VoiceTransportMode.fullDuplexRelay) {
        return;
      }
      switch (state) {
        case RTCIceConnectionState.RTCIceConnectionStateConnected:
        case RTCIceConnectionState.RTCIceConnectionStateCompleted:
          _iceDisconnectGraceTimer?.cancel();
          _markWebRtcConnected();
          break;
        case RTCIceConnectionState.RTCIceConnectionStateChecking:
          mediaState.value = isVideoCall
              ? CallMediaConnectionState.establishingVideo
              : CallMediaConnectionState.connecting;
          audioState.value = mediaState.value.label;
          break;
        case RTCIceConnectionState.RTCIceConnectionStateDisconnected:
          // Transient state on mobile networks — allow 6s recovery before fallback!
          _beginIceDisconnectGrace();
          break;
        case RTCIceConnectionState.RTCIceConnectionStateFailed:
          switchToFullDuplexRelay();
          break;
        default:
          break;
      }
    };
  }

  void _beginIceDisconnectGrace() {
    if (_disposed || _switchingToRelay) return;
    mediaState.value = CallMediaConnectionState.reconnecting;
    audioState.value = CallMediaConnectionState.reconnecting.label;
    _iceDisconnectGraceTimer?.cancel();
    _iceDisconnectGraceTimer = Timer(const Duration(seconds: 6), () async {
      if (_disposed || _switchingToRelay) return;
      final pc = _pc;
      if (pc == null) return;
      final st = pc.iceConnectionState;
      if (st == RTCIceConnectionState.RTCIceConnectionStateConnected ||
          st == RTCIceConnectionState.RTCIceConnectionStateCompleted) {
        _markWebRtcConnected();
        return;
      }
      // Attempt ICE restart once if caller, otherwise fall back to audio-only relay
      if (isCaller) {
        try {
          final offer = await pc.createOffer({
            'iceRestart': true,
            'offerToReceiveAudio': true,
            'offerToReceiveVideo': isVideoCall,
          });
          await pc.setLocalDescription(offer);
          _myPublishedRenegOfferSdp = offer.sdp;
          await callRef.update({
            'renegotiationOffer': {'sdp': offer.sdp, 'type': offer.type},
            'updatedAt': FieldValue.serverTimestamp(),
          });
          // Give ICE restart 5 seconds before audio-only fallback
          _iceDisconnectGraceTimer = Timer(const Duration(seconds: 5), () {
            if (_disposed || _switchingToRelay) return;
            final afterSt = _pc?.iceConnectionState;
            if (afterSt != RTCIceConnectionState.RTCIceConnectionStateConnected &&
                afterSt !=
                    RTCIceConnectionState.RTCIceConnectionStateCompleted) {
              switchToFullDuplexRelay();
            }
          });
          return;
        } catch (_) {}
      }
      await switchToFullDuplexRelay();
    });
  }

  void _markWebRtcConnected() {
    if (_disposed || _switchingToRelay) return;
    _iceFallbackTimer?.cancel();
    _iceDisconnectGraceTimer?.cancel();
    _everConnected = true;
    transportMode.value = VoiceTransportMode.webrtcLive;
    if (isVideoCall) {
      mediaState.value = remoteVideoDecoding.value
          ? CallMediaConnectionState.videoConnected
          : CallMediaConnectionState.establishingVideo;
    } else {
      mediaState.value = CallMediaConnectionState.audioConnected;
    }
    audioState.value = mediaState.value.label;
    _startWebRtcStatsMonitor();
  }

  /// Polls actual WebRTC `inbound-rtp` stats every 2 seconds to verify whether
  /// remote video frames and audio bytes are genuinely being received & decoded!
  void _startWebRtcStatsMonitor() {
    _statsTimer?.cancel();
    _statsTimer = Timer.periodic(const Duration(seconds: 2), (_) async {
      final pc = _pc;
      if (_disposed || pc == null) return;
      try {
        final reports = await pc.getStats();
        int inboundVideoBytes = 0;
        int inboundFramesDecoded = 0;
        int inboundAudioBytes = 0;
        for (final r in reports) {
          if (r.type == 'inbound-rtp') {
            final v = r.values;
            final kind = (v['kind'] ?? v['mediaType'] ?? '').toString();
            final bytes = int.tryParse('${v['bytesReceived'] ?? 0}') ?? 0;
            if (kind == 'video') {
              inboundVideoBytes += bytes;
              inboundFramesDecoded +=
                  int.tryParse('${v['framesDecoded'] ?? 0}') ?? 0;
            } else if (kind == 'audio') {
              inboundAudioBytes += bytes;
            }
          }
        }
        if (_disposed) return;
        if (isVideoCall) {
          final receivingVideo = inboundFramesDecoded > 0 ||
              inboundVideoBytes > _lastInboundVideoBytes;
          _lastInboundVideoBytes = inboundVideoBytes;
          if (receivingVideo) {
            if (!remoteVideoDecoding.value) {
              remoteVideoDecoding.value = true;
              remoteHasVideo.value = true;
              remoteStreamRevision.value++;
            }
            if (mediaState.value != CallMediaConnectionState.videoConnected) {
              mediaState.value = CallMediaConnectionState.videoConnected;
              audioState.value = CallMediaConnectionState.videoConnected.label;
            }
          } else if (inboundAudioBytes > 0 &&
              mediaState.value == CallMediaConnectionState.establishingVideo) {
            mediaState.value = CallMediaConnectionState.audioConnected;
            audioState.value = 'Audio connected • Connecting video…';
          }
        } else if (inboundAudioBytes > 0 &&
            mediaState.value != CallMediaConnectionState.audioConnected) {
          mediaState.value = CallMediaConnectionState.audioConnected;
          audioState.value = CallMediaConnectionState.audioConnected.label;
        }
      } catch (_) {}
    });
  }

  /// Watchdog after peer answers: 5s for voice, 18s for video (giving 4G/5G mobile
  /// networks enough time for STUN/TURN relay allocation + DTLS before audio-only fallback).
  void _onPeerAnswered() {
    if (_disposed) return;
    if (transportMode.value == VoiceTransportMode.connecting) {
      mediaState.value = isVideoCall
          ? CallMediaConnectionState.establishingVideo
          : CallMediaConnectionState.connecting;
      audioState.value = mediaState.value.label;
    }
    _iceFallbackTimer?.cancel();
    _iceFallbackTimer = Timer(Duration(seconds: isVideoCall ? 18 : 5), () {
      if (!_disposed && transportMode.value == VoiceTransportMode.connecting) {
        switchToFullDuplexRelay();
      }
    });
  }

  /// Seamlessly switches to hands-free Full-Duplex real-time audio streaming
  /// (works on every mobile carrier with zero buttons to press; falls back to audio-only for video).
  Future<void> switchToFullDuplexRelay() async {
    if (_disposed ||
        _switchingToRelay ||
        transportMode.value == VoiceTransportMode.fullDuplexRelay) {
      return;
    }
    _switchingToRelay = true;
    _iceFallbackTimer?.cancel();
    _iceDisconnectGraceTimer?.cancel();
    _statsTimer?.cancel();
    _everConnected = true;

    if (isVideoCall) {
      videoFallbackAudioOnly.value = true;
      localCameraOn.value = false;
      remoteHasVideo.value = false;
      remoteVideoDecoding.value = false;
      mediaState.value = CallMediaConnectionState.videoUnavailable;
    } else {
      mediaState.value = CallMediaConnectionState.audioConnected;
    }

    // Allow Flutter to unmount RTCVideoView surfaces BEFORE detaching srcObjects /
    // stopping WebRTC camera & audio tracks (prevents Android libwebrtc JNI crashes!).
    await Future<void>.delayed(const Duration(milliseconds: 150));
    if (_disposed) return;

    // Release WebRTC mic & camera stream so Android AudioRecord + Hardware AEC gets clean mic access.
    try {
      localRenderer.srcObject = null;
      remoteRenderer.srcObject = null;
      _remoteStream = null;
      final stream = localStream;
      localStream = null;
      if (stream != null) {
        for (final t in stream.getTracks()) {
          await t.stop();
        }
        await stream.dispose();
      }
      _videoSender = null;
      await _pc?.close();
      _pc = null;
    } catch (_) {}

    // Give WebRTC's native C++ audio thread a brief window to release the Android mic.
    await Future<void>.delayed(const Duration(milliseconds: 150));
    if (_disposed) return;

    // Register native callback handler for continuous hands-free speech frames.
    _audioChannel.setMethodCallHandler(_handleNativeAudioCallback);

    try {
      await _audioChannel.invokeMethod('startFullDuplexRelay', {
        'speaker': _speakerOn,
        'muted': _muted,
      });
    } catch (_) {}

    if (_disposed) return;
    transportMode.value = VoiceTransportMode.fullDuplexRelay;
    audioState.value = isVideoCall
        ? CallMediaConnectionState.videoUnavailable.label
        : CallMediaConnectionState.audioConnected.label;
  }

  Future<dynamic> _handleNativeAudioCallback(MethodCall call) async {
    if (_disposed) return;
    if (call.method == 'onFullDuplexFrame') {
      final args = call.arguments;
      if (args is Map) {
        final b64 = args['audioBase64'] as String?;
        final durMs = (args['durationMs'] as num?)?.toInt() ?? 320;
        if (b64 != null && b64.isNotEmpty && b64.length <= 340000) {
          // Fire-and-forget upload so capture thread stays completely real-time.
          callRef.collection('audioChunks').add({
            'senderUid': myUid,
            'audioBase64': b64,
            'durationMs': durMs.clamp(20, 60000),
            'createdAt': FieldValue.serverTimestamp(),
          }).catchError((_) => callRef);
        }
      }
    } else if (call.method == 'onLocalSpeaking') {
      final speaking = call.arguments == true;
      if (!_disposed && mySpeaking.value != speaking) {
        mySpeaking.value = speaking;
      }
    }
  }

  /// Streams incoming speech frames from the peer & plays them immediately via AudioTrack.
  void _startRelayChunkListener() {
    _addSub(
      callRef
          .collection('audioChunks')
          .orderBy('createdAt', descending: false)
          .snapshots()
          .listen((snap) async {
        final now = DateTime.now();
        for (final doc in snap.docs) {
          if (!_playedChunkIds.add(doc.id)) continue;
          final d = doc.data();
          if (d['senderUid'] == myUid) continue;
          final b64 = d['audioBase64'] as String?;
          if (b64 == null || b64.isEmpty) continue;

          // Ignore very stale frames (> 6s old) so reconnecting never replays old audio.
          final ts = d['createdAt'];
          if (ts is Timestamp && now.difference(ts.toDate()).inSeconds > 6) {
            continue;
          }

          // Auto-switch receiver to hands-free Full-Duplex if peer switched first!
          if (transportMode.value != VoiceTransportMode.fullDuplexRelay) {
            await switchToFullDuplexRelay();
          }
          if (_disposed) return;

          peerSpeaking.value = true;
          _peerSpeakingTimer?.cancel();
          final durMs = ((d['durationMs'] as num?)?.toInt() ?? 320).clamp(200, 5000);
          _peerSpeakingTimer = Timer(Duration(milliseconds: durMs + 350), () {
            if (!_disposed) peerSpeaking.value = false;
          });

          try {
            await _audioChannel.invokeMethod('playFullDuplexFrame', {
              'audioBase64': b64,
            });
          } catch (_) {}
        }
      }),
    );
  }

  void setMuted(bool value) {
    _muted = value;
    if (value && !_disposed) {
      mySpeaking.value = false;
    }
    final stream = localStream;
    if (stream != null) {
      for (final track in stream.getAudioTracks()) {
        track.enabled = !value;
      }
    }
    if (transportMode.value == VoiceTransportMode.fullDuplexRelay) {
      _audioChannel
          .invokeMethod('setFullDuplexMuted', {'muted': value})
          .catchError((_) {});
    }
    onUpdateMediaState(micMuted: value);
  }

  Future<void> setSpeakerphone(bool value) async {
    _speakerOn = value;
    await onSetSpeaker(value);
  }

  Future<void> hangUp({bool notifyRemote = true}) async {
    if (_disposed) return;
    _disposed = true;
    _iceFallbackTimer?.cancel();
    _iceDisconnectGraceTimer?.cancel();
    _statsTimer?.cancel();
    _peerSpeakingTimer?.cancel();
    localCameraOn.value = false;
    remoteHasVideo.value = false;
    remoteVideoDecoding.value = false;
    mediaState.value = CallMediaConnectionState.ended;
    _audioChannel.setMethodCallHandler(null);
    for (final sub in _subs) {
      await sub.cancel();
    }
    try {
      await _audioChannel.invokeMethod('stopFullDuplexRelay');
    } catch (_) {}
    if (notifyRemote) {
      await onEndRemote();
    }
    // Wait briefly so any active RTCVideoView widgets finish unmounting cleanly before
    // native Android SurfaceTexture / RTCVideoRenderer disposal.
    await Future<void>.delayed(const Duration(milliseconds: 140));
    await onRestoreAudio();
    try {
      localRenderer.srcObject = null;
      await localRenderer.dispose();
    } catch (_) {}
    try {
      remoteRenderer.srcObject = null;
      await remoteRenderer.dispose();
    } catch (_) {}
    _remoteStream = null;
    try {
      final stream = localStream;
      localStream = null;
      if (stream != null) {
        for (final track in stream.getTracks()) {
          await track.stop();
        }
        await stream.dispose();
      }
      _videoSender = null;
      await _pc?.close();
      _pc = null;
    } catch (_) {}
    audioState.dispose();
    transportMode.dispose();
    mySpeaking.dispose();
    peerSpeaking.dispose();
    localCameraOn.dispose();
    remoteHasVideo.dispose();
    remoteVideoDecoding.dispose();
    remoteStreamRevision.dispose();
    mediaState.dispose();
    isFrontCamera.dispose();
    videoFallbackAudioOnly.dispose();
  }
}

/// Active multi-person Group Voice Call handle (supports up to 5 members in a single call,
/// tracks per-member live speaking state, and allows leaving and rejoining at any time).
class ActiveGroupVoiceCall {
  ActiveGroupVoiceCall._({
    required this.groupId,
    required this.myUid,
    required this.groupRef,
    required bool initialSpeakerOn,
    required this.onLeaveRemote,
    required this.onRestoreAudio,
    required this.onSetSpeaker,
  })  : _speakerOn = initialSpeakerOn,
        mySpeaking = ValueNotifier<bool>(false),
        speakingMemberUids = ValueNotifier<Set<String>>(<String>{});

  static const MethodChannel _audioChannel = MethodChannel('melow/audio_call');

  final String groupId;
  final String myUid;
  final DocumentReference<Map<String, dynamic>> groupRef;
  final Future<void> Function() onLeaveRemote;
  final Future<void> Function() onRestoreAudio;
  final Future<void> Function(bool speaker) onSetSpeaker;

  final ValueNotifier<bool> mySpeaking;
  final ValueNotifier<Set<String>> speakingMemberUids;

  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _chunkSub;
  final Map<String, Timer> _speakerTimers = <String, Timer>{};
  final Set<String> _playedChunkIds = <String>{};

  bool _muted = false;
  bool _speakerOn;
  bool _disposed = false;

  bool get muted => _muted;
  bool get speakerOn => _speakerOn;

  Future<void> _start() async {
    _audioChannel.setMethodCallHandler(_handleNativeAudioCallback);
    try {
      await _audioChannel.invokeMethod('startFullDuplexRelay', {
        'speaker': _speakerOn,
        'muted': _muted,
      });
    } catch (_) {}

    _chunkSub = groupRef
        .collection('audioChunks')
        .orderBy('createdAt', descending: false)
        .snapshots()
        .listen((snap) async {
      final now = DateTime.now();
      for (final doc in snap.docs) {
        if (!_playedChunkIds.add(doc.id)) continue;
        final d = doc.data();
        final senderUid = d['senderUid'] as String? ?? '';
        if (senderUid.isEmpty || senderUid == myUid) continue;
        final b64 = d['audioBase64'] as String?;
        if (b64 == null || b64.isEmpty) continue;

        final ts = d['createdAt'];
        if (ts is Timestamp && now.difference(ts.toDate()).inSeconds > 6) {
          continue;
        }
        if (_disposed) return;

        // Mark this group member as actively speaking!
        final nextSet = Set<String>.from(speakingMemberUids.value)
          ..add(senderUid);
        speakingMemberUids.value = nextSet;
        _speakerTimers[senderUid]?.cancel();
        final durMs =
            ((d['durationMs'] as num?)?.toInt() ?? 320).clamp(200, 5000);
        _speakerTimers[senderUid] =
            Timer(Duration(milliseconds: durMs + 400), () {
          if (_disposed) return;
          final updated = Set<String>.from(speakingMemberUids.value)
            ..remove(senderUid);
          speakingMemberUids.value = updated;
        });

        try {
          await _audioChannel.invokeMethod('playFullDuplexFrame', {
            'audioBase64': b64,
          });
        } catch (_) {}
      }
    });
  }

  Future<dynamic> _handleNativeAudioCallback(MethodCall call) async {
    if (_disposed) return;
    if (call.method == 'onFullDuplexFrame') {
      final args = call.arguments;
      if (args is Map) {
        final b64 = args['audioBase64'] as String?;
        final durMs = (args['durationMs'] as num?)?.toInt() ?? 320;
        if (b64 != null && b64.isNotEmpty && b64.length <= 340000) {
          groupRef.collection('audioChunks').add({
            'senderUid': myUid,
            'audioBase64': b64,
            'durationMs': durMs.clamp(20, 60000),
            'createdAt': FieldValue.serverTimestamp(),
          }).catchError((_) => groupRef);
        }
      }
    } else if (call.method == 'onLocalSpeaking') {
      final speaking = call.arguments == true;
      if (!_disposed && mySpeaking.value != speaking) {
        mySpeaking.value = speaking;
      }
    }
  }

  void setMuted(bool value) {
    _muted = value;
    if (value && !_disposed) {
      mySpeaking.value = false;
    }
    _audioChannel
        .invokeMethod('setFullDuplexMuted', {'muted': value})
        .catchError((_) {});
  }

  Future<void> setSpeakerphone(bool value) async {
    _speakerOn = value;
    await onSetSpeaker(value);
  }

  Future<void> leaveCall({bool notifyRemote = true}) async {
    if (_disposed) return;
    _disposed = true;
    _audioChannel.setMethodCallHandler(null);
    await _chunkSub?.cancel();
    for (final t in _speakerTimers.values) {
      t.cancel();
    }
    _speakerTimers.clear();
    try {
      await _audioChannel.invokeMethod('stopFullDuplexRelay');
    } catch (_) {}
    if (notifyRemote) {
      await onLeaveRemote();
    }
    await onRestoreAudio();
    mySpeaking.dispose();
    speakingMemberUids.dispose();
  }
}
