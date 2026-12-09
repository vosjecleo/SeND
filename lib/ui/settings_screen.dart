import 'package:flutter/foundation.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'update_dialog.dart';
import 'socks_proxy_settings.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../backend/chat_backend.dart';
import '../models/chat_models.dart';
import '../version.dart';
import '../services/app_sounds.dart';
import '../services/browser_lifecycle.dart' as browser;
import '../services/browser_push_previews.dart';
import '../services/microphone_test.dart';
import '../services/link_preview_policy.dart';
import '../services/secret_redaction.dart';
import '../services/unified_push.dart';
import '../services/update_checker.dart';
import 'accent_color_picker.dart';
import 'activity_settings.dart';
import 'theme_chooser.dart';
import 'json_theme_settings.dart';
import 'security_center.dart';
import 'app_shortcuts.dart';
import 'profile_card.dart';
import 'profile_editor_dialog.dart';
import 'deltiecord_theme.dart';
import 'android_notification_setup.dart';
import 'history_index_settings.dart';
import 'server_storage_settings.dart';
import 'browser_storage_usage.dart';
import 'media_compression_settings.dart';
import 'notification_diagnostics.dart';
import '../services/favourite_reactions_store.dart';
import '../services/gif_service.dart';
import 'personal_organisation.dart';
import '../services/appimage_integration.dart';
import 'hosted_identity_settings.dart';

enum _SettingsPage {
  account,
  activity,
  devices,
  encryption,
  audioVideo,
  notifications,
  privacy,
  appearance,
  accessibility,
  storage,
  serverStorage,
  shortcuts,
  about,
  chats,
  search,
}

enum _SettingPlatform { cross, desktop, mobile }

_SettingPlatform _availabilityFor(_SettingsPage page) => switch (page) {
  _SettingsPage.shortcuts => _SettingPlatform.desktop,
  _ => _SettingPlatform.cross,
};

bool _availableOnCurrentPlatform(_SettingsPage page) =>
    switch (_availabilityFor(page)) {
      _SettingPlatform.cross => true,
      _SettingPlatform.desktop => !_isMobileSettingsPlatform,
      _SettingPlatform.mobile => _isMobileSettingsPlatform,
    };

bool get _isMobileSettingsPlatform => {
  TargetPlatform.android,
  TargetPlatform.iOS,
}.contains(defaultTargetPlatform);

Future<void> showDeltiecordSettings(
  BuildContext context,
  ChatBackend backend,
) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => _SettingsScreen(backend: backend),
    fullscreenDialog: true,
  ),
);

Future<void> showDeltiecordNotificationSettings(
  BuildContext context,
  ChatBackend backend,
) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => _SettingsScreen(
      backend: backend,
      initialPage: _SettingsPage.notifications,
    ),
    fullscreenDialog: true,
  ),
);

Future<void> showDeltiecordIdentitySettings(
  BuildContext context,
  ChatBackend backend,
) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => _SettingsScreen(
      backend: backend,
      initialPage: _SettingsPage.encryption,
      openIdentity: true,
    ),
    fullscreenDialog: true,
  ),
);

class _SettingsScreen extends StatefulWidget {
  const _SettingsScreen({
    required this.backend,
    this.initialPage,
    this.openIdentity = false,
  });

  final ChatBackend backend;
  final _SettingsPage? initialPage;
  final bool openIdentity;

