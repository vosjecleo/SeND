import 'package:deltiecord/app.dart';
import 'package:deltiecord/models/chat_models.dart';
import 'package:deltiecord/ui/audio_attachment_player.dart';
import 'package:deltiecord/ui/deltiecord_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/fake_backend.dart';

void main() {
  testWidgets('short file card hugs its contents in an ultrawide timeline', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(3440, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const room = RoomSummary(
      id: '!files:example.org',
      name: 'Files',
      lastMessage: '',
      unreadCount: 0,
      usesChannelIcon: false,
    );
    final backend = FakeBackend()
      ..currentStatus = SessionStatus.signedIn
      ..roomList = [room]
      ..currentRoom = room
      ..messageList = [
        ChatMessage(
          id: 'file',
          sender: 'Alice',
          body: '',
          timestamp: DateTime(2026, 12, 4),
          pending: false,
          attachment: const ChatAttachment(
            kind: AttachmentKind.file,
            name: 'note.txt',
            mimeType: 'text/plain',
            size: 1024,
            encrypted: false,
            spoiler: false,
          ),
        ),
      ];
    await tester.pumpWidget(
      DeltiecordApp(backend: backend, platformOverride: TargetPlatform.windows),
    );
    await tester.pumpAndSettle();
    final row = find
        .ancestor(
          of: find.byTooltip('Save attachment'),
          matching: find.byType(Row),
        )
        .first;
    final titleWidth = tester.getSize(find.text('note.txt')).width;
    final detailsWidth = tester.getSize(find.text('text/plain · 1 KB')).width;
    final openWidth = tester.getSize(find.byTooltip('Open attachment')).width;
    final saveWidth = tester.getSize(find.byTooltip('Save attachment')).width;
    final visibleContentWidth =
        (titleWidth > detailsWidth ? titleWidth : detailsWidth) +
        openWidth +
        saveWidth;
    // Allow room for the leading icon, gap and button touch targets, but
    // not the large empty strip a full-width card used to add.
    expect(tester.getSize(row).width - visibleContentWidth, lessThan(64));
    expect(find.byTooltip('Open attachment'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('audio shows filename, waveform, times and explicit download', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(3440, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var saves = 0;
    const attachment = ChatAttachment(
      kind: AttachmentKind.audio,
      name: 'music.ogg',
      mimeType: 'audio/ogg',
      size: 1024,
      encrypted: false,
      spoiler: false,
      durationMilliseconds: 83000,
      waveform: [0, 512, 1024],
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          extensions: [DeltiecordPalette.forMode(DeltiecordThemeMode.dark)],
        ),
        home: Scaffold(
          body: AudioAttachmentPlayer(
            backend: FakeBackend(),
            messageId: 'audio',
            attachment: attachment,
            onSave: () => saves++,
          ),
        ),
      ),
    );
    expect(find.text('music.ogg'), findsOneWidget);
    expect(find.text('00:00'), findsOneWidget);
    expect(find.text('01:23'), findsOneWidget);
    expect(find.byType(AudioProgress), findsOneWidget);
    final row = find
        .ancestor(
          of: find.byTooltip('Download audio'),
          matching: find.byType(Row),
        )
        .first;
    expect(tester.getSize(row).width, lessThan(350));
    await tester.tap(find.byTooltip('Download audio'));
    expect(saves, 1);
    tester.view.physicalSize = const Size(300, 650);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('voice messages hide filenames but retain timing and download', (
    tester,
  ) async {
    const attachment = ChatAttachment(
      kind: AttachmentKind.audio,
      name: 'voice.ogg',
      mimeType: 'audio/ogg',
      size: 100,
      encrypted: false,
      spoiler: false,
      voiceMessage: true,
      durationMilliseconds: 4000,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          extensions: [DeltiecordPalette.forMode(DeltiecordThemeMode.dark)],
        ),
        home: Scaffold(
          body: AudioAttachmentPlayer(
            backend: FakeBackend(),
            messageId: 'voice',
            attachment: attachment,
            onSave: () {},
          ),
        ),
      ),
    );
    expect(find.text('voice.ogg'), findsNothing);
    expect(find.text('00:04'), findsOneWidget);
    expect(find.byTooltip('Download audio'), findsOneWidget);
  });

  testWidgets('waveform seeks by position', (tester) async {
    Duration? seek;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          extensions: [DeltiecordPalette.forMode(DeltiecordThemeMode.dark)],
        ),
        home: Scaffold(
          body: SizedBox(
            width: 200,
            child: AudioProgress(
              position: const Duration(seconds: 10),
              duration: const Duration(seconds: 100),
              waveform: const [],
              onSeek: (value) => seek = value,
            ),
          ),
        ),
      ),
    );
    final bar = find.descendant(
      of: find.byType(AudioProgress),
      matching: find.byType(GestureDetector),
    );
    await tester.tapAt(tester.getTopLeft(bar) + const Offset(100, 20));
    expect(seek, const Duration(seconds: 50));
    expect(
      audioTime(const Duration(hours: 2, minutes: 3, seconds: 4)),
      '2:03:04',
    );
  });
}
