import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../../domain/models/group_models.dart';

/// Represents one remote participant's P2P WebRTC connection & video renderer
/// inside a 5-participant adaptive Group Video Call mesh.
class GroupRemotePeer {
  GroupRemotePeer({
    required this.peerUid,
    required this.pc,
    required this.renderer,
  });

  final String peerUid;
  final RTCPeerConnection pc;
  final RTCVideoRenderer renderer;
  MediaStream? remoteStream;
  RTCRtpSender? videoSender;
  final List<StreamSubscription<dynamic>> subs = [];

  String connectionState = 'connecting'; // connecting | connected | reconnecting | audio_only | disconnected
  bool hasVideo = false;
  bool isSpeaking = false;
  int streamRevision = 0;
  double lastAudioEnergy = 0.0;
  bool disposed = false;

  Future<void> dispose() async {
    if (disposed) return;
    disposed = true;
    hasVideo = false;
    for (final s in subs) {
      await s.cancel();
    }
    subs.clear();
    await Future<void>.delayed(const Duration(milliseconds: 90));
    try {
      renderer.srcObject = null;
      await renderer.dispose();
    } catch (_) {}
    remoteStream = null;
    videoSender = null;
    try {
      await pc.close();
    } catch (_) {}
  }
}

/// Adaptive Peer-to-Peer WebRTC Mesh Handle for up to 5 Simultaneous Group Video Participants.
///
/// Architecture Justification:
/// - Uses zero-cost Firestore signaling (`groups/{groupId}/callSignals/{pairId}`) with
///   deterministic offerer/answerer selection (`uidA < uidB`) to completely eliminate SDP glare.
/// - Reuses a single local camera + microphone `MediaStream` across up to 4 peer connections
///   so camera hardware is never opened twice.
/// - Dynamically scales outbound video bitrate & frame rate as peer count grows (2 -> 5):
///   - 2 participants (1 peer): 650 kbps
///   - 3 participants (2 peers): 420 kbps
///   - 4–5 participants (3–4 peers): 250 kbps
/// - Supports independent join/leave/rejoin without disturbing existing peers, active-speaker
///   detection with hysteresis, front/rear camera switching, host transfer, and End Call for Everyone.
class ActiveGroupVideoCall extends ChangeNotifier {
  ActiveGroupVideoCall({
    required this.groupId,
    required this.callSessionId,
    required this.myUid,
    required this.groupRef,
    required this.rtcConfig,
    required this.localStream,
    required this.localRenderer,
    required bool initialCameraOn,
    required bool initialFrontCamera,
    required String videoQuality,
    required this.onLeaveRemote,
    required this.onEndForEveryoneRemote,
    required this.onRestoreAudio,
    required this.onRequestCameraPermission,
    required this.onUpdateParticipantMedia,
    required this.onSetSpeaker,
  })  : _cameraOn = initialCameraOn,
        _isFrontCamera = initialFrontCamera,
        _videoQuality = videoQuality;

  final String groupId;
  final String callSessionId;
  final String myUid;
  final DocumentReference<Map<String, dynamic>> groupRef;
  final Map<String, dynamic> rtcConfig;
  MediaStream? localStream;
  final RTCVideoRenderer localRenderer;

  final Future<void> Function() onLeaveRemote;
  final Future<void> Function() onEndForEveryoneRemote;
  final Future<void> Function() onRestoreAudio;
  final Future<bool> Function() onRequestCameraPermission;
  final Future<void> Function({bool? cameraOn, bool? micMuted})
      onUpdateParticipantMedia;
  final Future<void> Function(bool speaker) onSetSpeaker;

  final Map<String, GroupRemotePeer> _peers = <String, GroupRemotePeer>{};
  final Set<String> _connectingPeers = <String>{};
  Timer? _statsTimer;

  bool _muted = false;
  bool _speakerOn = true;
  bool _cameraOn;
  bool _isFrontCamera;
  String _videoQuality;
  String? _activeSpeakerUid;
  String? _candidateSpeakerUid;
  int _candidateSpeakerTicks = 0;
  bool _disposed = false;

