import 'package:matrix/matrix.dart';

/// Matrix requires a body for files even without a caption. Reply/edit fallback
/// markup is transport metadata, not user-authored caption text.
({String name, String? caption}) attachmentText(Event event) {
  final raw = event.content['body'];
  final body = raw is String && raw.isNotEmpty
      ? event.calcUnlocalizedBody(hideReply: true, hideEdit: true).trim()
      : '';
  final filename = event.content['filename'];
  final name = filename is String && filename.trim().isNotEmpty
      ? filename
      : body;
  return (
    name: name,
    caption: body.isNotEmpty && body != name.trim() ? body : null,
  );
}

/// Matrix media edits replace full content, not just the caption fields.
Map<String, dynamic> attachmentCaptionReplacement(
  Event attachment,
  String caption, {
  String? formattedBody,
  Map<String, Object?> mentions = const {},
}) {
  final filename = attachmentText(attachment).name;
  final content = Map<String, dynamic>.from(attachment.content)
    ..remove('m.new_content')
    ..remove('m.relates_to')
    ..remove('m.mentions')
    ..remove('format')
    ..remove('formatted_body')
    ..['body'] = caption
    ..['filename'] = filename
    ..addAll(mentions);
  if (formattedBody?.isNotEmpty == true) {
    content['format'] = 'org.matrix.custom.html';
    content['formatted_body'] = formattedBody;
  }
  return content;
}
