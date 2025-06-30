	DROP FUNCTION  IF EXISTS  get_app_config;
	-- select get_app_config('yahoo','00000000-0000-0000-0000-000000000101','baseball');
	CREATE OR REPLACE FUNCTION get_app_config (
	  in_tenant_code text,
	  in_user_id uuid,
	  in_game TEXT default null     
	)
	RETURNS JSONB AS $$
	DECLARE
		l_tenant_id UUID;
		l_league_key text;
		l_config jsonb;
		l_return_obj jsonb;
        l_errMsg text;
		l_isError boolean := false;
	BEGIN

		l_tenant_id = ( select tenant_id from fsr_tenant where code = in_tenant_code);	
		
        if( not ( select count(lu.league_key)>0 from fsr_league_users lu 
							inner join fsr_leagues fl on fl.league_key = lu.league_key
							where lu.user_id = 	in_user_id
							and fl.league_status='active'
							and case when in_game is not null 
								then lower((fl.league_info->'games'->0->>'name')::text) = lower(in_game)
								else true end
			)
		) then
			raise notice 'No valid league found';
			l_isError = true;
		end if;
		
		if ( not l_isError ) then 		

            CREATE TEMP TABLE TEMP_CONFIG ON COMMIT DROP AS
		     select distinct flu.league_key ,
				fl.id as league_id ,			
				fl.league_info->'games'->0->>'code' as game_code ,
				fl.league_info->'games'->0->>'name' as game_name,
				fl.league_info->'games'->0->'leagues'->0->>'name' as league_name,
				fl.league_info->'games'->0->'leagues'->0->>'season' as season ,
				fl.league_settings,
                fs.game_settings
			from fsr_league_users flu 
			inner join fsr_leagues fl on fl.league_key = flu.league_key and fl.tenant_id = flu.tenant_id
			inner join fsr_games fs on fs.tenant_id = fl.tenant_id
									and lower(fs.game_info->>'code') = lower(fl.league_info->'games'->0->>'code')
			where  flu.user_id = in_user_id
			and flu.tenant_id = l_tenant_id
			;
			

			l_config = ( select jsonb_agg(tt) from ( select * from TEMP_CONFIG ) tt );

			l_return_obj = ( select row_to_json(x) from (
							select 'success' as status,							   
								   l_config as config 							   
							) x );
		else 
					l_return_obj = ( select row_to_json(x) from (
							select 'failed' as status ,
                                    l_errMsg as error							   
							) x );
		end if;
		
		RETURN l_return_obj;
		
	END;
	$$ LANGUAGE plpgsql;
