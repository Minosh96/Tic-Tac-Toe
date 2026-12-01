import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/services/app_services.dart';
import '../../../core/services/image_helper.dart';
import '../../../core/services/push_notification_service.dart';
import '../../../domain/game_engine.dart';
import '../../../domain/models/social_models.dart';
import '../../core/app_theme.dart';
import '../../core/widgets/emoji_picker_grid.dart';
import '../../core/widgets/live_user_avatar.dart';
import 'video_call_screen.dart';
import 'voice_call_screen.dart';

/// Dedicated WhatsApp-Style 1-on-1 Friend Chat Screen (Part B.12 – B.22):
/// - Displays participant name, profile picture, live Online / In a game / In a call / Last seen status,
///   and real-time Typing indicator (`typing…`).
/// - Displays Pinned message banner at the top, in-conversation search bar, and Date separators (`Today`, `Yesterday`, date).
/// - Displays authoritative Message Status ticks on outgoing messages:
///   - Clock icon (`🕒`): Pending / Sending
///   - Single Grey Tick (`✓`): Sent to backend
///   - Double Grey Ticks (`✓✓`): Delivered to recipient's device
///   - Double Blue/Cyan Ticks (`✓✓`): Read by recipient (when read receipts are enabled)
/// - Supports Voice Messages (tap/hold to record with live waveform, duration, cancel, preview before sending,
///   play/pause, progress bar, and `1x / 1.5x / 2x` speed selector; automatically blocked during an active voice call).
/// - Supports Reply to message, Edit sent message, Emoji reactions (`❤️ 😂 🔥 👍 😮 😢`), Pin/Unpin,
///   Forward to friend, Copy text, Delete for Me, and Unsend / Delete for Everyone.
/// - Preserves unsent message drafts automatically and works seamlessly during an active voice call.
class FriendChatScreen extends StatefulWidget {
  const FriendChatScreen({
    super.key,
    required this.services,
    required this.friendUid,
    required this.friendName,
    required this.friendAvatar,
    this.friendPhotoBase64,
  });

  final AppServices services;
  final String friendUid;
  final String friendName;
  final String friendAvatar;
  final String? friendPhotoBase64;

  @override
  State<FriendChatScreen> createState() => _FriendChatScreenState();
}

class _FriendChatScreenState extends State<FriendChatScreen> {
  final TextEditingController _inputController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  String? _chatId;
  bool _sending = false;
  String _myName = 'Player';
  String _myAvatar = 'astro';

  // Rich messaging UI state
  bool _showEmojiPicker = false;
  bool _searching = false;
  String _searchQuery = '';
  bool _showScrollToBottom = false;
  DirectChatMessage? _replyingTo;
  DirectChatMessage? _editingMessage;

  // Typing debounce
  Timer? _typingTimer;
  bool _sentTypingTrue = false;

  // Voice Note recording & preview state
  bool _isRecordingVoice = false;
  int _recordingElapsedMs = 0;
  final List<double> _waveformSamples = <double>[];
  String? _previewVoiceBase64;
  int _previewVoiceDurationMs = 0;

  // Voice Note playback state
  String? _playingMessageId;
  double _playingProgress = 0.0;
  double _playbackSpeed = 1.0;

  @override
  void initState() {
    super.initState();
    PushNotificationService.activeChatFriendUid = widget.friendUid;
    final savedDraft = widget.services.chat.draftForFriend(widget.friendUid);
    if (savedDraft.isNotEmpty) {
      _inputController.text = savedDraft;
    }
    _inputController.addListener(_onInputChanged);
    _scrollController.addListener(_onScrollChanged);
    _initThread();
  }

  void _onScrollChanged() {
    if (!_scrollController.hasClients) return;
    final show = _scrollController.offset > 220;
    if (show != _showScrollToBottom) {
      setState(() => _showScrollToBottom = show);
    }
  }

  void _onInputChanged() {
    final text = _inputController.text;
    widget.services.chat.saveDraftForFriend(widget.friendUid, text);
    final chatId = _chatId;
    if (chatId == null) return;

    if (text.trim().isNotEmpty && !_sentTypingTrue) {
      _sentTypingTrue = true;
      widget.services.chat.setTypingStatus(chatId, true);
    }
    _typingTimer?.cancel();
    _typingTimer = Timer(const Duration(seconds: 3), () {
      if (_sentTypingTrue && _chatId != null) {
        _sentTypingTrue = false;
        widget.services.chat.setTypingStatus(_chatId!, false);
      }
    });
  }

  Future<void> _initThread() async {
    try {
      final me = await widget.services.profile
          .getProfile(widget.services.game.currentUid);
      final id =
          await widget.services.chat.ensureChatThread(widget.friendUid);
      await widget.services.chat.markChatRead(
        id,
        sendReadReceipts: widget.services.preferences.readReceiptsEnabled,
      );
      await PushNotificationService.cancelMessageNotification(id);
      if (!mounted) return;
      setState(() {
        _chatId = id;
        if (me != null) {
          _myName = me.nickname;
          _myAvatar = me.avatarId;
        }
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open chat: $e')),
        );
      }
    }
  }

