# SeND Identity API v1

**Implementation contract for SeND Codex.** This contract applies to accounts on Deltie's Matrix homeserver, with MXIDs ending in :deltie.net. The Yivi wallet transport is deployed. The API described here, the management portal, and the Synapse signup gate are pending implementation and cutover. Existing Matrix login, federation and third-party homeserver registration continue through their existing paths.

## Base URL and transport

The canonical base URL is https://deltie.net/api/send/identity/v1. Paths below are relative to that base. Use HTTPS, UTF-8 JSON, Content-Type application/json on POST, and Cache-Control no-store on every response. Times are UTC RFC 3339 strings. Use the same origin for the hosted SeND web app. Additional web origins require an explicit operator allowlist. Native clients use the configured HTTPS host directly.

Never place passwords, Matrix access tokens, flow tokens, registration grants, recovery tokens or invitation codes in query strings, analytics, crash reports, debug logs or referrers. Keep unfinished anonymous flow tokens in memory. Treat the wallet URL as a short-lived secret. Use the wallet SDK to send the presentation directly to the verifier. SeND receives no civil attributes, verified email values, identity HMACs, issuer proof objects or raw verifier results.

The base URL is an operator setting. A client must never send a Matrix access token to an identity API discovered from an arbitrary homeserver or redirect. An unavailable or disabled API must show hosted signup as unavailable. The SeND client must not fall back to unauthorised Matrix signup.

## Authentication and capabilities

- **Public** means no Matrix credentials. Apply source, flow and global rate limits. Public routes that accept a secret take it in a JSON body or a dedicated header as specified.
- **Matrix** means Authorization: Bearer <Matrix access token>. Resolve the account on Deltie's trusted homeserver and bind the request to that actual account and token session. Reject guest, foreign or unavailable accounts. Never accept an MXID in the body as proof of ownership.
- **Fresh auth** means Matrix authentication plus a purpose-bound X-SeND-Reauth-Token from the reauthentication endpoint. The token is valid for five minutes and tied to the same Matrix account and token session. Use it once to start an existing-account operation. The resulting verification flow inherits that fresh authentication and still requires the same current Matrix session at confirmation.
- **Flow** means X-SeND-Flow-Token from session creation. The opaque session ID is a locator and conveys no authority by itself. Existing-account flows also require Matrix authentication; a different authenticated account or token session sees the same response as a missing flow.
- **Idempotency-Key** is required on registration, invitation redemption, and recovery completion. Generate a UUIDv4 or 128 bits of randomness for each user-confirmed attempt, keep it in memory and reuse it for network retries of that same attempt. An idempotency key is never a substitute for the original credential, invite or grant. A retry may recover a pending or completed response only for the same attempt and authenticated request scope. Reject a reused key with a different operation or non-secret inputs. The first accepted password wins; never persist the password or a password-derived idempotency fingerprint.

The broker stores digests of opaque capabilities and uses constant-time checks. Generate at least 256 bits of randomness for flow, reauthentication, registration, recovery and invitation secrets. Expiry is enforced server-side.

## Endpoints

| Method and path | Auth | Result |
| --- | --- | --- |
| GET /policy | Public | Feature flags, minimum age and available document sources |
| POST /account/reauth | Matrix | Short-lived reauthentication capability |
| POST /verification/sessions | Public for registration; Matrix and fresh auth otherwise | Start a wallet session |
| GET /verification/sessions/{session_id} | Flow; Matrix as applicable | Poll redacted verification state |
| POST /verification/sessions/{session_id}/authorize-registration | Flow | Issue a short-lived, username-bound grant |
| POST /registrations | Public, registration grant and idempotency key | Provision a Yivi-authorised account |
| POST /registrations/invitations | Public, invitation code and idempotency key | Redeem an invitation and provision an account |
| POST /verification/sessions/{session_id}/confirm | Flow and Matrix | Apply verification or an email change to the caller's account |
| GET /account/verification | Matrix | Read the caller's verification status |
| POST /verification/sessions/{session_id}/manual-review | Flow; Matrix as applicable | Open a manual review case |
| POST /recovery/email/start | Public | Request a reset link |
| POST /recovery/email/complete | Public, recovery token and idempotency key | Complete a password reset |

