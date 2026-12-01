import 'package:cloud_firestore/cloud_firestore.dart';

class FriendEntry {
  const FriendEntry({
    required this.friendUid,
    required this.nickname,
    required this.avatarId,
    this.photoBase64,
    required this.status,
    this.since,
  });

  final String friendUid;
  final String nickname;
  final String avatarId;
  final String? photoBase64;
  final String status;
  final DateTime? since;

  factory FriendEntry.fromFirestore(
    QueryDocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data();
    return FriendEntry(
      friendUid: data['friendUid'] as String? ?? doc.id,
      nickname: data['nickname'] as String? ?? 'Friend',
      avatarId: data['avatarId'] as String? ?? 'fox',
      photoBase64: data['photoBase64'] as String?,
      status: data['status'] as String? ?? 'accepted',
      since: data['since'] is Timestamp
          ? (data['since'] as Timestamp).toDate()
          : null,
    );
  }
}

class BlockedUserEntry {
  const BlockedUserEntry({
    required this.blockedUid,
    required this.nickname,
    required this.avatarId,
    this.createdAt,
  });

  final String blockedUid;
  final String nickname;
  final String avatarId;
  final DateTime? createdAt;

  factory BlockedUserEntry.fromFirestore(
    QueryDocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data();
    final rawName = (data['nickname'] as String?)?.trim() ?? '';
    final rawAvatar = (data['avatarId'] as String?)?.trim() ?? '';
    return BlockedUserEntry(
      blockedUid:
          data['blockedUid'] as String? ?? data['uid'] as String? ?? doc.id,
      nickname: rawName.isNotEmpty ? rawName : 'Blocked Player',
      avatarId: rawAvatar.isNotEmpty ? rawAvatar : 'fox',
      createdAt: data['createdAt'] is Timestamp
          ? (data['createdAt'] as Timestamp).toDate()
          : null,
    );
  }
}

class FriendRequest {
  const FriendRequest({
    required this.id,
    required this.senderUid,
    required this.senderName,
    required this.senderAvatar,
    required this.receiverUid,
    required this.receiverName,
    required this.receiverAvatar,
    required this.status,
    this.createdAt,
    this.expiresAt,
  });

  final String id;
  final String senderUid;
  final String senderName;
  final String senderAvatar;
  final String receiverUid;
  final String receiverName;
  final String receiverAvatar;
  final String status;
  final DateTime? createdAt;
  final DateTime? expiresAt;

  bool get isPending => status == 'pending';
  bool get isExpired =>
      expiresAt != null && expiresAt!.isBefore(DateTime.now());

  factory FriendRequest.fromFirestore(
    QueryDocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data();
    return FriendRequest(
      id: doc.id,
      senderUid: data['senderUid'] as String? ?? '',
      senderName: data['senderName'] as String? ?? 'Player',
      senderAvatar: data['senderAvatar'] as String? ?? 'astro',
      receiverUid: data['receiverUid'] as String? ?? '',
      receiverName: data['receiverName'] as String? ?? 'Player',
      receiverAvatar: data['receiverAvatar'] as String? ?? 'fox',
      status: data['status'] as String? ?? 'pending',
      createdAt: data['createdAt'] is Timestamp
          ? (data['createdAt'] as Timestamp).toDate()
          : null,
      expiresAt: data['expiresAt'] is Timestamp
          ? (data['expiresAt'] as Timestamp).toDate()
          : null,
    );
  }
}

class FriendChallenge {
  const FriendChallenge({
    required this.id,
    required this.senderUid,
    required this.senderName,
    required this.senderAvatar,
    required this.senderEmoji,
    required this.receiverUid,
    required this.receiverName,
    required this.mode,
    required this.boardSize,
    required this.bestOf,
    required this.roomId,
    required this.status,
    this.createdAt,
    this.expiresAt,
  });

  final String id;
  final String senderUid;
  final String senderName;
  final String senderAvatar;
  final String senderEmoji;
  final String receiverUid;
  final String receiverName;
  final String mode;
  final int boardSize;
  final int bestOf;
  final String roomId;
  final String status;
  final DateTime? createdAt;
  final DateTime? expiresAt;