  @override
  State<_SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<_SettingsScreen> {
  late _SettingsPage _page = widget.initialPage ?? _SettingsPage.account;
  late bool _mobilePageOpen = widget.initialPage != null;
  Future<UserProfileSummary>? _ownProfile;
  int? _ownProfileRevision;
  Future<UnifiedPushState>? _unifiedPushState;
  bool _checkingForUpdates = false;
  bool _notificationDiagnostics = false;
  bool _loggingOut = false;
  String _settingsQuery = '';
  late bool _identityOpen = widget.openIdentity;
  bool _identityReminder = false;
  final _settingsSearch = TextEditingController();
  late final MicrophoneTestController _microphoneTest =
      MicrophoneTestController();

  ChatBackend get backend => widget.backend;

  @override
  void initState() {
    super.initState();
    _loadPage(_page);
    _reloadIdentityReminder();
  }

  Future<void> _reloadIdentityReminder() async {
    final owner = backend.userId;
    final state = await loadIdentityReminder(backend);
    if (!mounted || owner != backend.userId) return;
    setState(() {
      _identityReminder =
          state != null && state['verification'] != 'yivi_verified';
    });
  }

  void _loadPage(_SettingsPage page) {
    Future<void>? refresh;
    switch (page) {
      case _SettingsPage.account:
        refresh = backend.refreshProfile();
        _reloadOwnProfile();
      case _SettingsPage.audioVideo:
        refresh = backend.refreshAudioInputs();
      case _SettingsPage.devices:
        refresh = backend.refreshDevices();
      case _SettingsPage.storage:
        refresh = backend.refreshStorageUsage();
      case _SettingsPage.notifications:
        if (UnifiedPushPlatform.instance.supported) _reloadUnifiedPush();
      default:
        break;
    }
    if (refresh != null) {
      unawaited(
        refresh.catchError((Object _) {
          if (mounted) {
            _showSettingMessage('Could not refresh settings. Try again.');
          }
        }),
      );
    }
  }

  void _reloadOwnProfile() {
    _ownProfileRevision = backend.profileRevision;
    final userId = backend.userId;
    if (userId != null) _ownProfile = backend.getUserProfile(userId);
  }

  Future<UserProfileSummary>? _currentOwnProfile() {
    if (_ownProfileRevision != backend.profileRevision) _reloadOwnProfile();
    return _ownProfile;
  }

  void _reloadUnifiedPush() {
    final userId = backend.userId;
    if (!mounted || userId == null) return;
    setState(() {
      _unifiedPushState = UnifiedPushPlatform.instance.state(userId);
    });
  }

  @override
  void dispose() {
    _settingsSearch.dispose();
    _microphoneTest.dispose();
    super.dispose();
  }

  void _closeTopmost() {
    final mobile = MediaQuery.sizeOf(context).width < 700;
    if (mobile && _mobilePageOpen) {
      setState(() => _mobilePageOpen = false);
    } else {
      Navigator.of(context).maybePop();
    }
  }

  Future<void> _logout() async {
    if (_loggingOut) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Log out?'),
        content: const Text('Save your recovery key before logging out.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Log out'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _loggingOut = true);
    try {
      await backend.logout();
      if (backend.status == SessionStatus.signedOut) {
        PaintingBinding.instance.imageCache.clear();
        PaintingBinding.instance.imageCache.clearLiveImages();
        if (!mounted) return;
        Navigator.of(context).popUntil((route) => route.isFirst);
      } else {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              backend.error ?? 'Could not log out. Please try again.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loggingOut = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mobile = MediaQuery.sizeOf(context).width < 700;
    return PopScope(
      canPop: !mobile || !_mobilePageOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _mobilePageOpen) {
          setState(() => _mobilePageOpen = false);
        }
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): _closeTopmost,
        },
        child: Focus(
          autofocus: true,
          child: ListenableBuilder(
            listenable: backend,
            builder: (context, _) => Scaffold(
              appBar: AppBar(
                title: Text(
                  mobile && _mobilePageOpen ? _labelFor(_page) : 'Settings',
                ),
                leading: IconButton(
                  tooltip: mobile && _mobilePageOpen
                      ? 'Back to settings'
                      : 'Close settings',
                  onPressed: _closeTopmost,
                  icon: Icon(
                    mobile && _mobilePageOpen ? Icons.arrow_back : Icons.close,
                  ),
                ),
              ),
              body: SafeArea(
                top: false,
                child: mobile
                    ? ClipRect(
                        child: backend.preferences.reducedMotion
                            ? (_mobilePageOpen
                                  ? _settingsPagePane(
                                      key: ValueKey(
                                        'mobile-settings-${_page.name}',
                                      ),
                                      padding: const EdgeInsets.fromLTRB(
                                        16,
                                        14,
                                        16,
                                        20,
                                      ),
                                    )
                                  : _settingsNavigation(
                                      key: const ValueKey(
                                        'mobile-settings-navigation',
                                      ),
                                      mobile: true,
                                    ))
                            : TweenAnimationBuilder<double>(
                                key: ValueKey(
                                  'mobile-settings-transition-$_mobilePageOpen-${_page.name}',
                                ),
                                tween: Tween(begin: 1, end: 0),
                                duration: const Duration(milliseconds: 180),
                                curve: Curves.easeOutCubic,
                                builder: (context, progress, child) =>
                                    Transform.translate(
                                      offset: Offset(
                                        MediaQuery.sizeOf(context).width *
                                            0.14 *
                                            progress *
                                            (_mobilePageOpen ? 1 : -1),
                                        0,
                                      ),
                                      child: child,
                                    ),
                                child: _mobilePageOpen
                                    ? _settingsPagePane(
                                        key: ValueKey(
                                          'mobile-settings-${_page.name}',
                                        ),
                                        padding: const EdgeInsets.fromLTRB(
                                          16,
                                          14,
                                          16,
                                          20,
                                        ),
                                      )
                                    : _settingsNavigation(
                                        key: const ValueKey(
                                          'mobile-settings-navigation',
                                        ),
                                        mobile: true,
                                      ),
                              ),
                      )
                    : Row(
                        children: [
                          SizedBox(
                            width: 220,
                            child: _settingsNavigation(mobile: false),
                          ),
                          const VerticalDivider(width: 1),
                          Expanded(child: _settingsPagePane()),
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _settingsNavigation({required bool mobile, Key? key}) => Material(
    key: key,
    color: context.deltiecord.panel,
    child: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: TextField(
            key: const ValueKey('settings-search'),
            controller: _settingsSearch,
            decoration: InputDecoration(
              hintText: 'Search settings',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _settingsQuery.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear search',
                      icon: const Icon(Icons.close),
                      onPressed: () {
                        _settingsSearch.clear();
                        setState(() => _settingsQuery = '');
                      },
                    ),
            ),
            onChanged: (value) =>
                setState(() => _settingsQuery = value.trim().toLowerCase()),
          ),
        ),
        Expanded(
          child: ListView(
            key: const ValueKey('settings-navigation-list'),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            children: [
              if (_identityReminder && _settingsQuery.isEmpty)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.verified_user_outlined),
                  title: const Text('Please verify your identity'),
                  onTap: () => setState(() {
                    _page = _SettingsPage.encryption;
                    _identityOpen = true;
                    if (mobile) _mobilePageOpen = true;
                  }),
                ),
              for (final group
                  in const <String, List<_SettingsPage>>{
                    'Everyday': [
                      _SettingsPage.account,
                      _SettingsPage.notifications,
                      _SettingsPage.appearance,
                      _SettingsPage.chats,
                      _SettingsPage.audioVideo,
                    ],
                    'Preferences': [
                      _SettingsPage.activity,
                      _SettingsPage.privacy,
                      _SettingsPage.accessibility,
                    ],
                    'Search & storage': [
                      _SettingsPage.search,
                      _SettingsPage.storage,
                      _SettingsPage.serverStorage,
                    ],
                    'Account & app': [
                      _SettingsPage.encryption,
                      _SettingsPage.devices,
                      _SettingsPage.shortcuts,
                      _SettingsPage.about,
                    ],
                  }.entries.where(
                    (group) => group.value.any(
                      (page) =>
                          _availableOnCurrentPlatform(page) &&
                          _matchesSettings(page, _settingsQuery),
                    ),
                  )) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
                  child: Text(
                    group.key,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                for (final page in group.value)
                  if (_availableOnCurrentPlatform(page) &&
                      _matchesSettings(page, _settingsQuery))
                    ListTile(
                      dense: true,
                      visualDensity: const VisualDensity(vertical: -1),
                      selected: !mobile && _page == page,
                      leading: Icon(_iconFor(page), size: 21),
                      title: Text(
                        _labelFor(page),
                        style: const TextStyle(fontSize: 16),
                      ),
                      trailing: mobile ? const Icon(Icons.chevron_right) : null,
                      onTap: () {
                        _loadPage(page);
                        setState(() {
                          _page = page;
                          if (mobile) _mobilePageOpen = true;
                        });
                      },
                    ),
              ],
            ],
          ),
        ),
        const Divider(height: 1),
        ListTile(
          dense: true,
          leading: const Icon(Icons.logout, size: 21),
          title: const Text('Log out'),
          onTap: _loggingOut ? null : _logout,
        ),
        const SizedBox(height: 6),
      ],
    ),
  );

  Widget _settingsPagePane({Key? key, EdgeInsets? padding}) =>
      SingleChildScrollView(
        key: key,
        padding: padding ?? const EdgeInsets.fromLTRB(28, 22, 32, 40),
        child: Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: _pageBody(),
          ),
        ),
      );

