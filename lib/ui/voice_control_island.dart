import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;

import '../backend/chat_backend.dart';
import '../models/rtc_connectivity.dart';
import '../models/chat_models.dart';
import '../services/rtc_audio_controls.dart';
import 'deltiecord_theme.dart';

bool get supportsLinuxVoiceOverlay =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.linux;
bool linuxVoiceOverlayEnabled(ChatBackend backend) =>
    identical(_linuxVoiceOverlay.backend, backend);

Future<void> toggleLinuxVoiceOverlay(
  BuildContext context,
  ChatBackend backend,
) async {
  if (!supportsLinuxVoiceOverlay) return;
  final ok = await _linuxVoiceOverlay.toggle(backend);
  if (!ok && context.mounted) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(
        content: Text(
          'Voice overlay unavailable. On Wayland, a supported compositor and gtk-layer-shell are required.',
        ),
      ),
    );
  }
}

void hideLinuxVoiceOverlay(ChatBackend backend) {
  if (linuxVoiceOverlayEnabled(backend)) unawaited(_linuxVoiceOverlay.close());
}

final _linuxVoiceOverlay = _LinuxVoiceOverlay();

class _LinuxVoiceOverlay {
  static const _channel = MethodChannel('net.deltie.deltiecord/window');
  ChatBackend? backend;
  String? _last;

  Future<bool> toggle(ChatBackend value) async {
    if (identical(backend, value)) {
      await close();
      return true;
    }
    if (value.activeVoiceRoomId == null) return false;
    if (backend != null) await close();
    backend = value;
    value.addListener(_changed);
    final success = await _sync();
    if (!success && identical(backend, value)) await close();
    return success;
  }

  void _changed() => unawaited(_sync());

  Future<bool> _sync() async {
    final current = backend;
    if (current == null) return false;
    final roomId = current.activeVoiceRoomId;
    if (roomId == null) {
      await close();
      return true;
    }
    final room = current.selectedRoom?.id == roomId
        ? current.selectedRoom
        : current.rooms.where((r) => r.id == roomId).firstOrNull;
    final members = room?.voiceParticipants ?? const [];
    final rows = <Map<String, Object>>[
      for (final p in members.take(12))
        {
          'name': p.displayName.characters.take(80).toString(),
          'speaking': p.speaking,
          'muted': p.microphoneMuted,
        },
      if (members.isEmpty)
        {
          'name': 'In voice call',
          'speaking': false,
          'muted': current.voiceMuted,
        },
    ];
    final signature = jsonEncode(rows);
    if (_last == signature) return true;
    _last = signature;
    return _send(rows);
  }

  Future<bool> _send(List<Map<String, Object>> rows) async {
    try {
      return await _channel.invokeMethod<bool>('setVoiceOverlay', rows) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> close() async {
    backend?.removeListener(_changed);
    backend = null;
    _last = null;
    await _send(const []);
  }
}

Future<void> toggleVoiceScreenSharing(
  BuildContext context,
  ChatBackend backend,
) async {
  if (!backend.voiceScreenSharing &&
      backend.voiceConnectionStatus != VoiceConnectionStatus.connected) {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Connect to the call first'),
        content: const Text(
          'Wait for the call to connect, then share your screen.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('OK'),
          ),
        ],
      ),
    );
    return;
  }
  if (backend.voiceScreenSharing) {
    await backend.setVoiceScreenSharing(false);
    return;
  }
  await _showShareOptions(context, backend, live: false);
}

Future<void> showLiveScreenShareQuality(
  BuildContext context,
  ChatBackend backend,
) => _showShareOptions(context, backend, live: true);

