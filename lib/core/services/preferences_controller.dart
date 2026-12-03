import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Persisted user preferences for theme, sound, haptics, reactions & accessibility.
class PreferencesController extends ChangeNotifier {
  PreferencesController({
    ThemeMode themeMode = ThemeMode.system,
    bool soundEnabled = true,
    bool hapticsEnabled = true,
    bool reactionsMuted = false,
    bool reducedMotion = false,
    int favoriteBoardSize = 3,
    String favoriteMode = 'classic',
    Set<String>? hiddenRivals,
  })  : _themeMode = themeMode,
        _soundEnabled = soundEnabled,
        _hapticsEnabled = hapticsEnabled,
        _reactionsMuted = reactionsMuted,
        _reducedMotion = reducedMotion,
        _favoriteBoardSize = favoriteBoardSize,
        _favoriteMode = favoriteMode,
        _hiddenRivals = hiddenRivals ?? <String>{};

  static const _kThemeMode = 'melow_theme_mode';
  static const _kSound = 'melow_sound_enabled';
  static const _kHaptics = 'melow_haptics_enabled';
  static const _kReactionsMuted = 'melow_reactions_muted';
  static const _kReducedMotion = 'melow_reduced_motion';
  static const _kFavBoard = 'melow_fav_board';
  static const _kFavMode = 'melow_fav_mode';
  static const _kHiddenRivals = 'melow_hidden_rivals';
  static const _kReadReceipts = 'melow_read_receipts';
  static const _kShowOnlineStatus = 'melow_show_online_status';
  static const _kShowLastSeen = 'melow_show_last_seen';
  static const _kMessagePreview = 'melow_message_preview';
  static const _kInGameBanners = 'melow_in_game_banners';
  static const _kDefaultCallSpeaker = 'melow_default_call_speaker_v2';
  static const _kCallVibration = 'melow_call_vibration';
  static const _kMessageVibration = 'melow_message_vibration';
  static const _kWhoCanCallMe = 'melow_who_can_call_me';
  static const _kWhoCanMessageMe = 'melow_who_can_message_me';
  static const _kAutoDownloadMedia = 'melow_auto_download_media';
  static const _kDefaultFrontCamera = 'melow_default_front_camera';
  static const _kPreferredVideoQuality = 'melow_preferred_video_quality';
  static const _kJoinVideoCameraOff = 'melow_join_video_camera_off';
  static const _kPipEnabled = 'melow_pip_enabled';
  static const _kMobileDataSaver = 'melow_mobile_data_saver';
  static const _kWhoCanVideoCallMe = 'melow_who_can_video_call_me';

  ThemeMode _themeMode;
  bool _soundEnabled;
  bool _hapticsEnabled;
  bool _reactionsMuted;
  bool _reducedMotion;
  int _favoriteBoardSize;
  String _favoriteMode;
  final Set<String> _hiddenRivals;
  bool _readReceiptsEnabled = true;
  bool _showOnlineStatus = true;
  bool _showLastSeen = true;
  bool _messagePreviewEnabled = true;
  bool _inGameMessageBanners = true;
  bool _defaultCallSpeaker = false;
  bool _callVibrationEnabled = true;
  bool _messageVibrationEnabled = true;
  String _whoCanCallMe = 'friends'; // 'everyone' | 'friends' | 'nobody'
  String _whoCanMessageMe = 'friends'; // 'everyone' | 'friends' | 'nobody'
  bool _autoDownloadMedia = true;
  bool _defaultFrontCamera = true;
  String _preferredVideoQuality = 'auto'; // 'auto' | 'data_saver' | 'high'
  bool _joinVideoCameraOff = false;
  bool _pipEnabled = true;
  bool _mobileDataSaver = false;
  String _whoCanVideoCallMe = 'friends'; // 'everyone' | 'friends' | 'nobody'