  Widget _pageBody() => switch (_page) {
    _SettingsPage.chats => _chats(),
    _SettingsPage.search => _section('Search', [
      HistoryIndexSettings(backend: backend),
    ]),
    _SettingsPage.account => _account(),
    _SettingsPage.activity => _section('Activity', [
      ActivitySettingsPanel(backend: backend),
    ]),
    _SettingsPage.devices => _devices(),
    _SettingsPage.encryption => _section('Security', [
      if (backend.hostedIdentity case final api?)
        if (backend.userId case final owner?) ...[
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.verified_user_outlined),
            title: const Text('Identity Verification'),
            trailing: Icon(
              _identityOpen ? Icons.expand_less : Icons.expand_more,
            ),
            onTap: () => setState(() => _identityOpen = !_identityOpen),
          ),
          if (_identityOpen)
            HostedIdentitySettings(
              key: ValueKey(owner),
              api: api,
              userId: owner,
              onChanged: _reloadIdentityReminder,
            ),
          const Divider(),
        ],
      OutlinedButton.icon(
        onPressed: () => showDialog<void>(
          context: context,
          builder: (_) => _ChangePasswordDialog(backend: backend),
        ),
        icon: const Icon(Icons.password),
        label: const Text('Change account password'),
      ),
      const SizedBox(height: 20),
      const Text('Encryption & recovery'),
      _value('Status', _encryptionLabel(backend.encryptionSetup.status)),
      _value(
        'Encrypted key backup',
        backend.encryptionSetup.keyBackupEnabled ? 'Enabled' : 'Not configured',
      ),
      _value(
        'This device',
        backend.encryptionSetup.deviceVerified ? 'Verified' : 'Not verified',
      ),
      const SizedBox(height: 12),
      FilledButton.icon(
        onPressed: () => showSecurityCenter(context, backend),
        icon: const Icon(Icons.shield_outlined),
        label: const Text('Open encryption & recovery'),
      ),
    ]),
    _SettingsPage.audioVideo => _section('Audio & video', [
      Row(
        children: [
          Expanded(
            child: DropdownButtonFormField<String?>(
              initialValue: backend.selectedAudioInputId,
              decoration: const InputDecoration(
                labelText: 'Microphone',
                border: InputBorder.none,
              ),
              items: [
                const DropdownMenuItem(
                  value: null,
                  child: Text('System default'),
                ),
                for (final input in backend.audioInputs)
                  DropdownMenuItem(value: input.id, child: Text(input.label)),
              ],
              onChanged: backend.selectAudioInput,
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: 'Refresh microphones',
            onPressed: backend.refreshAudioInputs,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      if (backend.audioOutputs.isNotEmpty) ...[
        const SizedBox(height: 10),
        DropdownButtonFormField<String?>(
          initialValue: backend.selectedAudioOutputId,
          decoration: const InputDecoration(
            labelText: 'Audio output',
            border: InputBorder.none,
          ),
          items: [
            const DropdownMenuItem(value: null, child: Text('System default')),
            for (final output in backend.audioOutputs)
              DropdownMenuItem(value: output.id, child: Text(output.label)),
          ],
          onChanged: backend.selectAudioOutput,
        ),
      ],
      if (backend.cameras.isNotEmpty) ...[
        const SizedBox(height: 10),
        DropdownButtonFormField<String?>(
          initialValue: backend.selectedCameraId,
          decoration: const InputDecoration(
            labelText: 'Camera',
            border: InputBorder.none,
          ),
          items: [
            const DropdownMenuItem(value: null, child: Text('System default')),
            for (final camera in backend.cameras)
              DropdownMenuItem(value: camera.id, child: Text(camera.label)),
          ],
          onChanged: backend.selectCamera,
        ),
      ],
      const SizedBox(height: 18),
      Text(
        'Microphone volume — '
        '${(backend.preferences.microphoneVolume * 100).round()}%',
      ),
      Slider(
        key: const Key('microphone-volume-slider'),
        value: backend.preferences.microphoneVolume,
        onChanged: (value) => backend.updatePreferences(
          backend.preferences.copyWith(microphoneVolume: value),
        ),
      ),
      const SizedBox(height: 14),
      AnimatedBuilder(
        animation: _microphoneTest,
        builder: (context, _) => Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Microphone test',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  key: const Key('microphone-test-level'),
                  value: _microphoneTest.level,
                ),
                if (_microphoneTest.error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _microphoneTest.error!,
                    style: const TextStyle(color: Colors.redAccent),
                  ),
                ],
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _microphoneTest.starting
                          ? null
                          : _microphoneTest.running
                          ? _microphoneTest.stop
                          : () => _microphoneTest.start(
                              MicrophoneTestConfiguration(
                                deviceId: backend.selectedAudioInputId,
                                echoCancellation:
                                    backend.preferences.echoCancellation,
                                noiseSuppression:
                                    backend.preferences.noiseSuppression,
                                autoGainControl:
                                    backend.preferences.autoGainControl,
                              ),
                            ),
                      icon: Icon(
                        _microphoneTest.running ? Icons.stop : Icons.mic,
                      ),
                      label: Text(
                        _microphoneTest.starting
                            ? 'Starting…'
                            : _microphoneTest.running
                            ? 'Stop test'
                            : 'Start test',
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: _microphoneTest.running
                          ? () => _microphoneTest.setListening(
                              !_microphoneTest.listening,
                            )
                          : null,
                      icon: Icon(
                        _microphoneTest.listening
                            ? Icons.hearing_disabled
                            : Icons.hearing,
                      ),
                      label: Text(
                        _microphoneTest.listening
                            ? 'Stop listening'
                            : 'Listen locally',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  'Use headphones before listening locally to avoid feedback.',
                ),
              ],
            ),
          ),
        ),
      ),
      Text(
        'Output volume — ${(backend.preferences.outputVolume * 100).round()}%',
      ),
      Slider(
        key: const Key('output-volume-slider'),
        value: backend.preferences.outputVolume,
        onChanged: (value) => backend.updatePreferences(
          backend.preferences.copyWith(outputVolume: value),
        ),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Echo cancellation'),
        subtitle: const Text('Reduce feedback from speakers into your mic.'),
        value: backend.preferences.echoCancellation,
        onChanged: (value) => backend.updatePreferences(
          backend.preferences.copyWith(echoCancellation: value),
        ),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Background noise suppression'),
        subtitle: const Text('Filter steady room and equipment noise.'),
        value: backend.preferences.noiseSuppression,
        onChanged: (value) => backend.updatePreferences(
          backend.preferences.copyWith(noiseSuppression: value),
        ),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Automatic microphone gain'),
        value: backend.preferences.autoGainControl,
        onChanged: (value) => backend.updatePreferences(
          backend.preferences.copyWith(autoGainControl: value),
        ),
      ),
      ...[
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Call sounds'),
          subtitle: const Text(
            'Ringing, voice joins/leaves, and mute/deafen controls.',
          ),
          value: backend.preferences.callSound,
          onChanged: (value) => backend.updatePreferences(
            backend.preferences.copyWith(callSound: value),
          ),
        ),
        OutlinedButton.icon(
          onPressed: AppSounds.previewRingtone,
          icon: const Icon(Icons.play_arrow),
          label: const Text('Test ringtone'),
        ),
        Text(
          'Call sound volume: ${(backend.preferences.callVolume * 100).round()}%',
        ),
        Slider(
          value: backend.preferences.callVolume,
          onChanged: (value) => backend.updatePreferences(
            backend.preferences.copyWith(callVolume: value),
          ),
        ),
      ],
    ]),
    _SettingsPage.notifications => _section('Notifications', [
      SegmentedButton<bool>(
        segments: const [
          ButtonSegment(value: false, label: Text('Settings')),
          ButtonSegment(value: true, label: Text('Diagnostics')),
        ],
        selected: {_notificationDiagnostics},
        onSelectionChanged: (value) =>
            setState(() => _notificationDiagnostics = value.first),
      ),
      const SizedBox(height: 16),
      if (_notificationDiagnostics) NotificationDiagnostics(backend: backend),
      if (!_notificationDiagnostics) ...[
        if (backend.notificationError case final error?) Text(error),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(
            kIsWeb
                ? 'Browser notifications'
                : _isMobileSettingsPlatform
                ? 'System notifications'
                : 'Desktop notifications',
          ),
          subtitle: const Text('Notify for new Matrix messages.'),
          value: backend.preferences.notificationsEnabled,
          onChanged: (value) => backend.updatePreferences(
            backend.preferences.copyWith(notificationsEnabled: value),
          ),
        ),
        if (defaultTargetPlatform != TargetPlatform.android)
          OutlinedButton.icon(
            onPressed: AppSounds.notification,
            icon: const Icon(Icons.notifications_active_outlined),
            label: const Text('Test notification sound'),
          ),
        if (kIsWeb)
          ValueListenableBuilder<bool>(
            valueListenable: BrowserPushPreviews.enabled,
            builder: (context, enabled, _) => SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Decrypt previews on this browser'),
              subtitle: const Text(
                'Saves encrypted keys on this device for message previews, which may appear on your lock screen.',
              ),
              value: enabled,
              onChanged: (value) async {
                try {
                  await BrowserPushPreviews.setEnabled(value);
                } catch (_) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Couldn\'t save preview settings. Try again.',
                        ),
                      ),
                    );
                  }
                }
              },
            ),
          ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Show message content'),
          subtitle: const Text(
            'Include decrypted message previews in notifications.',
          ),
          value: backend.notificationPreviewsEnabled,
          onChanged: backend.setNotificationPreviewsEnabled,
        ),
        if (defaultTargetPlatform == TargetPlatform.android)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Notification vibration'),
            subtitle: const Text('Allow message alerts to vibrate the device.'),
            value: backend.preferences.notificationVibration,
            onChanged: (value) => backend.updatePreferences(
              backend.preferences.copyWith(notificationVibration: value),
            ),
          ),
        const SizedBox(height: 8),
        DropdownButtonFormField<NotificationAlertCadence>(
          initialValue: backend.preferences.notificationAlertCadence,
          decoration: const InputDecoration(labelText: 'Alert cadence'),
          items: const [
            DropdownMenuItem(
              value: NotificationAlertCadence.fiveMinuteCooldown,
              child: Text('Once every 5 minutes per conversation'),
            ),
            DropdownMenuItem(
              value: NotificationAlertCadence.everyMessage,
              child: Text('Every message'),
            ),
            DropdownMenuItem(
              value: NotificationAlertCadence.silent,
              child: Text('Silent'),
            ),
          ],
          onChanged: (value) {
            if (value == null) return;
            backend.updatePreferences(
              backend.preferences.copyWith(notificationAlertCadence: value),
            );
          },
        ),
        if (defaultTargetPlatform != TargetPlatform.android)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Notification sound'),
            subtitle: Text(
              kIsWeb
                  ? 'Play SeND’s notification sound in this browser.'
                  : 'Play SeND’s notification sound on this desktop.',
            ),
            value: backend.preferences.notificationSound,
            onChanged: (value) => backend.updatePreferences(
              backend.preferences.copyWith(notificationSound: value),
            ),
          ),
        if (!kIsWeb &&
            defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS) ...[
          Text(
            'Notification volume: ${(backend.preferences.notificationVolume * 100).round()}%',
          ),
          Slider(
            value: backend.preferences.notificationVolume,
            onChanged: (value) => backend.updatePreferences(
              backend.preferences.copyWith(notificationVolume: value),
            ),
          ),
        ],
        if (UnifiedPushPlatform.instance.supported) ...[
          const Divider(height: 28),
          Text(
            'Background notifications',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          AndroidNotificationSetup(
            backend: backend,
            onChanged: _reloadUnifiedPush,
          ),
          if (_unifiedPushState case final stateFuture?)
            FutureBuilder<UnifiedPushState>(
              future: stateFuture,
              builder: (context, snapshot) {
                final state = snapshot.data;
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    state?.registered == true
                        ? Icons.notifications_active
                        : Icons.notifications_off_outlined,
                  ),
                  title: Text(
                    state?.registered != true
                        ? 'Not registered'
                        : state?.lastPusherResult == 'verified' ||
                              state?.lastPusherResult == 'repaired'
                        ? 'Notification delivery registered'
                        : 'Waiting for Matrix registration',
                  ),
                  subtitle: Text(
                    state?.error != null
                        ? 'Notification service error: ${state!.error}'
                        : state?.builtIn == true
                        ? 'Built-in: ${state?.connection ?? 'stopped'}'
                        : state?.distributor ??
                              'Choose a delivery method above.',
                  ),
                  trailing: snapshot.connectionState != ConnectionState.done
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : null,
                );
              },
            ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _refreshUnifiedPushRegistration,
                icon: const Icon(Icons.refresh),
                label: const Text('Refresh registration'),
              ),
            ],
          ),
        ],
        ExpansionTile(
          title: Text(
            kIsWeb ? 'Browser notification setup' : 'Notification tests',
          ),
          children: [
            if (!kIsWeb)
              OutlinedButton.icon(
                icon: const Icon(Icons.notifications_outlined),
                label: const Text('Send test system notification'),
                onPressed: () async {
                  try {
                    await backend.testSystemNotification();
                  } catch (_) {
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Notification test failed. Check system permissions and retry.',
                          ),
                        ),
                      );
                    }
                  }
                },
              ),
            if (kIsWeb) ...[
              const Text(
                'On iPhone or iPad, use Safari → Share → Add to Home Screen, then open SeND there to enable notifications.',
              ),
              FilledButton.icon(
                icon: const Icon(Icons.notifications_active_outlined),
                label: const Text('Enable browser notifications'),
                onPressed: () async {
                  try {
                    await backend.enableWebNotifications();
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Browser notifications enabled.'),
                        ),
                      );
                    }
                  } catch (_) {
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Couldn\'t enable notifications. Check browser permissions.',
                          ),
                        ),
                      );
                    }
                  }
                },
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.fact_check_outlined),
                label: const Text('Check browser notification setup'),
                onPressed: () async {
                  String report;
                  try {
                    report = await browser.browserPushDiagnostics();
                  } catch (_) {
                    report = 'Couldn\'t read browser settings. Reload SeND.';
                  }
                  if (!mounted || !context.mounted) return;
                  await showDialog<void>(
                    context: context,
                    builder: (context) => AlertDialog(
                      title: const Text('Browser notification setup'),
                      content: SingleChildScrollView(
                        child: SelectableText(report),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('Close'),
                        ),
                      ],
                    ),
                  );
                },
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.send_outlined),
                label: const Text('Send test push notification'),
                onPressed: () async {
                  var message =
                      'Test sent. No alert? Check notification permissions and Focus.';
                  try {
                    await browser.testBrowserPush();
                  } catch (_) {
                    message =
                        'Test push failed. Enable browser notifications again, then retry. Tests are limited to two per minute.';
                  }
                  if (mounted && context.mounted) {
                    ScaffoldMessenger.of(
                      context,
                    ).showSnackBar(SnackBar(content: Text(message)));
                  }
                },
              ),
            ],
          ],
        ),
      ],
    ]),
    _SettingsPage.privacy => _privacy(),
    _SettingsPage.appearance => _appearance(),
    _SettingsPage.accessibility => _accessibility(),
    _SettingsPage.serverStorage => _section('Server storage', [
      ServerStorageSettings(backend: backend),
    ]),
    _SettingsPage.storage => _section('Local storage', [
      if (backend.localStorageWarning case final warning?) Text(warning),
      if (FavouriteReactionsStore.instance.warning case final warning?)
        Text(warning),
      if (kIsWeb) ...[const BrowserStorageUsage(), const Divider(height: 28)],

      const SizedBox(height: 12),
      _value('Application data', _formatBytes(backend.storageUsageBytes)),
      const Text(
        'Clearing cached media won\'t sign you out or remove encryption keys.',
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          OutlinedButton.icon(
            onPressed: backend.storageLoading
                ? null
                : backend.refreshStorageUsage,
            icon: const Icon(Icons.refresh),
            label: const Text('Recalculate'),
          ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            onPressed: backend.storageLoading ? null : backend.clearMediaCache,
            icon: const Icon(Icons.cleaning_services_outlined),
            label: const Text('Clear media cache'),
          ),
        ],
      ),
      const Divider(height: 28),
      ExpansionTile(
        title: const Text('Import device favourites'),
        children: [
          const Text(
            'Your homeserver can see your synced favourites, frequently used emoji and chat layout.',
          ),
          OutlinedButton(
            onPressed: () async {
              final accepted = await showDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('Import device favourites?'),
                  content: const Text(
                    'Import this device\'s favourites into your current account?',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Cancel'),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Import'),
                    ),
                  ],
                ),
              );
              if (accepted != true) return;
              try {
                await FavouriteReactionsStore.instance.importDeviceFavourites();
                final gifs = GifService();
                try {
                  await gifs.importDeviceFavourites();
                } finally {
                  gifs.dispose();
                }
                if (mounted) _showSettingMessage('Device favourites imported.');
              } catch (_) {
                if (mounted) {
                  _showSettingMessage('Could not import favourites.');
                }
              }
            },
            child: const Text('Import device favourites'),
          ),
        ],
      ),
    ]),
    _SettingsPage.shortcuts => _shortcuts(),
    _SettingsPage.about => _section('About SeND', [
      if (canIntegrateAppImage)
        OutlinedButton.icon(
          icon: const Icon(Icons.desktop_windows_outlined),
          label: const Text('Add AppImage to application menu'),
          onPressed: () async {
            try {
              await integrateAppImage();
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('SeND was added to your application menu.'),
                  ),
                );
              }
            } catch (_) {
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text(
                      'Couldn\'t add the launcher. Check the AppImage location and permissions.',
                    ),
                  ),
                );
              }
            }
          },
        ),
      Text(
        'SeND v$deltiecordDisplayVersion+$deltiecordBuildNumber\nSeND is Not Discord.',
      ),
      const SizedBox(height: 12),
      Text('Diagnostics', style: Theme.of(context).textTheme.titleMedium),
      _value('Session', backend.status.name),
      _value('Connection', backend.connectionStatus.name),
      _value('Voice', backend.voiceConnectionStatus.name),
      OutlinedButton.icon(
        onPressed: () {
          final report = [
            'SeND v$deltiecordDisplayVersion ($deltiecordBuildNumber)',
            'session=${backend.status.name}',
            'homeserver=${backend.homeserver}',
            'device=${backend.deviceId}',
            'voice=${backend.voiceConnectionStatus.name}',
          ].join('\n');
          Clipboard.setData(ClipboardData(text: report));
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Safe diagnostics copied')),
          );
        },
        icon: const Icon(Icons.copy),
        label: const Text('Copy safe diagnostics'),
      ),
      const SizedBox(height: 8),
      const Text(
        'Reports exclude access tokens, recovery details, decrypted messages and media keys.',
      ),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          OutlinedButton.icon(
            key: const ValueKey('check-for-updates'),
            onPressed: _checkingForUpdates ? null : _checkForUpdates,
            icon: _checkingForUpdates
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.system_update_alt),
            label: Text(
              _checkingForUpdates ? 'Checking…' : 'Check for updates',
            ),
          ),
          TextButton.icon(
            onPressed: () => launchUrl(
              Uri.parse(deltiecordReleasesPage),
              mode: LaunchMode.externalApplication,
            ),
            icon: const Icon(Icons.open_in_new),
            label: const Text('Release downloads'),
          ),
        ],
      ),

      const SizedBox(height: 12),
      TextButton.icon(
        onPressed: () => showAboutDialog(
          context: context,
          applicationName: 'SeND',
          applicationVersion:
              '$deltiecordDisplayVersion+$deltiecordBuildNumber',
          children: [
            TextButton(
              onPressed: () => launchUrl(
                Uri.parse(
                  'https://github.com/VosjeCleo/SeND/blob/main/CREDITS.md',
                ),
                mode: LaunchMode.externalApplication,
              ),
              child: const Text('Credits'),
            ),
          ],
        ),
        icon: const Icon(Icons.info_outline),
        label: const Text('Credits and licences'),
      ),
    ]),
  };

  Widget _chats() {
    final preferences = backend.preferences;
    return _section('Chats & media', [
      if (!_isMobileSettingsPlatform)
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Send with Ctrl+Enter'),
          subtitle: const Text('Enter adds a new line.'),
          value: backend.preferences.sendWithCtrlEnter,
          onChanged: (value) => backend.updatePreferences(
            backend.preferences.copyWith(sendWithCtrlEnter: value),
          ),
        ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Autoplay GIFs'),
        value: preferences.autoplayGifs,
        onChanged: (value) => backend.updatePreferences(
          backend.preferences.copyWith(autoplayGifs: value),
        ),
      ),
      SwitchListTile(
        key: const Key('use-24-hour-time'),
        contentPadding: EdgeInsets.zero,
        title: const Text('Use 24-hour timestamps'),
        subtitle: const Text('Turn off to show chat timestamps with AM/PM.'),
        value: preferences.use24HourTime,
        onChanged: (value) => backend.updatePreferences(
          backend.preferences.copyWith(use24HourTime: value),
        ),
      ),

      const Divider(height: 28),
      MediaCompressionSettings(backend: backend),
      const Divider(height: 28),
      OutlinedButton.icon(
        onPressed: () => showPersonalOrganisation(context, backend),
        icon: const Icon(Icons.folder_copy_outlined),
        label: const Text('Chats and spaces'),
      ),
    ]);
  }

  Widget _shortcuts() {
    final bindings = backend.preferences.shortcutBindings;
    String? conflictFor(AppShortcutAction action, String candidate) {
      for (final entry in bindings.entries) {
        if (entry.key != action && entry.value == candidate) {
          return shortcutActionLabel(entry.key);
        }
      }
      return null;
    }

    return _section('Keyboard shortcuts', [
      Text(
        'Configurable shortcuts',
        style: Theme.of(context).textTheme.titleMedium,
      ),
      const SizedBox(height: 8),
      for (final action in AppShortcutAction.values)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(
            children: [
              Expanded(child: Text(shortcutActionLabel(action))),
              ShortcutRecorder(
                value: bindings[action] ?? defaultShortcutBindings[action]!,
                conflict: (candidate) => conflictFor(action, candidate),
                onRecorded: (value) => backend.updatePreferences(
                  backend.preferences.copyWith(
                    shortcutBindings: {...bindings, action: value},
                  ),
                ),
              ),
            ],
          ),
        ),
      const SizedBox(height: 8),
      OutlinedButton.icon(
        onPressed: () => backend.updatePreferences(
          backend.preferences.copyWith(
            shortcutBindings: defaultShortcutBindings,
          ),
        ),
        icon: const Icon(Icons.restore),
        label: const Text('Restore defaults'),
      ),
      const Divider(height: 30),
      Text('Fixed shortcuts', style: Theme.of(context).textTheme.titleMedium),
      _shortcut('Close topmost popup or dialog', 'Escape'),
      _shortcut(
        'Send message',
        backend.preferences.sendWithCtrlEnter ? 'Ctrl + Enter' : 'Enter',
      ),
      _shortcut(
        'New line',
        backend.preferences.sendWithCtrlEnter ? 'Enter' : 'Shift + Enter',
      ),
      _shortcut('Paste attachment', 'Ctrl + V'),
    ]);
  }

  Widget _account() => _section('Account', [
    if (_currentOwnProfile() case final profileFuture?)
      FutureBuilder<UserProfileSummary>(
        future: profileFuture,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return ListTile(
              title: const Text('Could not load your profile.'),
              trailing: TextButton(
                onPressed: () => setState(_reloadOwnProfile),
                child: const Text('Retry'),
              ),
            );
          }
          final profile = snapshot.data;
          if (profile == null) {
            return const SizedBox(
              height: 220,
              child: Center(child: CircularProgressIndicator()),
            );
          }
          return DeltiecordProfileCard(
            profile: profile,
            loadImage: (banner) =>
                backend.getProfileImage(profile.userId, banner: banner),
            onEdit: () async {
              final changed = await showProfileEditor(
                context,
                backend,
                profile,
              );
              if (changed && mounted) {
                setState(_reloadOwnProfile);
              }
            },
          );
        },
      )
    else
      const Text('Profile unavailable.'),
    const Divider(height: 28),
    _value('Homeserver', backend.homeserver?.toString() ?? 'Unavailable'),
    _value('Device ID', backend.deviceId ?? 'Unavailable'),
    const SizedBox(height: 28),
    Text(
      'Danger zone',
      style: TextStyle(color: Theme.of(context).colorScheme.error),
    ),

    OutlinedButton.icon(
      onPressed: _confirmDeleteAccount,
      icon: const Icon(Icons.delete_forever_outlined),
      label: const Text('Delete account'),
    ),
  ]);

  Widget _appearance() {
    final preferences = backend.preferences;
    return _section('Appearance', [
      const SizedBox(height: 12),
      ThemeChooser(
        customActive: preferences.themeJson.isNotEmpty,
        value: preferences.themeMode,
        onChanged: (mode) async {
          try {
            await backend.updatePreferences(
              backend.preferences.copyWith(
                themeMode: mode,
                themeJson: '',
                themeSettings: const {},
              ),
            );
          } catch (_) {
            if (!mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Couldn\'t apply the theme. Try again shortly.'),
              ),
            );
          }
        },
      ),
      const SizedBox(height: 20),
      Text(
        preferences.themeJson.isEmpty
            ? 'Accent colour'
            : 'Default accent (themes may override this)',
      ),
      const SizedBox(height: 8),
      AccentColorPickerButton(
        color: preferences.accentColor,
        label: 'Open colour wheel',
        onChanged: (color) => backend.updatePreferences(
          backend.preferences.copyWith(accentColor: color),
        ),
      ),

      const SizedBox(height: 20),
      Text('Interface scale — ${(preferences.interfaceScale * 100).round()}%'),
      Slider(
        key: const Key('interface-scale-slider'),
        value: preferences.interfaceScale,
        min: 0.8,
        max: 1.3,
        divisions: 10,
        label: '${(preferences.interfaceScale * 100).round()}%',
        onChanged: (value) => backend.updatePreferences(
          backend.preferences.copyWith(interfaceScale: value),
        ),
      ),

      const SizedBox(height: 20),
      if (!_isMobileSettingsPlatform) ...[
        Text('Side panel — ${preferences.sidePanelWidth.round()} px'),
        Slider(
          value: preferences.sidePanelWidth,
          min: 260,
          max: 460,
          divisions: 10,
          onChanged: (value) => backend.updatePreferences(
            backend.preferences.copyWith(sidePanelWidth: value),
          ),
        ),
      ],
      if (defaultTargetPlatform == TargetPlatform.linux ||
          defaultTargetPlatform == TargetPlatform.windows)
        SwitchListTile(
          key: const Key('channel-drag-drop-toggle'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Enable channel drag and drop'),

          value: preferences.enableChannelDragAndDrop,
          onChanged: (value) => backend.updatePreferences(
            backend.preferences.copyWith(enableChannelDragAndDrop: value),
          ),
        ),
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(
        initialValue: preferences.fontFamily,
        decoration: const InputDecoration(
          labelText: 'Interface font',
          border: InputBorder.none,
        ),
        items: const ['System', 'Noto Sans', 'DejaVu Sans', 'monospace']
            .map((font) => DropdownMenuItem(value: font, child: Text(font)))
            .toList(growable: false),
        onChanged: (font) {
          if (font != null) {
            backend.updatePreferences(
              backend.preferences.copyWith(fontFamily: font),
            );
          }
        },
      ),
      const SizedBox(height: 16),
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.linux) ...[
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Native title bar'),
          subtitle: const Text('Restart for changes to take effect.'),
          value: preferences.showNativeTitleBar,
          onChanged: (value) => backend.updatePreferences(
            backend.preferences.copyWith(showNativeTitleBar: value),
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Remember window size and position'),
          value: preferences.rememberWindowState,
          onChanged: (value) => backend.updatePreferences(
            backend.preferences.copyWith(rememberWindowState: value),
          ),
        ),
      ],
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Sync appearance between devices'),

        value: preferences.syncAppearance,
        onChanged: _changeAppearanceSync,
      ),
      ExpansionTile(
        title: const Text('Custom themes'),
        children: [JsonThemeSettings(backend: backend)],
      ),
    ]);
  }

  Future<void> _changeAppearanceSync(bool enabled) async {
    if (!enabled) {
      await backend.setAppearanceSync(false);
      return;
    }
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Resume appearance sync?'),
        content: const Text(
          'Which appearance should sync across your devices?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, 'account'),
            child: const Text('Use account appearance'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, 'device'),
            child: const Text('Use this device'),
          ),
        ],
      ),
    );
    if (choice == null) return;
    await backend.setAppearanceSync(
      true,
      useDeviceAppearance: choice == 'device',
    );
  }

  Widget _privacy() {
    final preferences = backend.preferences;
    return _section('Privacy & presence', [
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Send read receipts'),
        subtitle: const Text('Let rooms know which messages you have read.'),
        value: preferences.sendReadReceipts,
        onChanged: (value) => backend.updatePreferences(
          backend.preferences.copyWith(sendReadReceipts: value),
        ),
      ),
      Text(
        'Read receipts in rooms of up to ${preferences.readReceiptMemberThreshold} members',
      ),
      Slider(
        value: preferences.readReceiptMemberThreshold.toDouble(),
        min: 2,
        max: 100,
        divisions: 98,
        onChanged: (value) => backend.updatePreferences(
          backend.preferences.copyWith(
            readReceiptMemberThreshold: value.round(),
          ),
        ),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Send typing notifications'),
        value: preferences.sendTypingNotifications,
        onChanged: (value) => backend.updatePreferences(
          backend.preferences.copyWith(sendTypingNotifications: value),
        ),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Share online presence'),
        subtitle: const Text(
          'Turning this off reports this device as offline.',
        ),
        value: preferences.sharePresence,
        onChanged: (value) => backend.updatePreferences(
          backend.preferences.copyWith(sharePresence: value),
        ),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Show when I’m on mobile'),
        subtitle: const Text(
          'Use a phone icon for your online status on mobile.',
        ),
        value: preferences.shareMobilePresence,
        onChanged: (value) => backend.updatePreferences(
          backend.preferences.copyWith(shareMobilePresence: value),
        ),
      ),
      if (!_isMobileSettingsPlatform)
        const ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('Desktop away status'),
          subtitle: Text(
            'Set you as away after 10 minutes of inactivity on your PC, or in SeND when system activity isn\'t available.',
          ),
        ),
      const Divider(height: 28),
      Text('Blocked users', style: Theme.of(context).textTheme.titleMedium),
      if (backend.blockedUserIds.isEmpty)
        const Text('No blocked Matrix users.')
      else
        for (final userId in backend.blockedUserIds)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.block, size: 18),
            title: SelectableText(userId),
            trailing: TextButton(
              onPressed: () => backend.setUserBlocked(userId, false),
              child: const Text('Unblock'),
            ),
          ),

      const Divider(height: 28),
      ExpansionTile(
        title: const Text('Network & upload privacy'),
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Categorize encrypted uploads'),
            subtitle: const Text(
              'Shares upload types and GIF sources with your homeserver, not messages, filenames or encryption keys.',
            ),
            value: preferences.shareUploadCategories,
            onChanged: (value) => backend.updatePreferences(
              preferences.copyWith(shareUploadCategories: value),
            ),
          ),
          SocksProxySettingsTile(homeserver: backend.homeserver),
          const Divider(height: 28),
          DropdownButtonFormField<DirectLinkPreviewMode>(
            key: const ValueKey('direct-link-preview-mode'),
            initialValue: preferences.directLinkPreviewMode,
            decoration: const InputDecoration(
              labelText: 'Direct link-preview fallback',
              helperMaxLines: 4,
              helperText:
                  'Direct previews let websites see your IP address and request details.',
            ),
            items: const [
              DropdownMenuItem(
                value: DirectLinkPreviewMode.none,
                child: Text('Never'),
              ),
              DropdownMenuItem(
                value: DirectLinkPreviewMode.trustedProviders,
                child: Text('Known providers only'),
              ),
              DropdownMenuItem(
                value: DirectLinkPreviewMode.allPublicSites,
                child: Text('All public websites'),
              ),
            ],
            onChanged: (mode) {
              if (mode == null) return;
              backend.updatePreferences(
                backend.preferences.copyWith(directLinkPreviewMode: mode),
              );
            },
          ),
          if (preferences.directLinkPreviewMode ==
              DirectLinkPreviewMode.trustedProviders)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _manageTrustedPreviewDomains,
                icon: const Icon(Icons.domain_outlined),
                label: const Text('Manage known preview sites'),
              ),
            ),
          SwitchListTile(
            key: const ValueKey('improve-twitter-links-toggle'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Use FxTwitter previews'),
            subtitle: const Text('Keep the original links in messages.'),
            value: preferences.improveTwitterLinks,
            onChanged: (value) => backend.updatePreferences(
              backend.preferences.copyWith(improveTwitterLinks: value),
            ),
          ),
        ],
      ),
    ]);
  }

  Future<void> _refreshUnifiedPushRegistration() async {
    final userId = backend.userId;
    if (userId == null) return;
    try {
      final platform = UnifiedPushPlatform.instance;
      final state = await platform.register(userId);
      await _waitForUnifiedPushEndpoint(userId, initialState: state);
    } catch (_) {
      if (mounted) {
        _showSettingMessage('Could not refresh notifications. Try again.');
      }
    }
  }

  Future<void> _waitForUnifiedPushEndpoint(
    String userId, {
    UnifiedPushState? initialState,
  }) async {
    final platform = UnifiedPushPlatform.instance;
    final state = await platform.waitForEndpoint(
      userId,
      initialState: initialState,
    );
    if (state.endpoint case final endpoint?) {
      await backend.setUnifiedPushEndpoint(endpoint);
      if (mounted) {
        _reloadUnifiedPush();
        _showSettingMessage('Background notifications are on.');
      }
      return;
    }
    if (mounted) {
      _reloadUnifiedPush();
      _showSettingMessage(
        state.error == null
            ? 'Your notification app hasn\'t connected yet. Check its account and connection, then retry.'
            : 'The distributor rejected registration (${state.error}).',
      );
    }
  }

  void _showSettingMessage(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _devices() => _section('Devices', [
    Row(
      children: [
        const Expanded(
          child: Text(
            'Matrix sessions currently associated with this account.',
          ),
        ),
        IconButton(
          tooltip: 'Refresh devices',
          onPressed: backend.devicesLoading ? null : backend.refreshDevices,
          icon: backend.devicesLoading
              ? const SizedBox.square(
                  dimension: 17,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.refresh),
        ),
      ],
    ),
    if (!backend.devicesLoading && backend.deviceSessions.isEmpty)
      const Text('No device information is available.')
    else
      for (final device in backend.deviceSessions)
        Card(
          child: ListTile(
            leading: Icon(_deviceIcon(device)),
            title: Text(
              '${device.displayName}${device.current ? ' (this device)' : ''}',
            ),
            subtitle: Text(
              [
                device.id,
                device.verified
                    ? (device.crossSigned ? 'Cross-signed' : 'Verified')
                    : 'Unverified',
                if (device.lastSeenAt != null)
                  'Last seen ${_formatDeviceTime(device.lastSeenAt!)}',
                if (device.lastSeenIp != null) device.lastSeenIp!,
              ].join(' · '),
            ),
            trailing: Wrap(
              spacing: 2,
              children: [
                if (!device.verified)
                  IconButton(
                    tooltip: 'Verify device',
                    onPressed: () => _runSettingAction(
                      () => backend.requestDeviceVerification(device.id),
                    ),
                    icon: const Icon(Icons.verified_user_outlined),
                  ),
                if (!device.current)
                  IconButton(
                    tooltip: 'Remove device',
                    onPressed: () => _confirmRemoveDevice(device),
                    icon: const Icon(Icons.logout),
                  ),
              ],
            ),
          ),
        ),
    const Text(
      'Signing out a device won\'t clear its local data until it reconnects.',
    ),
  ]);

  Widget _accessibility() {
    final preferences = backend.preferences;
    return _section('Accessibility', [
      Text('Text size — ${(preferences.fontScale * 100).round()}%'),
      Slider(
        key: const Key('font-scale-slider'),
        value: preferences.fontScale,
        min: 0.8,
        max: 1.4,
        divisions: 6,
        label: '${(preferences.fontScale * 100).round()}%',
        onChanged: (value) => backend.updatePreferences(
          backend.preferences.copyWith(fontScale: value),
        ),
      ),

      const SizedBox(height: 12),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Animate profile pictures in messages'),

        value: preferences.animateTimelineAvatars,
        onChanged: (value) => backend.updatePreferences(
          backend.preferences.copyWith(animateTimelineAvatars: value),
        ),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Reduce motion'),

        value: preferences.reducedMotion,
        onChanged: (value) => backend.updatePreferences(
          backend.preferences.copyWith(reducedMotion: value),
        ),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Higher contrast'),
        subtitle: const Text('Strengthen panel borders and text contrast.'),
        value: preferences.highContrast,
        onChanged: (value) => backend.updatePreferences(
          backend.preferences.copyWith(highContrast: value),
        ),
      ),
    ]);
  }

  Widget _section(String title, List<Widget> children) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(title, style: Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height: 20),
      ...children.map(
        (child) =>
            Padding(padding: const EdgeInsets.only(bottom: 8), child: child),
      ),
    ],
  );

  Widget _value(String label, String value) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SizedBox(width: 170, child: Text(label)),
      Expanded(child: SelectableText(value)),
    ],
  );

  Widget _shortcut(String action, String keys) => _value(action, keys);

  Future<String?> _askForPassword(String title, String warning) async {
    final password = await showDialog<String>(
      context: context,
      builder: (context) =>
          _PasswordPromptDialog(title: title, warning: warning),
    );
    return password?.isNotEmpty == true ? password : null;
  }

  Future<void> _confirmRemoveDevice(DeviceSessionSummary device) async {
    final password = await _askForPassword(
      'Remove ${device.displayName}?',
      'Signs this device out and removes its encryption keys. History stored only there may be lost.',
    );
    if (password != null) {
      await _runSettingAction(() => backend.removeDevice(device.id, password));
    }
  }

  Future<void> _confirmDeleteAccount() async {
    final password = await _askForPassword(
      'Permanently delete account?',
      'Permanently deactivate ${backend.userId}, sign out all devices and request data deletion? This can\'t be undone.',
    );
    if (password != null) {
      await _runSettingAction(() => backend.deleteAccount(password));
    }
  }

  Future<void> _runSettingAction(Future<void> Function() action) async {
    try {
      await action();
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(safeErrorMessage(exception))));
    }
  }

  Future<void> _checkForUpdates() async {
    setState(() => _checkingForUpdates = true);
    final checker = UpdateChecker();
    try {
      final result = await checker.check(
        currentVersion: deltiecordVersion,
        currentBuild: int.parse(deltiecordBuildNumber),
      );
      if (!mounted) return;
      if (result.updateAvailable) {
        await showReleaseUpdate(context, result);
        return;
      }
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('SeND is up to date.')));
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(safeErrorMessage(exception))));
    } finally {
      checker.close();
      if (mounted) setState(() => _checkingForUpdates = false);
    }
  }

  Future<void> _manageTrustedPreviewDomains() async {
    final controller = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          final preferences = backend.preferences;
          final defaults =
              LinkPreviewNetworkPolicy.trustedProviderDomains.toList()..sort();
          final added = preferences.trustedPreviewDomainsAdded.toList()..sort();
          Future<void> update({
            Set<String>? additions,
            Set<String>? removals,
          }) async {
            await backend.updatePreferences(
              backend.preferences.copyWith(
                trustedPreviewDomainsAdded:
                    additions ?? preferences.trustedPreviewDomainsAdded,
                trustedPreviewDomainsRemoved:
                    removals ?? preferences.trustedPreviewDomainsRemoved,
              ),
            );
            if (dialogContext.mounted) setDialogState(() {});
          }

          return AlertDialog(
            title: const Text('Known preview sites'),
            content: SizedBox(
              width: 520,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: controller,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                      labelText: 'Add domain',
                      hintText: 'media.example.org',
                    ),
                    onSubmitted: (_) async {
                      final domain = _normalPreviewDomain(controller.text);
                      if (domain == null) return;
                      controller.clear();
                      await update(
                        additions: {
                          ...preferences.trustedPreviewDomainsAdded,
                          domain,
                        },
                        removals: {...preferences.trustedPreviewDomainsRemoved}
                          ..remove(domain),
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final domain in defaults)
                          SwitchListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(domain),
                            value: !preferences.trustedPreviewDomainsRemoved
                                .contains(domain),
                            onChanged: (enabled) => update(
                              removals:
                                  {
                                    ...preferences.trustedPreviewDomainsRemoved,
                                    if (!enabled) domain,
                                  }..removeWhere(
                                    (item) => enabled && item == domain,
                                  ),
                            ),
                          ),
                        for (final domain in added)
                          ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(domain),
                            trailing: IconButton(
                              tooltip: 'Remove',
                              icon: const Icon(Icons.close),
                              onPressed: () => update(
                                additions: {
                                  ...preferences.trustedPreviewDomainsAdded,
                                }..remove(domain),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Done'),
              ),
            ],
          );
        },
      ),
    );
    controller.dispose();
  }
}

