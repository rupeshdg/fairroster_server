DROP FUNCTION IF EXISTS validate_user;

CREATE OR REPLACE FUNCTION validate_user(
    in_user_id UUID
)
RETURNS TABLE (
    token_not_found BOOLEAN,
    is_expired BOOLEAN,
    access_token TEXT,
    refresh_token TEXT
) AS $$
BEGIN
    -- Check if token exists
    IF NOT EXISTS (
        SELECT 1 FROM fsr_user_auth WHERE user_id = in_user_id
    ) THEN
        RETURN QUERY SELECT true, false, NULL, NULL;
        RETURN;
    END IF;

    -- Check if token is expired
    RETURN QUERY
    SELECT
        false AS token_not_found,
        NOW() > aua.expires_at AS is_expired,
        aua.access_token,
        aua.refresh_token
    FROM fsr_user_auth aua
    WHERE aua.user_id = in_user_id
    LIMIT 1;

END;

$$ LANGUAGE plpgsql;
