import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../../../core/services/app_services.dart';
import '../../../core/services/push_notification_service.dart';
import '../../../core/services/sound_service.dart';
import '../../../domain/models/social_models.dart';
import '../../../main.dart';
import '../../core/app_theme.dart';
import '../../core/widgets/live_user_avatar.dart';
import '../chat/friend_chat_screen.dart';
import '../chat/incoming_call_screen.dart';
import '../chat/video_call_screen.dart';
import '../chat/voice_call_screen.dart';
import '../friends/friends_page.dart';
import '../groups/group_detail_screen.dart';
import '../groups/group_video_call_screen.dart';
import '../groups/group_voice_call_screen.dart';
import '../home/home_page.dart';
import '../leaderboard/leaderboard_page.dart';
import '../profile/profile_page.dart';
import '../trophies/trophies_page.dart';

/// Main 5-tab navigation shell with live Android notifications for messages & calls,
/// global incoming voice call banner, and exact unread message count badges.
class MainShell extends StatefulWidget {
  const MainShell({super.key, required this.services});

  final AppServices services;

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> with WidgetsBindingObserver {
  int _index = 0;
  bool _appInForeground = true;

  StreamSubscription<List<DirectChatSummary>>? _chatNotifSub;
  StreamSubscription<List<VoiceCallSession>>? _callNotifSub;
  StreamSubscription<List<FriendRequest>>? _friendReqNotifSub;
  StreamSubscription<List<FriendChallenge>>? _challengeNotifSub;
  StreamSubscription<User?>? _authSub;
  String _activeUid = '';

  bool _chatsSeeded = false;
  bool _reqsSeeded = false;
  bool _challengesSeeded = false;
  final Map<String, DateTime?> _lastNotifiedMsgAt = <String, DateTime?>{};
  final Set<String> _activeRingingCallIds = <String>{};
  final Set<String> _notifiedRequestIds = <String>{};
  final Set<String> _notifiedChallengeIds = <String>{};
  final Set<String> _handledCallAnswerIds = <String>{};
  String? _activeIncomingScreenCallId;
  final ValueNotifier<int> _friendsSubTabNotifier = ValueNotifier<int>(0);

  // Compact In-App Message Banner state (Part B.15)
  String? _inAppBannerSender;
  String? _inAppBannerText;
  String? _inAppBannerFriendUid;
  Timer? _inAppBannerTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _activeUid = widget.services.game.maybeCurrentUid ?? '';
    _initNotifications();
    _authSub = FirebaseAuth.instance.authStateChanges().listen((user) {
      final nextUid = user?.uid ?? '';
      if (nextUid.isNotEmpty && nextUid != _activeUid) {
        _activeUid = nextUid;
        _chatNotifSub?.cancel();
        _callNotifSub?.cancel();
        _friendReqNotifSub?.cancel();
        _challengeNotifSub?.cancel();
        _chatsSeeded = false;
        _reqsSeeded = false;
        _challengesSeeded = false;
        _lastNotifiedMsgAt.clear();
        _activeRingingCallIds.clear();
        _notifiedRequestIds.clear();
        _notifiedChallengeIds.clear();
        LiveUserProfileBuilder.cache.clear();
        _initNotifications();
        if (mounted) setState(() {});
      }
    });
  }