String? _normalPreviewDomain(String input) {
  var value = input.trim().toLowerCase();
  if (value.isEmpty) return null;
  final parsed = Uri.tryParse(value.contains('://') ? value : 'https://$value');
  final host = parsed?.host.toLowerCase();
  if (host == null || host.isEmpty || host.contains('..')) return null;
  return host;
}

class _ChangePasswordDialog extends StatefulWidget {
  const _ChangePasswordDialog({required this.backend});
  final ChatBackend backend;
  @override
  State<_ChangePasswordDialog> createState() => _ChangePasswordDialogState();
}

class _ChangePasswordDialogState extends State<_ChangePasswordDialog> {
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    if (_current.text.isEmpty ||
        _next.text.isEmpty ||
        _next.text != _confirm.text) {
      setState(
        () =>
            _error = 'Enter your current password and matching new passwords.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.backend.changeAccountPassword(_current.text, _next.text);
      if (!mounted) return;
      TextInput.finishAutofillContext();
      Navigator.pop(context);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Password changed.')));
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'Password change failed. Check your current password and the server’s password requirements.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: AlertDialog(
      title: const Text('Change password'),
      content: AutofillGroup(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final field in [
                (_current, 'Current password', AutofillHints.password),
                (_next, 'New password', AutofillHints.newPassword),
                (_confirm, 'Confirm new password', AutofillHints.newPassword),
              ])
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: TextField(
                    controller: field.$1,
                    enabled: !_busy,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    autofillHints: [field.$3],
                    decoration: InputDecoration(labelText: field.$2),
                  ),
                ),
              const Text('This may sign you out on other devices.'),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: Text(_busy ? 'Changing…' : 'Change password'),
        ),
      ],
    ),
  );
}