  @override
  void dispose() {
    _typingTimer?.cancel();
    if (_sentTypingTrue && _chatId != null) {
      widget.services.chat.setTypingStatus(_chatId!, false);
    }
    if (_isRecordingVoice) {
      widget.services.voiceCall.stopVoiceNoteRecording(cancel: true);
    }
    if (_playingMessageId != null) {
      widget.services.voiceCall.stopVoiceNotePlayback();
    }
    if (PushNotificationService.activeChatFriendUid == widget.friendUid) {
      PushNotificationService.activeChatFriendUid = null;
    }
    _inputController.removeListener(_onInputChanged);
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _sendTextOrEdit() async {
    final text = _inputController.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      if (_editingMessage != null && _chatId != null) {
        await widget.services.chat.editMessage(
          chatId: _chatId!,
          messageId: _editingMessage!.id,
          newText: text,
        );
        _editingMessage = null;
      } else {
        final reply = _replyingTo;
        _replyingTo = null;
        await widget.services.chat.sendMessage(
          friendUid: widget.friendUid,
          senderName: _myName,
          text: text,
          replyToId: reply?.id,
          replyToSender: reply?.senderName,
          replyToText: reply != null
              ? (reply.text.isNotEmpty
                  ? reply.text
                  : (reply.hasVoiceNote ? '🎙️ Voice message' : '📷 Photo'))
              : null,
        );
      }
      _inputController.clear();
      _sentTypingTrue = false;
    } catch (e) {
      _snack(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _pickAndSendImage(ImageSource source) async {
    if (_sending) return;
    setState(() => _sending = true);
    try {
      final base64Img = await ImageHelper.pickChatImageBase64(source: source);
      if (base64Img == null) return;
      final reply = _replyingTo;
      _replyingTo = null;
      await widget.services.chat.sendMessage(
        friendUid: widget.friendUid,
        senderName: _myName,
        text: _inputController.text.trim(),
        imageBase64: base64Img,
        replyToId: reply?.id,
        replyToSender: reply?.senderName,
        replyToText: reply?.text,
      );
      _inputController.clear();
    } catch (e) {
      _snack(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  // Voice Note Recording & Preview (Part B.18)
  Future<void> _startVoiceRecording() async {
    if (widget.services.callController.hasActiveSession) {
      _snack(
        'Cannot record a voice message while a voice call is active.',
      );
      return;
    }
    try {
      _waveformSamples.clear();
      setState(() {
        _isRecordingVoice = true;
        _recordingElapsedMs = 0;
        _previewVoiceBase64 = null;
      });
      await widget.services.voiceCall.startVoiceNoteRecording(
        onWaveform: (amp, elapsedMs) {
          if (!mounted || !_isRecordingVoice) return;
          setState(() {
            _recordingElapsedMs = elapsedMs;
            _waveformSamples.add(amp);
            if (_waveformSamples.length > 28) {
              _waveformSamples.removeAt(0);
            }
          });
        },
      );
    } catch (e) {
      if (mounted) {
        setState(() => _isRecordingVoice = false);
      }
      _snack(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _finishVoiceRecordingToPreview({bool cancel = false}) async {
    if (!_isRecordingVoice) return;
    setState(() => _isRecordingVoice = false);
    final result =
        await widget.services.voiceCall.stopVoiceNoteRecording(cancel: cancel);
    if (cancel || result == null || !mounted) return;
    final b64 = result['audioBase64'] as String?;
    final dur = (result['durationMs'] as num?)?.toInt() ?? 1000;
    if (b64 != null && b64.isNotEmpty) {
      setState(() {
        _previewVoiceBase64 = b64;
        _previewVoiceDurationMs = dur;
      });
    }
  }

  Future<void> _sendPreviewedVoiceNote() async {
    final b64 = _previewVoiceBase64;
    final dur = _previewVoiceDurationMs;
    if (b64 == null || b64.isEmpty || _sending) return;
    setState(() {
      _sending = true;
      _previewVoiceBase64 = null;
    });
    try {
      final reply = _replyingTo;
      _replyingTo = null;
      await widget.services.chat.sendMessage(
        friendUid: widget.friendUid,
        senderName: _myName,
        audioBase64: b64,
        audioDurationMs: dur,
        msgType: 'voice',
        replyToId: reply?.id,
        replyToSender: reply?.senderName,
        replyToText: reply?.text,
      );
    } catch (e) {
      _snack(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _togglePlayVoiceNote(DirectChatMessage msg) async {
    if (_playingMessageId == msg.id) {
      await widget.services.voiceCall.stopVoiceNotePlayback();
      if (mounted) {
        setState(() {
          _playingMessageId = null;
          _playingProgress = 0.0;
        });
      }
      return;
    }
    final b64 = msg.audioBase64;
    if (b64 == null || b64.isEmpty) return;
    setState(() {
      _playingMessageId = msg.id;
      _playingProgress = 0.0;
    });
    await widget.services.voiceCall.playVoiceNote(
      audioBase64: b64,
      speed: _playbackSpeed,
      onProgress: (p) {
        if (mounted && _playingMessageId == msg.id) {
          setState(() => _playingProgress = p.clamp(0.0, 1.0));
        }
      },
      onCompleted: () {
        if (mounted && _playingMessageId == msg.id) {
          setState(() {
            _playingMessageId = null;
            _playingProgress = 0.0;
          });
        }
      },
    );
  }

  void _cyclePlaybackSpeed() {
    setState(() {
      if (_playbackSpeed == 1.0) {
        _playbackSpeed = 1.5;
      } else if (_playbackSpeed == 1.5) {
        _playbackSpeed = 2.0;
      } else {
        _playbackSpeed = 1.0;
      }
    });
  }

  void _showImageSourcePicker() {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_rounded),
              title: const Text('Choose Photo from Gallery'),
              onTap: () {
                Navigator.pop(ctx);
                _pickAndSendImage(ImageSource.gallery);
              },
            ),
            ListTile(
              leading: const Icon(Icons.camera_alt_rounded),
              title: const Text('Take a Photo'),
              onTap: () {
                Navigator.pop(ctx);
                _pickAndSendImage(ImageSource.camera);
              },
            ),
            ListTile(
              leading: const Icon(Icons.mic_rounded),
              title: const Text('Record Voice Message'),
              onTap: () {
                Navigator.pop(ctx);
                _startVoiceRecording();
              },
            ),
          ],
        ),
      ),
    );
  }

  void _startVoiceCall() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => VoiceCallScreen.outgoing(
          services: widget.services,
          calleeUid: widget.friendUid,
          calleeName: widget.friendName,
          calleeAvatar: widget.friendAvatar,
          callerName: _myName,
          callerAvatar: _myAvatar,
        ),
      ),
    );
  }

  void _startVideoCall() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => VideoCallScreen.outgoing(
          services: widget.services,
          calleeUid: widget.friendUid,
          calleeName: widget.friendName,
          calleeAvatar: widget.friendAvatar,
          callerName: _myName,
          callerAvatar: _myAvatar,
        ),
      ),
    );
  }

