import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:melow_tic_tac_toe/core/services/preferences_controller.dart';
import 'package:melow_tic_tac_toe/data/repositories/voice_call_repository.dart';
import 'package:melow_tic_tac_toe/domain/game_engine.dart';
import 'package:melow_tic_tac_toe/domain/models/game_room.dart';
import 'package:melow_tic_tac_toe/domain/models/group_models.dart';
import 'package:melow_tic_tac_toe/domain/models/social_models.dart';
import 'package:melow_tic_tac_toe/domain/models/user_profile.dart';
import 'package:melow_tic_tac_toe/ui/core/app_theme.dart';
import 'package:melow_tic_tac_toe/ui/core/widgets/emoji_picker_grid.dart';
import 'package:melow_tic_tac_toe/ui/features/about/about_screen.dart';
import 'package:melow_tic_tac_toe/ui/features/chat/call_history_view.dart';
import 'package:melow_tic_tac_toe/ui/features/room/widgets/blitz_timer_bar.dart';
import 'package:melow_tic_tac_toe/ui/features/room/widgets/game_board.dart';
import 'package:melow_tic_tac_toe/ui/features/room/widgets/scoreboard_card.dart';
import 'package:melow_tic_tac_toe/ui/features/sharing/victory_card_sheet.dart';

void main() {
  testWidgets('GameBoard renders marks and triggers callback on empty cell tap', (
    WidgetTester tester,
  ) async {
    int? tappedIndex;
    const board = [
      'h', '', '',
      '', 'g', '',
      '', '', '',
    ];

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: GameBoard(
            size: 3,
            board: board,
            emojiForSide: (s) => s == 'h' ? '❌' : '⭕',
            canPlay: true,
            onCellTap: (index) => tappedIndex = index,
          ),
        ),
      ),
    );

    expect(find.text('❌'), findsOneWidget);
    expect(find.text('⭕'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Cell 2, empty'));
    await tester.pump();
    expect(tappedIndex, 1);

    tappedIndex = null;
    await tester.tap(find.bySemanticsLabel('Cell 1, ❌'));
    await tester.pump();
    expect(tappedIndex, isNull);
  });

  testWidgets('ScoreboardCard displays players, scores, BO format and Blitz badge', (
    WidgetTester tester,
  ) async {
    const room = GameRoom(
      code: 'ABC234',
      hostId: 'uid-host',
      guestId: 'uid-guest',
      hostName: 'Minosh',
      guestName: 'Alex',
      hostEmoji: '🔥',
      guestEmoji: '🚀',
      size: 4,
      bestOf: 5,
      gameMode: GameMode.blitz,
      status: 'playing',
      board: [
        '', '', '', '',
        '', '', '', '',
        '', '', '', '',
        '', '', '', '',
      ],
      turn: 'h',
      round: 3,
      roundDone: false,
      hostWins: 2,
      guestWins: 1,
      draws: 1,
      lastResult: '',
      champion: '',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: const Scaffold(
          body: ScoreboardCard(room: room, currentUid: 'uid-host'),
        ),
      ),
    );

    expect(find.text('Minosh (You)'), findsOneWidget);
    expect(find.text('Alex'), findsOneWidget);
    expect(find.text('BO5'), findsOneWidget);
    expect(find.text('4×4'), findsOneWidget);
    expect(find.text('Blitz (5s)'), findsOneWidget);
    expect(find.text('2 - 1'), findsOneWidget);
    expect(find.text('Draws: 1'), findsOneWidget);
  });

  testWidgets('EmojiPickerGrid includes Boy, Girl and Funny emojis', (
    WidgetTester tester,
  ) async {
    String selected = '❌';
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => EmojiPickerGrid(
              selectedEmoji: selected,
              onSelected: (e) => setState(() => selected = e),
            ),
          ),
        ),
      ),
    );

    // Filter to People category -> verify Boy & Girl emojis exist and can be selected
    await tester.tap(find.text('People'));
    await tester.pump();
    expect(find.text('👦'), findsOneWidget);
    expect(find.text('👧'), findsOneWidget);
    await tester.tap(find.text('👧'));
    await tester.pump();
    expect(selected, '👧');

    // Filter to Funny category -> verify funny emojis exist
    await tester.tap(find.text('Funny'));
    await tester.pump();
    expect(find.text('🤡'), findsOneWidget);
    expect(find.text('🤣'), findsOneWidget);
  });

  testWidgets('VictoryCardSheet hides opponent name when privacy toggle is on', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: const Scaffold(
          body: SingleChildScrollView(
            child: VictoryCardSheet(
              winnerName: 'Minosh',
              winnerAvatar: 'astro',
              opponentName: 'SecretOpponent',
              scoreText: '2 - 0',
              gameMode: GameMode.blitz,
              boardSize: 3,
              isTournamentChampion: true,
            ),
          ),
        ),
      ),
    );

    expect(find.text('CHAMPION!'), findsOneWidget);
    expect(find.text('vs SecretOpponent'), findsOneWidget);
    expect(find.text('Developed at Melow Labs'), findsOneWidget);

    await tester.tap(find.text('Hide opponent nickname'));
    await tester.pump();
    expect(find.text('vs SecretOpponent'), findsNothing);
  });

  testWidgets('BlitzTimerBar fires onExpired once when deadline passes', (
    WidgetTester tester,
  ) async {
    int expiredCount = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: BlitzTimerBar(
            deadline: DateTime.now().subtract(const Duration(seconds: 1)),
            round: 1,
            turnKey: '1-h-0',
            active: true,
            isMyTurn: true,
            onExpired: () => expiredCount++,
          ),
        ),
      ),
    );

    await tester.pump(const Duration(milliseconds: 250));
    expect(expiredCount, 1);
  });

  testWidgets('ListTile with trailing FilledButton never crushes title vertically', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: SizedBox(
            width: 360,
            child: ListTile(
              title: const Text('Player_9C1F'),
              subtitle: const Text('Favorite mark: ❌'),
              trailing: FilledButton.tonal(
                onPressed: () {},
                child: const Text('Add'),
              ),
            ),
          ),
        ),
      ),
    );

    final titleSize = tester.getSize(find.text('Player_9C1F'));
    expect(titleSize.width, greaterThan(100));
    expect(titleSize.height, lessThan(40));
  });

  test('DirectChatMessage identifies call logs via msgType or prefix', () {
    const callLog = DirectChatMessage(
      id: 'm1',
      senderUid: 'u1',
      senderName: 'Minosh',
      text: '📞 Voice call • 01:24',
      msgType: 'call',
    );
    const legacyCallLog = DirectChatMessage(
      id: 'm2',
      senderUid: 'u1',
      senderName: 'Minosh',
      text: '📞 Missed voice call',
    );
    const regularMsg = DirectChatMessage(
      id: 'm3',
      senderUid: 'u1',
      senderName: 'Minosh',
      text: 'Ready for a rematch?',
    );

    expect(callLog.isCallLog, isTrue);
    expect(legacyCallLog.isCallLog, isTrue);
    expect(regularMsg.isCallLog, isFalse);
  });

  test('DirectChatSummary tracks exact per-user unread counts & legacy fallback', () {
    const summary = DirectChatSummary(
      chatId: 'u1_u2',
      participants: ['u1', 'u2'],
      lastMessage: 'Hello!',
      lastSenderUid: 'u1',
      lastSenderName: 'Minosh',
      unreadBy: ['u2'],
      unreadCounts: {'u1': 0, 'u2': 4},
    );
    const legacy = DirectChatSummary(
      chatId: 'u1_u2',
      participants: ['u1', 'u2'],
      lastMessage: 'Hi',
      lastSenderUid: 'u1',
      unreadBy: ['u2'],
    );
    expect(summary.unreadCountFor('u2'), 4);
    expect(summary.unreadCountFor('u1'), 0);
    expect(summary.otherParticipantUid('u1'), 'u2');
    expect(legacy.unreadCountFor('u2'), 1);
  });

  test('BlockedUserEntry stores blockedUid, nickname and avatarId', () {
    const entry = BlockedUserEntry(
      blockedUid: 'u_blocked',
      nickname: 'RivalPlayer',
      avatarId: 'panda',
    );
    expect(entry.blockedUid, 'u_blocked');
    expect(entry.nickname, 'RivalPlayer');
    expect(entry.avatarId, 'panda');
  });

  test('UserProfile enforces Public, Friends Only, Private and global hide flags', () {
    const publicProfile = UserProfile(
      uid: 'abcd1234',
      nickname: 'Minosh',
      avatarId: 'fox',
      photoBase64: 'base64photo',
      preferredEmoji: '🔥',
      friendCode: 'MELOW123',
      publicProfileEnabled: true,
      leaderboardOptIn: true,
      profileVisibility: ProfileVisibility.public,
    );
    expect(publicProfile.defaultSystemNickname, 'Player_ABCD');
    expect(publicProfile.globalDisplayNickname, 'Minosh');
    expect(publicProfile.globalDisplayPhotoBase64, 'base64photo');

    const friendsOnlyProfile = UserProfile(
      uid: 'abcd1234',
      nickname: 'Minosh',
      avatarId: 'fox',
      photoBase64: 'base64photo',
      preferredEmoji: '🔥',
      friendCode: 'MELOW123',
      publicProfileEnabled: false,
      leaderboardOptIn: true,
      profileVisibility: ProfileVisibility.friends,
    );
    expect(friendsOnlyProfile.globalDisplayNickname, 'Player_ABCD');
    expect(friendsOnlyProfile.globalDisplayPhotoBase64, isNull);
    expect(friendsOnlyProfile.friendsDisplayNickname, 'Minosh');
    expect(friendsOnlyProfile.friendsDisplayPhotoBase64, 'base64photo');

    const privateProfile = UserProfile(
      uid: 'abcd1234',
      nickname: 'Minosh',
      avatarId: 'fox',
      photoBase64: 'base64photo',
      preferredEmoji: '🔥',
      friendCode: 'MELOW123',
      publicProfileEnabled: false,
      leaderboardOptIn: false,
      profileVisibility: ProfileVisibility.private,
    );
    expect(privateProfile.globalDisplayNickname, 'Player_ABCD');
    expect(privateProfile.globalDisplayPhotoBase64, isNull);
    expect(privateProfile.friendsDisplayNickname, 'Player_ABCD');
    expect(privateProfile.friendsDisplayPhotoBase64, isNull);
  });

  test('GameEngine.sanitizeEmoji converts unsupported device emojis to universal emojis', () {
    expect(GameEngine.sanitizeEmoji('🩵'), '💙');
    expect(GameEngine.sanitizeEmoji('🫣'), '🙈');
    expect(GameEngine.sanitizeEmoji('🥷'), '🤖');
    expect(GameEngine.sanitizeEmoji('🥸'), '😎');
    expect(
      GameEngine.sanitizeEmoji('🩵', avoidSameAs: '💙'),
      isNot('💙'),
    );
    for (final emoji in emojiChoices) {
      expect(GameEngine.sanitizeEmoji(emoji), emoji);
    }
  });

  test('DirectChatMessage supports per-user deletedFor and DirectChatSummary supports clearedAtBy', () {
    const msg = DirectChatMessage(
      id: 'm1',
      senderUid: 'u1',
      senderName: 'Minosh',
      text: 'Secret message',
      deletedFor: ['u2'],
    );
    expect(msg.isDeletedFor('u2'), isTrue);
    expect(msg.isDeletedFor('u1'), isFalse);

    final summary = DirectChatSummary(
      chatId: 'u1_u2',
      participants: const ['u1', 'u2'],
      lastMessage: 'Hello there',
      lastSenderUid: 'u1',
      unreadBy: const [],
      lastMessageAt: DateTime(2026, 11, 24, 10, 0),
      clearedAtBy: {'u1': DateTime(2026, 11, 24, 10, 5)},
    );
    expect(summary.visibleLastMessageFor('u1'), '');
    expect(summary.visibleLastMessageFor('u2'), 'Hello there');
  });

  test('VoiceCallSession supports video call metadata, camera/mic states, busy status & upgrade state', () {
    const videoSession = VoiceCallSession(
      callId: 'vcall_1',
      callerUid: 'u1',
      calleeUid: 'u2',
      callerName: 'Alice',
      callerAvatar: 'fox',
      calleeName: 'Bob',
      calleeAvatar: 'panda',
      status: 'active',
      callType: 'video',
      callerCameraOn: true,
      calleeCameraOn: false,
      callerMicMuted: false,
      calleeMicMuted: true,
      videoUpgradeState: 'accepted',
      videoUpgradeRequesterUid: 'u1',
      videoQuality: 'high',
    );
    expect(videoSession.isVideoCall, isTrue);
    expect(videoSession.isActive, isTrue);
    expect(videoSession.isTerminal, isFalse);
    expect(videoSession.peerCameraOnFor('u1'), isFalse);
    expect(videoSession.peerCameraOnFor('u2'), isTrue);
    expect(videoSession.peerMicMutedFor('u1'), isTrue);
    expect(videoSession.peerMicMutedFor('u2'), isFalse);
    expect(videoSession.videoQuality, 'high');

    const busySession = VoiceCallSession(
      callId: 'vcall_2',
      callerUid: 'u1',
      calleeUid: 'u2',
      callerName: 'Alice',
      callerAvatar: 'fox',
      calleeName: 'Bob',
      status: 'busy',
      callType: 'video',
    );
    expect(busySession.isTerminal, isTrue);
    expect(busySession.isActive, isFalse);
  });

  test('DirectChatMessage detects both voice and video call log summaries', () {
    const voiceLog = DirectChatMessage(
      id: 'm_voice',
      senderUid: 'u1',
      senderName: 'Alice',
      text: '📞 Voice call • 02:15',
      msgType: 'call',
    );
    const videoLog = DirectChatMessage(
      id: 'm_video',
      senderUid: 'u1',
      senderName: 'Alice',
      text: '📹 Video call • 04:30',
      msgType: 'text',
    );
    expect(voiceLog.isCallLog, isTrue);
    expect(videoLog.isCallLog, isTrue);
  });

  test('PreferencesController persists and resolves v4.1.0 video call settings', () async {
    final prefs = PreferencesController();
    expect(prefs.defaultFrontCamera, isTrue);
    expect(prefs.preferredVideoQuality, 'auto');
    expect(prefs.joinVideoCameraOff, isFalse);
    expect(prefs.pipEnabled, isTrue);
    expect(prefs.mobileDataSaver, isFalse);
    expect(prefs.whoCanVideoCallMe, 'friends');
    expect(prefs.effectiveVideoQuality, 'auto');

    await prefs.setDefaultFrontCamera(false);
    await prefs.setPreferredVideoQuality('high');
    await prefs.setJoinVideoCameraOff(true);
    await prefs.setPipEnabled(false);
    await prefs.setWhoCanVideoCallMe('nobody');
    expect(prefs.defaultFrontCamera, isFalse);
    expect(prefs.preferredVideoQuality, 'high');
    expect(prefs.effectiveVideoQuality, 'high');
    expect(prefs.joinVideoCameraOff, isTrue);
    expect(prefs.pipEnabled, isFalse);
    expect(prefs.whoCanVideoCallMe, 'nobody');

    // Mobile Data Saver overrides effectiveVideoQuality to data_saver
    await prefs.setMobileDataSaver(true);
    expect(prefs.effectiveVideoQuality, 'data_saver');

    final map = prefs.toMap();
    final hydrated = PreferencesController();
    hydrated.applyCloudPreferences(map);
    expect(hydrated.defaultFrontCamera, isFalse);
    expect(hydrated.preferredVideoQuality, 'high');
    expect(hydrated.joinVideoCameraOff, isTrue);
    expect(hydrated.pipEnabled, isFalse);
    expect(hydrated.mobileDataSaver, isTrue);
    expect(hydrated.whoCanVideoCallMe, 'nobody');
  });

  test('GroupActiveCall enforces 5-participant limit, tracks independent states, video/mic & host transfer', () {
    const call = GroupActiveCall(
      callSessionId: 'gvcall_100',
      initiatorUid: 'u1',
      initiatorName: 'Alice',
      status: 'active',
      activeMemberUids: ['u1', 'u2', 'u3', 'u4', 'u5'],
      callType: 'video',
      hostUid: 'u2',
      invitedUids: ['u1', 'u2', 'u3', 'u4', 'u5'],
      participantStates: {
        'u1': 'connected',
        'u2': 'connected',
        'u3': 'reconnecting',
        'u4': 'connected',
        'u5': 'connected',
      },
      cameraOnByUid: {'u1': true, 'u2': false, 'u3': true},
      micMutedByUid: {'u1': false, 'u2': true},
      videoUpgradeRequestedBy: 'u1',
    );

    expect(GroupActiveCall.maxParticipants, 5);
    expect(call.isVideoCall, isTrue);
    expect(call.isOngoing, isTrue);
    expect(call.isFull, isTrue);
    expect(call.effectiveHostUid, 'u2');
    expect(call.isCameraOnFor('u1'), isTrue);
    expect(call.isCameraOnFor('u2'), isFalse);
    expect(call.isMicMutedFor('u2'), isTrue);
    expect(call.stateFor('u3'), 'reconnecting');

    final roundTrip = GroupActiveCall.fromMap(call.toMap());
    expect(roundTrip.callSessionId, 'gvcall_100');
    expect(roundTrip.isVideoCall, isTrue);
    expect(roundTrip.effectiveHostUid, 'u2');
    expect(roundTrip.activeMemberUids.length, 5);
    expect(roundTrip.stateFor('u3'), 'reconnecting');
    expect(roundTrip.videoUpgradeRequestedBy, 'u1');
  });

  test('CallMediaConnectionState and CallHistoryFilter expose all required v4.2.0 states and filters', () {
    expect(
      CallMediaConnectionState.values.map((s) => s.name),
      containsAll([
        'ringing',
        'connecting',
        'establishingVideo',
        'audioConnected',
        'videoConnected',
        'reconnecting',
        'videoUnavailable',
        'ended',
      ]),
    );
    expect(
      CallHistoryFilter.values.map((f) => f.label),
      containsAll(['All Calls', 'Missed', 'Voice', 'Video', 'Group Calls']),
    );
  });

  test('v4.2.1 defaults voice calls to earpiece (speaker OFF) and shows in_call friends as Online', () {
    final prefs = PreferencesController();
    expect(prefs.defaultCallSpeaker, isFalse);

    final onCallFriend = UserProfile(
      uid: 'u_friend',
      nickname: 'Chathuni',
      avatarId: 'rocket',
      preferredEmoji: '❌',
      friendCode: 'MELOW1',
      publicProfileEnabled: true,
      leaderboardOptIn: true,
      presenceStatus: 'in_call',
      lastSeenAt: DateTime.now(),
      showOnlineStatus: true,
      showLastSeen: true,
    );
    expect(onCallFriend.formattedPresenceLabel, '🟢 Online');
  });

  testWidgets('AboutScreen shows v4.2.1 branding and Melow Labs credit', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.dark(), home: const AboutScreen()),
    );
    expect(find.text('Melow Tic Tac Toe'), findsOneWidget);
    expect(find.text('Version 4.2.1 (Build 26)'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Developed at Melow Labs'),
      200,
    );
    expect(find.text('Developed at Melow Labs'), findsOneWidget);
  });
}