class _PasswordPromptDialog extends StatefulWidget {
  const _PasswordPromptDialog({required this.title, required this.warning});

  final String title;
  final String warning;

  @override
  State<_PasswordPromptDialog> createState() => _PasswordPromptDialogState();
}

class _PasswordPromptDialogState extends State<_PasswordPromptDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(widget.warning),
        const SizedBox(height: 12),
        AutofillGroup(
          child: TextField(
            controller: _controller,
            autofocus: true,
            obscureText: true,
            autofillHints: const [AutofillHints.password],
            onSubmitted: (_) {
              TextInput.finishAutofillContext(shouldSave: false);
              Navigator.of(context).pop(_controller.text);
            },
            decoration: const InputDecoration(
              labelText: 'Matrix account password',
              border: InputBorder.none,
            ),
          ),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: Navigator.of(context).pop,
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          TextInput.finishAutofillContext(shouldSave: false);
          Navigator.of(context).pop(_controller.text);
        },
        child: const Text('Confirm'),
      ),
    ],
  );
}

IconData _iconFor(_SettingsPage page) => switch (page) {
  _SettingsPage.chats => Icons.chat_bubble_outline,
  _SettingsPage.search => Icons.search,
  _SettingsPage.account => Icons.person_outline,
  _SettingsPage.activity => Icons.sports_esports_outlined,
  _SettingsPage.devices => Icons.devices_outlined,
  _SettingsPage.encryption => Icons.shield_outlined,
  _SettingsPage.audioVideo => Icons.headset_mic_outlined,
  _SettingsPage.notifications => Icons.notifications_outlined,
  _SettingsPage.privacy => Icons.visibility_outlined,
  _SettingsPage.appearance => Icons.palette_outlined,
  _SettingsPage.accessibility => Icons.accessibility_new,
  _SettingsPage.storage => Icons.storage_outlined,
  _SettingsPage.serverStorage => Icons.cloud_outlined,
  _SettingsPage.shortcuts => Icons.keyboard_outlined,
  _SettingsPage.about => Icons.info_outline,
};