Future<void> _showShareOptions(
  BuildContext context,
  ChatBackend backend, {
  required bool live,
}) async {
  final audioSupported = supportsScreenShareAudio(
    web: kIsWeb,
    platform: defaultTargetPlatform,
  );
  var audio = audioSupported && backend.preferences.shareDesktopAudio;
  var (height: height, fps: fps) = backend.screenShareQuality;
  final chosen = await showDialog<({bool audio, int height, int fps})>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text(live ? 'Stream quality' : 'Share your screen'),
        scrollable: true,
        content: SizedBox(
          width: 375,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<int>(
                initialValue: height,
                decoration: const InputDecoration(labelText: 'Resolution'),
                items: [
                  for (final value in ScreenShareQuality.heights)
                    DropdownMenuItem(value: value, child: Text('${value}p')),
                ],
                onChanged: (value) => setState(() => height = value ?? height),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                initialValue: fps,
                decoration: const InputDecoration(labelText: 'Frame rate'),
                items: [
                  for (final value in ScreenShareQuality.frameRates)
                    DropdownMenuItem(value: value, child: Text('$value fps')),
                ],
                onChanged: (value) => setState(() => fps = value ?? fps),
              ),
              if (!live && audioSupported) ...[
                const SizedBox(height: 12),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: const Icon(Icons.volume_up_outlined),
                  title: const Text('Include desktop audio'),
                  subtitle: Text(
                    kIsWeb
                        ? 'Select an audio-capable source and enable its audio in the browser picker.'
                        : defaultTargetPlatform == TargetPlatform.linux
                        ? 'Share audio from other apps. SeND’s own playback is excluded.'
                        : 'The selected window or screen determines the audio that can be shared.',
                  ),
                  value: audio,
                  onChanged: (value) => setState(() => audio = value),
                ),
              ],
              if (live) ...[
                const SizedBox(height: 12),
                const Text(
                  'To raise quality beyond the original capture, stop and start sharing again.',
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, (
              audio: audio,
              height: height,
              fps: fps,
            )),
            child: Text(live ? 'Apply' : 'Choose what to share'),
          ),
        ],
      ),
    ),
  );
  if (chosen != null && context.mounted) {
    if (live) {
      final applied = await backend.updateVoiceScreenShareQuality(
        chosen.height,
        chosen.fps,
      );
      if (!applied && context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(
            content: Text(
              'Could not apply stream quality. Stop and start sharing to change it.',
            ),
          ),
        );
      }
    } else {
      final sourceId =
          !kIsWeb && defaultTargetPlatform == TargetPlatform.windows
          ? await _chooseWindowsShareSource(context)
          : null;
      if (!context.mounted ||
          (!kIsWeb &&
              defaultTargetPlatform == TargetPlatform.windows &&
              sourceId == null)) {
        return;
      }
      await backend.startVoiceScreenSharing(
        withAudio: chosen.audio,
        height: chosen.height,
        fps: chosen.fps,
        sourceId: sourceId,
      );
    }
  }
}

Future<String?> _chooseWindowsShareSource(BuildContext context) => showDialog(
  context: context,
  builder: (_) => const _WindowsShareSourceDialog(),
);

class _WindowsShareSourceDialog extends StatefulWidget {
  const _WindowsShareSourceDialog();

  @override
  State<_WindowsShareSourceDialog> createState() =>
      _WindowsShareSourceDialogState();
}

class _WindowsShareSourceDialogState extends State<_WindowsShareSourceDialog> {
  late final _sources = rtc.desktopCapturer.getSources(
    types: [rtc.SourceType.Screen, rtc.SourceType.Window],
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Choose a screen or window'),
    content: SizedBox(
      width: 400,
      height: 300,
      child: FutureBuilder<List<rtc.DesktopCapturerSource>>(
        future: _sources,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final sources = snapshot.data;
          if (sources == null || sources.isEmpty) {
            return const Center(
              child: Text('No screens or windows found. Try sharing again.'),
            );
          }
          return ListView.builder(
            itemCount: sources.length,
            itemBuilder: (context, index) {
              final source = sources[index];
              return ListTile(
                leading: Icon(
                  source.type == rtc.SourceType.Screen
                      ? Icons.desktop_windows_outlined
                      : Icons.web_asset_outlined,
                ),
                title: Text(source.name, overflow: TextOverflow.ellipsis),
                onTap: () => Navigator.pop(context, source.id),
              );
            },
          );
        },
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
    ],
  );
}

class VoiceChannelRoster extends StatelessWidget {
  const VoiceChannelRoster({required this.participants, super.key});
  final List<VoiceParticipantSummary> participants;
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final participant in participants.take(12))
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            children: [
              CircleAvatar(
                radius: 9,
                backgroundImage: participant.avatarBytes == null
                    ? null
                    : MemoryImage(participant.avatarBytes!),
                child: participant.avatarBytes == null
                    ? Text(
                        participant.displayName.characters.firstOrNull ?? '?',
                        style: const TextStyle(fontSize: 10),
                      )
                    : null,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  participant.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (participant.microphoneMuted)
                const VoiceMicMutedIcon()
              else if (participant.speaking)
                const Icon(
                  Icons.graphic_eq,
                  size: 14,
                  color: Color(0xff76d49b),
                ),
            ],
          ),
        ),
      if (participants.length > 12)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Text('+${participants.length - 12} more'),
        ),
    ],
  );
}

