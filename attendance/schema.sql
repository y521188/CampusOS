-- Apply once as schema owner. Only the trusted login and attendance
-- providers may populate the first two tables. Actor IDs are opaque.
BEGIN;
CREATE TABLE cx_session (
    digest bytea PRIMARY KEY CHECK (octet_length(digest)=32),
    actor text NOT NULL CHECK (actor ~ '^[a-z0-9_-]{1,64}$'),
    valid_until timestamptz NOT NULL,
    -- Column-level UPDATE privilege permits row locking, not editing identity.
    guard boolean CHECK (guard IS NULL)
);
CREATE TABLE cx_activity (
    actor text NOT NULL,
    course text NOT NULL,
    activity text NOT NULL,
    closes timestamptz NOT NULL,
    signed boolean NOT NULL DEFAULT false,
    PRIMARY KEY(actor, course, activity)
);

-- Invitation -> claimed by one recipient -> confirmed by issuer.
CREATE TABLE cx_link (
    id text PRIMARY KEY,
    issuer text NOT NULL,
    peer text CHECK (peer <> issuer),
    digest bytea UNIQUE,
    active boolean NOT NULL DEFAULT false,
    CHECK ((peer IS NULL) = (digest IS NOT NULL)),
    CHECK (NOT active OR peer IS NOT NULL)
);
CREATE UNIQUE INDEX cx_pair ON cx_link
    (least(issuer,peer), greatest(issuer,peer)) WHERE peer IS NOT NULL;

CREATE TABLE cx_batch (
    id text PRIMARY KEY,
    owner_id text NOT NULL,
    course text NOT NULL,
    activity text,
    expected integer NOT NULL CHECK (expected BETWEEN 0 AND 20)
);
-- Written only by a trusted scanner adapter after verifying the batch owner,
-- user's session, course, QR challenge and activity against the platform.
CREATE TABLE cx_scan (
    batch text PRIMARY KEY REFERENCES cx_batch ON DELETE CASCADE,
    session_digest bytea NOT NULL REFERENCES cx_session ON DELETE CASCADE,
    activity text NOT NULL,
    valid_until timestamptz NOT NULL
);
CREATE TABLE cx_choice (
    batch text REFERENCES cx_batch ON DELETE CASCADE,
    link_id text REFERENCES cx_link ON DELETE CASCADE,
    member text NOT NULL,
    confirmed boolean NOT NULL DEFAULT false,
    PRIMARY KEY(batch,member)
);
CREATE INDEX cx_unlink ON cx_choice(link_id);
CREATE INDEX cx_inbox ON cx_choice(member);
COMMIT;