String _labelFor(_SettingsPage page) => switch (page) {
  _SettingsPage.chats => 'Chats & media',
  _SettingsPage.search => 'Search',
  _SettingsPage.account => 'Account',
  _SettingsPage.activity => 'Activity',
  _SettingsPage.devices => 'Devices',
  _SettingsPage.encryption => 'Security',
  _SettingsPage.audioVideo => 'Audio & video',
  _SettingsPage.notifications => 'Notifications',
  _SettingsPage.privacy => 'Privacy',
  _SettingsPage.appearance => 'Appearance',
  _SettingsPage.accessibility => 'Accessibility',
  _SettingsPage.storage => 'Local storage',
  _SettingsPage.serverStorage => 'Server storage',
  _SettingsPage.shortcuts => 'Shortcuts',
  _SettingsPage.about => 'About',
};

bool _matchesSettings(_SettingsPage page, String query) {
  final keywords = switch (page) {
    _SettingsPage.account =>
      'profile name avatar banner password account homeserver delete',
    _SettingsPage.notifications =>
      'sound volume vibration previews alerts background ntfy sunup push permissions delivery diagnostics',
    _SettingsPage.appearance =>
      'theme accent colour colors font interface scale window custom json',
    _SettingsPage.chats =>
      'enter send keyboard typing autoplay gifs quality compression image video favourites folders archive chats spaces timestamps 24 hour',
    _SettingsPage.audioVideo =>
      'microphone mic speaker output camera volume call ringtone echo noise',
    _SettingsPage.activity =>
      'last.fm lastfm libre.fm librefm spotify music games sharing presence rpc',
    _SettingsPage.privacy =>
      'read receipts typing online presence blocked proxy socks ip previews',
    _SettingsPage.accessibility => 'text size font motion animation contrast',
    _SettingsPage.search =>
      'search history index download messages cache limit',
    _SettingsPage.storage =>
      'cache media clear device local browser favourites import',
    _SettingsPage.serverStorage =>
      'server uploads quota delete prune storage disk capacity legacy',
    _SettingsPage.encryption =>
      'security encryption recovery key password backup identity verification yivi email',
    _SettingsPage.devices => 'sessions sign out verification device',
    _SettingsPage.shortcuts => 'keyboard shortcuts bindings hotkeys',
    _SettingsPage.about =>
      'version build update credits licences logs diagnostics',
  };
  final text = '${_labelFor(page)} $keywords'.toLowerCase();
  return query.isEmpty || query.split(RegExp(r'\s+')).every(text.contains);
}

