import 'package:matrix/matrix.dart';

bool isMembershipNotificationEvent(Event event, String? ownUserId) {
  if (event.type != EventTypes.RoomMember ||
      event.redacted ||
      event.senderId == ownUserId ||
      event.stateKey != event.senderId) {
    return false;
  }
  // Where a previous event exists but its contents were withheld, a profile
  // update can look like a join. Avoid notifying for that ambiguous case.
  if (event.prevContent == null && event.unsigned?['replaces_state'] != null) {
    return false;
  }
  return switch (event.roomMemberChangeType) {
    RoomMemberChangeType.join ||
    RoomMemberChangeType.acceptInvite ||
    RoomMemberChangeType.leave => true,
    _ => false,
  };
}

String notificationEventBody(Event event) {
  if (event.type == EventTypes.Sticker) return 'Sticker';
  if (event.type != EventTypes.Message) return 'New room activity';
  return event.calcUnlocalizedBody(
    hideReply: true,
    hideEdit: true,
    plaintextBody: true,
  );
}
