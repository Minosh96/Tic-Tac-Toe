import 'package:flutter/services.dart';

/// Unified native Android notification, ongoing call notification, Direct Reply,
/// and notification deep-link bridge for Messages, Voice Calls, Group Calls & Invites.
class PushNotificationService {
  static const MethodChannel _channel = MethodChannel('melow/notifications');

  /// Tracks which friend chat screen is currently open on screen so we don't
  /// show a redundant notification banner for the active conversation in foreground.
  static String? _activeChatFriendUid;
  static String? get activeChatFriendUid => _activeChatFriendUid;
  static set activeChatFriendUid(String? uid) {
    _activeChatFriendUid = uid;
    try {
      _channel.invokeMethod('setActiveChatFriendUid', {'friendUid': uid});
    } catch (_) {}
  }

  /// Tracks which group chat screen is currently open on screen.
  static String? activeGroupChatId;

  static void Function(String callId)? _onAnswerCall;
  static void Function(Map<String, dynamic> navEvent)? _onNavigationEvent;
  static void Function()? _onEndActiveCall;
  static void Function()? _onToggleMuteCall;
  static void Function()? _onToggleCameraCall;
  static void Function(bool inPip)? _onPipModeChanged;
  static bool _handlerRegistered = false;

  static void _ensureMethodHandler() {
    if (_handlerRegistered) return;
    _handlerRegistered = true;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'onAnswerCallFromNotification':
          final callId = call.arguments as String?;
          if (callId != null && callId.isNotEmpty) {
            _onAnswerCall?.call(callId);
          }
          break;
        case 'onNotificationNavigation':
          final args = call.arguments;
          if (args is Map) {
            _onNavigationEvent?.call(Map<String, dynamic>.from(args));
          }
          break;
        case 'endActiveCallFromNotification':
          _onEndActiveCall?.call();
          break;
        case 'toggleMuteFromNotification':
          _onToggleMuteCall?.call();
          break;
        case 'toggleCameraFromNotification':
          _onToggleCameraCall?.call();
          break;
        case 'onPipModeChanged':
          _onPipModeChanged?.call(call.arguments == true);
          break;
      }
    });
  }

  /// Registers a callback invoked when the user taps "Accept" on an incoming call
  /// notification from the lock screen or while using another app.
  static void setOnAnswerCallFromNotification(
    void Function(String callId)? handler,
  ) {
    _ensureMethodHandler();
    _onAnswerCall = handler;
  }

  /// Registers a callback for notification deep-link navigation (`view_call`, `open_chat`, `open_group`, `open_invites`).
  static void setOnNotificationNavigation(
    void Function(Map<String, dynamic> navEvent)? handler,
  ) {
    _ensureMethodHandler();
    _onNavigationEvent = handler;
  }

  /// Registers callbacks for ongoing active call notification actions (`Mute/Unmute`, `Camera On/Off`, `End Call`) and PiP transitions.
  static void setOngoingCallNotificationCallbacks({
    void Function()? onToggleMute,
    void Function()? onToggleCamera,
    void Function()? onEndCall,
    void Function(bool inPip)? onPipModeChanged,
  }) {
    _ensureMethodHandler();
    _onToggleMuteCall = onToggleMute;
    _onToggleCameraCall = onToggleCamera;
    _onEndActiveCall = onEndCall;
    _onPipModeChanged = onPipModeChanged;
  }

  static Future<String?> consumePendingAutoAnswerCallId() async {
    try {
      return await _channel
          .invokeMethod<String>('consumePendingAutoAnswerCallId');
    } catch (_) {
      return null;
    }
  }

  static Future<Map<String, dynamic>?> consumePendingNavigationEvent() async {
    try {
      final raw = await _channel.invokeMethod('consumePendingNavigationEvent');
      if (raw is Map) {
        return Map<String, dynamic>.from(raw);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  static int messageNotificationIdFor(String chatId) =>
      100000 + (chatId.hashCode & 0x7FFF);

  static int inviteNotificationIdFor(String key) =>
      150000 + (key.hashCode & 0x7FFF);

  static Future<bool> requestPermission() async {
    try {
      return await _channel
              .invokeMethod<bool>('requestNotificationPermission') ??
          false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> showMessageNotification({
    required String chatId,
    required String senderName,
    required String messagePreview,
    required int unreadCount,
    String? friendUid,
    String? groupId,
    bool isInvite = false,
    bool hidePreview = false,
  }) async {
    try {
      final title = unreadCount > 1
          ? '$senderName ($unreadCount new messages)'
          : senderName;
      final body = hidePreview
          ? 'New message received'
          : (messagePreview.isNotEmpty
              ? messagePreview
              : 'Sent you a message');
      final notifId = isInvite
          ? inviteNotificationIdFor(chatId)
          : messageNotificationIdFor(chatId);
      await _channel.invokeMethod('showMessageNotification', {
        'id': notifId,
        'title': title,
        'body': body,
        'count': unreadCount,
        'chatId': chatId,
        if (friendUid != null) 'friendUid': friendUid,
        'friendName': senderName,
        if (groupId != null) 'groupId': groupId,
        'isInvite': isInvite,
      });
    } catch (_) {}
  }

  static Future<void> cancelMessageNotification(String chatId) async {
    try {
      await _channel.invokeMethod('cancelMessageNotification', {
        'id': messageNotificationIdFor(chatId),
      });
      await _channel.invokeMethod('cancelMessageNotification', {
        'id': inviteNotificationIdFor(chatId),
      });
    } catch (_) {}
  }

  static Future<void> showCallNotification({
    required String callId,
    required String callerName,
    String? callerUid,
    bool isGroupCall = false,
    String? groupName,
    String? groupId,
    bool isVideoCall = false,
  }) async {
    try {
      await _channel.invokeMethod('showCallNotification', {
        'callId': callId,
        if (callerUid != null) 'callerUid': callerUid,
        'callerName': callerName,
        'isGroupCall': isGroupCall,
        'groupName': groupName,
        if (groupId != null) 'groupId': groupId,
        'isVideoCall': isVideoCall,
      });
    } catch (_) {}
  }

  static Future<void> showOngoingCallNotification({
    required String callId,
    required String participantName,
    required bool isMuted,
    required int connectedAtMs,
    bool isGroupCall = false,
    String? groupId,
    bool isVideoCall = false,
    bool isCameraOff = false,
  }) async {
    try {
      await _channel.invokeMethod('showOngoingCallNotification', {
        'callId': callId,
        'participantName': participantName,
        'isMuted': isMuted,
        'connectedAtMs': connectedAtMs,
        'isGroupCall': isGroupCall,
        if (groupId != null) 'groupId': groupId,
        'isVideoCall': isVideoCall,
        'isCameraOff': isCameraOff,
      });
    } catch (_) {}
  }

  static Future<void> cancelOngoingCallNotification() async {
    try {
      await _channel.invokeMethod('cancelOngoingCallNotification');
    } catch (_) {}
  }

  static Future<void> cancelCallNotification(String callId) async {
    try {
      await _channel.invokeMethod('cancelCallNotification', {
        'callId': callId,
      });
    } catch (_) {}
  }

  static Future<void> startBackgroundKeepAlive({String? uid}) async {
    try {
      await _channel.invokeMethod('startBackgroundKeepAlive', {
        if (uid != null && uid.isNotEmpty) 'uid': uid,
      });
    } catch (_) {}
  }

  static Future<void> stopBackgroundKeepAlive() async {
    try {
      await _channel.invokeMethod('stopBackgroundKeepAlive');
    } catch (_) {}
  }
}