  bool get isPending => status == 'pending';
  bool get isAccepted => status == 'accepted';
  bool get isExpired =>
      expiresAt != null && expiresAt!.isBefore(DateTime.now());

  factory FriendChallenge.fromFirestore(
    QueryDocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data();
    return FriendChallenge(
      id: doc.id,
      senderUid: data['senderUid'] as String? ?? '',
      senderName: data['senderName'] as String? ?? 'Player',
      senderAvatar: data['senderAvatar'] as String? ?? 'astro',
      senderEmoji: data['senderEmoji'] as String? ?? '❌',
      receiverUid: data['receiverUid'] as String? ?? '',
      receiverName: data['receiverName'] as String? ?? 'Friend',
      mode: data['mode'] as String? ?? 'classic',
      boardSize: (data['boardSize'] as num?)?.toInt() ?? 3,
      bestOf: (data['bestOf'] as num?)?.toInt() ?? 3,
      roomId: data['roomId'] as String? ?? '',
      status: data['status'] as String? ?? 'pending',
      createdAt: data['createdAt'] is Timestamp
          ? (data['createdAt'] as Timestamp).toDate()
          : null,
      expiresAt: data['expiresAt'] is Timestamp
          ? (data['expiresAt'] as Timestamp).toDate()
          : null,
    );
  }
}

class DirectChatSummary {
  const DirectChatSummary({
    required this.chatId,
    required this.participants,
    required this.lastMessage,
    required this.lastSenderUid,
    this.lastSenderName = '',
    required this.unreadBy,
    this.unreadCounts = const <String, int>{},
    this.clearedAtBy = const <String, DateTime>{},
    this.typingBy = const <String, DateTime>{},
    this.pinnedBy = const <String>[],
    this.mutedBy = const <String>[],
    this.archivedBy = const <String>[],
    this.lastMessageAt,
  });

  final String chatId;
  final List<String> participants;
  final String lastMessage;
  final String lastSenderUid;
  final String lastSenderName;
  final List<String> unreadBy;
  final Map<String, int> unreadCounts;
  final Map<String, DateTime> clearedAtBy;
  final Map<String, DateTime> typingBy;
  final List<String> pinnedBy;
  final List<String> mutedBy;
  final List<String> archivedBy;
  final DateTime? lastMessageAt;

  int unreadCountFor(String uid) {
    final c = unreadCounts[uid] ?? 0;
    if (c > 0) return c;
    return unreadBy.contains(uid) ? 1 : 0;
  }

  bool isUnreadFor(String uid) => unreadCountFor(uid) > 0;
  bool isPinnedFor(String uid) => pinnedBy.contains(uid);
  bool isMutedFor(String uid) => mutedBy.contains(uid);
  bool isArchivedFor(String uid) => archivedBy.contains(uid);

  bool isOtherTyping(String myUid) {
    final other = otherParticipantUid(myUid);
    if (other.isEmpty) return false;
    final ts = typingBy[other];
    if (ts == null) return false;
    return DateTime.now().difference(ts).inSeconds < 6;
  }

  DateTime? clearedAtFor(String uid) => clearedAtBy[uid];

  /// Returns the last message preview visible to [uid], respecting "Clear for Me".
  String visibleLastMessageFor(String uid) {
    final clearedAt = clearedAtBy[uid];
    if (clearedAt != null && lastMessageAt != null) {
      if (!lastMessageAt!.isAfter(clearedAt)) {
        return '';
      }
    }
    return lastMessage;
  }

  String otherParticipantUid(String myUid) =>
      participants.firstWhere((p) => p != myUid, orElse: () => '');