  bool get muted => _muted;
  bool get speakerOn => _speakerOn;
  bool get cameraOn => _cameraOn;
  bool get isFrontCamera => _isFrontCamera;
  String get videoQuality => _videoQuality;
  String? get activeSpeakerUid => _activeSpeakerUid;
  Map<String, GroupRemotePeer> get remotePeers => Map.unmodifiable(_peers);

  /// Synchronizes mesh peer connections with the authoritative `activeMemberUids` list (max 5).
  Future<void> syncParticipants(List<String> activeMemberUids) async {
    if (_disposed) return;
    final desiredRemotes = activeMemberUids
        .where((u) => u.isNotEmpty && u != myUid)
        .take(GroupActiveCall.maxParticipants - 1)
        .toSet();

    // Remove peers who left
    final toRemove = _peers.keys
        .where((u) => !desiredRemotes.contains(u))
        .toList(growable: false);
    for (final uid in toRemove) {
      final peer = _peers.remove(uid);
      if (peer != null) {
        await peer.dispose();
      }
      if (_activeSpeakerUid == uid) {
        _activeSpeakerUid = null;
      }
    }

    // Add newly joined peers without interrupting existing connections
    for (final remoteUid in desiredRemotes) {
      if (!_peers.containsKey(remoteUid) &&
          !_connectingPeers.contains(remoteUid)) {
        _connectingPeers.add(remoteUid);
        _connectToPeer(remoteUid).whenComplete(() {
          _connectingPeers.remove(remoteUid);
        });
      }
    }

    await _applyAdaptiveBitrates();
    _ensureStatsMonitor();
    if (!_disposed) notifyListeners();
  }

  String _pairDocIdFor(String remoteUid) {
    final ordered = [myUid, remoteUid]..sort();
    return '${callSessionId}_${ordered[0]}_${ordered[1]}';
  }

