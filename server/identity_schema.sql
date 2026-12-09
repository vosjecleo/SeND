-- Optional SeND identity tables. Installing these tables alone does not change
-- Matrix registration, password handling, or any existing account.
CREATE TABLE IF NOT EXISTS send_identity_invites (
    code_hash BYTEA PRIMARY KEY CHECK (length(code_hash) = 32),
    expires BIGINT,
    note TEXT,
    case_reference TEXT UNIQUE,
    revoked_at BIGINT,
    reserved_by TEXT UNIQUE,
    redeemed_at BIGINT,
    redeemed_for TEXT,
    CHECK ((redeemed_at IS NULL) = (redeemed_for IS NULL)),
    CHECK (redeemed_at IS NULL OR reserved_by IS NOT NULL)
);

CREATE TABLE IF NOT EXISTS send_identity_registration (
    mxid TEXT PRIMARY KEY,
    attempt TEXT UNIQUE NOT NULL,
    method TEXT NOT NULL CHECK (method IN ('yivi','invite')),
    reserved_at BIGINT NOT NULL,
    provisioned_at BIGINT
);

CREATE TABLE IF NOT EXISTS send_identity_verified (
    mxid TEXT PRIMARY KEY,
    person BYTEA NOT NULL UNIQUE CHECK (length(person) = 32),
    nationality BYTEA CHECK (nationality IS NULL OR length(nationality) = 32),
    birth_city BYTEA CHECK (birth_city IS NULL OR length(birth_city) = 32),
    email_lookup BYTEA NOT NULL CHECK (length(email_lookup) = 32),
    email_encrypted BYTEA NOT NULL,
    age_eligible BOOLEAN NOT NULL CHECK (age_eligible),
    verified_at BIGINT NOT NULL,
    CONSTRAINT send_identity_verified_email_unique UNIQUE (email_lookup)
);

CREATE TABLE IF NOT EXISTS send_identity_recovery (
    mxid TEXT PRIMARY KEY REFERENCES send_identity_verified(mxid) ON DELETE CASCADE,
    email_lookup BYTEA NOT NULL CHECK (length(email_lookup) = 32),
    token_hash BYTEA NOT NULL UNIQUE CHECK (length(token_hash) = 32),
    issued_at BIGINT NOT NULL,
    expires BIGINT NOT NULL,
    CHECK (expires > issued_at)
);

CREATE TABLE IF NOT EXISTS send_identity_mail_limits (
    email_lookup BYTEA PRIMARY KEY CHECK (length(email_lookup) = 32),
    not_before BIGINT NOT NULL
);

-- Only completed operations survive a committed SQL transaction. Nullable
-- scope is used for invitation and password reset attempts.
CREATE TABLE IF NOT EXISTS send_identity_operations (
    request_key BYTEA PRIMARY KEY CHECK (length(request_key) = 32),
    operation TEXT NOT NULL CHECK (operation IN ('yivi','invite','recovery')),
    credential BYTEA NOT NULL UNIQUE CHECK (length(credential) = 32),
    scope BYTEA UNIQUE CHECK (scope IS NULL OR length(scope) = 32),
    username TEXT,
    mxid TEXT,
    expires BIGINT NOT NULL
);

CREATE TABLE IF NOT EXISTS send_identity_cases (
    reference TEXT PRIMARY KEY,
    flow_hash BYTEA NOT NULL UNIQUE CHECK (length(flow_hash) = 32),
    reason TEXT NOT NULL CHECK (reason IN ('verification_conflict','credential_unavailable','other')),
    eligibility TEXT NOT NULL CHECK (eligibility IN ('pending','contact_support')),
    status TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open','approved','declined')),
    created_at BIGINT NOT NULL,
    decided_at BIGINT
);
