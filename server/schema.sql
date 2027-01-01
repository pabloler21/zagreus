-- Applied at every startup, so every statement must be safe to repeat.
-- No points anywhere: only their hash, and the summaries of an account.

CREATE TABLE IF NOT EXISTS users (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    email text NOT NULL UNIQUE,
    google_sub text UNIQUE,
    terms_version text,
    terms_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS sessions (
    token_hash bytea PRIMARY KEY,
    user_id bigint NOT NULL REFERENCES users ON DELETE CASCADE,
    expires_at timestamptz NOT NULL
);

CREATE TABLE IF NOT EXISTS login_tokens (
    token_hash bytea PRIMARY KEY,
    email text NOT NULL,
    expires_at timestamptz NOT NULL
);

-- One row per charged series. owner is "u:<user id>" or "a:<anonymous id>".
CREATE TABLE IF NOT EXISTS uses (
    owner text NOT NULL,
    points_hash bytea NOT NULL,
    user_id bigint REFERENCES users ON DELETE CASCADE,
    ip_hash bytea,  -- HMAC, only without an account
    created_at timestamptz NOT NULL,
    PRIMARY KEY (owner, points_hash)
);
CREATE INDEX IF NOT EXISTS uses_ip ON uses (ip_hash, created_at);

CREATE TABLE IF NOT EXISTS history (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id bigint NOT NULL REFERENCES users ON DELETE CASCADE,
    points_hash bytea NOT NULL,
    report jsonb NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (user_id, points_hash)
);

-- What the ranks need, all optional. Deleting it keeps the ranks already earned.
CREATE TABLE IF NOT EXISTS profiles (
    user_id bigint PRIMARY KEY REFERENCES users ON DELETE CASCADE,
    weight_kg numeric(4,1),
    height_cm numeric(4,1),
    birth_year smallint,
    sex text CHECK (sex IN ('female', 'male')),
    updated_at timestamptz NOT NULL DEFAULT now()
);

-- The declared kilos, and the estimate and reference of that moment: a later
-- change in the profile does not move the rank of a set.
ALTER TABLE history ADD COLUMN IF NOT EXISTS load_kg numeric(5,2);
ALTER TABLE history ADD COLUMN IF NOT EXISTS strength_kg double precision;
ALTER TABLE history ADD COLUMN IF NOT EXISTS reference_kg double precision;
