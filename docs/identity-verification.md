# SeND-hosted identity verification

The server-side identity primitives are in [send_identity.py](../server/send_identity.py)
and [identity_schema.sql](../server/identity_schema.sql). The in-memory flow
broker is in [identity_flows.py](../server/identity_flows.py). The
[Identity API v1 contract](identity-api-v1.md) defines the HTTP interface.
The [Synapse adapter](../server/synapse_send_identity.py) exposes the routes
when configured. The Flutter sign-in screen and Security settings use the
hosted API; there is no fallback to dummy Matrix registration. Installing the
tables alone does not enable verification or restrict registration. Do not
change production registration until the complete replacement flow has
passed the checks below.

## Existing authentication and the rollout boundary

SeND continues to use ordinary Matrix password and browser/SSO login. Before
this implementation, the hosted signup form called the Matrix registration
endpoint and could complete the dummy UI-authentication stage. At inspection
time Deltie permitted public registration without a token. Verified-email
password reset is separate from the existing encryption and recovery-key
settings.

The hosted registration gate must operate on Synapse, not in the Flutter
form. The preferred cutover is to disable ordinary public registration on
the operated homeserver and provision accounts through one restricted server
operation that requires an identity or invitation reservation in the
provisioning transaction.
Check every provisioning route, including guest registration, alternate
registration endpoints, SSO auto-provisioning, application services and any
shared-secret/admin registration path. Intended operator provisioning must
remain private and auditable. This does not change standard Matrix sign-in for
accounts already provisioned, and does not change registration policies on
other operators' homeservers.

## Production Yivi attributes