  factory DirectChatSummary.fromFirestore(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data() ?? const <String, dynamic>{};
    final rawCounts = data['unreadCounts'];
    final counts = <String, int>{};
    if (rawCounts is Map) {
      for (final entry in rawCounts.entries) {
        counts[entry.key.toString()] = (entry.value as num?)?.toInt() ?? 0;
      }
    }
    Map<String, DateTime> parseDateMap(dynamic raw) {
      final m = <String, DateTime>{};
      if (raw is Map) {
        for (final entry in raw.entries) {
          if (entry.value is Timestamp) {
            m[entry.key.toString()] = (entry.value as Timestamp).toDate();
          }
        }
      }
      return m;
    }

    return DirectChatSummary(
      chatId: doc.id,
      participants: (data['participants'] as List? ?? const [])
          .map((e) => e.toString())
          .toList(growable: false),
      lastMessage: data['lastMessage'] as String? ?? '',
      lastSenderUid: data['lastSenderUid'] as String? ?? '',
      lastSenderName: data['lastSenderName'] as String? ?? '',
      unreadBy: (data['unreadBy'] as List? ?? const [])
          .map((e) => e.toString())
          .toList(growable: false),
      unreadCounts: counts,
      clearedAtBy: parseDateMap(data['clearedAtBy']),
      typingBy: parseDateMap(data['typingBy']),
      pinnedBy: (data['pinnedBy'] as List? ?? const [])
          .map((e) => e.toString())
          .toList(growable: false),
      mutedBy: (data['mutedBy'] as List? ?? const [])
          .map((e) => e.toString())
          .toList(growable: false),
      archivedBy: (data['archivedBy'] as List? ?? const [])
          .map((e) => e.toString())
          .toList(growable: false),
      lastMessageAt: data['lastMessageAt'] is Timestamp
          ? (data['lastMessageAt'] as Timestamp).toDate()
          : null,
    );
  }
}

class DirectChatMessage {
  const DirectChatMessage({
    required this.id,
    required this.senderUid,
    required this.senderName,
    required this.text,
    this.imageBase64,
    this.audioBase64,
    this.audioDurationMs = 0,
    this.msgType = 'text',
    this.deletedFor = const <String>[],
    this.deliveredTo = const <String>[],
    this.readBy = const <String>[],
    this.replyToId,
    this.replyToSender,
    this.replyToText,
    this.reactions = const <String, String>{},
    this.editedAt,
    this.isForwarded = false,
    this.isPinned = false,
    this.hasPendingWrites = false,
    this.createdAt,
  });

  final String id;
  final String senderUid;
  final String senderName;
  final String text;
  final String? imageBase64;
  final String? audioBase64;
  final int audioDurationMs;
  final String msgType; // 'text' | 'image' | 'voice' | 'call'
  final List<String> deletedFor;
  final List<String> deliveredTo;
  final List<String> readBy;
  final String? replyToId;
  final String? replyToSender;
  final String? replyToText;
  final Map<String, String> reactions; // uid -> emoji
  final DateTime? editedAt;
  final bool isForwarded;
  final bool isPinned;
  final bool hasPendingWrites;
  final DateTime? createdAt;

  bool get hasImage => imageBase64 != null && imageBase64!.isNotEmpty;
  bool get hasVoiceNote =>
      msgType == 'voice' || (audioBase64 != null && audioBase64!.isNotEmpty);
  bool get isCallLog =>
      msgType == 'call' || text.startsWith('📞') || text.startsWith('📹');
  bool get isEdited => editedAt != null;
  bool get hasReply =>
      replyToText != null && replyToText!.trim().isNotEmpty;
  bool isDeletedFor(String uid) => deletedFor.contains(uid);
  bool isDeliveredToPeer(String peerUid) => deliveredTo.contains(peerUid);
  bool isReadByPeer(String peerUid) => readBy.contains(peerUid);

  factory DirectChatMessage.fromFirestore(
    QueryDocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data();
    final rawReact = data['reactions'];
    final reactMap = <String, String>{};
    if (rawReact is Map) {
      for (final e in rawReact.entries) {
        final v = e.value?.toString() ?? '';
        if (v.isNotEmpty) reactMap[e.key.toString()] = v;
      }
    }
    return DirectChatMessage(
      id: doc.id,
      senderUid: data['senderUid'] as String? ?? '',
      senderName: data['senderName'] as String? ?? 'Player',
      text: data['text'] as String? ?? '',
      imageBase64: data['imageBase64'] as String?,
      audioBase64: data['audioBase64'] as String?,
      audioDurationMs: (data['audioDurationMs'] as num?)?.toInt() ?? 0,
      msgType: data['msgType'] as String? ?? 'text',
      deletedFor: (data['deletedFor'] as List? ?? const [])
          .map((e) => e.toString())
          .toList(growable: false),
      deliveredTo: (data['deliveredTo'] as List? ?? const [])
          .map((e) => e.toString())
          .toList(growable: false),
      readBy: (data['readBy'] as List? ?? const [])
          .map((e) => e.toString())
          .toList(growable: false),
      replyToId: data['replyToId'] as String?,
      replyToSender: data['replyToSender'] as String?,
      replyToText: data['replyToText'] as String?,
      reactions: reactMap,
      editedAt: data['editedAt'] is Timestamp
          ? (data['editedAt'] as Timestamp).toDate()
          : null,
      isForwarded: data['isForwarded'] == true,
      isPinned: data['isPinned'] == true,
      hasPendingWrites: doc.metadata.hasPendingWrites,
      createdAt: data['createdAt'] is Timestamp
          ? (data['createdAt'] as Timestamp).toDate()
          : null,
    );
  }
}