IconData _deviceIcon(DeviceSessionSummary device) {
  final name = device.displayName.toLowerCase();
  if (name.contains('android') ||
      name.contains('phone') ||
      name.contains('iphone')) {
    return Icons.smartphone_outlined;
  }
  if (name.contains('tablet') || name.contains('ipad')) {
    return Icons.tablet_outlined;
  }
  if (name.contains('laptop') ||
      name.contains('notebook') ||
      name.contains('macbook')) {
    return Icons.laptop_outlined;
  }
  if (name.contains('desktop') ||
      name.contains('linux') ||
      name.contains('windows') ||
      name.contains('macos')) {
    return Icons.desktop_windows_outlined;
  }
  return device.current && defaultTargetPlatform == TargetPlatform.android
      ? Icons.smartphone_outlined
      : Icons.devices_other_outlined;
}

String _encryptionLabel(EncryptionSetupStatus status) => switch (status) {
  EncryptionSetupStatus.ready => 'Protected',
  EncryptionSetupStatus.loading => 'Checking…',
  EncryptionSetupStatus.needsRecovery => 'Recovery required',
  EncryptionSetupStatus.needsRepair => 'Needs repair',
  EncryptionSetupStatus.needsSetup => 'Not configured',
  EncryptionSetupStatus.unavailable => 'Unavailable',
  EncryptionSetupStatus.error => 'Error',
};

String _formatDeviceTime(DateTime value) {
  final local = value.toLocal();
  String two(int number) => number.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KiB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GiB';
}