### Policy

GET /policy returns 200. Feature flags describe the current rollout; UI should hide or disable unavailable flows even if the contract is implemented client-side. A credential source appears only after production issuer and wallet acceptance tests pass.

~~~json
{
  "api_version": 1,
  "homeserver": "https://matrix.deltie.net",
  "server_name": "deltie.net",
  "minimum_age": 18,
  "yivi_sources": [],
  "features": {
    "yivi_registration": false,
    "invite_registration": false,
    "existing_account_verification": false,
    "email_recovery": false,
    "manual_review": false
  }
}
~~~

Allowed source names are brp, passport and identity_card. This example does not advertise any feature as live. The actual policy must return an empty list if no issuer-backed flow is available.

### Reauthenticate an existing account

POST /account/reauth uses Matrix authentication and accepts purpose verify_existing or replace_recovery_email. Start with {"purpose":"verify_existing"}. Return 401 with the standard Matrix-style UIA challenge fields session, flows and completed when a supported fresh-auth stage is required. Allow the client to retry with {"purpose":"verify_existing","auth":{"session":"<uia-session>","type":"<offered-stage>","…":"<stage fields>"}}. Use Synapse's native reauthentication validation for the current Matrix session and account. A recent token issue time or an unrelated password check is insufficient. Offer password or browser/SSO stages only when the server can securely support them. If none are available, return 403 M_REAUTH_UNAVAILABLE.

On success return 201 with {"reauth_token":"<opaque>","expires_at":"2026-12-05T16:05:00Z"}. The validity window is five minutes. Challenge payloads and auth fields are confidential.

### Start and poll Yivi verification

POST /verification/sessions accepts {"purpose":"registration"}. For an existing account use {"purpose":"verify_existing"} or {"purpose":"replace_recovery_email"} and supply Matrix auth plus fresh auth. An optional source value of brp, passport or identity_card restricts the choice to one enabled issuer adapter. If omitted, allow a supported alternative from the active policy. Never accept arbitrary issuer IDs, disclosure requests, return URLs, or civil data from the caller.

Return 201:

~~~json
{
  "session_id": "<opaque locator>",
  "flow_token": "<opaque secret>",
  "purpose": "registration",
  "status": "pending",
  "wallet": {
    "protocol": "irma",
    "session_pointer": {"u": "https://deltie.net/send-yivi/irma/session/<wallet-token>", "irmaqr": "disclosing"}
  },
  "expires_at": "2026-12-05T16:05:00Z",
  "poll_after_seconds": 2
}
~~~

Present the pointer using the Yivi integration. The broker keeps the requestor token and any frontend authorisation private. Never derive paths from the wallet callback, treat it as a decision, or use it for polling. For any future cross-device pairing mode, have the broker exchange the private frontend credential. The public wallet path is separate from all requestor paths.

GET /verification/sessions/{session_id} returns 200:

~~~json
{
  "session_id": "<opaque locator>",
  "purpose": "registration",
  "status": "ready",
  "expires_at": "2026-12-05T16:05:00Z"
}
~~~

| Status | Meaning |
| --- | --- |
| pending | Awaiting the wallet or a server-side result. Include poll_after_seconds. |
| ready | Valid proof and initial policy checks passed. The broker must recheck duplicates under a transaction before acting. |
| contact_support | Existing primary identity, supplementary conflict, unsupported or incomplete evidence, or another case requiring review. Use generic wording. |
| ineligible | Evidence did not satisfy automatic eligibility. Include no exact age or civil attributes. |
| cancelled | Wallet cancelled or declined. |
| expired | Deadline elapsed without an actionable approval. |
| consumed | Successfully committed to its one permitted operation. |

