import 'package:deltiecord/ui/plain_message_editor.dart';

import 'package:deltiecord/app.dart';
import 'package:deltiecord/models/chat_models.dart';
import 'package:deltiecord/ui/deltiecord_theme.dart';
import 'package:deltiecord/ui/voice_control_island.dart';
import 'package:deltiecord/ui/voice_room_view.dart';
import 'package:deltiecord/ui/mobile/mobile_voice_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_backend.dart';
import 'support/widget_helpers.dart';

void main() {
  for (final mobile in [false, true]) {
    testWidgets(
      'call audio controls update in the open panel, mobile=$mobile',
      (tester) async {
        final backend = _AudioSettingsBackend();
        const room = RoomSummary(
          id: '!voice:example.org',
          name: 'Lounge',
          lastMessage: '',
          unreadCount: 0,
          usesChannelIcon: true,
          presentation: RoomPresentation.voice,
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(
              extensions: [
                DeltiecordPalette.forMode(DeltiecordThemeMode.regular),
              ],
            ),
            home: mobile
                ? MobileVoiceView(
                    backend: backend,
                    room: room,
                    onOpenNavigation: () {},
                    onOpenDetails: () {},
                  )
                : Scaffold(
                    body: VoiceRoomView(backend: backend, room: room),
                  ),
          ),
        );
        await tester.tap(
          mobile
              ? find.byIcon(Icons.more_horiz).first
              : find.byTooltip('Voice options'),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.text(
            mobile ? 'Audio and camera devices' : 'Audio & video settings',
          ),
        );
        await tester.pumpAndSettle();

        final setting = find.text('Background noise suppression');
        await tester.ensureVisible(setting);
        bool enabled() => tester
            .widget<SwitchListTile>(
              find.ancestor(of: setting, matching: find.byType(SwitchListTile)),
            )
            .value;
        final initial = enabled();
        backend.rejectChanges = true;
        await tester.tap(setting);
        await tester.pumpAndSettle();
        expect(enabled(), initial);
        expect(
          find.text('Could not save your audio settings. Try again.'),
          findsOneWidget,
        );

        backend.rejectChanges = false;
        await tester.tap(setting);
        await tester.pumpAndSettle();
        expect(backend.preferences.noiseSuppression, !initial);
        expect(enabled(), !initial);
      },
    );
  }

  testWidgets('Windows sharing enumerates and uses the selected source', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    const channel = MethodChannel('FlutterWebRTC.Method');
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'getDesktopSources') return null;
      expect(call.arguments['types'], ['screen', 'window']);
      return {
        'sources': [
          {
            'id': '997',
            'name': 'Second monitor',
            'type': 'screen',
            'thumbnailSize': {'width': 0, 'height': 0},
          },
        ],
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final backend = _ScreenShareBackend()
      ..currentVoiceStatus = VoiceConnectionStatus.connected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: VoiceShareButton(backend: backend)),
      ),
    );
    await tester.tap(find.byTooltip('Share screen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose what to share'));
    await tester.pumpAndSettle();
    expect(backend.started, 0);
    await tester.tap(find.text('Second monitor'));
    await tester.pumpAndSettle();
    expect(backend.started, 1);
    expect(backend.sourceId, '997');
  }, variant: const TargetPlatformVariant({TargetPlatform.windows}));

  testWidgets(
    'mobile voice join failures remain visible after the call clears',
    (tester) async {
      final backend = _FailedJoinBackend();
      await tester.pumpWidget(
        MaterialApp(
          home: MobileVoiceView(
            backend: backend,
            room: const RoomSummary(
              id: '!voice:example.org',
              name: 'Lounge',
              lastMessage: '',
              unreadCount: 0,
              usesChannelIcon: true,
              presentation: RoomPresentation.voice,
            ),
            onOpenNavigation: () {},
            onOpenDetails: () {},
          ),
        ),
      );
      expect(find.text('Could not secure call diagnostics.'), findsNothing);
      await tester.tap(find.text('Join voice'));
      await tester.pumpAndSettle();
      expect(backend.activeVoiceRoomId, isNull);
      expect(find.text('Could not secure call diagnostics.'), findsOneWidget);
      expect(find.text('Join voice'), findsOneWidget);
    },
  );

  testWidgets('mobile voice shows progress while connecting', (tester) async {
    final backend = FakeBackend()
      ..currentVoiceStatus = VoiceConnectionStatus.connecting;
    await tester.pumpWidget(
      MaterialApp(
        home: MobileVoiceView(
          backend: backend,
          room: const RoomSummary(
            id: '!voice:example.org',
            name: 'Lounge',
            lastMessage: '',
            unreadCount: 0,
            usesChannelIcon: true,
            presentation: RoomPresentation.voice,
          ),
          onOpenNavigation: () {},
          onOpenDetails: () {},
        ),
      ),
    );
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('connected SFU screen sharing does not require another peer', (
    tester,
  ) async {
    final backend = _ScreenShareBackend()
      ..currentVoiceStatus = VoiceConnectionStatus.connected;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => toggleVoiceScreenSharing(context, backend),
            child: const Text('Share'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();
    expect(backend.started, 0);
    await tester.tap(find.text('1080p'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('720p').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('30 fps'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('60 fps').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Include desktop audio'));
    await tester.tap(find.text('Choose what to share'));
    await tester.pumpAndSettle();
    expect(backend.started, 1);
    expect(backend.withAudio, isTrue);
    expect(backend.quality, (720, 60));
    expect(find.byType(AlertDialog), findsNothing);
  }, variant: const TargetPlatformVariant({TargetPlatform.linux}));
  testWidgets('screen sharing waits for the call server connection', (
    tester,
  ) async {
    final backend = FakeBackend();
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => toggleVoiceScreenSharing(context, backend),
            child: const Text('Share'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();
    expect(find.text('Connect to the call first'), findsOneWidget);
  });

  testWidgets(
    'right click on your tile opens separate mic and stream sliders',
    (tester) async {
      final backend = FakeBackend();
      addTearDown(backend.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: VoiceParticipantMenuTarget(
                backend: backend,
                participant: VoiceParticipantSummary(
                  userId: backend.userId!,
                  displayName: 'You',
                ),
                child: const SizedBox(
                  width: 120,
                  height: 75,
                  child: Text('My tile'),
                ),
              ),
            ),
          ),
        ),
      );
      final pointer = await tester.startGesture(
        tester.getCenter(find.text('My tile')),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await pointer.up();
      await tester.pumpAndSettle();
      expect(find.text('Your audio'), findsOneWidget);
      expect(find.textContaining('Microphone volume'), findsOneWidget);
      expect(find.textContaining('Stream audio volume'), findsOneWidget);
      expect(find.byType(Slider), findsNWidgets(2));
    },
  );

  testWidgets('opens voice rooms without exposing a message composer', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final backend = FakeBackend()
      ..currentStatus = SessionStatus.signedIn
      ..currentSpaceId = '!space:example.org'
      ..spaceList = const [
        SpaceSummary(id: '!space:example.org', name: 'Deltie'),
      ]
      ..roomList = const [
        RoomSummary(
          id: '!voice:example.org',
          name: 'Lounge',
          lastMessage: '',
          unreadCount: 0,
          usesChannelIcon: true,
          presentation: RoomPresentation.voice,
        ),
      ];
    await tester.pumpWidget(DeltiecordApp(backend: backend));
    await tester.tap(find.text('Lounge'));
    await tester.pump();

    expect(find.text('VOICE ROOMS'), findsOneWidget);
    expect(find.text('Nobody is connected'), findsOneWidget);
    expect(find.byType(PlainMessageEditor), findsNothing);
    expect(backend.conversationVisibilityStates.last, isFalse);
    await tester.tap(find.byTooltip('Open chat'));
    await tester.pumpAndSettle();
    expect(backend.conversationVisibilityStates.last, isTrue);
    expect(find.byKey(const ValueKey('mobile-composer-field')), findsOneWidget);
  });

  testWidgets('exposes connected MatrixRTC media controls', (tester) async {
    final backend = FakeBackend()
      ..currentStatus = SessionStatus.signedIn
      ..currentSpaceId = '!space:example.org'
      ..currentVoiceStatus = VoiceConnectionStatus.connected
      ..currentActiveVoiceId = '!voice:example.org'
      ..roomList = const [
        RoomSummary(
          id: '!voice:example.org',
          name: 'Lounge',
          lastMessage: '',
          unreadCount: 0,
          usesChannelIcon: true,
          presentation: RoomPresentation.voice,
        ),
      ];
    await tester.pumpWidget(DeltiecordApp(backend: backend));
    await tester.tap(find.text('Lounge'));
    await tester.pump();

    expect(find.text('Mute'), findsNothing);
    expect(find.byTooltip('Disconnect'), findsOneWidget);
    expect(find.byTooltip('Share screen'), findsOneWidget);
    expect(find.byTooltip('Voice options'), findsOneWidget);
    await tester.tap(find.byTooltip('Voice options'));
    await tester.pumpAndSettle();
    expect(find.text('Mute'), findsOneWidget);
    expect(find.text('Deafen'), findsOneWidget);
    expect(find.text('Camera on'), findsOneWidget);
    expect(find.text('Share screen'), findsOneWidget);
    expect(find.text('Share desktop audio'), findsNothing);
    await tester.tap(find.text('Deafen'));
    await tester.pump();
    expect(backend.deafened, isTrue);
  });

  testWidgets('shows RTC reconnect and a camera-off participant fallback', (
    tester,
  ) async {
    final backend = FakeBackend()
      ..currentStatus = SessionStatus.signedIn
      ..currentSpaceId = '!space:example.org'
      ..currentVoiceStatus = VoiceConnectionStatus.reconnecting
      ..currentActiveVoiceId = '!voice:example.org'
      ..cameraEnabled = true
      ..roomList = const [
        RoomSummary(
          id: '!voice:example.org',
          name: 'Lounge',
          lastMessage: '',
          unreadCount: 0,
          usesChannelIcon: true,
          presentation: RoomPresentation.voice,
          voiceParticipants: [
            VoiceParticipantSummary(
              userId: '@alice:example.org',
              displayName: 'Alice',
            ),
          ],
        ),
      ];
    await tester.pumpWidget(DeltiecordApp(backend: backend));
    await tester.tap(find.text('Lounge'));
    await tester.pump();

    expect(find.text('Reconnecting…'), findsOneWidget);
    expect(find.text('Alice · camera off'), findsOneWidget);
  });

  testWidgets('Android keeps an RTC island while browsing another room', (
    tester,
  ) async {
    final backend = FakeBackend()
      ..currentStatus = SessionStatus.signedIn
      ..currentActiveVoiceId = '!voice:test'
      ..currentVoiceStatus = VoiceConnectionStatus.connected
      ..roomList = const [
        RoomSummary(
          id: '!dm:test',
          name: 'Alice',
          lastMessage: '',
          unreadCount: 0,
          usesChannelIcon: false,
        ),
        RoomSummary(
          id: '!voice:test',
          name: 'Voice',
          lastMessage: '',
          unreadCount: 0,
          usesChannelIcon: true,
          presentation: RoomPresentation.voice,
        ),
      ];
    await pumpMobile(tester, backend);
    await tester.tap(find.text('Alice'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('mobile-call-island')), findsOneWidget);
  });
}

class _AudioSettingsBackend extends FakeBackend {
  bool rejectChanges = false;

  @override
  Future<void> updatePreferences(AppPreferences preferences) async {
    if (rejectChanges) throw Exception('Synthetic write failure');
    await super.updatePreferences(preferences);
  }
}

class _FailedJoinBackend extends FakeBackend {
  @override
  String? get voiceError => currentVoiceStatus == VoiceConnectionStatus.error
      ? 'Could not secure call diagnostics.'
      : null;
  @override
  Future<void> joinVoiceRoom(String roomId) async {
    currentVoiceStatus = VoiceConnectionStatus.error;
    notifyListeners();
  }
}

class _ScreenShareBackend extends FakeBackend {
  int started = 0;
  bool? withAudio;
  String? sourceId;
  (int, int)? quality;
  @override
  Future<void> startVoiceScreenSharing({
    required bool withAudio,
    int height = 1080,
    int fps = 30,
    String? sourceId,
  }) async {
    this.withAudio = withAudio;
    this.sourceId = sourceId;
    quality = (height, fps);
    started++;
  }

  @override
  Future<void> setVoiceScreenSharing(bool enabled) async {
    if (enabled) started++;
  }
}
