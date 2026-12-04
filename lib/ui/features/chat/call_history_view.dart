import 'package:flutter/material.dart';

import '../../../core/services/app_services.dart';
import '../../../domain/models/social_models.dart';
import '../../../domain/models/user_profile.dart';
import '../../core/app_theme.dart';
import '../../core/widgets/live_user_avatar.dart';
import '../groups/group_detail_screen.dart';
import '../groups/group_video_call_screen.dart';
import '../groups/group_voice_call_screen.dart';
import 'friend_chat_screen.dart';
import 'video_call_screen.dart';
import 'voice_call_screen.dart';

enum CallHistoryFilter {
  all('All Calls'),
  missed('Missed'),
  voice('Voice'),
  video('Video'),
  group('Group Calls');

  const CallHistoryFilter(this.label);
  final String label;
}

/// Unified Recent Calls View for Voice & Video Calls (v4.1.0):
/// - Supports filtering by All Calls, Missed Calls, Voice Calls, and Video Calls.
/// - Displays participant profile picture, name, voice/video icon, incoming/outgoing indicator,
///   status (missed/declined/cancelled/busy/failed/completed), date/time, and call duration.
/// - Includes quick Voice Call, Video Call, Open Chat, Delete entry, Grouping, and Clear History.
class CallHistoryView extends StatefulWidget {
  const CallHistoryView({
    super.key,
    required this.services,
    required this.me,
    this.showHeaderTitle = true,
  });

  final AppServices services;
  final UserProfile? me;
  final bool showHeaderTitle;

  @override
  State<CallHistoryView> createState() => _CallHistoryViewState();
}

class _CallHistoryViewState extends State<CallHistoryView> {
  CallHistoryFilter _filter = CallHistoryFilter.all;

  String _formatDateTime(DateTime? dt) {
    if (dt == null) return 'Recent';
    final now = DateTime.now();
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    if (dt.year == now.year && dt.month == now.month && dt.day == now.day) {
      return 'Today, $hh:$mm';
    }
    final yesterday = now.subtract(const Duration(days: 1));
    if (dt.year == yesterday.year &&
        dt.month == yesterday.month &&
        dt.day == yesterday.day) {
      return 'Yesterday, $hh:$mm';
    }
    return '${dt.day}/${dt.month}/${dt.year} $hh:$mm';
  }

  String _formatDuration(int sec) {
    if (sec <= 0) return '';
    final m = (sec ~/ 60).toString().padLeft(2, '0');
    final s = (sec % 60).toString().padLeft(2, '0');
    return ' • $m:$s';
  }

  bool _matchesFilter(VoiceCallSession c, String uid) {
    switch (_filter) {
      case CallHistoryFilter.all:
        return true;
      case CallHistoryFilter.missed:
        return c.status == 'missed' ||
            c.status == 'declined' ||
            c.status == 'cancelled' ||
            c.status == 'busy' ||
            c.status == 'failed';
      case CallHistoryFilter.voice:
        return !c.isVideoCall;
      case CallHistoryFilter.video:
        return c.isVideoCall;
      case CallHistoryFilter.group:
        return c.isGroupCall;
    }
  }