The broker enforces a five-minute deadline from session creation, regardless of the verifier's own timers. A valid completion must be fetched from the private verifier before both deadlines. Retrieve verifier results server-side promptly because the verifier retains completed results for only one minute. Use a short-lived in-memory poller or equivalent bounded background processing. A client that backgrounds its app must not cause raw results to be stored. Return 410 M_FLOW_EXPIRED for an authenticated expired flow after the terminal state is no longer available, and 404 for an unknown or unauthorised flow. Pending polls use at least two seconds between requests; back off on 429. Expose a same-origin support link through configuration if applicable.

### Authorise registration and provision an account

POST /verification/sessions/{session_id}/authorize-registration takes {"username":"chosen_handle"} and the Flow header. The username is the localpart, canonicalised and validated by Deltie's Matrix provisioner. It cannot be an MXID or include a homeserver. Return 201 with {"registration_grant":"<opaque>","username":"chosen_handle","expires_at":"2026-12-05T16:04:30Z"}. The grant is bound to the purpose, flow, one canonical username and the valid proof decision. It expires in at most two minutes and never after the flow deadline. Issue a grant only for a ready flow. A repeat with the same bound username can rotate the grant atomically without creating a second usable grant. A changed username needs a new attempt; the server must invalidate the old grant if it allows a replacement.

POST /registrations takes {"registration_grant":"<opaque>","password":"<chosen password>"}, the Flow header and Idempotency-Key. The server validates the chosen Matrix password with the homeserver's normal policy and forwards it only to the scoped provisioner. Never store it in a queue or retry database. Return 201 on the first confirmed success:

~~~json
{"status":"created","user_id":"@chosen_handle:deltie.net","registration_method":"yivi"}
~~~

Use 202 with {"status":"pending","poll_after_seconds":3} if the commit outcome is temporarily uncertain. The client can retry the identical POST with the same idempotency key. A completed retry returns 200 with the same created result. The endpoint does not return a Matrix access token; the client continues with ordinary sign-in.

The broker must reserve the canonical MXID, the primary person HMAC, the verified-email lookup and the grant in a single transaction before provisioning. Enforce uniqueness in the database, including concurrent requests and existing-account claims. A primary HMAC match blocks automatic account creation even if the email or nationality differs. Route to generic contact_support or email recovery; never return the existing MXID or which attribute matched. Definite provisioning failures may release a reservation. Uncertain outcomes must keep it reserved until the restricted provisioner can reconcile that exact attempt. An account's mere existence does not prove this attempt created it. Store and confirm trusted provisioning provenance. Verify the grant, flow and expiry again at reservation, and never permit a fresh registration after a grant has been consumed.

### Redeem an invitation

POST /registrations/invitations takes {"invitation_code":"<code>","username":"chosen_handle","password":"<chosen password>"} and Idempotency-Key. A Yivi session and Matrix token are unnecessary. Return the registration response above with registration_method invite, including the same 202 and retry semantics.

Administrator-issued codes can have optional expiry, note and approved manual case reference. The server stores only a digest plus metadata. A transaction checks revocation, expiry and availability while it reserves both the invite and the MXID. Finalise redemption only after confirmed provisioning and record the redeemed MXID and time. Only one attempt can own a code. Unknown, expired, revoked or already-used codes give the same M_INVITE_UNAVAILABLE response. The authorised holder can still retrieve their own committed response as an idempotent retry. Invitation registration does not assert verified civil identity, a verified recovery mailbox, or proof of age.

### Verify an existing account and read its status

