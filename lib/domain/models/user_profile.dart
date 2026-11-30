import 'package:cloud_firestore/cloud_firestore.dart';

import '../game_engine.dart';

/// Visibility scope for the player's profile (including profile picture & name).
enum ProfileVisibility {
  public('public', 'Public', 'Visible to everyone & global rankings'),
  friends('friends', 'Friends Only', 'Visible only to your friends; hidden globally'),
  private('private', 'Private', 'Hidden from everyone; shows default system name');

  const ProfileVisibility(this.id, this.label, this.description);
  final String id;
  final String label;
  final String description;

  static ProfileVisibility fromId(String? raw, {bool fallbackPublic = true}) {
    switch (raw) {
      case 'public':
        return ProfileVisibility.public;
      case 'friends':
        return ProfileVisibility.friends;
      case 'private':
        return ProfileVisibility.private;
      default:
        return fallbackPublic
            ? ProfileVisibility.public
            : ProfileVisibility.friends;
    }
  }
}

/// Player profile stored at `users/{uid}`.
class UserProfile {
  const UserProfile({
    required this.uid,
    required this.nickname,
    required this.avatarId,
    this.photoBase64,
    required this.preferredEmoji,
    required this.friendCode,
    required this.publicProfileEnabled,
    required this.leaderboardOptIn,
    this.profileVisibility = ProfileVisibility.public,
    this.hidePhotoGlobally = false,
    this.hideNameGlobally = false,
    this.allowGlobalFriendRequests = true,
    this.registeredUsername,
    this.presenceStatus = 'online',
    this.lastSeenAt,
    this.showOnlineStatus = true,
    this.showLastSeen = true,
    this.createdAt,
    this.updatedAt,
  });

  final String uid;
  final String nickname;
  final String avatarId;
  final String? photoBase64;
  final String preferredEmoji;
  final String friendCode;
  final bool publicProfileEnabled;
  final bool leaderboardOptIn;
  final ProfileVisibility profileVisibility;
  final bool hidePhotoGlobally;
  final bool hideNameGlobally;
  final bool allowGlobalFriendRequests;
  final String? registeredUsername;
  final String presenceStatus; // 'online' | 'in_game' | 'in_call' | 'busy' | 'offline'
  final DateTime? lastSeenAt;
  final bool showOnlineStatus;
  final bool showLastSeen;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  /// Human-readable presence / last seen label respecting user's privacy settings.
  String get formattedPresenceLabel {
    if (isPrivate) return 'Offline';
    final effectiveLastSeen = lastSeenAt ?? updatedAt;
    final isRecent = effectiveLastSeen != null &&
        DateTime.now().difference(effectiveLastSeen).inMinutes < 5;

    if (showOnlineStatus && isRecent && presenceStatus != 'offline') {
      switch (presenceStatus) {
        case 'in_game':
          return '🎮 In a game';
        case 'in_call':
          return '📞 In a voice call';
        case 'busy':
          return '⛔ Busy';
        default:
          return '🟢 Online';
      }
    }
    if (showLastSeen && effectiveLastSeen != null) {
      final diff = DateTime.now().difference(effectiveLastSeen);
      if (diff.inMinutes < 1) return 'Last seen just now';
      if (diff.inMinutes < 60) return 'Last seen ${diff.inMinutes}m ago';
      if (diff.inHours < 24) return 'Last seen ${diff.inHours}h ago';
      return 'Last seen ${effectiveLastSeen.day}/${effectiveLastSeen.month}';
    }
    return 'Offline';
  }

  bool get isRegisteredAccount =>
      registeredUsername != null && registeredUsername!.trim().isNotEmpty;

  bool get hasCustomPhoto => photoBase64 != null && photoBase64!.isNotEmpty;

  static String defaultSystemNicknameFor(String uid) {
    final clean = uid.trim();
    final suffix = clean.length >= 4
        ? clean.substring(0, 4).toUpperCase()
        : clean.toUpperCase().padRight(4, '0');
    return 'Player_$suffix';
  }

  String get defaultSystemNickname => defaultSystemNicknameFor(uid);

  bool get isPublic => profileVisibility == ProfileVisibility.public;
  bool get isFriendsOnly => profileVisibility == ProfileVisibility.friends;
  bool get isPrivate => profileVisibility == ProfileVisibility.private;

  /// Effective nickname allowed to be shown globally (Leaderboards / non-friends).
  String get globalDisplayNickname =>
      (!isPublic || hideNameGlobally) ? defaultSystemNickname : nickname;

  /// Effective avatar ID allowed to be shown globally.
  String get globalDisplayAvatarId =>
      (!isPublic || hidePhotoGlobally) ? 'astro' : avatarId;

  /// Effective gallery photo allowed to be shown globally.
  String? get globalDisplayPhotoBase64 =>
      (!isPublic || hidePhotoGlobally) ? null : photoBase64;

  /// Effective nickname allowed to be shown to accepted friends.
  String get friendsDisplayNickname =>
      isPrivate ? defaultSystemNickname : nickname;

  /// Effective avatar ID allowed to be shown to accepted friends.
  String get friendsDisplayAvatarId => isPrivate ? 'astro' : avatarId;

  /// Effective gallery photo allowed to be shown to accepted friends.
  String? get friendsDisplayPhotoBase64 => isPrivate ? null : photoBase64;

