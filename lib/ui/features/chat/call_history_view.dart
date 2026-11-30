import 'package:flutter/material.dart';

import '../../../core/services/app_services.dart';
import '../../../domain/models/social_models.dart';
import '../../../domain/models/user_profile.dart';
import '../../core/app_theme.dart';
import '../../core/widgets/live_user_avatar.dart';
import '../groups/group_voice_call_screen.dart';
import 'friend_chat_screen.dart';
import 'voice_call_screen.dart';

/// Dedicated Call History Section / Sheet (Part A.10):
/// - Displays Incoming, Outgoing, Missed, Declined, Completed, and Failed calls.
/// - Shows Participant name, Date & Time, Call Duration, Call Again button,
///   Open Conversation button, per-entry Delete, and Clear All Call History.
/// - Groups repeated calls from the same participant cleanly with a badge count.
class CallHistoryView extends StatelessWidget {
  const CallHistoryView({
    super.key,
    required this.services,
    required this.me,
  });

  final AppServices services;
  final UserProfile? me;

  String _formatDateTime(DateTime? dt) {
    if (dt == null) return 'Recent';
    final now = DateTime.now();
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    if (dt.year == now.year && dt.month == now.month && dt.day == now.day) {
      return 'Today, $hh:$mm';
    }
    return '${dt.day}/${dt.month}/${dt.year} $hh:$mm';
  }

  String _formatDuration(int sec) {
    if (sec <= 0) return '';
    final m = (sec ~/ 60).toString().padLeft(2, '0');
    final s = (sec % 60).toString().padLeft(2, '0');
    return ' • $m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final uid = services.game.currentUid;
    final scheme = Theme.of(context).colorScheme;

    return StreamBuilder<List<VoiceCallSession>>(
      stream: services.voiceCall.watchCallHistory(uid),
      builder: (context, snap) {
        final rawCalls = snap.data ?? const [];

        // Group consecutive calls with the same peer/group & direction/status
        final grouped = <_GroupedCallEntry>[];
        for (final c in rawCalls) {
          final peerKey = c.isGroupCall
              ? 'grp_${c.groupId}'
              : c.peerUidFor(uid);
          final isOutgoing = c.callerUid == uid;
          if (grouped.isNotEmpty &&
              grouped.last.peerKey == peerKey &&
              grouped.last.isOutgoing == isOutgoing &&
              grouped.last.latest.status == c.status) {
            grouped.last.callIds.add(c.callId);
          } else {
            grouped.add(
              _GroupedCallEntry(
                peerKey: peerKey,
                isOutgoing: isOutgoing,
                latest: c,
                callIds: [c.callId],
              ),
            );
          }
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    '📞 Call History',
                    style: TextStyle(
                      fontWeight: FontWeight.w900,
                      fontSize: 16,
                    ),
                  ),
                ),
                if (rawCalls.isNotEmpty)
                  TextButton.icon(
                    onPressed: () =>
                        services.voiceCall.clearAllCallHistory(uid),
                    icon: const Icon(Icons.delete_sweep_rounded, size: 18),
                    label: const Text('Clear History'),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            if (grouped.isEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(22),
                  child: Center(
                    child: Text(
                      'No recent voice calls yet. Start a 1-on-1 or Group voice call with friends!',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: scheme.onSurfaceVariant),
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

    final isMissedOrDeclined = c.status == 'missed' ||
        c.status == 'declined' ||
        c.status == 'cancelled' ||
        c.status == 'failed';

    final String statusLabel;
    switch (c.status) {
      case 'missed':
        statusLabel = isOutgoing ? 'Unanswered' : 'Missed Call';
        break;
      case 'declined':
        statusLabel = 'Declined';
        break;
      case 'cancelled':
        statusLabel = 'Cancelled';
        break;
      case 'failed':
        statusLabel = 'Failed';
        break;
      case 'ringing':
      case 'active':
        statusLabel = 'Active / Ringing';
        break;
      default:
        statusLabel = isOutgoing ? 'Outgoing Call' : 'Incoming Call';
    }

    final countBadge = entry.callIds.length > 1 ? ' (${entry.callIds.length})' : '';

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        child: ListTile(
          leading: LiveUserAvatar(
            services: services,
            uid: peerUid,
            fallbackAvatarId: peerAvatar,
            size: 42,
          ),
          title: Text(
            '$peerName$countBadge',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontWeight: FontWeight.w800,
              color: isMissedOrDeclined && !isOutgoing ? scheme.error : null,
            ),
          ),
          subtitle: Row(
            children: [
              Icon(
                isMissedOrDeclined
                    ? Icons.call_missed_rounded
                    : (isOutgoing
                        ? Icons.call_made_rounded
                        : Icons.call_received_rounded),
                size: 14,
                color: isMissedOrDeclined ? scheme.error : Colors.green,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  '$statusLabel${_formatDuration(c.durationSeconds)} • ${_formatDateTime(c.createdAt)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ],
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!c.isGroupCall && peerUid.isNotEmpty)
                IconButton(
                  tooltip: 'Open Conversation',
                  icon: const Icon(Icons.chat_bubble_outline_rounded, size: 20),
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => FriendChatScreen(
                          services: services,
                          friendUid: peerUid,
                          friendName: peerName,
                          friendAvatar: peerAvatar,
                        ),
                      ),
                    );
                  },
                ),
              IconButton(
                tooltip: 'Call Again',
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
                          services: services,
                          groupId: c.groupId!,
                          myName: me?.nickname ?? 'Player',
                          myAvatar: me?.avatarId ?? 'astro',
                        ),
                      ),
                    );
                  } else if (peerUid.isNotEmpty) {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => VoiceCallScreen.outgoing(
                          services: services,
                          calleeUid: peerUid,
                          calleeName: peerName,
                          calleeAvatar: peerAvatar,
                          callerName: me?.nickname ?? 'Player',
                          callerAvatar: me?.avatarId ?? 'astro',
                        ),
                      ),
                    );
                  }
                },
              ),
              IconButton(
                tooltip: 'Delete Entry',
                icon: Icon(
                  Icons.close_rounded,
                  size: 18,
                  color: scheme.onSurfaceVariant,
                ),
                onPressed: () async {
                  for (final id in entry.callIds) {
                    await services.voiceCall.deleteCallHistoryEntry(id);
                  }
                },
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
