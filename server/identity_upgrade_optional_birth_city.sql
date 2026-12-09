-- PostgreSQL only. Stop the old identity writer before applying this migration.
-- Previous digests included birth city and cannot be converted without a proof.
-- Do not create two incompatible person-index populations in one table.
BEGIN;
LOCK TABLE send_identity_verified IN ACCESS EXCLUSIVE MODE;
DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_attribute
        WHERE attrelid = 'send_identity_verified'::regclass
            AND attname = 'birth_city' AND NOT attisdropped
    ) THEN
        IF EXISTS (SELECT 1 FROM send_identity_verified) THEN
            RAISE EXCEPTION 'Existing legacy verification records require a reviewed migration';
        END IF;
        ALTER TABLE send_identity_verified ADD COLUMN birth_city BYTEA
            CHECK (birth_city IS NULL OR length(birth_city) = 32);
    END IF;
END
$$;
COMMIT;