  ThemeMode get themeMode => _themeMode;
  bool get soundEnabled => _soundEnabled;
  bool get hapticsEnabled => _hapticsEnabled;
  bool get reactionsMuted => _reactionsMuted;
  bool get reducedMotion => _reducedMotion;
  int get favoriteBoardSize => _favoriteBoardSize;
  String get favoriteMode => _favoriteMode;
  Set<String> get hiddenRivals => Set.unmodifiable(_hiddenRivals);
  bool get readReceiptsEnabled => _readReceiptsEnabled;
  bool get showOnlineStatus => _showOnlineStatus;
  bool get showLastSeen => _showLastSeen;
  bool get messagePreviewEnabled => _messagePreviewEnabled;
  bool get inGameMessageBanners => _inGameMessageBanners;
  bool get defaultCallSpeaker => _defaultCallSpeaker;
  bool get callVibrationEnabled => _callVibrationEnabled;
  bool get messageVibrationEnabled => _messageVibrationEnabled;
  String get whoCanCallMe => _whoCanCallMe;
  String get whoCanMessageMe => _whoCanMessageMe;
  bool get autoDownloadMedia => _autoDownloadMedia;
  bool get defaultFrontCamera => _defaultFrontCamera;
  String get preferredVideoQuality => _preferredVideoQuality;
  bool get joinVideoCameraOff => _joinVideoCameraOff;
  bool get pipEnabled => _pipEnabled;
  bool get mobileDataSaver => _mobileDataSaver;
  String get whoCanVideoCallMe => _whoCanVideoCallMe;

  /// Effective video quality accounting for mobile data saver mode.
  String get effectiveVideoQuality =>
      _mobileDataSaver ? 'data_saver' : _preferredVideoQuality;

  Future<void> Function(Map<String, dynamic> prefs)? onCloudSync;