  @override
  Widget build(BuildContext context) {
    final uid = widget.services.game.currentUid;
    final scheme = Theme.of(context).colorScheme;

    return StreamBuilder<List<VoiceCallSession>>(
      stream: widget.services.voiceCall.watchCallHistory(uid),
      builder: (context, snap) {
        final rawCalls = snap.data ?? const [];
        final filtered = rawCalls
            .where((c) => _matchesFilter(c, uid))
            .toList(growable: false);

        // Deduplicate per-member fan-out records from the same group call session
        // (e.g., when initiating a 5-member group call creates 4 alert docs within a few seconds),
        // then group consecutive calls with the same peer/group, callType, direction & status.
        final deduped = <_GroupedCallEntry>[];
        for (final c in filtered) {
          final isOutgoing = c.callerUid == uid;
          if (c.isGroupCall && isOutgoing) {
            final existingIdx = deduped.indexWhere((e) {
              if (!e.isOutgoing || !e.latest.isGroupCall) return false;
              if (e.latest.groupId != c.groupId || e.latest.callType != c.callType) {
                return false;
              }
              final t1 = e.latest.createdAt;
              final t2 = c.createdAt;
              if (t1 == null || t2 == null) return false;
              return t1.difference(t2).inSeconds.abs() <= 20;
            });
            if (existingIdx >= 0) {
              final existing = deduped[existingIdx];
              existing.callIds.add(c.callId);
              // Prefer completed/active record with longest duration over unanswered fan-out docs
              final existingGood = existing.latest.status == 'ended' ||
                  existing.latest.status == 'active';
              final candGood = c.status == 'ended' || c.status == 'active';
              if ((candGood && !existingGood) ||
                  (candGood == existingGood &&
                      c.durationSeconds > existing.latest.durationSeconds)) {
                deduped[existingIdx] = _GroupedCallEntry(
                  peerKey: existing.peerKey,
                  isOutgoing: existing.isOutgoing,
                  latest: c,
                  callIds: existing.callIds,
                );
              }
              continue;
            }
          }

          final peerKey = c.isGroupCall
              ? 'grp_${c.groupId}_${c.callType}'
              : '${c.peerUidFor(uid)}_${c.callType}';
          deduped.add(
            _GroupedCallEntry(
              peerKey: peerKey,
              isOutgoing: isOutgoing,
              latest: c,
              callIds: [c.callId],
            ),
          );
        }

        final grouped = <_GroupedCallEntry>[];
        for (final item in deduped) {
          if (grouped.isNotEmpty &&
              grouped.last.peerKey == item.peerKey &&
              grouped.last.isOutgoing == item.isOutgoing &&
              grouped.last.latest.status == item.latest.status) {
            grouped.last.callIds.addAll(item.callIds);
          } else {
            grouped.add(item);
          }
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (widget.showHeaderTitle)
                  const Expanded(
                    child: Text(
                      '📞 Recent Calls',
                      style: TextStyle(
                        fontWeight: FontWeight.w900,
                        fontSize: 16,
                      ),
                    ),
                  )
                else
                  Expanded(
                    child: Text(
                      '${filtered.length} ${filtered.length == 1 ? 'call' : 'calls'}',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                if (rawCalls.isNotEmpty)
                  TextButton.icon(
                    onPressed: () async {
                      final confirmed = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('Clear Call History?'),
                          content: const Text(
                            'This will remove all voice and video call records from your history.',
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(ctx, false),
                              child: const Text('Cancel'),
                            ),
                            FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: scheme.error,
                                foregroundColor: scheme.onError,
                              ),
                              onPressed: () => Navigator.pop(ctx, true),
                              child: const Text('Clear All'),
                            ),
                          ],
                        ),
                      );
                      if (confirmed == true) {
                        await widget.services.voiceCall
                            .clearAllCallHistory(uid);
                      }
                    },
                    icon: const Icon(Icons.delete_sweep_rounded, size: 18),
                    label: const Text('Clear All'),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            // Filter Chips: All Calls, Missed, Voice, Video
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final f in CallHistoryFilter.values)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        avatar: Icon(
                          f == CallHistoryFilter.video
                              ? Icons.videocam_rounded
                              : (f == CallHistoryFilter.voice
                                  ? Icons.call_rounded
                                  : (f == CallHistoryFilter.group
                                      ? Icons.groups_rounded
                                      : (f == CallHistoryFilter.missed
                                          ? Icons.call_missed_rounded
                                          : Icons.history_rounded))),
                          size: 16,
                        ),
                        label: Text(f.label),
                        selected: _filter == f,
                        onSelected: (_) => setState(() => _filter = f),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            if (grouped.isEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Center(
                    child: Column(
                      children: [
                        Icon(
                          _filter == CallHistoryFilter.video
                              ? Icons.videocam_off_outlined
                              : Icons.call_outlined,
                          size: 38,
                          color: scheme.onSurfaceVariant,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          _filter == CallHistoryFilter.all
                              ? 'No recent calls yet.\nStart a voice or video call with a friend or group!'
                              : 'No ${_filter.label.toLowerCase()} calls found.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else
              for (final entry in grouped)
                _buildCallTile(context, uid, scheme, entry),
          ],
        );
      },
    );
  }

  Widget _buildCallTile(
    BuildContext context,
    String uid,
    ColorScheme scheme,
    _GroupedCallEntry entry,
  ) {
    final c = entry.latest;
    final isOutgoing = entry.isOutgoing;
    final peerUid = c.peerUidFor(uid);
    final peerName = c.isGroupCall
        ? (c.groupName ?? 'Friend Group')
        : c.peerNameFor(uid);
    final peerAvatar = c.peerAvatarFor(uid);

    final isMissedOrFailed = c.status == 'missed' ||
        c.status == 'declined' ||
        c.status == 'cancelled' ||
        c.status == 'busy' ||
        c.status == 'failed';

    final String statusLabel;
    switch (c.status) {
      case 'missed':
        statusLabel = isOutgoing ? 'No Answer' : 'Missed';
        break;
      case 'declined':
        statusLabel = 'Declined';
        break;
      case 'cancelled':
        statusLabel = 'Cancelled';
        break;
      case 'busy':
        statusLabel = 'Busy';
        break;
      case 'failed':
        statusLabel = 'Failed';
        break;
      case 'ringing':
      case 'active':
        statusLabel = 'Ongoing';
        break;
      default:
        statusLabel = isOutgoing ? 'Outgoing' : 'Incoming';
    }

    final typeTag = c.isGroupCall
        ? (c.isVideoCall ? 'Group Video' : 'Group Voice')
        : (c.isVideoCall ? 'Video' : 'Voice');
    final initiatorHint = c.isGroupCall && !isOutgoing
        ? ' • by ${c.callerName}'
        : '';
    final countBadge =
        entry.callIds.length > 1 ? ' (${entry.callIds.length})' : '';

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 4,
          ),
          leading: LiveUserAvatar(
            services: widget.services,
            uid: peerUid,
            fallbackAvatarId: peerAvatar,
            size: 44,
          ),
          title: Row(
            children: [
              Icon(
                c.isGroupCall
                    ? Icons.groups_rounded
                    : (c.isVideoCall
                        ? Icons.videocam_rounded
                        : Icons.call_rounded),
                size: 15,
                color: c.isVideoCall ? AppTheme.purpleAccent : AppTheme.cyanAccent,
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  '$peerName$countBadge',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    color:
                        isMissedOrFailed && !isOutgoing ? scheme.error : null,
                  ),
                ),
              ),
            ],
          ),
          subtitle: Row(
            children: [
              Icon(
                isMissedOrFailed
                    ? Icons.call_missed_rounded
                    : (isOutgoing
                        ? Icons.call_made_rounded
                        : Icons.call_received_rounded),
                size: 14,
                color: isMissedOrFailed ? scheme.error : Colors.green,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  '$typeTag$initiatorHint • $statusLabel${_formatDuration(c.durationSeconds)} • ${_formatDateTime(c.createdAt)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11.5),
                ),
              ),
            ],
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: c.isGroupCall ? 'Join Group Call' : 'Voice Call',
                icon: const Icon(
                  Icons.call_rounded,
                  color: AppTheme.cyanAccent,
                  size: 20,
                ),
                onPressed: () {
                  if (c.isGroupCall && c.groupId != null) {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => GroupVoiceCallScreen(
                          services: widget.services,
                          groupId: c.groupId!,
                          myName: widget.me?.nickname ?? 'Player',
                          myAvatar: widget.me?.avatarId ?? 'astro',
                        ),
                      ),
                    );
                  } else if (peerUid.isNotEmpty) {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => VoiceCallScreen.outgoing(
                          services: widget.services,
                          calleeUid: peerUid,
                          calleeName: peerName,
                          calleeAvatar: peerAvatar,
                          callerName: widget.me?.nickname ?? 'Player',
                          callerAvatar: widget.me?.avatarId ?? 'astro',
                        ),
                      ),
                    );
                  }
                },
              ),
              if (c.isGroupCall && c.groupId != null)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Group Video Call',
                  icon: const Icon(
                    Icons.videocam_rounded,
                    color: AppTheme.purpleAccent,
                    size: 21,
                  ),
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => GroupVideoCallScreen(
                          services: widget.services,
                          groupId: c.groupId!,
                          myName: widget.me?.nickname ?? 'Player',
                          myAvatar: widget.me?.avatarId ?? 'astro',
                        ),
                      ),
                    );
                  },
                )
              else if (!c.isGroupCall && peerUid.isNotEmpty)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Video Call',
                  icon: const Icon(
                    Icons.videocam_rounded,
                    color: AppTheme.purpleAccent,
                    size: 21,
                  ),
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => VideoCallScreen.outgoing(
                          services: widget.services,
                          calleeUid: peerUid,
                          calleeName: peerName,
                          calleeAvatar: peerAvatar,
                          callerName: widget.me?.nickname ?? 'Player',
                          callerAvatar: widget.me?.avatarId ?? 'astro',
                        ),
                      ),
                    );
                  },
                ),
              PopupMenuButton<String>(
                padding: EdgeInsets.zero,
                iconSize: 19,
                onSelected: (action) async {
                  if (action == 'group_chat' &&
                      c.isGroupCall &&
                      c.groupId != null) {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => GroupDetailScreen(
                          services: widget.services,
                          groupId: c.groupId!,
                        ),
                      ),
                    );
                  } else if (action == 'chat' &&
                      !c.isGroupCall &&
                      peerUid.isNotEmpty) {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => FriendChatScreen(
                          services: widget.services,
                          friendUid: peerUid,
                          friendName: peerName,
                          friendAvatar: peerAvatar,
                        ),
                      ),
                    );
                  } else if (action == 'delete') {
                    for (final id in entry.callIds) {
                      await widget.services.voiceCall
                          .deleteCallHistoryEntry(id);
                    }
                  }
                },
                itemBuilder: (_) => [
                  if (c.isGroupCall && c.groupId != null)
                    const PopupMenuItem(
                      value: 'group_chat',
                      child: Text('Open Group Conversation'),
                    ),
                  if (!c.isGroupCall && peerUid.isNotEmpty)
                    const PopupMenuItem(
                      value: 'chat',
                      child: Text('Open Conversation'),
                    ),
                  const PopupMenuItem(
                    value: 'delete',
                    child: Text('Delete Entry'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GroupedCallEntry {
  _GroupedCallEntry({
    required this.peerKey,
    required this.isOutgoing,
    required this.latest,
    required this.callIds,
  });

  final String peerKey;
  final bool isOutgoing;
  final VoiceCallSession latest;
  final List<String> callIds;
}
