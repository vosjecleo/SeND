# SeND hosted services: privacy notice

The SeND client does not include advertising trackers or product analytics. The hosting
service still processes the information it needs to run your account, deliver
messages and calls, store uploads, and keep the service secure. End-to-end
encryption protects content in encrypted rooms, not all information about how
you use Matrix.

## Who is responsible

The controller for the Deltie-operated SeND services is Stan Pieterse,
Violierstraat 16, 3245 CW Sommelsdijk, Netherlands. For privacy questions or
requests, email [vosjecleo@proton.me](mailto:vosjecleo@proton.me).
This notice covers the Deltie Matrix homeserver and
the SeND web client and supporting services operated by the same controller.
It does not cover unrelated services on deltie.net.

SeND is also an open-source client you can use with another homeserver. That
operator's privacy policy applies to its processing. If your client uses a
Deltie-operated service, such as a GIF proxy, this notice still applies to
what that service receives.

## What we process and why

The bases below are for processing by the hosted-service operator under the
[GDPR](https://eur-lex.europa.eu/eli/reg/2016/679/oj/eng).

| Information | Purpose and lawful basis |
| --- | --- |
| Matrix ID, registration and sign-in information, password verifier if used, session and device identifiers, and recovery or verification records as applicable. | Provide, secure, and recover the account. Performance of the hosting agreement for information necessary to provide the account; legitimate interests in preventing unauthorised access and abuse for related security processing. |
| Messages, attachments, room state, membership, invitations, event and room IDs, timestamps, delivery and read receipts, and typing and presence information. Encrypted rooms send ciphertext for protected content. | Deliver, synchronise, store, and federate Matrix conversations. Performance of the hosting agreement for requested features; legitimate interests in interoperable delivery and in operating and securing the service where we receive data about people without a hosted account. |
| Profile information you supply, such as display name, avatar, biography or status; optional activity records, media favourites, and synced preferences. | Provide the settings and sharing features you use. Performance of the hosting agreement where necessary to provide a feature you request. Where a feature separately asks for GDPR consent, the stated optional processing is based on that consent. |
| Media ownership, upload sizes, types or labels where available, and deletion selections. | Account for storage, apply the quota, and act on your deletion requests. Performance of the hosting agreement; legitimate interests in keeping shared storage available and preventing abuse. |
| Connection information such as IP addresses and timestamps, operational logs, abuse reports, and correspondence. | Diagnose problems, maintain availability, investigate abuse, and handle support or rights requests. Legitimate interests in security, reliability, and fair use; legal obligation where the law requires processing. If you send a report, include only what is needed to investigate it. |
| Notification subscriptions and routing identifiers; call signalling and connection information, and media traffic handled by call infrastructure. | Deliver enabled notifications and connect requested calls. Performance of the hosting agreement where necessary to deliver the feature, and legitimate interests in securing its delivery. Browser or OS permission to show notifications is separate from the legal basis. |

We receive information from you and your devices. We can also receive
information from room participants, federated homeservers, a sign-in provider
you use, or a person who reports a problem. This can include your Matrix ID,
public profile, events or attachments containing information about you,
invitations, room membership, and evidence included in a report. Publicly
discoverable profiles and rooms can also be a source of Matrix data. We use
this information for the corresponding purposes above.

Sign-in and routing data are necessary to operate a hosted account. Without
them we cannot provide that account or deliver the relevant service. You do not
have to upload media, enter optional profile details, enable activity sharing,
or enable optional integrations. A feature that depends on information you
choose not to provide will not work, but you can still use core messaging.

### Identity verification and password recovery

These features apply only when enabled for Deltie accounts. Existing accounts
can continue using the service without verifying. An invitation can authorise
registration but does not prove age or civil identity.

If you verify with Yivi, the service temporarily processes your verified legal
names, full date of birth, and verified email address. It may also process
your birth city and whether you have Dutch nationality if shared from the Dutch
personal-data card. For a passport or ID card, it checks that Yivi authenticated
the chip. The service uses this information
to check eligibility, prevent duplicate registrations, and configure password
recovery. SeND does not request a citizen service number (BSN), home address,
or document number. The wallet sends the proof to the verifier, not to the
SeND app or other Matrix users. Yivi and the issuer handle obtaining the
credential under their own privacy notices.

We do not retain the raw disclosure or plaintext civil attributes. We retain
a keyed, pseudonymous match derived from your names and date of birth, plus
verification and age-eligibility status, the verification date, and an
encrypted recovery email. If available, birth city and Dutch nationality are
each kept only as separate keyed values. These records are not public profile data.
They remain while needed to verify the account and provide recovery.
An account erasure request removes these records from the active service;
copies may remain in backups as described below.

The operator's legitimate interests are reducing duplicate-account abuse and
enforcing hosted signup eligibility. We use the verified mailbox to provide
account recovery when you request it. Delivery of a reset email shares the
recipient address and reset message with the mail services that carry it.
Reset links expire after 15 minutes. A password reset does not restore your
end-to-end encryption keys.

Verification sessions expire after five minutes. If an automated check cannot
approve signup, you can contact support for human review, including when a
valid identity happens to share the same names and date of birth
with someone else.
Manual review records use a case reference and status, not the original
disclosure, and expire after 90 days. Retry records for registration and
password reset are kept for up to 24 hours.

## Who receives information

Matrix shares information with participants and with homeservers that need it
to deliver federated conversations. Room members or the public can see
information you make available to those audiences. Service operators and
infrastructure providers may process information for hosting, storage,
backups, network delivery, calls, notifications, or support. We may disclose
information when legally required or where necessary and lawful to address
abuse or establish or defend legal claims.

External integrations may receive information independently of Matrix:

- GIF searches go through the KLIPY proxy. The search provider receives the
  query needed to return results; fetching GIFs can also contact media hosts.
  Opening older GIFs or favourites can still contact GIPHY.
- Link previews can send the URL to the homeserver, the configured preview
  bridge, and the linked service. Direct previews, where enabled, and opening
  links can contact external sites directly and expose your IP address to them.
- Last.fm or Libre.fm can receive account or lookup information when you use
  those integrations. Sharing listening or game activity can make that
  information visible to others. Local process detection does not require
  publishing your full running-process list.
- Notifications can use a push gateway, a UnifiedPush distributor or a browser
  push service. These services receive the information needed to route the
  notification. Deltie's push gateways do not receive decrypted message
  bodies or Matrix encryption keys. A notification shown on a lock screen
  is visible to anyone who can see that screen.
- Joining a call can connect you to the relay and connection services
  advertised by participating homeservers. Those services can see connection
  addresses and routing information. Call media encryption is separate from
  that routing information.

### International transfers

Federated rooms can involve independent homeservers such as matrix.org. Which
servers receive information depends on the participants and the room. They can
receive your Matrix ID, profile information available to them, and the events
and attachment references needed to deliver the conversation. Federation and
integrations can involve recipients outside the European Economic Area.
Contact us for information about the destinations and applicable safeguards
for transfers we make, or to request a copy of the relevant safeguards.

## Retention and deletion

We keep account and configuration data while needed to provide your account.
Messages, room state and original uploads can remain available as part of
conversation history; signing out does not delete them. The Deltie Matrix
server keeps diagnostic logs, which rotate when they reach 1 GiB. Rotation is
based on size, not a fixed number of days. Support and abuse records are kept
according to the purpose they serve, such as resolving a request,
investigating abuse, or handling a dispute. Legal obligations can require us
to keep some records longer. Local app data can remain until you clear it or
uninstall the app, depending on your platform.

### Backups

We keep backups to recover the service after failures or data loss. Different
copies have different retention schedules:

- The standalone Matrix database backup keeps one latest copy, replaced
  about every 24 hours. A separate daily backup job creates a fresh database
  export in a new generation. That export job does not automatically prune
  older generations.
- Local recovery snapshots retain up to **7 daily, 4 weekly, and 3 monthly**
  copies. They include the Matrix database export, server configuration,
  homeserver signing key, and stored media. The snapshot rotation does not
  remove separate database export generations.
- Offsite backups are updated manually, roughly monthly. Replaced files are
  kept in dated history with no automatic expiry.

Data already in a backup can remain there after it is deleted from the live
service, until that backup is replaced or removed.

### Deleting an account

**Delete account** in SeND asks your homeserver to deactivate the account
and erase its data. On Deltie, successful deactivation signs out your devices,
revokes access tokens, removes notification registrations on the homeserver,
and removes the current profile. It does not individually redact every
message or delete every upload. Historical profile information can remain in
room history. Contact us if you cannot use the button or want us to address
specific data that remains.

Other homeservers can retain copies of federated events under their own
policies. An event can carry an attachment reference rather than the file
itself, but another homeserver can cache media it fetches. Other devices can
also retain downloads. Deleting your account does not necessarily erase
those copies.
Redacting a Matrix message does not guarantee permanent deletion from every
device or server. Recipients can independently retain, export, photograph, or
otherwise capture messages. Removing a local upload can break access to the
attachment without removing its message or copies already downloaded.

## Encryption and data minimisation

End-to-end encryption in an encrypted room protects message content from
homeservers that do not have the keys. It does not necessarily hide metadata
such as membership, event timing, or traffic volume. Unencrypted rooms do not
have that content protection. Your devices and recipients' devices decrypt
content they can read. Keep your recovery information safe.

SeND does not use a server-side search index of decrypted private messages.
Optional local search indexing runs on the device. Where a capability or token
is hashed for lookup, that limits exposure of the original value; it does not
make the associated account data anonymous. Storage quotas and rate limits can
automatically reject individual requests. You can contact us if you think
an automatic restriction was applied in error.

## Your choices and rights

Depending on the circumstances, you can ask for access, correction, erasure,
restriction, or portability of your personal data, and object to processing
based on legitimate interests. Contact the controller using the details above.
We may need proportionate information to verify your identity. We can act on
data we control; independent homeservers and recipients may need to be
contacted separately. This does not limit our own legal obligations.

If processing relies on consent, you can withdraw it at any time using the
relevant setting or by contacting us. Withdrawal does not affect the
lawfulness of processing before withdrawal. Acknowledging this notice is not
consent. You can also disable notifications and optional sharing or integrations
without closing your account, subject to the feature no longer working.

You can complain to your local data protection authority. In the Netherlands,
you can [submit a complaint to the Autoriteit Persoonsgegevens](https://autoriteitpersoonsgegevens.nl/en/submitting-a-tip-off-or-a-complaint-to-the-ap).

## Changes to this notice

We will date and version this notice when it takes effect. We will explain
material changes before they apply, where required. If a change requires
consent, we will ask for it separately.
