import 'package:flutter/material.dart';

import '../../core/widgets/footer.dart';
import '../../core/widgets/melow_logo.dart';

class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('About')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const SizedBox(height: 12),
          const Center(child: MelowLogo(size: 104, borderRadius: 26)),
          const SizedBox(height: 16),
          Text(
            'Melow Tic Tac Toe',
            textAlign: TextAlign.center,
            style: Theme.of(context)
                .textTheme
                .headlineSmall
                ?.copyWith(fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 4),
          Text(
            'Version 4.2.3 (Build 28)',
            textAlign: TextAlign.center,
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 20),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'What’s New in Version 4.2',
                    style: Theme.of(context)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 10),
                  const _Bullet(
                    text: 'Fixed Find Friend by Code permission error (works cleanly across Public, Friends-Only, and Private profiles while preserving privacy masking) and verified all 55+ game, chat, notification, and 1-to-1 / 5-way group call Firestore flows end-to-end',
                  ),
                  const _Bullet(
                    text: 'Fixed Group Voice & Group Video Call Firestore rule evaluation limit (verified against Firestore Emulator), accurate Group Call history logging & deduplication in Recent Calls, and 5-member live video preview reliability with ICE auto-recovery',
                  ),
                  const _Bullet(
                    text: 'Fixed video call connection crashes (safe Android renderer teardown, stable video view keys & Unified Plan transceiver binding) and added built-in TURN relay support so 1-to-1 and Group Video Calls display remote video reliably over 4G/5G mobile data',
                  ),
                  const _Bullet(
                    text: 'Fixed Group Voice & Group Video Call Firestore permissions, switched Voice Calls to answer in Earpiece mode (Speaker OFF) by default, and kept friends on calls showing as Online for privacy',
                  ),
                  const _Bullet(
                    text: 'Fixed 1-to-1 Video Calling remote video rendering (Unified Plan SDP ordering, composite remote stream binding, real WebRTC RTP stats verification, ICE disconnect recovery & honest media state labels)',
                  ),
                  const _Bullet(
                    text: 'Fixed Incoming Video & Voice Call notification tap navigation with a dedicated full-screen Incoming Call screen, server-fresh session validation, stale call handling, and duplicate-screen protection',
                  ),
                  const _Bullet(
                    text: 'New 5-Participant Group Video Calling (Adaptive WebRTC Mesh) with 2/3/4/5 responsive video grids, Active Speaker / Equal Grid / Pinned layouts, independent participant states, Host Transfer & End Call for Everyone',
                  ),
                  const _Bullet(
                    text: 'Group Voice-to-Video Call Upgrade on the same session, Minimized Group Video Floating Preview & Android PiP during gameplay, and Group Call History filter',
                  ),
                  const _Bullet(
                    text: 'Redesigned Friends Hub with 3 dedicated swipeable sub-tabs: Friends (with live search & Shareable Code / Create Group), Recent Chats (WhatsApp-style pinned, muted, unread & typing indicators), and Recent Calls (unified Voice & Video history with filters)',
                  ),
                  const _Bullet(
                    text: 'Real-Time 1-to-1 Video Calling with private local outgoing preview, full-screen remote video, draggable corner preview (tap to swap views), front/rear camera flip, adaptive video quality (Data Saver / Auto / HD 720p), and audio-only fallback',
                  ),
                  const _Bullet(
                    text: 'Live Voice-to-Video Call Upgrade (with recipient approval) & Switch to Voice-Only inside the same call session',
                  ),
                  const _Bullet(
                    text: 'Minimized Video Calls with movable Floating Video Preview while playing games or chatting, plus Native Android Picture-in-Picture (PiP) mode & Ongoing Video Call Notification controls',
                  ),
                  const _Bullet(
                    text: 'New Video Calling preferences in Settings: Default Camera, Join with Camera Off, PiP Mode, Mobile Data Saver, Video Quality, and Who Can Video Call Me',
                  ),
                  const _Bullet(
                    text: 'Centralized Voice Calling System with global Minimized Call Bar across all screens & games, Ongoing Call Notification with Mute/End actions, Heartbeat crash/disconnect auto-termination, and Call History',
                  ),
                  const _Bullet(
                    text: 'Advanced Messaging System with Delivery & Read Receipts (Single/Double/Blue ticks), Voice Messages with waveform & playback speed (1x/1.5x/2x), Reply, Edit, Reactions, Pin, Forward, Search, Typing Indicator, and Direct Reply from notifications',
                  ),
                  const _Bullet(
                    text: 'Live User Presence (Online, In a game, Last seen) and dedicated Communication Settings',
                  ),
                  const _Bullet(
                    text: 'WhatsApp-style background call & message notifications: incoming calls and messages ring and pop up even when your phone is locked or you are using another app, with direct Answer & Decline actions',
                  ),
                  const _Bullet(
                    text: 'Multi-participant Group Voice Calls (up to 5 members in a single call) with simultaneous ringing, live participant profiles & speaking indicators, and anytime leave/rejoin',
                  ),
                  const _Bullet(
                    text: 'Live room rejoin detection: when an opponent leaves and rejoins the same match room, the "opponent left" message disappears automatically and notifies that your opponent is back',
                  ),
                  const _Bullet(
                    text: 'New Melow Tic Tac Toe app logo across launcher icons, native splash screen, headers, and share cards',
                  ),
                  const _Bullet(
                    text: 'Home tab Your Arena Stats card showing Played, Wins, Losses, Draws, Streak & Melow Cups separately for Single Player and Multiplayer',
                  ),
                  const _Bullet(
                    text: 'Group members numbered 1, 2, 3, 4, 5 before tournament completion, with full Match Results, Final Rankings & Shareable Tournament Result Card upon completion',
                  ),
                  const _Bullet(
                    text: 'Auto-generated Group Tournament Fixtures (User1 vs User2) with private Room Codes visible only to the 2 match participants & end-of-tournament Champion 🥇 / Runner-Up 🥈 Summary',
                  ),
                  const _Bullet(
                    text: 'Live Android notifications & in-app alerts for incoming Friend Requests & Match Challenges, with Mark Read & Erase All in Notifications',
                  ),
                  const _Bullet(
                    text: 'Cancel pending Friend Requests directly on the Global Top 100 Ranks tab, plus Delete Profile & release username for reuse',
                  ),
                  const _Bullet(
                    text: 'Expanded universal Avatar gallery with 8 new avatars and full Group Chat sender names & message controls',
                  ),
                  const _Bullet(
                    text: 'Create a Friend Group with your own Friend Code (choose 2–5 max members) and share your code for friends to join & play',
                  ),
                  const _Bullet(
                    text: 'Send Friend Requests directly to players on the Global Top 100 list (with an enable/disable toggle in Privacy Settings)',
                  ),
                  const _Bullet(
                    text: 'Redesigned neon arcade Login Screen background & live Notification Bell with Clear All across all tabs',
                  ),
                  const _Bullet(
                    text: '5-Player Friend Groups with 2-player matches, Final Match for the Melow Challenge Champion Cup 🏆, Group Rankings, Group Chat & Group Voice Calls',
                  ),
                  const _Bullet(
                    text: 'Player Account Registration & Startup Login with Username (min 4 chars) & Password (min 6 chars) alongside Quick Anonymous Login',
                  ),
                  const _Bullet(
                    text: 'Melow All-Challenge Cup, Melow Grand Challenge Cup & Melow Grand Slam Cup awarded when all Single Player or Multiplayer challenges are won',
                  ),
                  const _Bullet(
                    text: 'Dual symbol selection (My Symbol & Bot Symbol) in Single Player and detailed Played • Won • Lost • Draw difficulty statistics',
                  ),
                  const _Bullet(
                    text: 'Offline-ready Single Player (Player vs System) mode with Easy, Normal, Hard & Impossible difficulties',
                  ),
                  const _Bullet(
                    text: 'Classic, Tournament (BO3/5/7) & Blitz (5s) solo modes with Practice Hints & Undo',
                  ),
                  const _Bullet(
                    text: 'Separate Single Player Statistics, difficulty breakdown, Solo Cups & 8 Solo Achievements',
                  ),
                  const _Bullet(
                    text: 'Streamlined Player Profile tab featuring Online & Solo Game Summaries',
                  ),
                  const _Bullet(
                    text: 'Instant Melow Cup trophies, achievements & stats sync after every tournament win',
                  ),
                  const _Bullet(
                    text: '100+ categorized emojis including Boy 👦, Girl 👧 & funny emojis',
                  ),
                  const _Bullet(
                    text: 'Direct Friend Chat with Gallery/Camera photo sharing & live WebRTC Voice Calls',
                  ),
                  const _Bullet(
                    text: 'Custom Profile Photo selection directly from your phone gallery',
                  ),
                  const _Bullet(
                    text: 'Live Notifications Center for calls, friend requests, challenges & unread messages',
                  ),
                  const _Bullet(
                    text: 'Refined mobile typography & button alignment across all screen sizes',
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Developer & Credits',
                    style: Theme.of(context)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Developed at Melow Labs.\n'
                    'Powered by Flutter, Firebase Authentication, Cloud Firestore, and WebRTC.',
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          const MelowFooter(),
        ],
      ),
    );
  }
}

class _Bullet extends StatelessWidget {
  const _Bullet({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('•  ', style: TextStyle(fontWeight: FontWeight.bold)),
          Expanded(child: Text(text)),
        ],
      ),
    );
  }
}