  Future<void> _initNotifications() async {
    await PushNotificationService.requestPermission();
    if (!mounted) return;
    final uid = widget.services.game.currentUid;
    // Start native Android background service (MelowRealtimeAlertService) with our current UID
    // so incoming calls & messages ring and pop up even while the phone is locked or in another app!
    await PushNotificationService.startBackgroundKeepAlive(uid: uid);
    if (!mounted) return;

    // Update user presence to Online
    widget.services.profile.updatePresenceStatus(
      widget.services.callController.hasActiveSession ? 'in_call' : 'online',
      showOnlineStatus: widget.services.preferences.showOnlineStatus,
      showLastSeen: widget.services.preferences.showLastSeen,
    );

    PushNotificationService.setOnAnswerCallFromNotification((callId) {
      _openCallByIdFromNotification(callId, autoAnswer: true);
    });
    PushNotificationService.setOnNotificationNavigation((navEvent) {
      _handleNotificationDeepLink(navEvent);
    });

    final pendingCallId =
        await PushNotificationService.consumePendingAutoAnswerCallId();
    if (pendingCallId != null && pendingCallId.isNotEmpty) {
      _openCallByIdFromNotification(pendingCallId, autoAnswer: true);
    }
    final pendingNav =
        await PushNotificationService.consumePendingNavigationEvent();
    if (pendingNav != null) {
      _handleNotificationDeepLink(pendingNav);
    }

    _chatNotifSub = widget.services.chat.watchUserChats(uid).listen((chats) {
      if (!_chatsSeeded) {
        _chatsSeeded = true;
        for (final c in chats) {
          _lastNotifiedMsgAt[c.chatId] = c.lastMessageAt;
          if (c.isUnreadFor(uid)) {
            // Acknowledge delivery of unread messages received while offline
            widget.services.chat.acknowledgeChatDelivered(c.chatId);
          }
        }
        return;
      }

      for (final c in chats) {
        final prevAt = _lastNotifiedMsgAt[c.chatId];
        final nextAt = c.lastMessageAt;
        final isNewer =
            nextAt != null && (prevAt == null || nextAt.isAfter(prevAt));
        if (!isNewer) continue;
        _lastNotifiedMsgAt[c.chatId] = nextAt;

        if (c.lastSenderUid == uid || !c.isUnreadFor(uid)) continue;

        // Immediately acknowledge Delivery to recipient's device (Double Grey Ticks!)
        widget.services.chat.acknowledgeChatDelivered(c.chatId);

        if (c.isMutedFor(uid)) continue;

        final otherUid = c.otherParticipantUid(uid);
        final viewingThisChat = _appInForeground &&
            PushNotificationService.activeChatFriendUid == otherUid;
        if (viewingThisChat) continue;

        final sender =
            c.lastSenderName.isNotEmpty ? c.lastSenderName : 'New Message';
        final hidePreview =
            !widget.services.preferences.messagePreviewEnabled;

        // Post native heads-up notification with Direct Reply & Mark as Read
        PushNotificationService.showMessageNotification(
          chatId: c.chatId,
          senderName: sender,
          messagePreview: c.lastMessage,
          unreadCount: c.unreadCountFor(uid),
          friendUid: otherUid,
          hidePreview: hidePreview,
        );

        // Show compact in-app notification banner if in foreground and allowed
        if (mounted &&
            _appInForeground &&
            widget.services.preferences.inGameMessageBanners) {
          _showInAppMessageBanner(
            senderName: sender,
            preview: hidePreview ? 'Sent you a message' : c.lastMessage,
            friendUid: otherUid,
          );
        }
      }
    });

    _callNotifSub =
        widget.services.voiceCall.watchIncomingCalls(uid).listen((calls) {
      final currentIds = calls.map((c) => c.callId).toSet();

      // Dismiss notifications for calls that stopped ringing.
      for (final oldId in _activeRingingCallIds.difference(currentIds)) {
        PushNotificationService.cancelCallNotification(oldId);
      }

      // Post high-priority Android call notification for newly ringing calls.
      for (final call in calls) {
        if (_activeRingingCallIds.add(call.callId)) {
          // If user is already in a different active call, reject new 1-on-1 call as 'busy'
          if (widget.services.callController.hasActiveSession &&
              widget.services.callController.callId != call.callId &&
              !call.isGroupCall) {
            widget.services.voiceCall.updateCallStatus(call.callId, 'busy');
            continue;
          }
          PushNotificationService.showCallNotification(
            callId: call.callId,
            callerUid: call.callerUid,
            callerName: call.callerName,
            isGroupCall: call.isGroupCall,
            groupName: call.groupName,
            groupId: call.groupId,
            isVideoCall: call.isVideoCall,
          );
        }
      }
      _activeRingingCallIds
        ..clear()
        ..addAll(currentIds);
    });

    // Live notifications for incoming Friend Requests!
    _friendReqNotifSub =
        widget.services.friends.watchIncomingRequests(uid).listen((requests) {
      if (!_reqsSeeded) {
        _reqsSeeded = true;
        for (final r in requests) {
          _notifiedRequestIds.add(r.id);
        }
        return;
      }
      for (final r in requests) {
        if (_notifiedRequestIds.add(r.id)) {
          widget.services.sound.play(SoundEffect.click);
          PushNotificationService.showMessageNotification(
            chatId: 'req_${r.id}',
            senderName: '👋 Friend Request',
            messagePreview: '${r.senderName} sent you a friend request!',
            unreadCount: 1,
          );
          if (mounted && _appInForeground) {
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(
                SnackBar(
                  content: Text('👋 ${r.senderName} sent you a friend request!'),
                  action: SnackBarAction(
                    label: 'View',
                    onPressed: () => _goToTab(1),
                  ),
                ),
              );
          }
        }
      }
    });

    // Live notifications for incoming Game Challenges!
    _challengeNotifSub = widget.services.friends
        .watchIncomingChallenges(uid)
        .listen((challenges) {
      if (!_challengesSeeded) {
        _challengesSeeded = true;
        for (final c in challenges) {
          _notifiedChallengeIds.add(c.id);
        }
        return;
      }
      for (final c in challenges) {
        if (_notifiedChallengeIds.add(c.id)) {
          widget.services.sound.play(SoundEffect.click);
          PushNotificationService.showMessageNotification(
            chatId: 'chal_${c.id}',
            senderName: '⚔️ Match Challenge',
            messagePreview:
                '${c.senderName} challenged you to a ${c.boardSize}×${c.boardSize} match!',
            unreadCount: 1,
          );
          if (mounted && _appInForeground) {
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(
                SnackBar(
                  content: Text(
                    '⚔️ ${c.senderName} challenged you to a match!',
                  ),
                  action: SnackBarAction(
                    label: 'View',
                    onPressed: () => _goToTab(1),
                  ),
                ),
              );
          }
        }
      }
    });
  }

