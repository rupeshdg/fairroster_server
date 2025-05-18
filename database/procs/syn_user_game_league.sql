drop FUNCTION IF EXISTS  syn_user_game_league;

CREATE OR REPLACE FUNCTION syn_user_game_league (
  in_tenant_code text,
  in_user_id uuid,
  in_league_key text,  
  in_game_info jsonb,
  in_league_info jsonb  
)
RETURNS UUID AS $$
DECLARE
	l_tenant_id UUID;
BEGIN

	l_tenant_id = ( select tenant_id from fsr_tenant where code = in_tenant_code);	
	
    
	INSERT INTO fsr_games (game_key, tenant_id,  game_info)
	VALUES (in_game_info->'game_key', l_tenant_id, in_game_info::jsonb)
	ON CONFLICT (game_key, tenant_id) DO UPDATE
	SET
		game_info = EXCLUDED.game_info,
		updated_at = NOW();
		
	
	INSERT INTO fsr_leagues (league_key, tenant_id, game_key, league_status, league_info)
	VALUES (in_league_key, l_tenant_id, in_game_info->'game_key', (case when (in_league_info->'is_offseason')::BOOLEAN then 'inactive'::league_status_enum else 'active'::league_status_enum end ),in_league_info::jsonb)
	ON CONFLICT (league_key, tenant_id) DO UPDATE
	SET
		league_info = EXCLUDED.league_info,
		league_status = EXCLUDED.league_status,
		game_key = EXCLUDED.game_key,
		updated_at = NOW();
	
	INSERT INTO fsr_league_users (league_key, tenant_id, user_id, role)
	VALUES (in_league_key, l_tenant_id, in_user_id, 'user'::league_role_enum)
	ON CONFLICT (league_key, user_id) DO NOTHING;
	
	RETURN l_tenant_id;
    
END;
$$ LANGUAGE plpgsql;