class VoiceCallSession {
  const VoiceCallSession({
    required this.callId,
    required this.callerUid,
    required this.calleeUid,
    required this.callerName,
    required this.callerAvatar,
    required this.calleeName,
    this.calleeAvatar = 'fox',
    required this.status,
    this.callType = 'voice',
    this.callerCameraOn = false,
    this.calleeCameraOn = false,
    this.callerMicMuted = false,
    this.calleeMicMuted = false,
    this.videoUpgradeState = 'none',
    this.videoUpgradeRequesterUid,
    this.videoQuality = 'auto',
    this.roomId,
    this.groupId,
    this.groupName,
    this.offer,
    this.answer,
    this.renegotiationOffer,
    this.renegotiationAnswer,
    this.durationSeconds = 0,
    this.callerHeartbeatAt,
    this.calleeHeartbeatAt,
    this.createdAt,
    this.updatedAt,
  });

  final String callId;
  final String callerUid;
  final String calleeUid;
  final String callerName;
  final String callerAvatar;
  final String calleeName;
  final String calleeAvatar;
  final String status; // initiated | ringing | accepted | connecting | active | reconnecting | ended | declined | cancelled | missed | busy | failed
  final String callType; // 'voice' | 'video'
  final bool callerCameraOn;
  final bool calleeCameraOn;
  final bool callerMicMuted;
  final bool calleeMicMuted;
  final String videoUpgradeState; // 'none' | 'requested' | 'accepted' | 'declined'
  final String? videoUpgradeRequesterUid;
  final String videoQuality; // 'auto' | 'data_saver' | 'high'
  final String? roomId;
  final String? groupId;
  final String? groupName;
  final Map<String, dynamic>? offer;
  final Map<String, dynamic>? answer;
  final Map<String, dynamic>? renegotiationOffer;
  final Map<String, dynamic>? renegotiationAnswer;
  final int durationSeconds;
  final DateTime? callerHeartbeatAt;
  final DateTime? calleeHeartbeatAt;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  bool get isVideoCall => callType == 'video';
  bool get isRinging => status == 'ringing' || status == 'initiated';
  bool get isActive =>
      status == 'active' ||
      status == 'accepted' ||
      status == 'connecting' ||
      status == 'reconnecting';
  bool get isTerminal =>
      status == 'ended' ||
      status == 'declined' ||
      status == 'cancelled' ||
      status == 'missed' ||
      status == 'busy' ||
      status == 'failed';
  bool get isGroupCall => groupId != null && groupId!.trim().isNotEmpty;

  String peerUidFor(String myUid) =>
      callerUid == myUid ? calleeUid : callerUid;
  String peerNameFor(String myUid) =>
      callerUid == myUid ? calleeName : callerName;
  String peerAvatarFor(String myUid) =>
      callerUid == myUid ? calleeAvatar : callerAvatar;

  bool peerCameraOnFor(String myUid) =>
      callerUid == myUid ? calleeCameraOn : callerCameraOn;
  bool peerMicMutedFor(String myUid) =>
      callerUid == myUid ? calleeMicMuted : callerMicMuted;

  DateTime? peerHeartbeatFor(String myUid) =>
      callerUid == myUid ? calleeHeartbeatAt : callerHeartbeatAt;

