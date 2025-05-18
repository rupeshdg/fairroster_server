drop FUNCTION set_user_auth;

CREATE OR REPLACE FUNCTION set_user_auth (
  in_user_id UUID,
  in_access_token TEXT,
  in_expires_in NUMERIC,  
  in_refresh_token text default null
)
RETURNS VOID AS $$
DECLARE
	l_expiry TIMESTAMP;
	l_expiryinterval text;
BEGIN
	l_expiryinterval = (((in_expires_in*1000)::text) || 'ms')::text ;
	l_expiry = ( select (now() + l_expiryinterval::INTERVAL) )::TIMESTAMP;	
   
	if ( in_refresh_token is not null ) then
		INSERT INTO fsr_user_auth (user_id, access_token, refresh_token, expires_at)
		VALUES (l_user_uid, in_access_token, in_refresh_token, l_expiry)
		ON CONFLICT (user_id) DO UPDATE
		SET
			access_token = EXCLUDED.access_token,
			refresh_token = EXCLUDED.refresh_token,
			expires_at = EXCLUDED.expires_at,
			updated_at = NOW()
			;
	else 
		update fsr_user_auth set access_token = in_access_token, expires_at = l_expiry , updated_at=now()
		where user_id = in_user_id;
	end if;
END;
$$ LANGUAGE plpgsql;