Start a verify_existing flow, complete disclosure, and call POST /verification/sessions/{session_id}/confirm with {} and Flow plus Matrix authentication. Only the authenticated account bound at session creation can be updated. Return 200 with {"verification":"yivi_verified","verified_at":"2026-12-05T16:03:00Z","recovery_email_configured":true}. A verified primary HMAC or supplementary account conflict involving another account requires review. A repeat by the same already-verified holder is idempotent. If the disclosed mailbox differs on an already-verified account, require a separate replace_recovery_email operation. A missing record never prevents an existing user from signing in, using Matrix or federating.

GET /account/verification returns 200 with {"verification":"unverified","verified_at":null,"recovery_email_configured":false}. The verification enum is unverified, invitation or yivi_verified. Never include a mailbox, identity name, birth date, nationality, HMAC or any other account's state.

To replace a recovery email, start and confirm a replace_recovery_email flow using the same endpoints. Require fresh auth, a valid Yivi proof with the same primary identity, and a verified new mailbox that is available. Replace ciphertext and supplementary lookup together and invalidate previous reset tokens. Identity changes require review.

### Manual review

POST /verification/sessions/{session_id}/manual-review takes {"reason":"verification_conflict"} with Flow and, for an existing-account flow, Matrix authentication. Allowed reasons are verification_conflict, credential_unavailable and other. Do not accept uploads, free text, contact details or civil attributes through this route. Accept pending flows for credential_unavailable, and contact_support flows for conflicts or other exceptions. Decline expired, ineligible or consumed flows. Rate-limit case creation and reuse an existing case for the same operation.

Return 202 with {"status":"submitted","case_reference":"<opaque reference>"}. The reference can be given to the configured support channel but grants no access. The restricted management portal stores only creation and decision timestamps, eligibility status, matched categories, case status and invite linkage. It never includes raw civil data, email addresses, other accounts' identity details or primary HMACs. A reviewed collision may lead to one appropriately authorised invitation. The client receives the invitation through separate operator communication.

### Email recovery

POST /recovery/email/start takes {"email":"mailbox supplied by the user"}. Return 202 with the same response shape, body and comparable timing whether or not a verified recovery mailbox exists, is eligible, or is internally throttled:

~~~json
{"status":"accepted"}
~~~

Send a reset link only to the account's previously bound verified recovery mailbox. Use a bounded delivery queue, per-source and per-mailbox throttles, and a global limit. Avoid responses that allow enumeration; generic source-level 429 applies independently of mailbox state. Do not change the stored recipient or redirect host based on input. A user who matches another account's civil identifier can choose recovery or review. Even a matching fresh wallet disclosure never substitutes for access to the already bound mailbox.

The link leads to a fixed HTTPS recovery page and places the reset capability in the fragment. The page reads the fragment locally, removes it from the address bar and sends the secret only in the POST below. Do not auto-redeem on link open. Store only a digest, bind it to the account and current recovery email revision, and expire it after 15 minutes. A newer reset or email change invalidates previous reset tokens.

POST /recovery/email/complete takes {"recovery_token":"<opaque>","new_password":"<chosen password>"} and Idempotency-Key. Use the server's scoped password-reset operation and invalidate existing Matrix login sessions on success. Return 200 with {"status":"password_reset"} or 202 with {"status":"pending","poll_after_seconds":3} if the outcome is uncertain. Reconcile only the same attempt and allow the same authenticated retry to recover a final result. An invalid, expired or reused token from another attempt gets M_RECOVERY_UNAVAILABLE. Password reset does not restore E2EE secrets, cross-signing trust or encrypted history. For accounts whose authentication cannot be reset locally, keep the same response on recovery start and direct the user to the configured support channel.

## Error schema

Errors have {"errcode":"M_EXAMPLE","error":"Safe text."}. Only 429 also includes retry_after_ms and Retry-After. Return request-independent messages. Upstream body text, attribute names or values from a specific request, stack traces and evidence details must never enter a public error. The reauthentication challenge adds its UIA fields.