class VoiceShareButton extends StatelessWidget {
  const VoiceShareButton({required this.backend, super.key});
  final ChatBackend backend;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: backend.voiceScreenSharing
        ? 'Stop sharing screen'
        : 'Share screen',
    onPressed: () => toggleVoiceScreenSharing(context, backend),
    icon: Icon(
      backend.voiceScreenSharing
          ? Icons.stop_screen_share
          : Icons.screen_share_outlined,
    ),
  );
}

class VoiceAudioProcessingControls extends StatefulWidget {
  const VoiceAudioProcessingControls({
    required this.backend,
    this.showDescriptions = false,
    this.contentPadding,
    super.key,
  });
  final ChatBackend backend;
  final bool showDescriptions;
  final EdgeInsetsGeometry? contentPadding;

  @override
  State<VoiceAudioProcessingControls> createState() =>
      _VoiceAudioProcessingControlsState();
}

class _VoiceAudioProcessingControlsState
    extends State<VoiceAudioProcessingControls> {
  String? _error;
  int _revision = 0;

  Future<void> _save(AppPreferences preferences) async {
    final revision = ++_revision;
    if (_error != null) setState(() => _error = null);
    try {
      await widget.backend.updatePreferences(preferences);
    } catch (error) {
      if (!mounted || revision != _revision) return;
      final message = switch (error) {
        StateError(
          message: 'Settings are still synchronizing. Please try again shortly.',
        ) =>
          'Settings are still loading. Try again shortly.',
        StateError(
          message: 'Device settings could not be read. Restart SeND before changing them.',
        ) =>
          'Device settings could not be read. Restart SeND and try again.',
        _ => 'Could not save your audio settings. Try again.',
      };
      setState(() => _error = message);
    }
  }

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: widget.backend, builder: _buildControls);

  Widget _buildControls(BuildContext context, Widget? child) {
    final backend = widget.backend;
    final prefs = backend.preferences;
    final threshold = prefs.microphoneGateThreshold;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          contentPadding: widget.contentPadding,
          title: const Text('Background noise suppression'),
          subtitle: widget.showDescriptions
              ? const Text('Filter steady room and equipment noise.')
              : null,
          value: prefs.noiseSuppression,
          onChanged: (value) =>
              _save(backend.preferences.copyWith(noiseSuppression: value)),
        ),
        SwitchListTile(
          contentPadding: widget.contentPadding,
          title: const Text('Echo cancellation'),
          subtitle: widget.showDescriptions
              ? const Text('Reduce feedback from speakers into your mic.')
              : null,
          value: prefs.echoCancellation,
          onChanged: (value) =>
              _save(backend.preferences.copyWith(echoCancellation: value)),
        ),
        SwitchListTile(
          contentPadding: widget.contentPadding,
          title: const Text('Automatic microphone gain'),
          value: prefs.autoGainControl,
          onChanged: (value) =>
              _save(backend.preferences.copyWith(autoGainControl: value)),
        ),
        Text(
          threshold == 0
              ? 'Microphone gate: Off'
              : 'Microphone gate: ${(threshold * 100).round()}%',
        ),
        const Text(
          'Reduce quiet mic input. This does not affect screen-share audio.',
        ),
        Slider(
          value: threshold.clamp(0, .2),
          max: .2,
          divisions: 20,
          label: threshold == 0 ? 'Off' : '${(threshold * 100).round()}%',
          onChanged: (value) => _save(
            backend.preferences.copyWith(microphoneGateThreshold: value),
          ),
        ),
        if (_error case final message?)
          Semantics(
            liveRegion: true,
            child: Text(
              message,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
      ],
    );
  }
}

BoxDecoration voiceTileOutline(BuildContext context, bool speaking) =>
    BoxDecoration(
      borderRadius: DeltiecordCorners.borderRadius,
      border: Border.all(
        color: speaking ? const Color(0xff76d49b) : context.deltiecord.divider,
        width: speaking ? 3 : 1,
      ),
    );

class VoiceMicMutedIcon extends StatelessWidget {
  const VoiceMicMutedIcon({super.key});

  @override
  Widget build(BuildContext context) => const Tooltip(
    message: 'Microphone muted',
    child: Icon(Icons.mic_off_outlined, color: Color(0xffffb4a9), size: 18),
  );
}