  /// Loads preferences from local storage (fast, offline-safe).
  Future<void> loadLocal() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final themeStr = sp.getString(_kThemeMode);
      _themeMode = _parseThemeMode(themeStr);
      _soundEnabled = sp.getBool(_kSound) ?? true;
      _hapticsEnabled = sp.getBool(_kHaptics) ?? true;
      _reactionsMuted = sp.getBool(_kReactionsMuted) ?? false;
      _reducedMotion = sp.getBool(_kReducedMotion) ?? false;
      _favoriteBoardSize = sp.getInt(_kFavBoard) ?? 3;
      _favoriteMode = sp.getString(_kFavMode) ?? 'classic';
      final hidden = sp.getStringList(_kHiddenRivals);
      if (hidden != null) {
        _hiddenRivals
          ..clear()
          ..addAll(hidden);
      }
      _readReceiptsEnabled = sp.getBool(_kReadReceipts) ?? true;
      _showOnlineStatus = sp.getBool(_kShowOnlineStatus) ?? true;
      _showLastSeen = sp.getBool(_kShowLastSeen) ?? true;
      _messagePreviewEnabled = sp.getBool(_kMessagePreview) ?? true;
      _inGameMessageBanners = sp.getBool(_kInGameBanners) ?? true;
      _defaultCallSpeaker = sp.getBool(_kDefaultCallSpeaker) ?? false;
      _callVibrationEnabled = sp.getBool(_kCallVibration) ?? true;
      _messageVibrationEnabled = sp.getBool(_kMessageVibration) ?? true;
      _whoCanCallMe = sp.getString(_kWhoCanCallMe) ?? 'friends';
      _whoCanMessageMe = sp.getString(_kWhoCanMessageMe) ?? 'friends';
      _autoDownloadMedia = sp.getBool(_kAutoDownloadMedia) ?? true;
      _defaultFrontCamera = sp.getBool(_kDefaultFrontCamera) ?? true;
      _preferredVideoQuality = sp.getString(_kPreferredVideoQuality) ?? 'auto';
      _joinVideoCameraOff = sp.getBool(_kJoinVideoCameraOff) ?? false;
      _pipEnabled = sp.getBool(_kPipEnabled) ?? true;
      _mobileDataSaver = sp.getBool(_kMobileDataSaver) ?? false;
      _whoCanVideoCallMe = sp.getString(_kWhoCanVideoCallMe) ?? 'friends';
      notifyListeners();
    } catch (_) {
      // Fall back to defaults in tests or restricted environments.
    }
  }

  /// Hydrates from cloud preferences map without overwriting local if empty.
  void applyCloudPreferences(Map<String, dynamic>? data) {
    if (data == null || data.isEmpty) return;
    if (data['themeMode'] is String) {
      _themeMode = _parseThemeMode(data['themeMode'] as String);
    }
    if (data['soundEnabled'] is bool) {
      _soundEnabled = data['soundEnabled'] as bool;
    }
    if (data['hapticsEnabled'] is bool) {
      _hapticsEnabled = data['hapticsEnabled'] as bool;
    }
    if (data['reactionsMuted'] is bool) {
      _reactionsMuted = data['reactionsMuted'] as bool;
    }
    if (data['reducedMotion'] is bool) {
      _reducedMotion = data['reducedMotion'] as bool;
    }
    if (data['favoriteBoardSize'] is num) {
      final size = (data['favoriteBoardSize'] as num).toInt();
      if (size >= 3 && size <= 6) _favoriteBoardSize = size;
    }
    if (data['favoriteMode'] is String) {
      final m = data['favoriteMode'] as String;
      if (m == 'classic' || m == 'blitz') _favoriteMode = m;
    }
    if (data['hiddenRivals'] is List) {
      _hiddenRivals
        ..clear()
        ..addAll((data['hiddenRivals'] as List).map((e) => e.toString()));
    }
    if (data['readReceiptsEnabled'] is bool) {
      _readReceiptsEnabled = data['readReceiptsEnabled'] as bool;
    }
    if (data['showOnlineStatus'] is bool) {
      _showOnlineStatus = data['showOnlineStatus'] as bool;
    }
    if (data['showLastSeen'] is bool) {
      _showLastSeen = data['showLastSeen'] as bool;
    }
    if (data['messagePreviewEnabled'] is bool) {
      _messagePreviewEnabled = data['messagePreviewEnabled'] as bool;
    }
    if (data['inGameMessageBanners'] is bool) {
      _inGameMessageBanners = data['inGameMessageBanners'] as bool;
    }
    if (data['defaultCallSpeaker'] is bool) {
      _defaultCallSpeaker = data['defaultCallSpeaker'] as bool;
    }
    if (data['callVibrationEnabled'] is bool) {
      _callVibrationEnabled = data['callVibrationEnabled'] as bool;
    }
    if (data['messageVibrationEnabled'] is bool) {
      _messageVibrationEnabled = data['messageVibrationEnabled'] as bool;
    }
    if (data['whoCanCallMe'] is String) {
      _whoCanCallMe = data['whoCanCallMe'] as String;
    }
    if (data['whoCanMessageMe'] is String) {
      _whoCanMessageMe = data['whoCanMessageMe'] as String;
    }
    if (data['autoDownloadMedia'] is bool) {
      _autoDownloadMedia = data['autoDownloadMedia'] as bool;
    }
    if (data['defaultFrontCamera'] is bool) {
      _defaultFrontCamera = data['defaultFrontCamera'] as bool;
    }
    if (data['preferredVideoQuality'] is String) {
      final q = data['preferredVideoQuality'] as String;
      if (q == 'auto' || q == 'data_saver' || q == 'high') {
        _preferredVideoQuality = q;
      }
    }
    if (data['joinVideoCameraOff'] is bool) {
      _joinVideoCameraOff = data['joinVideoCameraOff'] as bool;
    }
    if (data['pipEnabled'] is bool) {
      _pipEnabled = data['pipEnabled'] as bool;
    }
    if (data['mobileDataSaver'] is bool) {
      _mobileDataSaver = data['mobileDataSaver'] as bool;
    }
    if (data['whoCanVideoCallMe'] is String) {
      final w = data['whoCanVideoCallMe'] as String;
      if (w == 'everyone' || w == 'friends' || w == 'nobody') {
        _whoCanVideoCallMe = w;
      }
    }
    notifyListeners();
  }

  Map<String, dynamic> toMap() => {
        'themeMode': _themeMode.name,
        'soundEnabled': _soundEnabled,
        'hapticsEnabled': _hapticsEnabled,
        'reactionsMuted': _reactionsMuted,
        'reducedMotion': _reducedMotion,
        'favoriteBoardSize': _favoriteBoardSize,
        'favoriteMode': _favoriteMode,
        'hiddenRivals': _hiddenRivals.toList(growable: false),
        'readReceiptsEnabled': _readReceiptsEnabled,
        'showOnlineStatus': _showOnlineStatus,
        'showLastSeen': _showLastSeen,
        'messagePreviewEnabled': _messagePreviewEnabled,
        'inGameMessageBanners': _inGameMessageBanners,
        'defaultCallSpeaker': _defaultCallSpeaker,
        'callVibrationEnabled': _callVibrationEnabled,
        'messageVibrationEnabled': _messageVibrationEnabled,
        'whoCanCallMe': _whoCanCallMe,
        'whoCanMessageMe': _whoCanMessageMe,
        'autoDownloadMedia': _autoDownloadMedia,
        'defaultFrontCamera': _defaultFrontCamera,
        'preferredVideoQuality': _preferredVideoQuality,
        'joinVideoCameraOff': _joinVideoCameraOff,
        'pipEnabled': _pipEnabled,
        'mobileDataSaver': _mobileDataSaver,
        'whoCanVideoCallMe': _whoCanVideoCallMe,
      };

  Future<void> setThemeMode(ThemeMode mode) async {
    if (_themeMode == mode) return;
    _themeMode = mode;
    notifyListeners();
    await _persist();
  }

  Future<void> setSoundEnabled(bool value) async {
    if (_soundEnabled == value) return;
    _soundEnabled = value;
    notifyListeners();
    await _persist();
  }

  Future<void> setHapticsEnabled(bool value) async {
    if (_hapticsEnabled == value) return;
    _hapticsEnabled = value;
    notifyListeners();
    await _persist();
  }

  Future<void> setReactionsMuted(bool value) async {
    if (_reactionsMuted == value) return;
    _reactionsMuted = value;
    notifyListeners();
    await _persist();
  }

  Future<void> setReducedMotion(bool value) async {
    if (_reducedMotion == value) return;
    _reducedMotion = value;
    notifyListeners();
    await _persist();
  }

  Future<void> setFavoriteBoardSize(int size) async {
    if (size < 3 || size > 6 || _favoriteBoardSize == size) return;
    _favoriteBoardSize = size;
    notifyListeners();
    await _persist();
  }

  Future<void> setFavoriteMode(String mode) async {
    if ((mode != 'classic' && mode != 'blitz') || _favoriteMode == mode) return;
    _favoriteMode = mode;
    notifyListeners();
    await _persist();
  }

  Future<void> setRivalHidden(String rivalryId, bool hidden) async {
    final changed =
        hidden ? _hiddenRivals.add(rivalryId) : _hiddenRivals.remove(rivalryId);
    if (!changed) return;
    notifyListeners();
    await _persist();
  }

  bool isRivalHidden(String rivalryId) => _hiddenRivals.contains(rivalryId);

  Future<void> setReadReceiptsEnabled(bool value) async {
    if (_readReceiptsEnabled == value) return;
    _readReceiptsEnabled = value;
    notifyListeners();
    await _persist();
  }

  Future<void> setShowOnlineStatus(bool value) async {
    if (_showOnlineStatus == value) return;
    _showOnlineStatus = value;
    notifyListeners();
    await _persist();
  }

  Future<void> setShowLastSeen(bool value) async {
    if (_showLastSeen == value) return;
    _showLastSeen = value;
    notifyListeners();
    await _persist();
  }

  Future<void> setMessagePreviewEnabled(bool value) async {
    if (_messagePreviewEnabled == value) return;
    _messagePreviewEnabled = value;
    notifyListeners();
    await _persist();
  }

  Future<void> setInGameMessageBanners(bool value) async {
    if (_inGameMessageBanners == value) return;
    _inGameMessageBanners = value;
    notifyListeners();
    await _persist();
  }

  Future<void> setDefaultCallSpeaker(bool value) async {
    if (_defaultCallSpeaker == value) return;
    _defaultCallSpeaker = value;
    notifyListeners();
    await _persist();
  }

  Future<void> setCallVibrationEnabled(bool value) async {
    if (_callVibrationEnabled == value) return;
    _callVibrationEnabled = value;
    notifyListeners();
    await _persist();
  }

  Future<void> setMessageVibrationEnabled(bool value) async {
    if (_messageVibrationEnabled == value) return;
    _messageVibrationEnabled = value;
    notifyListeners();
    await _persist();
  }

  Future<void> setWhoCanCallMe(String value) async {
    if (_whoCanCallMe == value) return;
    _whoCanCallMe = value;
    notifyListeners();
    await _persist();
  }

  Future<void> setWhoCanMessageMe(String value) async {
    if (_whoCanMessageMe == value) return;
    _whoCanMessageMe = value;
    notifyListeners();
    await _persist();
  }

  Future<void> setAutoDownloadMedia(bool value) async {
    if (_autoDownloadMedia == value) return;
    _autoDownloadMedia = value;
    notifyListeners();
    await _persist();
  }

  Future<void> setDefaultFrontCamera(bool value) async {
    if (_defaultFrontCamera == value) return;
    _defaultFrontCamera = value;
    notifyListeners();
    await _persist();
  }

  Future<void> setPreferredVideoQuality(String value) async {
    if ((value != 'auto' && value != 'data_saver' && value != 'high') ||
        _preferredVideoQuality == value) {
      return;
    }
    _preferredVideoQuality = value;
    notifyListeners();
    await _persist();
  }

  Future<void> setJoinVideoCameraOff(bool value) async {
    if (_joinVideoCameraOff == value) return;
    _joinVideoCameraOff = value;
    notifyListeners();
    await _persist();
  }

  Future<void> setPipEnabled(bool value) async {
    if (_pipEnabled == value) return;
    _pipEnabled = value;
    notifyListeners();
    await _persist();
  }

  Future<void> setMobileDataSaver(bool value) async {
    if (_mobileDataSaver == value) return;
    _mobileDataSaver = value;
    notifyListeners();
    await _persist();
  }

  Future<void> setWhoCanVideoCallMe(String value) async {
    if ((value != 'everyone' && value != 'friends' && value != 'nobody') ||
        _whoCanVideoCallMe == value) {
      return;
    }
    _whoCanVideoCallMe = value;
    notifyListeners();
    await _persist();
  }

  /// Resets all local preferences to brand-new defaults (used on permanent account deletion).
  Future<void> resetAllSettingsToDefault() async {
    _themeMode = ThemeMode.system;
    _soundEnabled = true;
    _hapticsEnabled = true;
    _reactionsMuted = false;
    _reducedMotion = false;
    _favoriteBoardSize = 3;
    _favoriteMode = 'classic';
    _hiddenRivals.clear();
    _defaultFrontCamera = true;
    _preferredVideoQuality = 'auto';
    _joinVideoCameraOff = false;
    _pipEnabled = true;
    _mobileDataSaver = false;
    _whoCanVideoCallMe = 'friends';
    notifyListeners();
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.clear();
    } catch (_) {}
  }

  Future<void> _persist() async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_kThemeMode, _themeMode.name);
      await sp.setBool(_kSound, _soundEnabled);
      await sp.setBool(_kHaptics, _hapticsEnabled);
      await sp.setBool(_kReactionsMuted, _reactionsMuted);
      await sp.setBool(_kReducedMotion, _reducedMotion);
      await sp.setInt(_kFavBoard, _favoriteBoardSize);
      await sp.setString(_kFavMode, _favoriteMode);
      await sp.setStringList(_kHiddenRivals, _hiddenRivals.toList());
      await sp.setBool(_kReadReceipts, _readReceiptsEnabled);
      await sp.setBool(_kShowOnlineStatus, _showOnlineStatus);
      await sp.setBool(_kShowLastSeen, _showLastSeen);
      await sp.setBool(_kMessagePreview, _messagePreviewEnabled);
      await sp.setBool(_kInGameBanners, _inGameMessageBanners);
      await sp.setBool(_kDefaultCallSpeaker, _defaultCallSpeaker);
      await sp.setBool(_kCallVibration, _callVibrationEnabled);
      await sp.setBool(_kMessageVibration, _messageVibrationEnabled);
      await sp.setString(_kWhoCanCallMe, _whoCanCallMe);
      await sp.setString(_kWhoCanMessageMe, _whoCanMessageMe);
      await sp.setBool(_kAutoDownloadMedia, _autoDownloadMedia);
      await sp.setBool(_kDefaultFrontCamera, _defaultFrontCamera);
      await sp.setString(_kPreferredVideoQuality, _preferredVideoQuality);
      await sp.setBool(_kJoinVideoCameraOff, _joinVideoCameraOff);
      await sp.setBool(_kPipEnabled, _pipEnabled);
      await sp.setBool(_kMobileDataSaver, _mobileDataSaver);
      await sp.setString(_kWhoCanVideoCallMe, _whoCanVideoCallMe);
    } catch (_) {}
    final sync = onCloudSync;
    if (sync != null) {
      try {
        await sync(toMap());
      } catch (_) {}
    }
  }

  static ThemeMode _parseThemeMode(String? value) {
    switch (value) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }
}
