import 'package:flutter/material.dart';

import '../../../core/services/app_services.dart';
import '../../../core/services/sound_service.dart';
import '../../../domain/models/user_profile.dart';
import '../../core/widgets/footer.dart';
import '../about/about_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.services});

  final AppServices services;

  @override
  Widget build(BuildContext context) {
    final prefs = services.preferences;
    final uid = services.game.currentUid;

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListenableBuilder(
        listenable: prefs,
        builder: (context, _) {
          return StreamBuilder<UserProfile?>(
            stream: services.profile.watchProfile(uid),
            builder: (context, snap) {
              final profile = snap.data;
              return ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  const _SectionHeader(title: 'Appearance'),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Theme Mode',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: SegmentedButton<ThemeMode>(
                              showSelectedIcon: false,
                              segments: const [
                                ButtonSegment(
                                  value: ThemeMode.system,
                                  icon: Icon(Icons.brightness_auto_rounded,
                                      size: 18),
                                  label: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text('System'),
                                  ),
                                ),
                                ButtonSegment(
                                  value: ThemeMode.light,
                                  icon:
                                      Icon(Icons.light_mode_rounded, size: 18),
                                  label: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text('Light'),
                                  ),
                                ),
                                ButtonSegment(
                                  value: ThemeMode.dark,
                                  icon: Icon(Icons.dark_mode_rounded, size: 18),
                                  label: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text('Dark'),
                                  ),
                                ),
                              ],
                              selected: {prefs.themeMode},
                              onSelectionChanged: (values) {
                                services.sound.play(SoundEffect.click);
                                prefs.setThemeMode(values.first);
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  const _SectionHeader(title: 'Audio, Haptics & Accessibility'),
                  Card(
                    child: Column(
                      children: [
                        SwitchListTile(
                          secondary: const Icon(Icons.volume_up_rounded),
                          title: const Text('Sound Effects'),
                          subtitle: const Text('Moves, wins, draws & trophies'),
                          value: prefs.soundEnabled,
                          onChanged: (v) async {
                            await prefs.setSoundEnabled(v);
                            if (v) services.sound.play(SoundEffect.click);
                          },
                        ),
                        const Divider(height: 1),
                        SwitchListTile(
                          secondary: const Icon(Icons.vibration_rounded),
                          title: const Text('Vibration & Haptics'),
                          subtitle: const Text('Tactile feedback on valid moves'),
                          value: prefs.hapticsEnabled,
                          onChanged: (v) async {
                            await prefs.setHapticsEnabled(v);
                            if (v) services.sound.hapticLight();
                          },
                        ),
                        const Divider(height: 1),
                        SwitchListTile(
                          secondary: const Icon(Icons.emoji_emotions_outlined),
                          title: const Text('Mute Live Reactions'),
                          subtitle: const Text(
                            'Hide floating emojis & quick taunts during matches',
                          ),
                          value: prefs.reactionsMuted,
                          onChanged: (v) => prefs.setReactionsMuted(v),
                        ),
                        const Divider(height: 1),
                        SwitchListTile(
                          secondary: const Icon(Icons.motion_photos_off_rounded),
                          title: const Text('Reduced Motion'),
                          subtitle: const Text(
                            'Simplify wheel spins, confetti & transitions',
                          ),
                          value: prefs.reducedMotion,
                          onChanged: (v) => prefs.setReducedMotion(v),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  const _SectionHeader(
                    title: 'Communication Settings (Voice Calls & Messaging)',
                  ),
                  Card(
                    child: Column(
                      children: [
                        SwitchListTile(
                          secondary: const Icon(Icons.done_all_rounded),
                          title: const Text('Read Receipts (Blue Ticks)'),
                          subtitle: const Text(
                            'Show double blue ticks when messages are read',
                          ),
                          value: prefs.readReceiptsEnabled,
                          onChanged: (v) => prefs.setReadReceiptsEnabled(v),
                        ),
                        const Divider(height: 1),
                        SwitchListTile(
                          secondary: const Icon(Icons.circle_notifications_outlined),
                          title: const Text('Online Status Visibility'),
                          subtitle: const Text(
                            'Allow friends to see when you are online or in a game',
                          ),
                          value: prefs.showOnlineStatus,
                          onChanged: (v) async {
                            await prefs.setShowOnlineStatus(v);
                            await services.profile.updatePresenceStatus(
                              'online',
                              force: true,
                              showOnlineStatus: v,
                            );
                          },
                        ),
                        const Divider(height: 1),
                        SwitchListTile(
                          secondary: const Icon(Icons.schedule_rounded),
                          title: const Text('Last Seen Visibility'),
                          subtitle: const Text(
                            'Allow friends to see your last seen time',
                          ),
                          value: prefs.showLastSeen,
                          onChanged: (v) async {
                            await prefs.setShowLastSeen(v);
                            await services.profile.updatePresenceStatus(
                              'online',
                              force: true,
                              showLastSeen: v,
                            );
                          },
                        ),
                        const Divider(height: 1),
                        SwitchListTile(
                          secondary: const Icon(Icons.visibility_outlined),
                          title: const Text('Lock-Screen & Notification Message Previews'),
                          subtitle: const Text(
                            'Show message text preview inside notifications',
                          ),
                          value: prefs.messagePreviewEnabled,
                          onChanged: (v) => prefs.setMessagePreviewEnabled(v),
                        ),
                        const Divider(height: 1),
                        SwitchListTile(
                          secondary: const Icon(Icons.notifications_active_outlined),
                          title: const Text('In-Game Message Banners'),
                          subtitle: const Text(
                            'Show compact message banners while playing a match',
                          ),
                          value: prefs.inGameMessageBanners,
                          onChanged: (v) => prefs.setInGameMessageBanners(v),
                        ),
                        const Divider(height: 1),
                        SwitchListTile(
                          secondary: const Icon(Icons.speaker_phone_rounded),
                          title: const Text('Default Speakerphone on Voice Calls'),
                          subtitle: const Text(
                            'Off by default (earpiece); turn on to answer voice calls on speakerphone',
                          ),
                          value: prefs.defaultCallSpeaker,
                          onChanged: (v) => prefs.setDefaultCallSpeaker(v),
                        ),
                        const Divider(height: 1),
                        SwitchListTile(
                          secondary: const Icon(Icons.cloud_download_outlined),
                          title: const Text('Auto-Download Chat Media & Voice Notes'),
                          subtitle: const Text(
                            'Automatically load photos and voice notes in conversations',
                          ),
                          value: prefs.autoDownloadMedia,
                          onChanged: (v) => prefs.setAutoDownloadMedia(v),
                        ),
                        const Divider(height: 1),
                        SwitchListTile(
                          secondary: const Icon(Icons.camera_front_rounded),
                          title: const Text('Default to Front Camera'),
                          subtitle: const Text(
                            'Start 1-on-1 video calls with the front-facing camera',
                          ),
                          value: prefs.defaultFrontCamera,
                          onChanged: (v) => prefs.setDefaultFrontCamera(v),
                        ),
                        const Divider(height: 1),
                        SwitchListTile(
                          secondary: const Icon(Icons.videocam_off_outlined),
                          title: const Text('Camera Off When Joining Video Call'),
                          subtitle: const Text(
                            'Join video calls with camera muted until you turn it on',
                          ),
                          value: prefs.joinVideoCameraOff,
                          onChanged: (v) => prefs.setJoinVideoCameraOff(v),
                        ),
                        const Divider(height: 1),
                        SwitchListTile(
                          secondary:
                              const Icon(Icons.picture_in_picture_alt_rounded),
                          title: const Text('Picture-in-Picture (PiP) Mode'),
                          subtitle: const Text(
                            'Keep a floating video preview when switching apps on Android',
                          ),
                          value: prefs.pipEnabled,
                          onChanged: (v) => prefs.setPipEnabled(v),
                        ),
                        const Divider(height: 1),
                        SwitchListTile(
                          secondary: const Icon(Icons.data_saver_on_rounded),
                          title: const Text('Mobile Data Saver for Video Calls'),
                          subtitle: const Text(
                            'Reduce video resolution & bitrate to conserve mobile data',
                          ),
                          value: prefs.mobileDataSaver,
                          onChanged: (v) => prefs.setMobileDataSaver(v),
                        ),
                        const Divider(height: 1),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Preferred Video Call Quality',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(height: 8),
                              SizedBox(
                                width: double.infinity,
                                child: SegmentedButton<String>(
                                  showSelectedIcon: false,
                                  segments: const [
                                    ButtonSegment(
                                      value: 'data_saver',
                                      label: Text('Low'),
                                    ),
                                    ButtonSegment(
                                      value: 'auto',
                                      label: Text('Auto'),
                                    ),
                                    ButtonSegment(
                                      value: 'high',
                                      label: Text('HD 720p'),
                                    ),
                                  ],
                                  selected: {prefs.preferredVideoQuality},
                                  onSelectionChanged: (v) =>
                                      prefs.setPreferredVideoQuality(v.first),
                                ),
                              ),
                              const SizedBox(height: 12),
                              const Text(
                                'Who Can Video Call Me',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(height: 8),
                              SizedBox(
                                width: double.infinity,
                                child: SegmentedButton<String>(
                                  showSelectedIcon: false,
                                  segments: const [
                                    ButtonSegment(
                                      value: 'friends',
                                      label: Text('Friends'),
                                    ),
                                    ButtonSegment(
                                      value: 'everyone',
                                      label: Text('Everyone'),
                                    ),
                                    ButtonSegment(
                                      value: 'nobody',
                                      label: Text('Nobody'),
                                    ),
                                  ],
                                  selected: {prefs.whoCanVideoCallMe},
                                  onSelectionChanged: (v) =>
                                      prefs.setWhoCanVideoCallMe(v.first),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (profile != null) ...[
                    const SizedBox(height: 16),
                    const _SectionHeader(title: 'Privacy & Profile Management'),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Whole Profile Visibility (Picture & Name)',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(height: 8),
                            SizedBox(
                              width: double.infinity,
                              child: SegmentedButton<ProfileVisibility>(
                                showSelectedIcon: false,
                                segments: const [
                                  ButtonSegment(
                                    value: ProfileVisibility.public,
                                    icon: Icon(Icons.public_rounded, size: 16),
                                    label: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text('Public'),
                                    ),
                                  ),
                                  ButtonSegment(
                                    value: ProfileVisibility.friends,
                                    icon: Icon(Icons.group_rounded, size: 16),
                                    label: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text('Friends Only'),
                                    ),
                                  ),
                                  ButtonSegment(
                                    value: ProfileVisibility.private,
                                    icon: Icon(
                                      Icons.lock_outline_rounded,
                                      size: 16,
                                    ),
                                    label: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text('Private'),
                                    ),
                                  ),
                                ],
                                selected: {profile.profileVisibility},
                                onSelectionChanged: (v) {
                                  final chosen = v.first;
                                  services.profile.updateProfile(
                                    nickname: profile.nickname,
                                    avatarId: profile.avatarId,
                                    preferredEmoji: profile.preferredEmoji,
                                    publicProfileEnabled:
                                        chosen == ProfileVisibility.public,
                                    leaderboardOptIn: profile.leaderboardOptIn,
                                    profileVisibility: chosen,
                                    hidePhotoGlobally:
                                        profile.hidePhotoGlobally,
                                    hideNameGlobally: profile.hideNameGlobally,
                                  );
                                },
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              profile.profileVisibility.description,
                              style: TextStyle(
                                fontSize: 12,
                                color: Theme.of(context).colorScheme.primary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const Divider(height: 18),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              secondary: const Icon(Icons.hide_image_outlined),
                              title: const Text('Hide Profile Picture Globally'),
                              subtitle: const Text(
                                'Hide your gallery photo from global rankings',
                              ),
                              value: !profile.isPublic ||
                                  profile.hidePhotoGlobally,
                              onChanged: !profile.isPublic
                                  ? null
                                  : (v) => services.profile.updateProfile(
                                        nickname: profile.nickname,
                                        avatarId: profile.avatarId,
                                        preferredEmoji: profile.preferredEmoji,
                                        publicProfileEnabled: profile.isPublic,
                                        leaderboardOptIn:
                                            profile.leaderboardOptIn,
                                        profileVisibility:
                                            profile.profileVisibility,
                                        hidePhotoGlobally: v,
                                        hideNameGlobally:
                                            profile.hideNameGlobally,
                                      ),
                            ),
                            const Divider(height: 1),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              secondary: const Icon(Icons.person_off_outlined),
                              title: const Text('Hide Name Globally'),
                              subtitle: Text(
                                'Show default system name (${profile.defaultSystemNickname}) globally',
                              ),
                              value:
                                  !profile.isPublic || profile.hideNameGlobally,
                              onChanged: !profile.isPublic
                                  ? null
                                  : (v) => services.profile.updateProfile(
                                        nickname: profile.nickname,
                                        avatarId: profile.avatarId,
                                        preferredEmoji: profile.preferredEmoji,
                                        publicProfileEnabled: profile.isPublic,
                                        leaderboardOptIn:
                                            profile.leaderboardOptIn,
                                        profileVisibility:
                                            profile.profileVisibility,
                                        hidePhotoGlobally:
                                            profile.hidePhotoGlobally,
                                        hideNameGlobally: v,
                                      ),
                            ),
                            const Divider(height: 1),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              secondary: const Icon(Icons.leaderboard_rounded),
                              title: const Text('Show on Global Top 100'),
                              subtitle: const Text(
                                'Opt in or out of public global rankings anytime',
                              ),
                              value: profile.isPublic &&
                                  profile.leaderboardOptIn,
                              onChanged: !profile.isPublic
                                  ? null
                                  : (v) => services.profile.updateProfile(
                                        nickname: profile.nickname,
                                        avatarId: profile.avatarId,
                                        preferredEmoji: profile.preferredEmoji,
                                        publicProfileEnabled: profile.isPublic,
                                        leaderboardOptIn: v,
                                        profileVisibility:
                                            profile.profileVisibility,
                                        hidePhotoGlobally:
                                            profile.hidePhotoGlobally,
                                        hideNameGlobally:
                                            profile.hideNameGlobally,
                                        allowGlobalFriendRequests:
                                            profile.allowGlobalFriendRequests,
                                      ),
                            ),
                            const Divider(height: 1),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              secondary:
                                  const Icon(Icons.person_add_alt_1_rounded),
                              title: const Text(
                                'Allow Add Friend from Global List',
                              ),
                              subtitle: const Text(
                                'Enable or disable other players sending you friend requests from Global Top 100 rankings',
                              ),
                              value: profile.isPublic &&
                                  profile.allowGlobalFriendRequests,
                              onChanged: !profile.isPublic
                                  ? null
                                  : (v) => services.profile.updateProfile(
                                        nickname: profile.nickname,
                                        avatarId: profile.avatarId,
                                        preferredEmoji: profile.preferredEmoji,
                                        publicProfileEnabled: profile.isPublic,
                                        leaderboardOptIn:
                                            profile.leaderboardOptIn,
                                        profileVisibility:
                                            profile.profileVisibility,
                                        hidePhotoGlobally:
                                            profile.hidePhotoGlobally,
                                        hideNameGlobally:
                                            profile.hideNameGlobally,
                                        allowGlobalFriendRequests: v,
                                      ),
                            ),
                            const SizedBox(height: 8),
                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor:
                                      Theme.of(context).colorScheme.error,
                                ),
                                onPressed: () async {
                                  bool deleteName = true;
                                  bool deletePhoto = true;
                                  final confirmed = await showDialog<bool>(
                                    context: context,
                                    builder: (ctx) => StatefulBuilder(
                                      builder: (ctx, setDialogState) =>
                                          AlertDialog(
                                        title: const Text(
                                          'Reset Name / Photo',
                                        ),
                                        content: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            CheckboxListTile(
                                              contentPadding: EdgeInsets.zero,
                                              value: deleteName,
                                              onChanged: (v) => setDialogState(
                                                  () => deleteName = v ?? true),
                                              title: const Text(
                                                'Reset Custom Name',
                                                style: TextStyle(
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                              subtitle: Text(
                                                'Revert to ${profile.defaultSystemNickname}',
                                              ),
                                            ),
                                            CheckboxListTile(
                                              contentPadding: EdgeInsets.zero,
                                              value: deletePhoto,
                                              onChanged: (v) => setDialogState(
                                                  () =>
                                                      deletePhoto = v ?? true),
                                              title: const Text(
                                                'Delete Profile Picture',
                                                style: TextStyle(
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                              subtitle: const Text(
                                                'Remove custom gallery photo',
                                              ),
                                            ),
                                          ],
                                        ),
                                        actions: [
                                          TextButton(
                                            onPressed: () =>
                                                Navigator.pop(ctx, false),
                                            child: const Text('Cancel'),
                                          ),
                                          FilledButton(
                                            onPressed: (!deleteName &&
                                                    !deletePhoto)
                                                ? null
                                                : () =>
                                                    Navigator.pop(ctx, true),
                                            child: const Text(
                                              'Reset Selected',
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                  if (confirmed != true) return;
                                  await services.profile.deleteOrResetProfile(
                                    deleteName: deleteName,
                                    deletePhoto: deletePhoto,
                                  );
                                  if (!context.mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        'Profile reset to default system settings (${profile.defaultSystemNickname}).',
                                      ),
                                    ),
                                  );
                                },
                                icon: const Icon(
                                  Icons.person_off_rounded,
                                  size: 18,
                                ),
                                label: const Text(
                                  'Reset Name & Photo to System Default',
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            SizedBox(
                              width: double.infinity,
                              child: FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  backgroundColor:
                                      Theme.of(context).colorScheme.error,
                                  foregroundColor:
                                      Theme.of(context).colorScheme.onError,
                                ),
                                onPressed: () async {
                                  final confirmed = await showDialog<bool>(
                                    context: context,
                                    builder: (ctx) => AlertDialog(
                                      title: const Text(
                                        'Permanently Delete Account?',
                                      ),
                                      content: const Text(
                                        'This will permanently delete your account, friends, chats, notifications, trophies, match stats, and all settings, and start fresh with a brand-new default profile.',
                                      ),
                                      actions: [
                                        TextButton(
                                          onPressed: () =>
                                              Navigator.pop(ctx, false),
                                          child: const Text('Cancel'),
                                        ),
                                        FilledButton(
                                          style: FilledButton.styleFrom(
                                            backgroundColor: Theme.of(ctx)
                                                .colorScheme
                                                .error,
                                            foregroundColor: Theme.of(ctx)
                                                .colorScheme
                                                .onError,
                                          ),
                                          onPressed: () =>
                                              Navigator.pop(ctx, true),
                                          child: const Text(
                                            'Permanently Delete',
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                  if (confirmed != true) return;
                                  final fresh = await services.profile
                                      .permanentlyDeleteAccountAndCreateNew(
                                    preferences: services.preferences,
                                    chatRepository: services.chat,
                                    singlePlayerRepository:
                                        services.singlePlayer,
                                  );
                                  if (!context.mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        'Account permanently deleted. Started fresh as ${fresh.nickname}!',
                                      ),
                                    ),
                                  );
                                  Navigator.pop(context);
                                },
                                icon: const Icon(
                                  Icons.no_accounts_rounded,
                                  size: 18,
                                ),
                                label: const Text(
                                  'Permanently Delete Account & All Data',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  const _SectionHeader(title: 'App Info'),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.info_outline_rounded),
                      title: const Text('About Melow Tic Tac Toe'),
                      subtitle: const Text('Version 4.2.2 • Melow Labs'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const AboutScreen()),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  const MelowFooter(),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        title,
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w800,
              color: Theme.of(context).colorScheme.primary,
            ),
      ),
    );
  }
}
