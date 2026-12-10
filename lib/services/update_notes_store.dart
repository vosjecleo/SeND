import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Installation-local, deliberately separate from remote update discovery.
class UpdateNotesStore {
  UpdateNotesStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();
  final FlutterSecureStorage _storage;
  static const _key = 'send.update_notes.build';

  Future<int?> lastAcknowledgedBuild() async =>
      int.tryParse(await _storage.read(key: _key) ?? '');

  Future<void> acknowledge(int build) async {
    final previous = await lastAcknowledgedBuild() ?? 0;
    if (build > previous) {
      await _storage.write(key: _key, value: '$build');
    }
  }
}