  factory VoiceCallSession.fromFirestore(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data() ?? const <String, dynamic>{};
    final rawType = data['callType'] as String? ?? 'voice';
    final isVid = rawType == 'video';
    return VoiceCallSession(
      callId: doc.id,
      callerUid: data['callerUid'] as String? ?? '',
      calleeUid: data['calleeUid'] as String? ?? '',
      callerName: data['callerName'] as String? ?? 'Player',
      callerAvatar: data['callerAvatar'] as String? ?? 'astro',
      calleeName: data['calleeName'] as String? ?? 'Friend',
      calleeAvatar: data['calleeAvatar'] as String? ?? 'fox',
      status: data['status'] as String? ?? 'ended',
      callType: isVid ? 'video' : 'voice',
      callerCameraOn: data['callerCameraOn'] is bool
          ? data['callerCameraOn'] as bool
          : isVid,
      calleeCameraOn: data['calleeCameraOn'] is bool
          ? data['calleeCameraOn'] as bool
          : isVid,
      callerMicMuted: data['callerMicMuted'] == true,
      calleeMicMuted: data['calleeMicMuted'] == true,
      videoUpgradeState: data['videoUpgradeState'] as String? ?? 'none',
      videoUpgradeRequesterUid: data['videoUpgradeRequesterUid'] as String?,
      videoQuality: data['videoQuality'] as String? ?? 'auto',
      roomId: data['roomId'] as String?,
      groupId: data['groupId'] as String?,
      groupName: data['groupName'] as String?,
      offer: data['offer'] is Map<String, dynamic>
          ? data['offer'] as Map<String, dynamic>
          : null,
      answer: data['answer'] is Map<String, dynamic>
          ? data['answer'] as Map<String, dynamic>
          : null,
      renegotiationOffer: data['renegotiationOffer'] is Map<String, dynamic>
          ? data['renegotiationOffer'] as Map<String, dynamic>
          : null,
      renegotiationAnswer: data['renegotiationAnswer'] is Map<String, dynamic>
          ? data['renegotiationAnswer'] as Map<String, dynamic>
          : null,
      durationSeconds: (data['durationSeconds'] as num?)?.toInt() ?? 0,
      callerHeartbeatAt: data['callerHeartbeatAt'] is Timestamp
          ? (data['callerHeartbeatAt'] as Timestamp).toDate()
          : null,
      calleeHeartbeatAt: data['calleeHeartbeatAt'] is Timestamp
          ? (data['calleeHeartbeatAt'] as Timestamp).toDate()
          : null,
      createdAt: data['createdAt'] is Timestamp
          ? (data['createdAt'] as Timestamp).toDate()
          : null,
      updatedAt: data['updatedAt'] is Timestamp
          ? (data['updatedAt'] as Timestamp).toDate()
          : null,
    );
  }
}

class RivalryStats {
  const RivalryStats({
    required this.rivalryId,
    required this.playerUids,
    required this.winsByPlayer,
    required this.draws,
    required this.totalMatches,
    required this.currentStreakOwner,
    required this.currentStreak,
    required this.bestStreak,
    this.lastMatchAt,
  });

  final String rivalryId;
  final List<String> playerUids;
  final Map<String, int> winsByPlayer;
  final int draws;
  final int totalMatches;
  final String currentStreakOwner;
  final int currentStreak;
  final int bestStreak;
  final DateTime? lastMatchAt;

  int winsFor(String uid) => winsByPlayer[uid] ?? 0;

  factory RivalryStats.fromFirestore(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data() ?? const <String, dynamic>{};
    final rawWins = data['winsByPlayer'];
    final winsMap = <String, int>{};
    if (rawWins is Map) {
      for (final entry in rawWins.entries) {
        winsMap[entry.key.toString()] = (entry.value as num?)?.toInt() ?? 0;
      }
    }
    return RivalryStats(
      rivalryId: doc.id,
      playerUids: (data['playerUids'] as List? ?? const [])
          .map((e) => e.toString())
          .toList(growable: false),
      winsByPlayer: winsMap,
      draws: (data['draws'] as num?)?.toInt() ?? 0,
      totalMatches: (data['totalMatches'] as num?)?.toInt() ?? 0,
      currentStreakOwner: data['currentStreakOwner'] as String? ?? '',
      currentStreak: (data['currentStreak'] as num?)?.toInt() ?? 0,
      bestStreak: (data['bestStreak'] as num?)?.toInt() ?? 0,
      lastMatchAt: data['lastMatchAt'] is Timestamp
          ? (data['lastMatchAt'] as Timestamp).toDate()
          : null,
    );
  }
}