class VoiceParticipantMenuTarget extends StatelessWidget {
  const VoiceParticipantMenuTarget({
    required this.backend,
    required this.participant,
    required this.child,
    this.onPin,
    this.onFullscreen,
    this.pinned = false,
    super.key,
  });
  final ChatBackend backend;
  final VoiceParticipantSummary participant;
  final Widget child;
  final VoidCallback? onPin, onFullscreen;
  final bool pinned;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onSecondaryTapUp: (details) => _open(context, details.globalPosition),
    onLongPressStart: (details) => _open(context, details.globalPosition),
    child: child,
  );

  Future<void> _open(BuildContext context, Offset point) async {
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final position = RelativeRect.fromSize(
      overlay.globalToLocal(point) & Size.zero,
      overlay.size,
    );
    final id = participant.userId;
    final own = id == backend.userId;
    var voice = own
        ? backend.preferences.microphoneVolume
        : participant.localVolume;
    var stream = backend.participantStreamVolume(id);
    var muted = own ? backend.voiceMuted : participant.locallyMuted;
    await showMenu<bool>(
      context: context,
      position: position,
      constraints: const BoxConstraints(minWidth: 250, maxWidth: 290),
      items: [
        _VoiceMenuPanel(
          child: StatefulBuilder(
            builder: (context, setState) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
                  child: Text(
                    own ? 'Your audio' : participant.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                _VoiceVolumeSlider(
                  label: own ? 'Microphone volume' : 'Voice volume',
                  value: voice,
                  onChanged: (value) => setState(() => voice = value),
                  onChangeEnd: (value) {
                    if (own) {
                      backend.updatePreferences(
                        backend.preferences.copyWith(microphoneVolume: value),
                      );
                    } else {
                      backend.setParticipantVolume(id, value);
                    }
                  },
                ),
                _VoiceVolumeSlider(
                  label: 'Stream audio volume',
                  value: stream,
                  onChanged: (value) {
                    setState(() => stream = value);
                    backend.setParticipantStreamVolume(id, value);
                  },
                ),
                const Divider(height: 1),
                ListTile(
                  dense: true,
                  leading: Icon(
                    own
                        ? (muted ? Icons.mic : Icons.mic_off)
                        : (muted ? Icons.volume_up : Icons.volume_off),
                  ),
                  title: Text(
                    own
                        ? (muted ? 'Unmute microphone' : 'Mute microphone')
                        : (muted ? 'Unmute for me' : 'Mute for me'),
                  ),
                  onTap: () {
                    setState(() => muted = !muted);
                    if (own) {
                      backend.setVoiceMuted(muted);
                    } else {
                      backend.setParticipantLocallyMuted(id, muted);
                    }
                  },
                ),
                if (onPin != null)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.push_pin_outlined),
                    title: Text(pinned ? 'Unpin video' : 'Pin video'),
                    onTap: () {
                      Navigator.pop(context);
                      onPin!();
                    },
                  ),
                if (onFullscreen != null)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.fullscreen),
                    title: const Text('Open fullscreen'),
                    onTap: () {
                      Navigator.pop(context);
                      onFullscreen!();
                    },
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _VoiceVolumeSlider extends StatelessWidget {
  const _VoiceVolumeSlider({
    required this.label,
    required this.value,
    required this.onChanged,
    this.onChangeEnd,
  });
  final String label;
  final double value;
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onChangeEnd;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Text('$label · ${(value * 100).round()}%'),
      ),
      Slider(
        value: value.clamp(0, 1),
        onChanged: onChanged,
        onChangeEnd: onChangeEnd,
        semanticFormatterCallback: (v) => '$label ${(v * 100).round()}%',
      ),
    ],
  );
}

class _VoiceMenuPanel extends PopupMenuEntry<bool> {
  const _VoiceMenuPanel({required this.child});
  final Widget child;

  @override
  double get height => 232;
  @override
  bool represents(bool? value) => false;
  @override
  State<_VoiceMenuPanel> createState() => _VoiceMenuPanelState();
}

class _VoiceMenuPanelState extends State<_VoiceMenuPanel> {
  @override
  Widget build(BuildContext context) => widget.child;
}

class RtcConnectivityIcon extends StatelessWidget {
  const RtcConnectivityIcon({required this.backend, super.key});
  final ChatBackend backend;

  @override
  Widget build(BuildContext context) {
    if (backend.voiceConnectionStatus == VoiceConnectionStatus.disconnected) {
      return const SizedBox.shrink();
    }
    final status = backend.rtcConnectivity;
    final (icon, color) = switch (status.state) {
      RtcConnectivityState.unavailable => (Icons.error, Colors.redAccent),
      RtcConnectivityState.waiting => (Icons.help, Colors.orange),
      RtcConnectivityState.connected => (
        Icons.signal_cellular_alt,
        Colors.green,
      ),
    };
    return Tooltip(
      message: status.description,
      child: IconButton(
        tooltip: null,
        onPressed: () => showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Voice connection'),
            content: ListenableBuilder(
              listenable: backend,
              builder: (context, _) =>
                  Text(backend.rtcConnectivity.description),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Close'),
              ),
            ],
          ),
        ),
        icon: Icon(icon, color: color, semanticLabel: status.description),
      ),
    );
  }
}

