	drop FUNCTION if EXISTS create_user;

	CREATE OR REPLACE FUNCTION create_user (
	in_tenant_code text,
	in_user_guid text,  
	in_access_token TEXT,
	in_expires_in NUMERIC,   --f.e returned by yahoo API
	in_refresh_token text default null,
	in_email TEXT default null,
	in_phone TEXT default null,
	in_state_code TEXT default null,
	in_name TEXT default null,
	in_role TEXT DEFAULT 'user'  
	)
	RETURNS JSONB AS $$
	DECLARE
		l_expiry TIMESTAMP;
		l_tenant_id UUID;
		l_user_uid UUID;
		l_user_name text;
		l_email text;
		l_phone text;
		l_state_code text;
		l_expiryinterval text;
		l_isNewUser BOOLEAN := false;
		l_returnObj jsonb;
	BEGIN

		l_tenant_id = ( select tenant_id from fsr_tenant where code = in_tenant_code);	
		l_expiryinterval = (((in_expires_in*1000)::text) || 'ms')::text ;
		l_expiry = ( select (now() + l_expiryinterval::INTERVAL) )::TIMESTAMP;	
		
		if ( in_name is null ) THEN
			l_user_name = 'NULL';
		else 
			l_user_name = in_name;
		end if;
		
		if ( in_email is null ) THEN
			l_email = 'NULL';
		else 
			l_email = in_email;
		end if;
		
		if ( in_phone is null ) THEN
			l_phone = 'NULL';
		else 
			l_phone = in_phone;
		end if;

		if ( in_state_code is null ) THEN
			l_state_code = 'NULL';
		else 
			l_state_code = in_state_code;
		end if;


		SELECT user_id INTO l_user_uid FROM fsr_user WHERE user_guid = in_user_guid;
		
		IF l_user_uid IS NULL THEN
			INSERT INTO fsr_user (full_name , user_guid, role, tenant_id, signup_method, email, phone, state_code)
			VALUES (l_user_name, in_user_guid, in_role::user_role_enum, l_tenant_id, 
			in_tenant_code::signup_method_enum, l_email, l_phone, l_state_code)
			RETURNING user_id INTO l_user_uid;
			l_isNewUser = true;
		else 
			l_isNewUser = false;
		END IF;
	
		INSERT INTO fsr_user_auth (user_id, access_token, refresh_token, expires_at)
		VALUES (l_user_uid, in_access_token, in_refresh_token, l_expiry)
		ON CONFLICT (user_id) DO UPDATE
		SET
			access_token = EXCLUDED.access_token,
			refresh_token = EXCLUDED.refresh_token,
			expires_at = EXCLUDED.expires_at,
			updated_at = NOW();
		
		if (not l_isNewUser) then 
			l_isNewUser = (select not(count(*)>0) from fsr_league_users where user_id=l_user_uid);
		end if;

		if (not l_isNewUser) then 
			l_isNewUser = (select not(count(*)>0) from fsr_roster where owner_id=l_user_uid);
		end if;

		l_returnObj = ( select row_to_json(t) from ( select l_isNewUser as isnewuser,
							l_user_uid as user_id,
							l_tenant_id as tenant_id ) t
					);
		RETURN l_returnObj;
		
	END;
	$$ LANGUAGE plpgsql;