enum LeaderboardMetric {
  wins('wins', 'Wins'),
  tournamentsWon('tournamentsWon', 'Trophies'),
  bestStreak('bestStreak', 'Streak'),
  blitzWins('blitzWins', 'Blitz');

  const LeaderboardMetric(this.field, this.label);
  final String field;
  final String label;
}

class LeaderboardEntry {
  const LeaderboardEntry({
    required this.uid,
    required this.publicNickname,
    required this.avatarId,
    this.photoBase64,
    required this.wins,
    required this.tournamentsWon,
    required this.bestStreak,
    required this.blitzWins,
    required this.optIn,
    this.allowFriendRequests = true,
  });

  final String uid;
  final String publicNickname;
  final String avatarId;
  final String? photoBase64;
  final int wins;
  final int tournamentsWon;
  final int bestStreak;
  final int blitzWins;
  final bool optIn;
  final bool allowFriendRequests;

  int scoreFor(LeaderboardMetric metric) {
    switch (metric) {
      case LeaderboardMetric.wins:
        return wins;
      case LeaderboardMetric.tournamentsWon:
        return tournamentsWon;
      case LeaderboardMetric.bestStreak:
        return bestStreak;
      case LeaderboardMetric.blitzWins:
        return blitzWins;
    }
  }

  factory LeaderboardEntry.fromFirestore(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data() ?? const <String, dynamic>{};
    return LeaderboardEntry(
      uid: doc.id,
      publicNickname: data['publicNickname'] as String? ?? 'Player',
      avatarId: data['avatarId'] as String? ?? 'astro',
      photoBase64: data['photoBase64'] as String?,
      wins: (data['wins'] as num?)?.toInt() ?? 0,
      tournamentsWon: (data['tournamentsWon'] as num?)?.toInt() ?? 0,
      bestStreak: (data['bestStreak'] as num?)?.toInt() ?? 0,
      blitzWins: (data['blitzWins'] as num?)?.toInt() ?? 0,
      optIn: data['optIn'] == true,
      allowFriendRequests: data['allowFriendRequests'] != false,
    );
  }
}

class MatchSummary {
  const MatchSummary({
    required this.matchId,
    required this.roomId,
    required this.players,
    required this.playerNames,
    required this.gameMode,
    required this.boardSize,
    required this.hostWins,
    required this.guestWins,
    required this.draws,
    required this.finalWinnerUid,
    required this.finalStatus,
    this.completedAt,
  });

  final String matchId;
  final String roomId;
  final List<String> players;
  final Map<String, String> playerNames;
  final String gameMode;
  final int boardSize;
  final int hostWins;
  final int guestWins;
  final int draws;
  final String finalWinnerUid;
  final String finalStatus;
  final DateTime? completedAt;

  factory MatchSummary.fromFirestore(
    QueryDocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data();
    final rawNames = data['playerNames'];
    final names = <String, String>{};
    if (rawNames is Map) {
      for (final e in rawNames.entries) {
        names[e.key.toString()] = e.value.toString();
      }
    }
    return MatchSummary(
      matchId: doc.id,
      roomId: data['roomId'] as String? ?? '',
      players: (data['players'] as List? ?? const [])
          .map((e) => e.toString())
          .toList(growable: false),
      playerNames: names,
      gameMode: data['gameMode'] as String? ?? 'classic',
      boardSize: (data['boardSize'] as num?)?.toInt() ?? 3,
      hostWins: (data['hostWins'] as num?)?.toInt() ?? 0,
      guestWins: (data['guestWins'] as num?)?.toInt() ?? 0,
      draws: (data['draws'] as num?)?.toInt() ?? 0,
      finalWinnerUid: data['finalWinnerUid'] as String? ?? '',
      finalStatus: data['finalStatus'] as String? ?? 'won',
      completedAt: data['completedAt'] is Timestamp
          ? (data['completedAt'] as Timestamp).toDate()
          : null,
    );
  }
}