  factory UserProfile.fromFirestore(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data() ?? const <String, dynamic>{};
    final pubEnabled = data['publicProfileEnabled'] != false;
    final vis = ProfileVisibility.fromId(
      data['profileVisibility'] as String?,
      fallbackPublic: pubEnabled,
    );
    return UserProfile(
      uid: doc.id,
      nickname: data['nickname'] as String? ?? defaultSystemNicknameFor(doc.id),
      avatarId: data['avatarId'] as String? ?? 'astro',
      photoBase64: data['photoBase64'] as String?,
      preferredEmoji: GameEngine.sanitizeEmoji(
        data['preferredEmoji'] as String?,
        fallback: '❌',
      ),
      friendCode: data['friendCode'] as String? ?? '',
      publicProfileEnabled: vis == ProfileVisibility.public && pubEnabled,
      leaderboardOptIn: data['leaderboardOptIn'] != false,
      profileVisibility: vis,
      hidePhotoGlobally: data['hidePhotoGlobally'] == true,
      hideNameGlobally: data['hideNameGlobally'] == true,
      allowGlobalFriendRequests: data['allowGlobalFriendRequests'] != false,
      registeredUsername: data['registeredUsername'] as String?,
      presenceStatus: data['presenceStatus'] as String? ?? 'online',
      lastSeenAt: data['lastSeenAt'] is Timestamp
          ? (data['lastSeenAt'] as Timestamp).toDate()
          : null,
      showOnlineStatus: data['showOnlineStatus'] != false,
      showLastSeen: data['showLastSeen'] != false,
      createdAt: data['createdAt'] is Timestamp
          ? (data['createdAt'] as Timestamp).toDate()
          : null,
      updatedAt: data['updatedAt'] is Timestamp
          ? (data['updatedAt'] as Timestamp).toDate()
          : null,
    );
  }
}

/// Verified player stats stored at `stats/{uid}`.
class PlayerStats {
  const PlayerStats({
    this.gamesPlayed = 0,
    this.wins = 0,
    this.losses = 0,
    this.draws = 0,
    this.tournamentsWon = 0,
    this.currentStreak = 0,
    this.bestStreak = 0,
    this.blitzWins = 0,
    this.megaWins = 0,
    this.trophyCount = 0,
  });

  final int gamesPlayed;
  final int wins;
  final int losses;
  final int draws;
  final int tournamentsWon;
  final int currentStreak;
  final int bestStreak;
  final int blitzWins;
  final int megaWins;
  final int trophyCount;

  double get winRate => gamesPlayed == 0 ? 0.0 : (wins / gamesPlayed) * 100.0;

  int get level => 1 + (wins ~/ 3) + (tournamentsWon * 2);

  String get rankBadge {
    if (tournamentsWon >= 10 || wins >= 50) return '👑 Melow Legend';
    if (tournamentsWon >= 3 || wins >= 25) return '💎 Grand Master';
    if (wins >= 10) return '🔥 Strategist';
    if (wins >= 3) return '⭐ Rising Challenger';
    return '🎮 Rookie';
  }

  factory PlayerStats.fromFirestore(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data();
    if (data == null) return const PlayerStats();
    return PlayerStats(
      gamesPlayed: (data['gamesPlayed'] as num?)?.toInt() ?? 0,
      wins: (data['wins'] as num?)?.toInt() ?? 0,
      losses: (data['losses'] as num?)?.toInt() ?? 0,
      draws: (data['draws'] as num?)?.toInt() ?? 0,
      tournamentsWon: (data['tournamentsWon'] as num?)?.toInt() ?? 0,
      currentStreak: (data['currentStreak'] as num?)?.toInt() ?? 0,
      bestStreak: (data['bestStreak'] as num?)?.toInt() ?? 0,
      blitzWins: (data['blitzWins'] as num?)?.toInt() ?? 0,
      megaWins: (data['megaWins'] as num?)?.toInt() ?? 0,
      trophyCount: (data['trophyCount'] as num?)?.toInt() ?? 0,
    );
  }
}

class UserAchievement {
  const UserAchievement({
    required this.achievementId,
    required this.progress,
    required this.verified,
    this.unlockedAt,
  });

  final String achievementId;
  final int progress;
  final bool verified;
  final DateTime? unlockedAt;

  bool get isUnlocked => unlockedAt != null && verified;

  factory UserAchievement.fromFirestore(
    QueryDocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data();
    return UserAchievement(
      achievementId: data['achievementId'] as String? ?? doc.id,
      progress: (data['progress'] as num?)?.toInt() ?? 0,
      verified: data['verified'] == true,
      unlockedAt: data['unlockedAt'] is Timestamp
          ? (data['unlockedAt'] as Timestamp).toDate()
          : null,
    );
  }
}

class UserTrophy {
  const UserTrophy({
    required this.trophyId,
    required this.matchId,
    required this.title,
    this.awardedAt,
  });

  final String trophyId;
  final String matchId;
  final String title;
  final DateTime? awardedAt;

  factory UserTrophy.fromFirestore(
    QueryDocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data();
    return UserTrophy(
      trophyId: data['trophyId'] as String? ?? doc.id,
      matchId: data['matchId'] as String? ?? '',
      title: data['title'] as String? ?? 'Melow Cup',
      awardedAt: data['awardedAt'] is Timestamp
          ? (data['awardedAt'] as Timestamp).toDate()
          : null,
    );
  }
}
