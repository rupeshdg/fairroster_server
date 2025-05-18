	DROP FUNCTION  IF EXISTS  getUserHome;
	--select getUserHome('yahoo','00000000-0000-0000-0000-000000000101','football');
	CREATE OR REPLACE FUNCTION getUserHome (
	  in_tenant_code text,
	  in_user_id uuid,
	  in_game TEXT default null     
	)
	RETURNS JSONB AS $$
	DECLARE
		l_tenant_id UUID;
		l_league_key text;
		l_team_key text;	
		l_myTeamId int;
		l_league_info jsonb;
		l_team_info jsonb;	
		l_return_obj jsonb;
		l_isError boolean := false;
	BEGIN

		l_tenant_id = ( select tenant_id from fsr_tenant where code = in_tenant_code);	
		l_league_key = ( select lu.league_key from fsr_league_users lu 
							inner join fsr_leagues fl on fl.league_key = lu.league_key
							where lu.user_id = 	in_user_id
							and fl.league_status='active'
							and lower((fl.league_info->'games'->0->>'name')::text) = lower(in_game)
						);
		raise notice 'l_league_key %', l_league_key;
		if ( l_league_key is null ) then
			l_isError = true;
		end if;
		
		l_myTeamId = ( select ft.id from fsr_user fu
					  inner join fsr_team_managers ftm on ftm.manager_uid = fu.user_guid
					  inner join fsr_teams ft on ft.team_key = ftm.team_key
					   where fu.user_id = in_user_id
					   and fu.tenant_id = l_tenant_id
					); 
		if ( not l_isError ) then 		

			-- Create temporary table
			CREATE TEMP TABLE temp_team (
				team_key text,
				team_abbr text,
				team_name text,
				manager text,
				is_my_team boolean,
				player_list jsonb	
			) ON COMMIT DROP;
			
			CREATE TEMP TABLE temp_players (
				team_key text,
				player_id text,
				player_key text,
				name text,
				player_team text,
				player_team_full text,
				position text,
				primary_position text,
				position_type text,
				player_profile_url  text,
				headshots text,
				points  text , 
				uniform_number text,
				is_on_market boolean,
				order_id numeric,
				order_type text,
				is_on_team boolean
			) ON COMMIT DROP;
			

			l_league_info = ( select row_to_json(t) from ( select league_key ,
				id as league_id ,
				--temp hack
				(case when upper(league_info->'games'->0->'leagues'->0->>'name') = 'RBC CFG FFBL'
						then 'Fantasy Sports Repo' ELSE league_info->'games'->0->'leagues'->0->>'name' END ) as league_name ,
				league_info->'games'->0->>'season' as season ,
				(league_info->'games'->0->'leagues'->0->>'num_teams')::numeric as num_team  ,			
				league_info->'games'->0->>'code' as game_code ,
				league_info->'games'->0->>'url' as url ,
				fs.settings as game_settings
			from fsr_leagues fl 
			inner join fsr_game_settings fs on fs.tenant_id = fl.tenant_id
											  and fs.game_code = lower(league_info->'games'->0->>'code')
			where fl.league_key = l_league_key
			and fl.tenant_id = l_tenant_id
			) t ) ;
			
			--Deopendency on roster as 
			--roster is a common link bewteen team and players
			--while roster can not be created unless user logged in on platform to get his user_id.
			/*
			insert into temp_players
			select 
					ft.team_key,
					(fp.player_info->>'player_id')::text as player_id,
					fp.player_key, 
					fp.player_name as name, 
					fp.team_abbr as player_team, 				
					fp.position,	
					(fp.player_info->>'url')::text as player_profile_url,
					(fp.player_info->'headshot') as headshot,
					fs.player_points as points
					from fsr_roster fr 
					inner join fsr_user fu on fu.user_id = fr.owner_id
					inner join fsr_teams ft on ft.team_key = fr.team_key 
											and ft.league_key = fr.league_key 
											and fu.tenant_id = fs.tenant_id
					inner join fsr_player fp on fp.tenant_id = ft.tenant_id 
											and fp.league_key = ft.league_key
					inner join fsr_player_stats fs on fs.player_key = fp.player_key 
										and fs.league_key = ft.league_key 
										and fs.tenant_id = ft.tenant_id				
					where fr.owner_id = in_user_id
					and fr.league_key = l_league_key	
					and fr.tenant_id=l_tenant_id					
				;
			*/
			
			--
			--Added team_key on to player_info as temp hack.
			
			insert into temp_players
			select 
					ft.team_key,				
					fp.id as player_id,
					fp.player_key, 
					fp.player_name as name, 
					fp.team_abbr as player_team, 	
					(fp.player_info->>'editorial_team_full_name')::text as player_team_full,	
					fp.position,	
					(fp.player_info->>'primary_position')::text as primary_position ,
					(fp.player_info->>'position_type')::text as position_type,
					(fp.player_info->>'url')::text as player_profile_url,				
					(fp.player_info->'headshot'->>'url') as headshots,
					fs.player_points as points,
					(fp.player_info->>'uniform_number')::text as uniform_number,
					false as is_on_market,
					null as order_id,
					null as order_type,
					(l_myTeamId=ft.id) as is_on_team
					from fsr_teams ft 
					inner join fsr_player fp on fp.tenant_id = ft.tenant_id 
											and fp.league_key = ft.league_key
											and (fp.player_info->>'team_key')::text = ft.team_key 
					inner join fsr_player_stats fs on fs.player_key = fp.player_key 
										and fs.league_key = ft.league_key 
										and fs.tenant_id = ft.tenant_id				
					where ft.league_key = l_league_key	
					and ft.tenant_id=l_tenant_id					
				;
				
				update temp_players tp set is_on_market = true , 
											order_id = fmf.order_id,
											order_type = fm.order_type
				from fsr_market_offers fmf 
				inner join fsr_market fm on fm.order_id = fmf.order_id
											and fm.order_status = 'open'::order_status_enum
				where fmf.offer_player_key = tp.player_key
				;
				
			 insert into temp_team 
			 select ft.team_key, 
					ft.team_abbr, 
					ft.team_name, 
					fm.manager_name, 
					(l_myTeamId=ft.id) as is_my_team,
					(select jsonb_agg(ttt) from
						(select * from temp_players where team_key = ft.team_key) ttt )
			 from fsr_teams ft 
			 inner join fsr_team_managers fm on fm.tenant_id = ft.tenant_id
											and fm.team_key = ft.team_key		 
			 where ft.tenant_id=l_tenant_id	
			 and ft.league_key = l_league_key		 
			;

			l_team_info = ( select jsonb_agg(tt) from ( select * from temp_team ) tt );
			l_return_obj = ( select row_to_json(x) from (
							select 'success' as status,							   
								   l_league_info as league_data,
								   l_team_info as team_data							   
							) x );
		else 
					l_return_obj = ( select row_to_json(x) from (
							select 'failed' as status							   
							) x );
		end if;
		
		RETURN l_return_obj;
		
	END;
	$$ LANGUAGE plpgsql;