Use the authenticated, production-mode [IRMA requestor API](https://docs.yivi.app/api-irma-server/).
Do not expose its session creation or result endpoints through the public
wallet reverse proxy. Use separate listener/routing boundaries for the
requestor API and the public wallet session endpoint, and the production
`pbdf` scheme. The server verifies attribute proofs; the application does
not accept a proof-status flag posted by the browser or wallet.

| Purpose | Allowlisted production credential |
| --- | --- |
| Dutch personal data (DigiD) | `pbdf.gemeente.personalData`: `firstnames`, `prefix`, `familyname`, `dateofbirth`, plus `cityofbirth` when available from that same card |
| Passport or national ID card | `pbdf.pbdf.passport` or `pbdf.pbdf.idcard`: `firstName`, `lastName`, `dateOfBirth`, and `activeAuthentication=yes` from the same card |
| Verified recovery email | `pbdf.sidn-pbdf.email.email` in the same disclosure session |
| Optional discriminator | `pbdf.gemeente.personalData.nationality`, only if enabled; this is a yes/no claim for **Dutch** nationality, not a country code or list of nationalities |

The [BRP definition](https://github.com/privacybydesign/pbdf-schememanager/blob/master/gemeente/Issues/personalData/description.xml)
distinguishes the birth family name from a partner-derived surname. Do not silently
drop the surname prefix or replace given names with initials. The
[SIDN credential definition](https://github.com/privacybydesign/pbdf-schememanager/blob/master/sidn-pbdf/Issues/email/description.xml)
describes the verified mailbox and how to obtain it. The Yivi app can guide
holders to obtain missing credentials, including the BRP credential through
[Nijmegen's issuer](https://www.nijmegen.nl/privacy/yivi/) and verified email
through [Yivi's email issuer](https://email-issuer.yivi.app/en/). If the
supported production credentials are not available to someone, offer the
administrator-issued invitation route instead of accepting unverified values.
Do not request BSN, address, gender, DigiD assurance level or document numbers.

This design targets IRMA Idemix only. Do not treat demo, deprecated, or staging
credentials as trusted production equivalents. Before enabling verification,
confirm current relying-party conditions and access with Yivi and the
credential issuers, then test an actual production wallet session including
the issuer's date encoding, verified birth city, an empty surname prefix, and
omitted nationality.
Yivi's separate [OpenID4VP integration](https://docs.yivi.app/openid4vp-verifier-integration/)
has its own trust and certificate requirements.

## API boundary

These routes are implemented in source, not enabled on Deltie by these files.
Restrict discovery to configured SeND-operated origins. Give public responses
explicit schemas and use `Cache-Control: no-store`. Use generic error text
for identity and email conflicts, with an opaque case reference and configured
Matrix, email or SMS support. Never route civil attributes through Matrix
account data, federation, or public support references.

| Operation | Inputs and public result |
| --- | --- |
| Discover policy | Return feature state, minimum age and configured support links only. |
| Start registration or existing-account verification | Return an opaque short-lived case capability and the wallet session pointer. Bind the case to its purpose and, for an existing account, to the authenticated user and fresh reauthentication. Keep the IRMA requestor token server-side. |
| Check a case | Poll status for that case only. Return a redacted state such as pending, ready, ineligible or contact support. Scan the session pointer as a QR code or hand it to the official Yivi resolver for mobile redirect. |
| Create a hosted account | Authenticate the grant and flow or the invitation, and require an idempotency key. Reserve the username and identity or invitation, provision the Synapse account and record the receipt in one PostgreSQL transaction. |
| Read verification status | Authenticated local account only. Display verified, invitation registration, or unverified. Absence of a record is existing/unverified, not an access restriction. |
| Replace recovery email | Require an authenticated account, fresh reauthentication and successful disclosure of the new verified email with the same identity. Revoke earlier reset links; route conflicts and inability to reauthenticate to manual review. |
| Request a reset | Always give the same response regardless of mailbox, account, verification and throttling state. Queue delivery privately. Bound requests by source and by keyed mailbox identifier, with global limits and comparable response timing. |
| Redeem a reset | Accept the token and new password in a protected POST. Consume the token once, use Synapse's password change and session invalidation, and do not claim to restore E2EE keys. Never allow a civil identity match to replace possession of the existing recovery mailbox. |

Invitation issuance is an administrative operation. The storage layer returns
the cryptographically random code only on issue and stores the keyed digest.
Revocation and expiry apply before reservation. The transaction that reserves
an MXID also reserves the invitation or claims the unique person and email
identifiers. The enabled adapter calls the pinned Synapse account-insert
routine in the same transaction. The new account, receipt and invitation
redemption commit together, so a failed insert rolls them all back; a lost
reply is reconciled from the committed receipt, not account existence. An
invitation is not a verified identity or proof of age, including invitations
granted after a collision. The backend has issuance, revocation and decision
operations for the separate private management portal. They are not public
HTTP endpoints.

## Configuration and retention

See [the disabled Synapse configuration example](../server/identity-synapse.example.yaml).
Install the module and its sibling Python files together on Synapse's module
path. It targets the monolithic PostgreSQL-backed Synapse 1.159.0 deployment.
The configuration values are:

- `requestor_url`, `wallet_origin`, `wallet_path` and
  `requestor_token_file`: private authenticated requestor endpoint,
  HTTPS wallet endpoint, and a private requestor credential. No redirects for
  requestor traffic. The pointer must match both the configured HTTPS origin
  and the exact wallet path prefix, which defaults to
  `/send-yivi/irma/session/` on Deltie.
- `minimum_age`: current default 18, selectable server-side.
  Evaluate against the Europe/Amsterdam civil date. A February 29 birth
  reaches the threshold on March 1 in years without February 29.
- `dutch_nationality`: optional disclosure, off by default.
  Collect only once the operator has documented why it is necessary.
- `hmac_key_file` and `email_key_file`: separate
  private files with independent 32-byte keys. Back them up separately from
  the database. Rotation of the lookup key requires an explicit migration;
  replacing it would otherwise bypass duplicate detection. Rotate email
  encryption by rewrapping stored addresses rather than changing identity IDs.
- `support`, `mail`, `web_origins` and feature flags: operator-provided
  Matrix, email and SMS support links, an approved TLS mail relay, explicitly
  allowed additional web origins, and a fixed HTTPS reset page. No recovery token or sensitive
  value in a query log or referrer. Review logging across TLS termination,
  rate-limit and email infrastructure before activation.

The same person HMAC covers normalised given names, prefixed family name,
and canonical date of birth for all sources. Birth city is optional. When
verified through BRP, it is retained only as a separate keyed value. Its
absence or a difference does not override a match. Nationality and an email
change also cannot bypass a match. The input tuple is not globally unique.
Name changes, transliteration, or truncation can prevent a match, so do not
treat a non-match as proof that the applicant is a different person.
Separate keyed indexes
allow lookup without plaintext recovery addresses. AES-GCM encrypts the
verified mailbox and binds it to the person and email lookup. These are
pseudonyms, not anonymous data.

Keep IRMA sessions and results in memory only, with bounded expiry and no
body logging, persistence layer, error reporting uploads, or diagnostic dumps.
The persistence schema holds registration method, timestamps, pseudonymous
indexes and encrypted mailboxes. Reset digests expire after 15 minutes.
The recovery queue is bounded and stays in memory. PostgreSQL expires retry
receipts after 24 hours, and review cases after 90 days. The deactivation
hook and cleanup task erase identity records for accounts marked erased in
Synapse; this does not remove Matrix history, independent copies, or backups.
The [Privacy Notice](../PRIVACY.md) describes the optional feature.

The flow broker stores only capability digests, the private IRMA requestor
token while pending, and a reduced pseudonymous decision while ready. A
short-lived fresh-auth ticket is bound to the purpose, local account and
Matrix token session. The adapter calls native Synapse UIA with the password
stage and disallows skipping it. Accounts without a supported password stage
use manual support. Confirmation rechecks the case binding, applies the
decision only to that account, and returns a redacted status. An accepted
confirmation can be retried without applying it again. Run the server-side
verifier refresh worker independently
of client polling so a backgrounded client does not miss the verifier's
short result window. Keep pending material in memory and cap worker and
request rates. Public routes use the no-store and origin rules in the API
contract. The [nginx example](../server/identity-nginx.example.conf) maps
the public prefix and the static [recovery page](../server/identity-recovery/)
without placing capabilities in query strings.

For mobile handoff, the native Android app sends the pointer to the Yivi
package explicitly; the Android web app uses a package-bound intent. iOS
uses [Yivi's universal link](https://docs.yivi.app/blog/2025-juni-post-mortem/).
The wallet handoff does not carry a Matrix credential or a broker flow token.
Returning to SeND only resumes the existing poll. The wallet cannot declare
the result to the client.

## Staging and activation

1. Run `python3 server/check_identity_staging.py`. It starts private,
   resource-capped PostgreSQL and Synapse containers with a synthetic
   verifier and no host ports. This is not a test of a production Yivi proof.
2. Deploy the schema and module only to staging first. Verify exact wallet
   origin and path and extend the authenticated requestor's allowlist only
   to the enabled card attributes and SIDN email. For BRP, allow optional
   `pbdf.gemeente.personalData.cityofbirth`. Test actual
   production wallet credentials, optional nationality, and mobile and
   desktop QR handoff before setting `production_brp_accepted: true`.
   Enable `production_passport_accepted` and
   `production_identity_card_accepted` only after genuine wallet tests for
   that source, including active authentication and cross-source name matches.
   Stop old identity writers before running
   [the PostgreSQL upgrade](../server/identity_upgrade_optional_birth_city.sql).
   It refuses to modify a legacy store with existing verification records.
   Legacy hashes cannot be converted without a fresh proof; agree how to
   handle those records before switching formats. Do not mix formats.
3. Configure and test the private mail relay, reset-page route, source
   IP forwarding and log redaction. Restrict PostgreSQL, the verifier
   requestor interface and administrative tools to private callers. Make
   the wallet resolver reachable by the wallet without logging its token.
   The identity upstream must trust forwarded IPs only from nginx. If
   Synapse accepts forwarded headers on that listener, restrict direct access
   to it; otherwise a caller could evade per-source limits.
4. Close ordinary signup, guest signup, shared-secret signup and
   unapproved SSO/application-service provisioning before enabling hosted
   signup. The module refuses to enable signup for supported unsafe Synapse
   configurations. Also test the actual reverse-proxy exposure, admin
   constraints, trusted module list and federation. Durable retries and
   local password recovery rely on the same primary PostgreSQL instance.
5. Enable only tested flags. The client will keep ordinary Matrix login working
   even when this API is unavailable. To roll back, disable the module's
   feature flags without reopening unrestricted Matrix registration.
