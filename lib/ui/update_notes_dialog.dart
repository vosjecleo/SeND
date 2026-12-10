import 'package:flutter/material.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:url_launcher/url_launcher.dart';

typedef BuildNotes = ({int build, String title, List<String> paragraphs});

/// Use the shipped changelog rather than maintaining a second release log.
List<BuildNotes> notesSinceBuild(
  String changelog, {
  required int? previousBuild,
  required int currentBuild,
}) {
  final releases = <BuildNotes>[];
  final header = RegExp(r'^SeND .+? build (\d+)\b');
  BuildNotes? release;
  for (final node in md.Document().parse(changelog)) {
    if (node is md.Element && node.tag == 'h2') {
      final build = int.tryParse(
        header.firstMatch(node.textContent)?.group(1) ?? '',
      );
      release =
          build == null ||
              build > currentBuild ||
              (previousBuild != null && build <= previousBuild)
          ? null
          : (build: build, title: node.textContent, paragraphs: []);
      if (release != null) releases.add(release);
      continue;
    }
    if (release == null) continue;
    if (node is md.Element && (node.tag == 'ul' || node.tag == 'ol')) {
      final items = node.children?.whereType<md.Element>() ?? const [];
      var index = 1;
      for (final item in items) {
        final marker = node.tag == 'ul' ? '•' : '${index++}.';
        release.paragraphs.add('$marker ${item.textContent}');
      }
    } else {
      final paragraph = node.textContent.trim().replaceFirst(
        RegExp(r'^Latest only[.;]\s+Stable (?:is|remains) unchanged[.;]\s*'),
        '',
      );
      if (paragraph.isNotEmpty) release.paragraphs.add(paragraph);
    }
  }
  releases.sort((a, b) => b.build.compareTo(a.build));
  // An older installation without a saved marker has no known starting build.
  return previousBuild == null ? releases.take(1).toList() : releases;
}

Future<void> showUpdateNotes(
  BuildContext context, {
  required int? previousBuild,
  required int currentBuild,
}) async {
  final log = await DefaultAssetBundle.of(context).loadString('CHANGELOG.md');
  if (!context.mounted) return;
  final notes = notesSinceBuild(
    log,
    previousBuild: previousBuild,
    currentBuild: currentBuild,
  );
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => AlertDialog(
      title: const Text('An Update?!? Whats changed...?'),
      scrollable: true,
      content: SizedBox(
        width: 460,
        child: notes.isEmpty
            ? const Text('See the full changelog for this update.')
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (index, note) in notes.indexed) ...[
                    if (index > 0) const Divider(height: 32),
                    Text(
                      note.title,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 12),
                    for (final paragraph in note.paragraphs)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(paragraph),
                      ),
                  ],
                ],
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => launchUrl(
            Uri.parse(
              'https://github.com/VosjeCleo/SeND/blob/main/CHANGELOG.md',
            ),
            mode: LaunchMode.externalApplication,
          ),
          child: const Text('Full log'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Okay!'),
        ),
      ],
    ),
  );
}