| HTTP | errcode | Client action |
| --- | --- | --- |
| 400 | M_BAD_JSON, M_INVALID_PARAM | Correct the request. |
| 400 | M_INVALID_USERNAME, M_WEAK_PASSWORD | Correct the proposed account input. |
| 400 | M_INVITE_UNAVAILABLE, M_RECOVERY_UNAVAILABLE | Use another invitation or request another reset. |
| 401 | M_MISSING_TOKEN, M_UNKNOWN_TOKEN | Sign in again when Matrix auth is required. |
| 401 | M_REAUTH_REQUIRED | Complete the offered interactive authentication. |
| 403 | M_FORBIDDEN, M_REAUTH_UNAVAILABLE | Stop or follow support guidance. |
| 403 | M_IDENTITY_INELIGIBLE | No automatic registration. |
| 404 | M_NOT_FOUND | Missing flow or wrong capability/bound session. |
| 409 | M_FLOW_NOT_READY, M_CONFLICT, M_REVIEW_REQUIRED | Poll if pending, or offer recovery or manual review. |
| 409 | M_USER_IN_USE, M_IDEMPOTENCY_CONFLICT | Use another username or start a new operation, as appropriate. |
| 410 | M_FLOW_EXPIRED, M_GRANT_EXPIRED | Restart verification. |
| 429 | M_LIMIT_EXCEEDED | Honour Retry-After. |
| 503 | M_FEATURE_DISABLED, M_TEMPORARY_UNAVAILABLE | Do not fall back to open hosted signup. |

## Trusted evidence and normalisation

Use only signed, approved production schemes and issuer keys and verify proof validity, type, status, token binding, issuer, credential expiry and revocation where applicable. Fetch the result directly over an authenticated private broker-to-verifier connection. Require the civil claims from one credential in one conjunction and independently require the SIDN verified email in the same wallet session. Ignore unrequested fields. Request nationality when that adapter supplies it, using an optional disclosure so its absence does not invalidate an otherwise complete identity.

| Adapter | Required civil attributes | Optional nationality |
| --- | --- | --- |
| BRP from pbdf.gemeente.personalData | firstnames, prefix, familyname, dateofbirth. An empty declared prefix is valid. Request cityofbirth when available in the same card. | nationality is a yes/no claim for Dutch nationality, so “no” does not identify a nationality. |
| NFC passport from pbdf.pbdf.passport | firstName, lastName, dateOfBirth, activeAuthentication=yes. | Not requested. |
| NFC identity card from pbdf.pbdf.idcard | firstName, lastName, dateOfBirth, activeAuthentication=yes. | Not requested. |
| Verified mailbox from pbdf.sidn-pbdf.email | email | — |

The BRP legal family name is prefix plus familyname. Its separate surname field can contain a partner-derived name and must not silently replace the family name. Confirm that each enabled passport/card issuer and document type provides complete legal names and a complete date and supplies sufficiently trustworthy authenticated document evidence. Where the source provides only a truncated, lossy transliterated or otherwise non-comparable name, an ambiguous surname, or an incomplete date, route to manual review; never treat it as a new independent identity. If the adapter cannot reliably distinguish these cases, keep it disabled until the issuer's semantics and production examples can support safe matching. The presence of a credential schema does not establish that holders can obtain it or that a given country or document qualifies. Pilot, deprecated, demo and staging credentials, self-asserted data, BSNs and Yivi App-IDs are excluded. OpenID4VP is a separate verifier and trust integration and is not part of v1.

For complete comparable names, use this canonicalisation consistently for all issuers. Apply Unicode NFC, locale-independent casefolding, and collapse whitespace runs to one ASCII space after trimming. Preserve given-name order and all name parts, legal surname particles, punctuation and diacritics. Casefold can itself expand some Unicode characters; pin the normalisation version and add cross-issuer regression fixtures before changing it. Reject control or format characters and empty given/family names. Decode issuer-defined separators only if that transformation is unambiguous. Parse the issuer's validated full date into a Gregorian ISO YYYY-MM-DD string. Reject ambiguous, partial, future or impossible dates. Evaluate age using Europe/Amsterdam civil date and configurable minimum age, default 18. February 29 reaches the threshold on March 1 in non-leap years.