  Future<void> _connectToPeer(String remoteUid) async {
    if (_disposed) return;
    final isOfferer = myUid.compareTo(remoteUid) < 0;
    final pairId = _pairDocIdFor(remoteUid);
    final signalRef = groupRef.collection('callSignals').doc(pairId);
    final offerCandCol = signalRef.collection('offerCandidates');
    final answerCandCol = signalRef.collection('answerCandidates');

    final renderer = RTCVideoRenderer();
    await renderer.initialize();
    final pc = await createPeerConnection(rtcConfig);

    if (_disposed) {
      await renderer.dispose();
      await pc.close();
      return;
    }

    final peer = GroupRemotePeer(
      peerUid: remoteUid,
      pc: pc,
      renderer: renderer,
    );
    _peers[remoteUid] = peer;

    renderer.onFirstFrameRendered = () {
      if (_disposed || peer.disposed) return;
      peer.hasVideo = true;
      peer.connectionState = 'connected';
      peer.streamRevision++;
      notifyListeners();
    };

    pc.onTrack = (RTCTrackEvent event) async {
      if (_disposed || peer.disposed) return;
      MediaStream targetStream;
      if (event.streams.isNotEmpty) {
        targetStream = event.streams.first;
      } else {
        peer.remoteStream ??=
            await createLocalMediaStream('grp_${callSessionId}_$remoteUid');
        targetStream = peer.remoteStream!;
        if (!targetStream.getTracks().any((t) => t.id == event.track.id)) {
          await targetStream.addTrack(event.track);
        }
      }
      peer.remoteStream = targetStream;

      if (event.track.kind == 'audio') {
        event.track.enabled = true;
        peer.renderer.srcObject ??= targetStream;
        try {
          await Helper.setVolume(1.0, event.track);
        } catch (_) {}
      } else if (event.track.kind == 'video') {
        event.track.enabled = true;
        peer.renderer.srcObject = targetStream;
        peer.hasVideo = true;
        peer.streamRevision++;
        notifyListeners();
      }
    };

    pc.onAddStream = (MediaStream stream) async {
      if (_disposed || peer.disposed) return;
      peer.remoteStream = stream;
      peer.renderer.srcObject = stream;
      for (final at in stream.getAudioTracks()) {
        at.enabled = true;
        try {
          await Helper.setVolume(1.0, at);
        } catch (_) {}
      }
      if (stream.getVideoTracks().isNotEmpty) {
        for (final vt in stream.getVideoTracks()) {
          vt.enabled = true;
        }
        peer.hasVideo = true;
        peer.streamRevision++;
        notifyListeners();
      }
    };

    pc.onConnectionState = (RTCPeerConnectionState state) {
      if (_disposed || peer.disposed) return;
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        peer.connectionState = 'connected';
        notifyListeners();
      } else if (state ==
          RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
        peer.connectionState = 'reconnecting';
        notifyListeners();
      } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        peer.connectionState = 'reconnecting';
        notifyListeners();
        if (isOfferer) {
          _attemptPeerIceRestart(peer, signalRef);
        }
      }
    };

    pc.onIceConnectionState = (RTCIceConnectionState state) {
      if (_disposed || peer.disposed) return;
      switch (state) {
        case RTCIceConnectionState.RTCIceConnectionStateConnected:
        case RTCIceConnectionState.RTCIceConnectionStateCompleted:
          peer.connectionState = 'connected';
          notifyListeners();
          break;
        case RTCIceConnectionState.RTCIceConnectionStateDisconnected:
          peer.connectionState = 'reconnecting';
          notifyListeners();
          break;
        case RTCIceConnectionState.RTCIceConnectionStateFailed:
          peer.connectionState = 'reconnecting';
          notifyListeners();
          if (isOfferer) {
            _attemptPeerIceRestart(peer, signalRef);
          }
          break;
        default:
          break;
      }
    };

    bool localDescPublished = false;
    final pendingLocalCands = <Map<String, dynamic>>[];

    Future<void> writeLocalCand(Map<String, dynamic> payload) async {
      try {
        await (isOfferer ? offerCandCol : answerCandCol).add(payload);
      } catch (_) {}
    }

    pc.onIceCandidate = (RTCIceCandidate cand) {
      if (cand.candidate == null || cand.candidate!.isEmpty) return;
      final payload = <String, dynamic>{
        'candidate': cand.candidate!,
        'sdpMid': cand.sdpMid,
        'sdpMLineIndex': cand.sdpMLineIndex,
      };
      if (localDescPublished) {
        writeLocalCand(payload);
      } else {
        pendingLocalCands.add(payload);
      }
    };

    final stream = localStream;
    if (isOfferer) {
      // Offerer attaches tracks cleanly before createOffer
      if (stream != null) {
        for (final at in stream.getAudioTracks()) {
          await pc.addTrack(at, stream);
        }
        final vts = stream.getVideoTracks();
        if (_cameraOn && vts.isNotEmpty) {
          peer.videoSender = await pc.addTrack(vts.first, stream);
        } else {
          final tr = await pc.addTransceiver(
            kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
            init: RTCRtpTransceiverInit(
              direction: TransceiverDirection.SendRecv,
              streams: [stream],
            ),
          );
          peer.videoSender = tr.sender;
        }
      }

      final offer = await pc.createOffer({
        'offerToReceiveAudio': true,
        'offerToReceiveVideo': true,
      });
      await pc.setLocalDescription(offer);
      await signalRef.set({
        'sessionId': callSessionId,
        'offererUid': myUid,
        'answererUid': remoteUid,
        'offer': {'sdp': offer.sdp, 'type': offer.type},
        'updatedAt': FieldValue.serverTimestamp(),
      });

      localDescPublished = true;
      for (final p in List<Map<String, dynamic>>.from(pendingLocalCands)) {
        await writeLocalCand(p);
      }
      pendingLocalCands.clear();

      bool remoteAnswerSet = false;
      final pendingRemoteCands = <RTCIceCandidate>[];
      final seenAnswerCandIds = <String>{};

      peer.subs.add(
        signalRef.snapshots().listen((snap) async {
          if (_disposed || peer.disposed) return;
          final data = snap.data();
          if (data == null) return;
          final ans = data['answer'];
          if (!remoteAnswerSet && ans is Map) {
            remoteAnswerSet = true;
            try {
              await pc.setRemoteDescription(
                RTCSessionDescription(
                  ans['sdp'] as String?,
                  ans['type'] as String?,
                ),
              );
              for (final c in pendingRemoteCands) {
                try {
                  await pc.addCandidate(c);
                } catch (_) {}
              }
              pendingRemoteCands.clear();
              await _applyAdaptiveBitrates();
            } catch (_) {}
          }
        }),
      );

      peer.subs.add(
        answerCandCol.snapshots().listen((snap) async {
          if (_disposed || peer.disposed) return;
          for (final doc in snap.docs) {
            if (!seenAnswerCandIds.add(doc.id)) continue;
            final d = doc.data();
            if (d['candidate'] is String &&
                (d['candidate'] as String).isNotEmpty) {
              final cand = RTCIceCandidate(
                d['candidate'] as String,
                d['sdpMid'] as String?,
                (d['sdpMLineIndex'] as num?)?.toInt(),
              );
              if (remoteAnswerSet) {
                try {
                  await pc.addCandidate(cand);
                } catch (_) {}
              } else {
                pendingRemoteCands.add(cand);
              }
            }
          }
        }),
      );
    } else {
      // Answerer waits for Offer, applies setRemoteDescription FIRST (Unified Plan!),
      // then adds local tracks and publishes Answer!
      bool answered = false;
      final pendingRemoteCands = <RTCIceCandidate>[];
      final seenOfferCandIds = <String>{};

      peer.subs.add(
        signalRef.snapshots().listen((snap) async {
          if (_disposed || peer.disposed || answered) return;
          final data = snap.data();
          if (data == null) return;
          final offer = data['offer'];
          if (offer is Map && data['sessionId'] == callSessionId) {
            answered = true;
            try {
              await pc.setRemoteDescription(
                RTCSessionDescription(
                  offer['sdp'] as String?,
                  offer['type'] as String?,
                ),
              );
              if (stream != null) {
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

                final ats = stream.getAudioTracks();
                if (ats.isNotEmpty) {
                  if (existingAudio != null) {
                    await existingAudio
                        .setDirection(TransceiverDirection.SendRecv);
                    await existingAudio.sender.replaceTrack(ats.first);
                  } else {
                    await pc.addTrack(ats.first, stream);
                  }
                }

                final vts = stream.getVideoTracks();
                if (existingVideo != null) {
                  await existingVideo
                      .setDirection(TransceiverDirection.SendRecv);
                  if (_cameraOn && vts.isNotEmpty) {
                    await existingVideo.sender.replaceTrack(vts.first);
                  }
                  peer.videoSender = existingVideo.sender;
                } else if (_cameraOn && vts.isNotEmpty) {
                  peer.videoSender = await pc.addTrack(vts.first, stream);
                }
              }

              final ans = await pc.createAnswer({
                'offerToReceiveAudio': true,
                'offerToReceiveVideo': true,
              });
              await pc.setLocalDescription(ans);
              await signalRef.update({
                'answer': {'sdp': ans.sdp, 'type': ans.type},
                'updatedAt': FieldValue.serverTimestamp(),
              });

              localDescPublished = true;
              for (final p
                  in List<Map<String, dynamic>>.from(pendingLocalCands)) {
                await writeLocalCand(p);
              }
              pendingLocalCands.clear();

              for (final c in pendingRemoteCands) {
                try {
                  await pc.addCandidate(c);
                } catch (_) {}
              }
              pendingRemoteCands.clear();
              await _applyAdaptiveBitrates();
            } catch (_) {
              answered = false;
            }
          }
        }),
      );

      peer.subs.add(
        offerCandCol.snapshots().listen((snap) async {
          if (_disposed || peer.disposed) return;
          for (final doc in snap.docs) {
            if (!seenOfferCandIds.add(doc.id)) continue;
            final d = doc.data();
            if (d['candidate'] is String &&
                (d['candidate'] as String).isNotEmpty) {
              final cand = RTCIceCandidate(
                d['candidate'] as String,
                d['sdpMid'] as String?,
                (d['sdpMLineIndex'] as num?)?.toInt(),
              );
              if (answered) {
                try {
                  await pc.addCandidate(cand);
                } catch (_) {}
              } else {
                pendingRemoteCands.add(cand);
              }
            }
          }
        }),
      );
    }

    if (!_disposed) notifyListeners();
  }

  Future<void> _attemptPeerIceRestart(
    GroupRemotePeer peer,
    DocumentReference<Map<String, dynamic>> signalRef,
  ) async {
    if (_disposed || peer.disposed) return;
    try {
      final offer = await peer.pc.createOffer({
        'iceRestart': true,
        'offerToReceiveAudio': true,
        'offerToReceiveVideo': true,
      });
      await peer.pc.setLocalDescription(offer);
      await signalRef.update({
        'offer': {'sdp': offer.sdp, 'type': offer.type},
        'updatedAt': FieldValue.serverTimestamp(),
      });
    } catch (_) {}
  }

  /// Dynamically scales per-peer outbound video bitrate based on participant count
  /// and user quality preference to protect CPU, battery, and mobile bandwidth.
  Future<void> _applyAdaptiveBitrates() async {
    if (_disposed) return;
    final peerCount = _peers.length.clamp(1, 4);
    int maxBitrate;
    if (_videoQuality == 'data_saver') {
      maxBitrate = peerCount >= 3 ? 160000 : 220000;
    } else if (_videoQuality == 'high') {
      maxBitrate = peerCount == 1
          ? 1200000
          : (peerCount == 2 ? 650000 : 380000);
    } else {
      // Auto adaptive mesh scaling
      maxBitrate = peerCount == 1
          ? 650000
          : (peerCount == 2 ? 420000 : 250000);
    }
    for (final peer in _peers.values) {
      final sender = peer.videoSender;
      if (sender == null || peer.disposed) continue;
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
  }

  void _ensureStatsMonitor() {
    if (_statsTimer != null) return;
    _statsTimer = Timer.periodic(const Duration(milliseconds: 1600), (_) async {
      if (_disposed || _peers.isEmpty) return;
      String? loudestUid;
      double loudestDelta = 0.002; // noise floor threshold
      bool anyChanged = false;

      for (final entry in _peers.entries) {
        final peer = entry.value;
        if (peer.disposed) continue;
        try {
          final reports = await peer.pc.getStats();
          for (final r in reports) {
            if (r.type == 'inbound-rtp') {
              final v = r.values;
              final kind = (v['kind'] ?? v['mediaType'] ?? '').toString();
              if (kind == 'audio') {
                final energy =
                    double.tryParse('${v['totalAudioEnergy'] ?? 0}') ?? 0.0;
                final delta = energy - peer.lastAudioEnergy;
                peer.lastAudioEnergy = energy;
                final speaking = delta > 0.002;
                if (peer.isSpeaking != speaking) {
                  peer.isSpeaking = speaking;
                  anyChanged = true;
                }
                if (delta > loudestDelta) {
                  loudestDelta = delta;
                  loudestUid = peer.peerUid;
                }
              }
            }
          }
        } catch (_) {}
      }

      // Hysteresis: require 2 consecutive intervals before swapping active speaker
      if (loudestUid != null && loudestUid != _activeSpeakerUid) {
        if (_candidateSpeakerUid == loudestUid) {
          _candidateSpeakerTicks++;
          if (_candidateSpeakerTicks >= 2) {
            _activeSpeakerUid = loudestUid;
            _candidateSpeakerTicks = 0;
            anyChanged = true;
          }
        } else {
          _candidateSpeakerUid = loudestUid;
          _candidateSpeakerTicks = 1;
        }
      }

      if (anyChanged && !_disposed) {
        notifyListeners();
      }
    });
  }

  void rebindRenderers() {
    if (_disposed) return;
    if (_cameraOn && localStream != null) {
      localRenderer.srcObject = localStream;
    }
    for (final p in _peers.values) {
      if (!p.disposed && p.remoteStream != null) {
        p.renderer.srcObject = p.remoteStream;
        p.streamRevision++;
      }
    }
    notifyListeners();
  }

  void setMuted(bool value) {
    _muted = value;
    final stream = localStream;
    if (stream != null) {
      for (final at in stream.getAudioTracks()) {
        at.enabled = !value;
      }
    }
    onUpdateParticipantMedia(micMuted: value);
    if (!_disposed) notifyListeners();
  }

  Future<bool> setCameraEnabled(bool enabled) async {
    if (_disposed) return false;
    if (!enabled) {
      _cameraOn = false;
      if (!_disposed) notifyListeners();
      await Future<void>.delayed(const Duration(milliseconds: 90));
      if (_disposed) return false;
      try {
        localRenderer.srcObject = null;
      } catch (_) {}
      for (final peer in _peers.values) {
        try {
          await peer.videoSender?.replaceTrack(null);
        } catch (_) {}
      }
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
      await onUpdateParticipantMedia(cameraOn: false);
      return false;
    }

    final granted = await onRequestCameraPermission();
    if (!granted || _disposed) {
      _cameraOn = false;
      await onUpdateParticipantMedia(cameraOn: false);
      if (!_disposed) notifyListeners();
      return false;
    }

    try {
      final vidOnly = await navigator.mediaDevices.getUserMedia({
        'audio': false,
        'video': {
          'facingMode': _isFrontCamera ? 'user' : 'environment',
          'width': {'ideal': _videoQuality == 'data_saver' ? 320 : 480},
          'height': {'ideal': _videoQuality == 'data_saver' ? 240 : 360},
          'frameRate': {'ideal': _videoQuality == 'data_saver' ? 15 : 20},
        },
      });
      final newTrack = vidOnly.getVideoTracks().firstOrNull;
      if (newTrack == null || _disposed) {
        await vidOnly.dispose();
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
        localStream = vidOnly;
        localRenderer.srcObject = vidOnly;
      }

      for (final peer in _peers.values) {
        if (peer.disposed) continue;
        try {
          if (peer.videoSender != null) {
            await peer.videoSender!.replaceTrack(newTrack);
          } else {
            peer.videoSender = await peer.pc.addTrack(newTrack, localStream!);
          }
        } catch (_) {}
      }
      await _applyAdaptiveBitrates();
      _cameraOn = true;
      await onUpdateParticipantMedia(cameraOn: true);
      if (!_disposed) notifyListeners();
      return true;
    } catch (_) {
      _cameraOn = false;
      await onUpdateParticipantMedia(cameraOn: false);
      if (!_disposed) notifyListeners();
      return false;
    }
  }

  Future<void> switchCamera() async {
    if (_disposed || !_cameraOn) return;
    final vts = localStream?.getVideoTracks() ?? const [];
    if (vts.isEmpty) return;
    try {
      await Helper.switchCamera(vts.first);
      _isFrontCamera = !_isFrontCamera;
      if (!_disposed) notifyListeners();
    } catch (_) {
      _isFrontCamera = !_isFrontCamera;
      await setCameraEnabled(false);
      await setCameraEnabled(true);
    }
  }

  Future<void> setVideoQuality(String quality) async {
    _videoQuality = quality;
    await _applyAdaptiveBitrates();
    if (!_disposed) notifyListeners();
  }

  Future<void> setSpeakerphone(bool value) async {
    _speakerOn = value;
    await onSetSpeaker(value);
    if (!_disposed) notifyListeners();
  }

  /// Leaves the group video call cleanly, releasing ONLY local resources & peer links
  /// without interrupting the remaining participants.
  Future<void> leaveCall({
    bool notifyRemote = true,
    bool endForEveryone = false,
  }) async {
    if (_disposed) return;
    _disposed = true;
    _cameraOn = false;
    _statsTimer?.cancel();
    _statsTimer = null;

    // Allow any active RTCVideoView tiles to unmount before disposing native renderers.
    await Future<void>.delayed(const Duration(milliseconds: 120));

    final peersCopy = List<GroupRemotePeer>.from(_peers.values);
    _peers.clear();
    for (final peer in peersCopy) {
      await peer.dispose();
    }

    try {
      localRenderer.srcObject = null;
      await localRenderer.dispose();
    } catch (_) {}

    try {
      final stream = localStream;
      localStream = null;
      if (stream != null) {
        for (final t in stream.getTracks()) {
          await t.stop();
        }
        await stream.dispose();
      }
    } catch (_) {}

    if (notifyRemote) {
      if (endForEveryone) {
        await onEndForEveryoneRemote();
      } else {
        await onLeaveRemote();
      }
    }
    await onRestoreAudio();
  }
}