class VoiceControlIsland extends StatelessWidget {
  const VoiceControlIsland({required this.backend, super.key});
  final ChatBackend backend;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: backend,
    builder: (context, _) => Material(
      elevation: 6,
      color: context.deltiecord.elevated,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            RtcConnectivityIcon(backend: backend),
            IconButton(
              tooltip: backend.voiceMuted ? 'Unmute' : 'Mute',
              onPressed: () => backend.setVoiceMuted(!backend.voiceMuted),
              icon: Icon(backend.voiceMuted ? Icons.mic_off : Icons.mic),
            ),
            IconButton(
              tooltip: backend.voiceDeafened ? 'Undeafen' : 'Deafen',
              onPressed: () => backend.setVoiceDeafened(!backend.voiceDeafened),
              icon: Icon(
                backend.voiceDeafened ? Icons.headset_off : Icons.headset,
              ),
            ),
            IconButton(
              tooltip: backend.voiceCameraEnabled ? 'Camera off' : 'Camera on',
              onPressed: () =>
                  backend.setVoiceCameraEnabled(!backend.voiceCameraEnabled),
              icon: Icon(
                backend.voiceCameraEnabled
                    ? Icons.videocam
                    : Icons.videocam_off,
              ),
            ),
            VoiceShareButton(backend: backend),
            IconButton(
              tooltip: 'Disconnect',
              onPressed: backend.leaveVoiceRoom,
              icon: Icon(
                Icons.call_end,
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// The same primary controls in a full voice room and an embedded DM call.
class VoiceCallControls extends StatelessWidget {
  const VoiceCallControls({
    required this.backend,
    this.options,
    this.showConnectivity = false,
    super.key,
  });
  final ChatBackend backend;
  final Widget? options;
  final bool showConnectivity;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final minimum =
          (5 + (showConnectivity ? 1 : 0) + (options == null ? 0 : 1)) * 48.0;
      return FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: bounds.hasBoundedWidth && bounds.maxWidth > minimum
              ? bounds.maxWidth
              : minimum,
          child: Row(
            key: const ValueKey('voice-call-controls'),
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              if (showConnectivity) RtcConnectivityIcon(backend: backend),
              IconButton(
                tooltip: backend.voiceMuted ? 'Unmute' : 'Mute',
                onPressed: () => backend.setVoiceMuted(!backend.voiceMuted),
                icon: Icon(backend.voiceMuted ? Icons.mic_off : Icons.mic),
              ),
              IconButton(
                tooltip: backend.voiceDeafened ? 'Undeafen' : 'Deafen',
                onPressed: () =>
                    backend.setVoiceDeafened(!backend.voiceDeafened),
                icon: Icon(
                  backend.voiceDeafened ? Icons.headset_off : Icons.headset,
                ),
              ),
              IconButton(
                tooltip: backend.voiceCameraEnabled
                    ? 'Camera off'
                    : 'Camera on',
                onPressed: () =>
                    backend.setVoiceCameraEnabled(!backend.voiceCameraEnabled),
                icon: Icon(
                  backend.voiceCameraEnabled
                      ? Icons.videocam
                      : Icons.videocam_off,
                ),
              ),
              VoiceShareButton(backend: backend),
              IconButton(
                tooltip: 'Disconnect',
                onPressed: backend.leaveVoiceRoom,
                icon: Icon(
                  Icons.call_end,
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
              ?options,
            ],
          ),
        ),
      );
    },
  );
}

/// Embedded calls fit the available stage instead of scrolling oversized tiles.
class CompactVoiceGrid extends StatelessWidget {
  const CompactVoiceGrid({
    required this.itemCount,
    required this.itemBuilder,
    super.key,
  });
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final columns = bounds.maxWidth >= 720 ? 3 : 2;
      final width = ((bounds.maxWidth - 16 - (columns - 1) * 8) / columns)
          .clamp(0.0, 360.0);
      return SingleChildScrollView(
        key: const ValueKey('compact-voice-grid'),
        padding: const EdgeInsets.all(8),
        child: Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            for (var index = 0; index < itemCount; index++)
              SizedBox(
                width: width,
                height: width * 9 / 16,
                child: itemBuilder(context, index),
              ),
          ],
        ),
      );
    },
  );
}
