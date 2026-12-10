import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deltiecord/services/update_notes_store.dart';
import 'package:deltiecord/ui/update_notes_dialog.dart';

class _ChangelogBundle extends CachingAssetBundle {
  _ChangelogBundle(this.log);
  final String log;

  @override
  Future<String> loadString(String key, {bool cache = true}) async =>
      key == 'CHANGELOG.md' ? log : rootBundle.loadString(key, cache: cache);

  @override
  Future<ByteData> load(String key) => rootBundle.load(key);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  test(
    'acknowledging a fresh install or upgrade never rewinds the build marker',
    () async {
      final store = UpdateNotesStore();
      expect(await store.lastAcknowledgedBuild(), isNull);
      await store.acknowledge(133);
      expect(await store.lastAcknowledgedBuild(), 133);
      await store.acknowledge(134);
      await store.acknowledge(133);
      expect(await store.lastAcknowledgedBuild(), 134);
    },
  );
  test(
    'the shipped changelog supplies every intervening build and no newer builds',
    () async {
      final log = await rootBundle.loadString('CHANGELOG.md');
      List<int> builds(int? previous, int current) => notesSinceBuild(
        log,
        previousBuild: previous,
        currentBuild: current,
      ).map((note) => note.build).toList();
      expect(builds(143, 146), [146, 145, 144]);
      expect(builds(null, 146), [146]);
      expect(builds(147, 146), isEmpty);
      final text = notesSinceBuild(
        log,
        previousBuild: 143,
        currentBuild: 147,
      ).expand((note) => note.paragraphs).join(' ');
      expect(text, isNot(contains('Latest only; Stable is unchanged.')));
      expect(text, contains('Legacy media deletion remains unresolved.'));
    },
  );
  testWidgets('notes are scrollable and Okay acknowledges the dialog', (
    tester,
  ) async {
    final log = (await tester.runAsync(
      () => rootBundle.loadString('CHANGELOG.md'),
    ))!;
    tester.view.physicalSize = const Size(450, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      DefaultAssetBundle(
        bundle: _ChangelogBundle(log),
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showUpdateNotes(
                  context,
                  previousBuild: 143,
                  currentBuild: 146,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('An Update?!? Whats changed...?'), findsOneWidget);
    expect(find.text('Full log'), findsOneWidget);
    expect(find.byType(SingleChildScrollView), findsOneWidget);
    expect(find.textContaining('SeND 0.9.44 build 146'), findsOneWidget);
    final oldBuild = find.textContaining('SeND 0.9.43 build 144');
    expect(oldBuild.hitTestable(), findsNothing);
    await tester.ensureVisible(oldBuild);
    await tester.pumpAndSettle();
    expect(oldBuild.hitTestable(), findsOneWidget);
    await tester.tap(find.text('Okay!'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });
}