  Future<void> _forwardMessageDialog(DirectChatMessage msg) async {
    final myUid = widget.services.game.currentUid;
    final friends = await widget.services.friends.watchFriends(myUid).first;
    if (!mounted) return;
    if (friends.isEmpty) {
      _snack('No friends available to forward this message.');
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Forward Message To…',
                style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
              ),
              const SizedBox(height: 10),
              for (final f in friends.take(8))
                ListTile(
                  leading: LiveUserAvatar(
                    services: widget.services,
                    uid: f.friendUid,
                    fallbackAvatarId: f.avatarId,
                    size: 38,
                  ),
                  title: Text(
                    f.nickname,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  trailing: FilledButton.tonal(
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await widget.services.chat.sendMessage(
                        friendUid: f.friendUid,
                        senderName: _myName,
                        text: msg.text,
                        imageBase64: msg.imageBase64,
                        audioBase64: msg.audioBase64,
                        audioDurationMs: msg.audioDurationMs,
                        msgType: msg.msgType,
                        isForwarded: true,
                      );
                      _snack('Forwarded to ${f.nickname}!');
                    },
                    child: const Text('Send'),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirmAndClearChat() async {
    final chatId = _chatId;
    if (chatId == null) return;
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  leading: const Icon(Icons.person_outline_rounded),
                  title: const Text(
                    'Clear for Me Only',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(
                    'Clears messages on your device; ${widget.friendName} keeps their chat copy',
                  ),
                  onTap: () => Navigator.pop(ctx, 'me'),
                ),
                ListTile(
                  leading: Icon(
                    Icons.delete_forever_rounded,
                    color: scheme.error,
                  ),
                  title: Text(
                    'Clear for Everyone',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: scheme.error,
                    ),
                  ),
                  subtitle: const Text(
                    'Permanently deletes all messages in this chat for both players',
                  ),
                  onTap: () => Navigator.pop(ctx, 'everyone'),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (choice == null || !mounted) return;
    if (choice == 'everyone') {
      await widget.services.chat.clearChatForEveryone(chatId);
    } else {
      await widget.services.chat.clearChatForMe(chatId);
    }
    await PushNotificationService.cancelMessageNotification(chatId);
    _snack(
      choice == 'everyone'
          ? 'Chat cleared for everyone.'
          : 'Chat cleared for you.',
    );
    setState(() {});
  }

  Future<void> _showMessageActions(
    DirectChatMessage msg, {
    required bool isMe,
  }) async {
    final chatId = _chatId;
    if (chatId == null) return;
    const reactionChoices = ['❤️', '😂', '🔥', '👍', '😮', '😢'];

    final choice = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Quick Emoji Reaction Bar
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      for (final emoji in reactionChoices)
                        InkWell(
                          borderRadius: BorderRadius.circular(20),
                          onTap: () {
                            Navigator.pop(ctx);
                            final myUid = widget.services.game.currentUid;
                            final current = msg.reactions[myUid];
                            widget.services.chat.reactToMessage(
                              chatId: chatId,
                              messageId: msg.id,
                              emoji: current == emoji ? '' : emoji,
                            );
                          },
                          child: Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: scheme.surfaceContainerHighest,
                              shape: BoxShape.circle,
                            ),
                            child: Text(
                              emoji,
                              style: const TextStyle(fontSize: 22),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.reply_rounded),
                  title: const Text(
                    'Reply',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  onTap: () => Navigator.pop(ctx, 'reply'),
                ),
                if (msg.text.isNotEmpty)
                  ListTile(
                    leading: const Icon(Icons.copy_rounded),
                    title: const Text(
                      'Copy Text',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    onTap: () => Navigator.pop(ctx, 'copy'),
                  ),
                if (isMe && msg.text.isNotEmpty && !msg.isCallLog)
                  ListTile(
                    leading: const Icon(Icons.edit_outlined),
                    title: const Text(
                      'Edit Message',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    onTap: () => Navigator.pop(ctx, 'edit'),
                  ),
                ListTile(
                  leading: Icon(
                    msg.isPinned
                        ? Icons.push_pin_outlined
                        : Icons.push_pin_rounded,
                  ),
                  title: Text(
                    msg.isPinned ? 'Unpin Message' : 'Pin Message',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  onTap: () => Navigator.pop(ctx, 'pin'),
                ),
                if (!msg.isCallLog)
                  ListTile(
                    leading: const Icon(Icons.forward_rounded),
                    title: const Text(
                      'Forward',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    onTap: () => Navigator.pop(ctx, 'forward'),
                  ),
                ListTile(
                  leading: const Icon(Icons.visibility_off_outlined),
                  title: const Text(
                    'Delete for Me',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  onTap: () => Navigator.pop(ctx, 'me'),
                ),
                ListTile(
                  leading: Icon(
                    isMe ? Icons.undo_rounded : Icons.delete_forever_rounded,
                    color: scheme.error,
                  ),
                  title: Text(
                    isMe
                        ? 'Unsend / Delete for Everyone'
                        : 'Delete for Everyone',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: scheme.error,
                    ),
                  ),
                  onTap: () => Navigator.pop(ctx, 'everyone'),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (choice == null || !mounted) return;
    switch (choice) {
      case 'reply':
        setState(() {
          _replyingTo = msg;
          _editingMessage = null;
        });
        break;
      case 'copy':
        await Clipboard.setData(ClipboardData(text: msg.text));
        _snack('Message copied to clipboard.');
        break;
      case 'edit':
        setState(() {
          _editingMessage = msg;
          _replyingTo = null;
          _inputController.text = msg.text;
        });
        break;
      case 'pin':
        await widget.services.chat.togglePinMessage(
          chatId: chatId,
          messageId: msg.id,
          isPinned: !msg.isPinned,
        );
        break;
      case 'forward':
        await _forwardMessageDialog(msg);
        break;
      case 'everyone':
        await widget.services.chat.deleteMessageForEveryone(
          chatId: chatId,
          messageId: msg.id,
        );
        _snack(
          isMe
              ? 'Message unsent for everyone.'
              : 'Message deleted for everyone.',
        );
        setState(() {});
        break;
      case 'me':
        await widget.services.chat.deleteMessageForMe(
          chatId: chatId,
          messageId: msg.id,
        );
        _snack('Message deleted for you.');
        setState(() {});
        break;
    }
  }

  void _openFullImage(Uint8List bytes) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: const EdgeInsets.all(12),
        child: Stack(
          children: [
            InteractiveViewer(
              child: Center(child: Image.memory(bytes, fit: BoxFit.contain)),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: IconButton.filled(
                icon: const Icon(Icons.close_rounded),
                onPressed: () => Navigator.pop(ctx),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _formatTime(DateTime? dt) {
    if (dt == null) return 'now';
    return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }

  String _formatDateHeader(DateTime? dt) {
    if (dt == null) return 'Today';
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final msgDay = DateTime(dt.year, dt.month, dt.day);
    final diff = today.difference(msgDay).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    return '${dt.day}/${dt.month}/${dt.year}';
  }

  bool _isSameDay(DateTime? a, DateTime? b) {
    if (a == null || b == null) return true;
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  /// Renders the authoritative Message Status Icon (Part B.16):
  /// - Clock (`🕒`) when pending local write
  /// - Single Grey Tick (`✓`) when written to backend
  /// - Double Grey Ticks (`✓✓`) when delivered to recipient's device
  /// - Double Blue/Cyan Ticks (`✓✓`) when read by recipient (if read receipts enabled)
  Widget _buildMessageReceiptIcon(DirectChatMessage msg, ColorScheme scheme) {
    if (msg.hasPendingWrites || msg.createdAt == null) {
      return Icon(
        Icons.access_time_rounded,
        size: 13,
        color: scheme.onSurfaceVariant,
      );
    }
    final showBlueRead = widget.services.preferences.readReceiptsEnabled &&
        msg.isReadByPeer(widget.friendUid);
    if (showBlueRead) {
      return const Icon(
        Icons.done_all_rounded,
        size: 15,
        color: Colors.lightBlueAccent,
      );
    }
    if (msg.isDeliveredToPeer(widget.friendUid) ||
        msg.isReadByPeer(widget.friendUid)) {
      return Icon(
        Icons.done_all_rounded,
        size: 15,
        color: scheme.onSurfaceVariant,
      );
    }
    return Icon(
      Icons.check_rounded,
      size: 14,
      color: scheme.onSurfaceVariant,
    );
  }

  @override
  Widget build(BuildContext context) {
    final myUid = widget.services.game.currentUid;
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: _searching
            ? TextField(
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'Search in conversation…',
                  border: InputBorder.none,
                ),
                onChanged: (v) => setState(() => _searchQuery = v.trim()),
              )
            : LiveUserProfileBuilder(
                services: widget.services,
                uid: widget.friendUid,
                builder: (context, liveProfile) {
                  final liveName = (liveProfile?.nickname.isNotEmpty ?? false)
                      ? liveProfile!.nickname
                      : widget.friendName;
                  final presenceText =
                      liveProfile?.formattedPresenceLabel ?? 'Online';
                  return StreamBuilder<DirectChatSummary?>(
                    stream: _chatId == null
                        ? const Stream.empty()
                        : widget.services.chat.watchChatSummary(_chatId!),
                    builder: (context, sumSnap) {
                      final isTyping =
                          sumSnap.data?.isOtherTyping(myUid) ?? false;
                      return Row(
                        children: [
                          LiveUserAvatar(
                            services: widget.services,
                            uid: widget.friendUid,
                            fallbackAvatarId: widget.friendAvatar,
                            fallbackPhotoBase64: widget.friendPhotoBase64,
                            size: 38,
                            enableFullScreenPreview: true,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  liveName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                Text(
                                  isTyping ? '✍️ typing…' : presenceText,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: isTyping
                                        ? FontWeight.w800
                                        : FontWeight.w600,
                                    color: isTyping
                                        ? AppTheme.cyanAccent
                                        : scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      );
                    },
                  );
                },
              ),
        actions: [
          IconButton(
            tooltip: _searching ? 'Close Search' : 'Search Messages',
            icon: Icon(_searching ? Icons.close_rounded : Icons.search_rounded),
            onPressed: () {
              setState(() {
                _searching = !_searching;
                _searchQuery = '';
              });
            },
          ),
          IconButton.filledTonal(
            tooltip: 'Start Video Call',
            icon: const Icon(Icons.videocam_rounded),
            onPressed: _startVideoCall,
          ),
          const SizedBox(width: 4),
          IconButton.filledTonal(
            tooltip: 'Start Voice Call',
            icon: const Icon(Icons.call_rounded),
            onPressed: _startVoiceCall,
          ),
          PopupMenuButton<String>(
            onSelected: (action) async {
              if (_chatId == null) return;
              if (action == 'clear') {
                await _confirmAndClearChat();
              } else if (action == 'block') {
                await widget.services.friends.blockUser(
                  widget.friendUid,
                  nickname: widget.friendName,
                  avatarId: widget.friendAvatar,
                );
                _snack('Blocked ${widget.friendName}.');
                if (context.mounted) Navigator.pop(context);
              } else if (action == 'report') {
                await widget.services.friends.reportUser(
                  reportedUid: widget.friendUid,
                  reason: 'Reported from chat conversation',
                );
                _snack('Report submitted to Melow moderation.');
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'clear',
                child: Text('Clear Chat History'),
              ),
              PopupMenuItem(
                value: 'block',
                child: Text('Block User'),
              ),
              PopupMenuItem(
                value: 'report',
                child: Text('Report User'),
              ),
            ],
          ),
        ],
      ),
      body: SafeArea(
        child: Stack(
          children: [
            Column(
              children: [
                Expanded(
                  child: _chatId == null
                      ? const Center(child: CircularProgressIndicator())
                      : StreamBuilder<List<DirectChatMessage>>(
                          stream: widget.services.chat.watchMessages(_chatId!),
                          builder: (context, snapshot) {
                            if (snapshot.hasError) {
                              return Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Text('Chat error: ${snapshot.error}'),
                                ),
                              );
                            }
                            if (!snapshot.hasData) {
                              return const Center(
                                child: CircularProgressIndicator(),
                              );
                            }
                            final allItems = snapshot.data!;
                            if (allItems.isNotEmpty) {
                              widget.services.chat.markChatRead(
                                _chatId!,
                                sendReadReceipts: widget
                                    .services.preferences.readReceiptsEnabled,
                                loadedMessages: allItems,
                              );
                              PushNotificationService.cancelMessageNotification(
                                _chatId!,
                              );
                            }

                            final pinnedMsg = allItems
                                .where((m) => m.isPinned)
                                .firstOrNull;
                            final items = _searchQuery.isEmpty
                                ? allItems
                                : allItems
                                    .where((m) => m.text
                                        .toLowerCase()
                                        .contains(_searchQuery.toLowerCase()))
                                    .toList(growable: false);

                            if (items.isEmpty) {
                              return Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(28),
                                  child: Text(
                                    _searchQuery.isNotEmpty
                                        ? 'No messages matching "$_searchQuery".'
                                        : 'Say hi to ${widget.friendName}, share a photo, record a voice message, or start a voice call! 🎙️',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              );
                            }

                            return Column(
                              children: [
                                if (pinnedMsg != null)
                                  Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 8,
                                    ),
                                    color: scheme.primaryContainer
                                        .withValues(alpha: 0.45),
                                    child: Row(
                                      children: [
                                        Icon(
                                          Icons.push_pin_rounded,
                                          size: 16,
                                          color: scheme.primary,
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            'Pinned: ${pinnedMsg.text.isNotEmpty ? pinnedMsg.text : (pinnedMsg.hasVoiceNote ? '🎙️ Voice message' : '📷 Photo')}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                        IconButton(
                                          visualDensity: VisualDensity.compact,
                                          icon: const Icon(
                                            Icons.close_rounded,
                                            size: 16,
                                          ),
                                          onPressed: () => widget.services.chat
                                              .togglePinMessage(
                                            chatId: _chatId!,
                                            messageId: pinnedMsg.id,
                                            isPinned: false,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                Expanded(
                                  child: ListView.builder(
                                    controller: _scrollController,
                                    reverse: true,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 12,
                                    ),
                                    itemCount: items.length,
                                    itemBuilder: (context, idx) {
                                      final msg = items[idx];
                                      final isMe = msg.senderUid == myUid;
                                      final olderMsg =
                                          idx + 1 < items.length
                                              ? items[idx + 1]
                                              : null;
                                      final showDateHeader = olderMsg == null ||
                                          !_isSameDay(
                                            msg.createdAt,
                                            olderMsg.createdAt,
                                          );

                                      return Column(
                                        children: [
                                          if (showDateHeader)
                                            Padding(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                vertical: 8,
                                              ),
                                              child: Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 12,
                                                  vertical: 4,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: scheme
                                                      .surfaceContainerHighest
                                                      .withValues(alpha: 0.7),
                                                  borderRadius:
                                                      BorderRadius.circular(12),
                                                ),
                                                child: Text(
                                                  _formatDateHeader(
                                                      msg.createdAt),
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w800,
                                                    color:
                                                        scheme.onSurfaceVariant,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          _buildMessageItem(
                                              msg, isMe, scheme),
                                        ],
                                      );
                                    },
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                ),
                // Reply / Edit Preview Banner above input bar
                if (_replyingTo != null || _editingMessage != null)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    color: scheme.surfaceContainerHighest,
                    child: Row(
                      children: [
                        Icon(
                          _editingMessage != null
                              ? Icons.edit_rounded
                              : Icons.reply_rounded,
                          size: 18,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _editingMessage != null
                                    ? 'Editing Message'
                                    : 'Replying to ${_replyingTo!.senderName}',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w900,
                                  color: scheme.primary,
                                ),
                              ),
                              Text(
                                (_editingMessage ?? _replyingTo)!.text.isNotEmpty
                                    ? (_editingMessage ?? _replyingTo)!.text
                                    : 'Media message',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.close_rounded, size: 18),
                          onPressed: () {
                            setState(() {
                              _replyingTo = null;
                              if (_editingMessage != null) {
                                _editingMessage = null;
                                _inputController.clear();
                              }
                            });
                          },
                        ),
                      ],
                    ),
                  ),
                // Voice Note Recording or Preview Bar (Part B.18)
                if (_isRecordingVoice)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    color: Colors.redAccent.withValues(alpha: 0.14),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.fiber_manual_record_rounded,
                          color: Colors.redAccent,
                          size: 18,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '${(_recordingElapsedMs / 1000).toStringAsFixed(1)}s',
                          style: const TextStyle(
                            fontWeight: FontWeight.w900,
                            color: Colors.redAccent,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: SizedBox(
                            height: 24,
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                for (final amp in _waveformSamples)
                                  Container(
                                    width: 3,
                                    height: (amp * 24).clamp(4.0, 24.0),
                                    margin: const EdgeInsets.symmetric(
                                      horizontal: 1.5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.redAccent,
                                      borderRadius: BorderRadius.circular(2),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: () =>
                              _finishVoiceRecordingToPreview(cancel: true),
                          child: const Text('Cancel'),
                        ),
                        FilledButton.icon(
                          onPressed: () =>
                              _finishVoiceRecordingToPreview(cancel: false),
                          icon: const Icon(Icons.stop_rounded, size: 18),
                          label: const Text('Done'),
                        ),
                      ],
                    ),
                  )
                else if (_previewVoiceBase64 != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    color: scheme.primaryContainer.withValues(alpha: 0.35),
                    child: Row(
                      children: [
                        IconButton(
                          icon: Icon(
                            _playingMessageId == 'preview'
                                ? Icons.stop_circle_rounded
                                : Icons.play_circle_fill_rounded,
                            color: scheme.primary,
                          ),
                          onPressed: () async {
                            if (_playingMessageId == 'preview') {
                              await widget.services.voiceCall
                                  .stopVoiceNotePlayback();
                              setState(() => _playingMessageId = null);
                            } else {
                              setState(() => _playingMessageId = 'preview');
                              await widget.services.voiceCall.playVoiceNote(
                                audioBase64: _previewVoiceBase64!,
                                speed: _playbackSpeed,
                                onCompleted: () {
                                  if (mounted) {
                                    setState(() => _playingMessageId = null);
                                  }
                                },
                              );
                            }
                          },
                        ),
                        Expanded(
                          child: Text(
                            'Voice note preview (${(_previewVoiceDurationMs / 1000).ceil()}s)',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 13,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Discard Voice Note',
                          icon: Icon(Icons.delete_outline_rounded,
                              color: scheme.error),
                          onPressed: () {
                            widget.services.voiceCall.stopVoiceNotePlayback();
                            setState(() {
                              _previewVoiceBase64 = null;
                              _playingMessageId = null;
                            });
                          },
                        ),
                        FilledButton.icon(
                          onPressed: _sending ? null : _sendPreviewedVoiceNote,
                          icon: const Icon(Icons.send_rounded, size: 16),
                          label: const Text('Send'),
                        ),
                      ],
                    ),
                  ),
                // Message Input Bar
                Container(
                  decoration: BoxDecoration(
                    color: scheme.surface,
                    border: Border(
                      top: BorderSide(
                        color: scheme.outlineVariant.withValues(alpha: 0.6),
                      ),
                    ),
                  ),
                  padding: const EdgeInsets.fromLTRB(6, 6, 8, 10),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: 'Emoji Picker',
                        onPressed: () => setState(
                          () => _showEmojiPicker = !_showEmojiPicker,
                        ),
                        icon: Icon(
                          _showEmojiPicker
                              ? Icons.keyboard_rounded
                              : Icons.emoji_emotions_outlined,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Attachments & Photo',
                        onPressed: _sending ? null : _showImageSourcePicker,
                        icon: const Icon(Icons.attach_file_rounded),
                      ),
                      Expanded(
                        child: TextField(
                          controller: _inputController,
                          maxLength: 500,
                          maxLines: 3,
                          minLines: 1,
                          textInputAction: TextInputAction.send,
                          onSubmitted: (_) => _sendTextOrEdit(),
                          decoration: const InputDecoration(
                            hintText: 'Message…',
                            counterText: '',
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      IconButton(
                        tooltip: 'Record Voice Message',
                        onPressed: (_sending || _isRecordingVoice)
                            ? null
                            : _startVoiceRecording,
                        icon: const Icon(Icons.mic_rounded),
                      ),
                      IconButton.filled(
                        tooltip: 'Send',
                        onPressed: _sending ? null : _sendTextOrEdit,
                        icon: _sending
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.send_rounded),
                      ),
                    ],
                  ),
                ),
                if (_showEmojiPicker)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    color: scheme.surfaceContainerLowest,
                    child: EmojiPickerGrid(
                      selectedEmoji: emojiChoices.first,
                      maxHeight: 170,
                      onSelected: (emoji) {
                        final text = _inputController.text;
                        _inputController.text = '$text$emoji';
                        _inputController.selection = TextSelection.fromPosition(
                          TextPosition(offset: _inputController.text.length),
                        );
                      },
                    ),
                  ),
              ],
            ),
            // Floating Scroll-to-Latest Button
            if (_showScrollToBottom)
              Positioned(
                right: 16,
                bottom: 84,
                child: FloatingActionButton.small(
                  tooltip: 'Scroll to latest message',
                  onPressed: () {
                    _scrollController.animateTo(
                      0,
                      duration: const Duration(milliseconds: 250),
                      curve: Curves.easeOut,
                    );
                  },
                  child: const Icon(Icons.keyboard_arrow_down_rounded),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildMessageItem(
    DirectChatMessage msg,
    bool isMe,
    ColorScheme scheme,
  ) {
    if (msg.isCallLog) {
      final isMissedOrDeclined =
          msg.text.toLowerCase().contains('missed') ||
              msg.text.toLowerCase().contains('declined') ||
              msg.text.toLowerCase().contains('cancelled');
      return Center(
        child: GestureDetector(
          onLongPress: () => _showMessageActions(msg, isMe: isMe),
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 6),
            padding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 8,
            ),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.8),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: isMissedOrDeclined
                    ? scheme.error.withValues(alpha: 0.4)
                    : scheme.primary.withValues(alpha: 0.35),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isMissedOrDeclined
                      ? Icons.call_missed_rounded
                      : Icons.call_rounded,
                  size: 16,
                  color: isMissedOrDeclined ? scheme.error : Colors.green,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    '${isMe ? 'Outgoing' : 'Incoming'} • ${msg.text.replaceFirst('📞 ', '')}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  _formatTime(msg.createdAt),
                  style: TextStyle(
                    fontSize: 10,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 4),
                InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: _startVoiceCall,
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(
                      Icons.call_outlined,
                      size: 16,
                      color: scheme.primary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    Uint8List? imgBytes;
    if (msg.hasImage) {
      try {
        imgBytes = base64Decode(msg.imageBase64!);
      } catch (_) {}
    }

    final isPlayingThisVoice = _playingMessageId == msg.id;

    final bubble = GestureDetector(
      onLongPress: () => _showMessageActions(msg, isMe: isMe),
      child: Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.74,
        ),
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: isMe
              ? scheme.primaryContainer
              : scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(16),
            topRight: const Radius.circular(16),
            bottomLeft: Radius.circular(isMe ? 16 : 4),
            bottomRight: Radius.circular(isMe ? 4 : 16),
          ),
        ),
        child: Column(
          crossAxisAlignment:
              isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            if (msg.isForwarded)
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.forward_rounded,
                      size: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 3),
                    Text(
                      'Forwarded',
                      style: TextStyle(
                        fontSize: 10,
                        fontStyle: FontStyle.italic,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            if (msg.hasReply)
              Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(
                  color: scheme.surface.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(8),
                  border: Border(
                    left: BorderSide(color: scheme.primary, width: 3),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      msg.replyToSender ?? 'Reply',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w900,
                        color: scheme.primary,
                      ),
                    ),
                    Text(
                      msg.replyToText ?? '',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11),
                    ),
                  ],
                ),
              ),
            if (imgBytes != null) ...[
              GestureDetector(
                onTap: () => _openFullImage(imgBytes!),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.memory(
                    imgBytes,
                    fit: BoxFit.cover,
                    height: 180,
                    width: 220,
                  ),
                ),
              ),
              if (msg.text.isNotEmpty) const SizedBox(height: 6),
            ],
            if (msg.hasVoiceNote) ...[
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      isPlayingThisVoice
                          ? Icons.pause_circle_filled_rounded
                          : Icons.play_circle_fill_rounded,
                      size: 32,
                      color: scheme.primary,
                    ),
                    onPressed: () => _togglePlayVoiceNote(msg),
                  ),
                  SizedBox(
                    width: 110,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        LinearProgressIndicator(
                          value: isPlayingThisVoice ? _playingProgress : 0.0,
                          minHeight: 5,
                          borderRadius: BorderRadius.circular(3),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '🎙️ ${(msg.audioDurationMs / 1000).ceil()}s voice note',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: _cyclePlaybackSpeed,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.surface.withValues(alpha: 0.6),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '${_playbackSpeed}x',
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
            if (msg.text.isNotEmpty)
              Text(
                msg.text,
                style: const TextStyle(fontSize: 15),
              ),
            if (msg.reactions.isNotEmpty) ...[
              const SizedBox(height: 4),
              Wrap(
                spacing: 4,
                children: [
                  for (final emoji in msg.reactions.values.toSet())
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.surface.withValues(alpha: 0.7),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '$emoji ${msg.reactions.values.where((v) => v == emoji).length}',
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 3),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (msg.isPinned)
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Icon(
                      Icons.push_pin_rounded,
                      size: 11,
                      color: scheme.primary,
                    ),
                  ),
                if (msg.isEdited)
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Text(
                      'edited',
                      style: TextStyle(
                        fontSize: 9,
                        fontStyle: FontStyle.italic,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                Text(
                  _formatTime(msg.createdAt),
                  style: TextStyle(
                    fontSize: 10,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                if (isMe) ...[
                  const SizedBox(width: 4),
                  _buildMessageReceiptIcon(msg, scheme),
                ],
                const SizedBox(width: 6),
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => _showMessageActions(msg, isMe: isMe),
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: Icon(
                      Icons.more_horiz_rounded,
                      size: 14,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );

    if (isMe) {
      return Align(
        alignment: Alignment.centerRight,
        child: bubble,
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Padding(
          padding: const EdgeInsets.only(
            right: 8,
            bottom: 6,
          ),
          child: LiveUserAvatar(
            services: widget.services,
            uid: widget.friendUid,
            fallbackAvatarId: widget.friendAvatar,
            fallbackPhotoBase64: widget.friendPhotoBase64,
            size: 30,
            enableFullScreenPreview: true,
          ),
        ),
        Flexible(child: bubble),
      ],
    );
  }
}