For the shared name match, additionally fold Latin combining marks, remove apostrophes, and treat dashes as spaces. This covers some common differences but is not general transliteration and cannot reconstruct omitted name parts. Normalise verified birth city separately, preserving punctuation and diacritics. A missing or empty city is valid and must not be filled with country of birth, residence, or user input.

The v1 primary index is HMAC-SHA256 with a dedicated 32-byte identity lookup key over the byte prefix SeND identity v1 followed by NUL, person-name-date-v1 followed by NUL, and the UTF-8 compact JSON array [normalised_given_names, normalised_legal_surname, ISO_birth_date]. Serialize without whitespace or ASCII escaping. Do not include the issuer, email, nationality, or birth city. When available, index birth city separately under birth-city-v1 with arguments [person_digest_hex, normalised_birth_city]. A different or absent secondary value does not override a primary match. Do not mix this format with earlier person indexes. Old digests cannot be converted without obtaining fresh proof.

Use separate domain-separated supplementary indexes. Nationality can contain independent assertions with issuer semantics and must never relax a primary match. Use an independently managed encryption key with authenticated encryption for the verified recovery mailbox, preserving its delivery spelling. Match using the conservative normalised lookup defined by the server, without stripping plus tags or resolving aliases. Keep broker-to-verifier and provisioner credentials separate from identity lookup and encryption keys. Key files stay outside source control and are backed up separately from identity records; lookup key rotation needs a tested migration so existing identities do not become invisible.

## Cutover and acceptance

1. Deltie's Yivi requestor currently permits only age and email. Update its attribute allowlist and the broker's exact wallet path validation in staging. The existing IrmaRequestor draft expects /irma/session/ while Deltie advertises /send-yivi/irma/session/. Validate the configured HTTPS origin **and** the exact deployed path prefix. Do not loosen either check.
2. Run receipt and reduction tests with real production BRP, verified email, and each card/passport adapter to be enabled. Check issuer-specific date format, absent nationality, an empty prefix, claim completeness and cross-issuer equivalent identities. Prove that a changed mailbox, additional nationality, replayed proof, expired grant or duplicate reservation never permits a second signup.
3. Add limits, an independently managed and restricted Matrix provisioning operation, protected backups, expiry and erasure for cases and non-account records, and a tested mail relay before advertising the relevant flags. Link the management portal through the personal WireGuard interface and shared admin authentication. Keep raw disclosures, secrets, passwords and recovery links out of logs, databases and backup capture. Retain only required metadata and encrypted recovery data.
4. Gate registration on the homeserver. Inventory Matrix guest, ordinary signup, existing native tokens, shared-secret registration, SSO auto-provisioning and application services. Enforce the single scoped provisioning path or explicitly contained private operator mechanisms. Verify existing login and federation, creation by proof and by invitation, ambiguous-reply reconciliation and real email recovery. Enable SeND's client path and the server flags only once both implementation and tests pass.

## Primary references

- [Production BRP credential schema](https://github.com/privacybydesign/pbdf-schememanager/blob/master/gemeente/Issues/personalData/description.xml)
- [Production passport schema](https://github.com/privacybydesign/pbdf-schememanager/blob/master/pbdf/Issues/passport/description.xml)
- [Production identity-card schema](https://github.com/privacybydesign/pbdf-schememanager/blob/master/pbdf/Issues/idcard/description.xml)
- [SIDN verified email schema](https://github.com/privacybydesign/pbdf-schememanager/blob/master/sidn-pbdf/Issues/email/description.xml)
- [Yivi IRMA requestor and wallet API](https://docs.yivi.app/api-irma-server/)
- [Synapse registration settings](https://element-hq.github.io/synapse/latest/usage/configuration/config_documentation.html#registration)
