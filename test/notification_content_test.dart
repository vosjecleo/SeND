import 'package:deltiecord/services/notification_content.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

class _Database extends Fake implements MatrixSdkDatabase {
  @override
  Future<void> close() async {}
}

void main() {
  test(
    'membership alerts distinguish joins and leaves from profile updates',
    () {
      final client = Client('member-alerts', database: _Database());
      addTearDown(client.dispose);
      final room = Room(id: '!test:test', client: client);
      Event event(
        String membership,
        String? old, {
        bool kick = false,
        bool hiddenPrevious = false,
      }) {
        return Event.fromJson({
          'type': EventTypes.RoomMember,
          'event_id': r'$event',
          'state_key': '@member:test',
          'sender': kick ? '@moderator:test' : '@member:test',
          'origin_server_ts': 1,
          'content': {'membership': membership, 'displayname': 'New name'},
          'unsigned': {
            if (old != null) 'prev_content': {'membership': old},
            if (hiddenPrevious) 'replaces_state': r'$old',
          },
        }, room);
      }

      expect(
        isMembershipNotificationEvent(event('join', null), '@me:test'),
        isTrue,
      );
      expect(
        isMembershipNotificationEvent(event('join', 'invite'), '@me:test'),
        isTrue,
      );
      expect(
        isMembershipNotificationEvent(event('leave', 'join'), '@me:test'),
        isTrue,
      );
      expect(
        isMembershipNotificationEvent(event('join', 'join'), '@me:test'),
        isFalse,
      );
      expect(
        isMembershipNotificationEvent(
          event('leave', 'join', kick: true),
          '@me:test',
        ),
        isFalse,
      );
      expect(
        isMembershipNotificationEvent(
          event('join', null, hiddenPrevious: true),
          '@me:test',
        ),
        isFalse,
      );
      expect(
        isMembershipNotificationEvent(event('join', 'leave'), '@member:test'),
        isFalse,
      );
    },
  );
  test(
    'sticker notifications have a useful label instead of generic activity',
    () {
      final client = Client('label-test', database: _Database());
      addTearDown(client.dispose);
      final room = Room(id: '!test:test', client: client);
      for (final record in [
        (
          'm.sticker',
          {'body': 'A custom sticker', 'url': 'mxc://test/sticker'},
          'Sticker',
        ),
        ('m.room.message', {'msgtype': 'm.text', 'body': 'Hello'}, 'Hello'),
        ('m.room.member', {'membership': 'join'}, 'New room activity'),
      ]) {
        final event = Event.fromJson({
          'type': record.$1,
          'content': record.$2,
          'event_id': r'$test',
          'sender': '@sender:test',
          'origin_server_ts': 1,
        }, room);
        expect(notificationEventBody(event), record.$3);
      }
    },
  );
}