  void _showInAppMessageBanner({
    required String senderName,
    required String preview,
    required String friendUid,
  }) {
    _inAppBannerTimer?.cancel();
    setState(() {
      _inAppBannerSender = senderName;
      _inAppBannerText = preview;
      _inAppBannerFriendUid = friendUid;
    });
    _inAppBannerTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) {
        setState(() => _inAppBannerSender = null);
      }
    });
  }

  Future<void> _handleNotificationDeepLink(
    Map<String, dynamic> navEvent,
  ) async {
    final action = navEvent['action'] as String? ?? '';
    final callId = navEvent['callId'] as String?;
    final friendUid = navEvent['friendUid'] as String?;
    final friendName = navEvent['friendName'] as String? ?? 'Friend';
    final groupId = navEvent['groupId'] as String?;

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final nav = melowRootNavigatorKey.currentState ?? Navigator.of(context);
      switch (action) {
        case 'answer_call':
          if (callId != null && callId.isNotEmpty) {
            await _openCallByIdFromNotification(callId, autoAnswer: true);
          }
          break;
        case 'view_call':
          if (widget.services.callController.hasActiveSession) {
            final ctrl = widget.services.callController;
            if (ctrl.isCallScreenVisible) {
              ctrl.expandCall();
              return;
            }
            ctrl.expandCall();
            if (ctrl.isGroupCall && ctrl.groupId != null) {
              nav.push(
                MaterialPageRoute(
                  builder: (_) => ctrl.isVideoCall
                      ? GroupVideoCallScreen(
                          services: widget.services,
                          groupId: ctrl.groupId!,
                          myName: ctrl.myName,
                          myAvatar: ctrl.myAvatar,
                        )
                      : GroupVoiceCallScreen(
                          services: widget.services,
                          groupId: ctrl.groupId!,
                          myName: ctrl.myName,
                          myAvatar: ctrl.myAvatar,
                        ),
                ),
              );
            } else if (ctrl.isVideoCall) {
              nav.push(
                MaterialPageRoute(
                  builder: (_) =>
                      VideoCallScreen.active(services: widget.services),
                ),
              );
            } else {
              nav.push(
                MaterialPageRoute(
                  builder: (_) =>
                      VoiceCallScreen.active(services: widget.services),
                ),
              );
            }
          } else if (callId != null && callId.isNotEmpty) {
            await _openCallByIdFromNotification(callId, autoAnswer: false);
          }
          break;
        case 'open_group':
          if (groupId != null && groupId.isNotEmpty) {
            nav.push(
              MaterialPageRoute(
                builder: (_) => GroupDetailScreen(
                  services: widget.services,
                  groupId: groupId,
                ),
              ),
            );
          }
          break;
        case 'open_chat':
          if (friendUid != null && friendUid.isNotEmpty) {
            nav.push(
              MaterialPageRoute(
                builder: (_) => FriendChatScreen(
                  services: widget.services,
                  friendUid: friendUid,
                  friendName: friendName,
                  friendAvatar: 'fox',
                ),
              ),
            );
          } else {
            _goToTab(1);
          }
          break;
        case 'open_invites':
          _goToTab(1);
          break;
      }
    });
  }

  Future<void> _openCallByIdFromNotification(
    String callId, {
    bool autoAnswer = true,
  }) async {
    if (callId.isEmpty) return;
    if (widget.services.callController.isCallIdTerminal(callId)) {
      await PushNotificationService.cancelCallNotification(callId);
      _showStaleCallMessageAndOpenHistory('This call has already ended.');
      return;
    }
    if (autoAnswer && !_handledCallAnswerIds.add(callId)) return;

    try {
      // CRITICAL FIX: fetch fresh from Firestore server (never rely on empty local cache!)
      final session = await widget.services.voiceCall.getCallById(callId);
      if (!mounted) return;
      if (session == null ||
          session.isTerminal ||
          (!session.isRinging && !session.isActive)) {
        await PushNotificationService.cancelCallNotification(callId);
        _handledCallAnswerIds.remove(callId);
        final msg = session?.status == 'missed'
            ? 'Missed ${session!.isVideoCall ? 'video' : 'voice'} call from ${session.callerName}'
            : 'This call has already ended.';
        _showStaleCallMessageAndOpenHistory(msg);
        return;
      }

      if (!autoAnswer) {
        // User tapped the incoming call notification body (or lock-screen full-screen intent)
        // -> open full-screen IncomingCallScreen directly with caller details, Accept & Decline!
        if (_activeIncomingScreenCallId == callId) return;
        _activeIncomingScreenCallId = callId;
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          if (!mounted) return;
          final nav =
              melowRootNavigatorKey.currentState ?? Navigator.of(context);
          await nav.push(
            MaterialPageRoute(
              builder: (_) => IncomingCallScreen(
                services: widget.services,
                session: session,
              ),
            ),
          );
          if (_activeIncomingScreenCallId == callId) {
            _activeIncomingScreenCallId = null;
          }
        });
        return;
      }

      // User pressed "Accept" directly on the notification -> cancel notification & connect immediately!
      await PushNotificationService.cancelCallNotification(callId);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final nav =
            melowRootNavigatorKey.currentState ?? Navigator.of(context);
        if (session.isGroupCall && session.groupId != null) {
          nav.push(
            MaterialPageRoute(
              builder: (_) => session.isVideoCall
                  ? GroupVideoCallScreen(
                      services: widget.services,
                      groupId: session.groupId!,
                      myName: session.calleeName,
                      myAvatar: 'astro',
                      incomingAlertCallId: session.callId,
                    )
                  : GroupVoiceCallScreen(
                      services: widget.services,
                      groupId: session.groupId!,
                      myName: session.calleeName,
                      myAvatar: 'astro',
                      incomingAlertCallId: session.callId,
                    ),
            ),
          );
        } else if (session.isRinging) {
          nav.push(
            MaterialPageRoute(
              builder: (_) => session.isVideoCall
                  ? VideoCallScreen.incoming(
                      services: widget.services,
                      session: session,
                    )
                  : VoiceCallScreen.incoming(
                      services: widget.services,
                      session: session,
                    ),
            ),
          );
        }
      });
    } catch (_) {
      _handledCallAnswerIds.remove(callId);
    }
  }

  void _showStaleCallMessageAndOpenHistory(String msg) {
    if (!mounted) return;
    _goToTab(1);
    _friendsSubTabNotifier.value = 2; // Recent Calls sub-tab
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appInForeground = state == AppLifecycleState.resumed;
    if (_appInForeground) {
      widget.services.profile.updatePresenceStatus(
        widget.services.callController.hasActiveSession ? 'in_call' : 'online',
      );
    }
  }

  @override
  void dispose() {
    _inAppBannerTimer?.cancel();
    PushNotificationService.setOnAnswerCallFromNotification(null);
    PushNotificationService.setOnNotificationNavigation(null);
    WidgetsBinding.instance.removeObserver(this);
    _authSub?.cancel();
    _chatNotifSub?.cancel();
    _callNotifSub?.cancel();
    _friendReqNotifSub?.cancel();
    _challengeNotifSub?.cancel();
    _friendsSubTabNotifier.dispose();
    super.dispose();
  }

  void _goToTab(int idx) {
    if (idx == _index) return;
    widget.services.sound.play(SoundEffect.click);
    setState(() => _index = idx);
  }

  @override
  Widget build(BuildContext context) {
    final uid = widget.services.game.maybeCurrentUid ?? _activeUid;
    if (uid.isEmpty) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }
    final pages = [
      HomePage(
        key: ValueKey('home_$uid'),
        services: widget.services,
        onNavigateTab: _goToTab,
      ),
      FriendsPage(
        key: ValueKey('friends_$uid'),
        services: widget.services,
        requestedSubTab: _friendsSubTabNotifier,
      ),
      TrophiesPage(key: ValueKey('trophies_$uid'), services: widget.services),
      LeaderboardPage(key: ValueKey('ranks_$uid'), services: widget.services),
      ProfilePage(key: ValueKey('profile_$uid'), services: widget.services),
    ];

    return Scaffold(
      body: Stack(
        children: [
          IndexedStack(index: _index, children: pages),
          // Compact In-App Message Notification Banner (Part B.15)
          if (_inAppBannerSender != null && _inAppBannerFriendUid != null)
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: Material(
                  elevation: 8,
                  borderRadius: BorderRadius.circular(16),
                  color: AppTheme.darkSurface,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () {
                      final fUid = _inAppBannerFriendUid!;
                      final fName = _inAppBannerSender!;
                      setState(() => _inAppBannerSender = null);
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => FriendChatScreen(
                            services: widget.services,
                            friendUid: fUid,
                            friendName: fName,
                            friendAvatar: 'fox',
                          ),
                        ),
                      );
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: AppTheme.purpleAccent.withValues(alpha: 0.7),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.chat_bubble_rounded,
                            color: AppTheme.cyanAccent,
                            size: 20,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _inAppBannerSender!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 13,
                                  ),
                                ),
                                Text(
                                  _inAppBannerText ?? '',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(
                              Icons.close_rounded,
                              color: Colors.white54,
                              size: 18,
                            ),
                            onPressed: () =>
                                setState(() => _inAppBannerSender = null),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          // Global incoming voice call banner visible across all tabs
          StreamBuilder<List<VoiceCallSession>>(
            stream: widget.services.voiceCall.watchIncomingCalls(uid),
            builder: (context, callSnap) {
              final incoming = (callSnap.data?.isNotEmpty ?? false)
                  ? callSnap.data!.first
                  : null;
              if (incoming == null) return const SizedBox.shrink();
              return SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: Material(
                    elevation: 10,
                    borderRadius: BorderRadius.circular(18),
                    color: AppTheme.darkSurface,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: AppTheme.cyanAccent,
                          width: 1.5,
                        ),
                      ),
                      child: Row(
                        children: [
                          LiveUserAvatar(
                            services: widget.services,
                            uid: incoming.callerUid,
                            fallbackAvatarId: incoming.callerAvatar,
                            size: 40,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  incoming.isGroupCall
                                      ? '${incoming.callerName} • ${incoming.groupName ?? 'Group'}'
                                      : incoming.callerName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                Text(
                                  incoming.isGroupCall
                                      ? (incoming.isVideoCall
                                          ? '📹 Incoming group video call…'
                                          : 'Incoming group voice call…')
                                      : (incoming.isVideoCall
                                          ? '📹 Incoming video call…'
                                          : 'Incoming voice call…'),
                                  style: const TextStyle(
                                    color: AppTheme.cyanAccent,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: 'Decline',
                            icon: const Icon(
                              Icons.call_end_rounded,
                              color: Colors.redAccent,
                            ),
                            onPressed: () {
                              PushNotificationService.cancelCallNotification(
                                incoming.callId,
                              );
                              widget.services.voiceCall.declineCall(
                                incoming.callId,
                                groupId: incoming.groupId,
                              );
                            },
                          ),
                          IconButton.filled(
                            tooltip:
                                incoming.isVideoCall ? 'Accept Video' : 'Answer',
                            style: IconButton.styleFrom(
                              backgroundColor: Colors.green,
                            ),
                            icon: Icon(
                              incoming.isVideoCall
                                  ? Icons.videocam_rounded
                                  : Icons.call_rounded,
                              color: Colors.white,
                            ),
                            onPressed: () {
                              PushNotificationService.cancelCallNotification(
                                incoming.callId,
                              );
                              if (incoming.isGroupCall) {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => incoming.isVideoCall
                                        ? GroupVideoCallScreen(
                                            services: widget.services,
                                            groupId: incoming.groupId!,
                                            myName: incoming.calleeName,
                                            myAvatar: 'astro',
                                            incomingAlertCallId:
                                                incoming.callId,
                                          )
                                        : GroupVoiceCallScreen(
                                            services: widget.services,
                                            groupId: incoming.groupId!,
                                            myName: incoming.calleeName,
                                            myAvatar: 'astro',
                                            incomingAlertCallId:
                                                incoming.callId,
                                          ),
                                  ),
                                );
                              } else if (incoming.isVideoCall) {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => VideoCallScreen.incoming(
                                      services: widget.services,
                                      session: incoming,
                                    ),
                                  ),
                                );
                              } else {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => VoiceCallScreen.incoming(
                                      services: widget.services,
                                      session: incoming,
                                    ),
                                  ),
                                );
                              }
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
      bottomNavigationBar: StreamBuilder<List<FriendChallenge>>(
        stream: widget.services.friends.watchIncomingChallenges(uid),
        builder: (context, chalSnap) {
          return StreamBuilder<List<FriendRequest>>(
            stream: widget.services.friends.watchIncomingRequests(uid),
            builder: (context, reqSnap) {
              return StreamBuilder<List<DirectChatSummary>>(
                stream: widget.services.chat.watchUnreadChats(uid),
                builder: (context, chatSnap) {
                  final unreadMessages = (chatSnap.data ?? const []).fold<int>(
                    0,
                    (sum, c) => sum + c.unreadCountFor(uid),
                  );
                  final pendingCount = (chalSnap.data?.length ?? 0) +
                      (reqSnap.data?.length ?? 0) +
                      unreadMessages;
                  return NavigationBar(
                    selectedIndex: _index,
                    onDestinationSelected: _goToTab,
                    destinations: [
                      const NavigationDestination(
                        icon: Icon(Icons.home_outlined),
                        selectedIcon: Icon(Icons.home_rounded),
                        label: 'Home',
                      ),
                      NavigationDestination(
                        icon: Badge(
                          isLabelVisible: pendingCount > 0,
                          label: Text(
                            pendingCount > 99 ? '99+' : '$pendingCount',
                          ),
                          child: const Icon(Icons.groups_outlined),
                        ),
                        selectedIcon: Badge(
                          isLabelVisible: pendingCount > 0,
                          label: Text(
                            pendingCount > 99 ? '99+' : '$pendingCount',
                          ),
                          child: const Icon(Icons.groups_rounded),
                        ),
                        label: 'Friends',
                      ),
                      const NavigationDestination(
                        icon: Icon(Icons.emoji_events_outlined),
                        selectedIcon: Icon(Icons.emoji_events_rounded),
                        label: 'Trophies',
                      ),
                      const NavigationDestination(
                        icon: Icon(Icons.leaderboard_outlined),
                        selectedIcon: Icon(Icons.leaderboard_rounded),
                        label: 'Ranks',
                      ),
                      const NavigationDestination(
                        icon: Icon(Icons.person_outline_rounded),
                        selectedIcon: Icon(Icons.person_rounded),
                        label: 'Profile',
                      ),
                    ],
                  );
                },
              );
            },
          );
        },
      ),
    );
  }
}
