	DROP FUNCTION  IF EXISTS  getUserHome;
	--select getUserHome('yahoo','00000000-0000-0000-0000-000000000102','baseball');
	--select getUserHome('yahoo' , '00000000-0000-0000-0000-000000000102' , 'Football' , '461.l.10002','2025')
	CREATE OR REPLACE FUNCTION getUserHome (
	  in_tenant_code text,
	  in_user_id uuid,
	  in_game TEXT default null,
	  in_league_key text default null,
	  in_season text default null     
	)
	RETURNS JSONB AS $$
	DECLARE
		l_tenant_id UUID;
		l_league_key text;
		l_game_code text;
		l_team_key text;	
		l_myTeamId int;
		l_league_info jsonb;
		l_team_info jsonb;	
		l_return_obj jsonb;
		l_isError boolean := false;
	BEGIN

		l_tenant_id = ( select tenant_id from fsr_tenant where code = in_tenant_code);	
		raise notice 'l_tenant_id %', l_tenant_id;
		--Handle multi league, multi game approuch
		select lu.league_key , lower((fl.league_info->'games'->0->>'code')::text) 
			into l_league_key , l_game_code
		from fsr_league_users lu 
		inner join fsr_leagues fl on fl.league_key = lu.league_key
		where lu.user_id = 	in_user_id
		and fl.league_status='active'
		and case when in_game is not null then lower((fl.league_info->'games'->0->>'name')::text) = lower(in_game)
				else true end
		and case when in_league_key is not null then fl.league_key = in_league_key
				else true end
		;
		
		raise notice 'l_league_key %', l_league_key;
		if ( l_league_key is null ) then
			l_isError = true;
		end if;
		
		l_myTeamId = ( select ft.id from fsr_user fu
					  inner join fsr_team_managers ftm on ftm.manager_uid = fu.user_guid
					  inner join fsr_teams ft on ft.team_key = ftm.team_key
					   where fu.user_id = in_user_id
					   and fu.tenant_id = l_tenant_id
					   and ft.league_key = l_league_key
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
			
			l_league_info = ( select row_to_json(t) from ( select league_key ,
				id as league_id ,
				--temp hack
				(case when upper(league_info->'games'->0->'leagues'->0->>'name') = 'RBC CFG FFBL'
						then 'Fantasy Sports Repo' ELSE league_info->'games'->0->'leagues'->0->>'name' END ) as league_name ,
				league_info->'games'->0->>'season' as season ,
				(league_info->'games'->0->'leagues'->0->>'num_teams')::numeric as num_team  ,			
				league_info->'games'->0->>'code' as game_code ,
				league_info->'games'->0->>'url' as url ,
				( select ( role = 'manager'::league_role_enum)
				  from fsr_league_users 
				  where league_key = fl.league_key
				  and tenant_id = fl.tenant_id
				  and user_id = in_user_id ) as is_commissioner,
				fs.game_settings,
				fl.league_settings
			from fsr_leagues fl 
			--inner join fsr_game_settings fs on fs.tenant_id = fl.tenant_id
										  -- and fs.game_code = lower(league_info->'games'->0->>'code')
			inner join fsr_games fs on fs.tenant_id = fl.tenant_id
									and lower(fs.game_info->>'code') = lower(league_info->'games'->0->>'code')
									and case when in_season is not null then fs.game_info->>'season'=in_season else true end
			where fl.league_key = l_league_key
			and fl.tenant_id = l_tenant_id
			) t ) ;
			
			
			CREATE TEMP TABLE temp_roster ON COMMIT DROP AS
			select 
				ft.id as fsr_team_id,
				ft.team_key,
				fr.owner_id as owner_id,
				fp.id as player_id,
				fp.player_key, 
				fp.player_name as name, 
				fp.team_abbr as player_team, 
				(fp.player_info->>'editorial_team_full_name')::text as player_team_full,
				fp.position,	
				fs.player_points as points,
				(fp.player_info->>'position_type')::text as position_type,
				(fp.player_info->>'url')::text as player_profile_url,
				(fp.player_info->>'primary_position')::text as primary_position ,
				(fp.player_info->'headshot'->>'url') as headshots,
				(fp.player_info->>'uniform_number')::text as uniform_number,
				(in_user_id = fr.owner_id) as is_on_team,
				fr.is_on_market,
				false as is_borrowed,
				null borrowed_from,
				null as borrowed_from_team,
				false as is_lended,	
				null as lended_to,
				null as lended_to_team,				
				null as start_date,
				null as return_date,
				null as order_id,
				null as order_type,
				null as borrow_cost,
				null as player_stats
			from fsr_roster fr
			inner join fsr_user fu on fu.user_id = fr.owner_id
			inner join fsr_player fp on fp.player_key = fr.player_key 
										and fp.league_key = fr.league_key
			inner join fsr_player_stats fs on fs.player_key = fp.player_key 
											and fs.league_key = fr.league_key 
											and fs.tenant_id = fu.tenant_id
			inner join fsr_teams ft on ft.team_key = fr.team_key 
										and ft.league_key = fr.league_key 
										and ft.tenant_id = fu.tenant_id
			left join fsr_repo_roster frr on frr.owner_id = fr.owner_id 
											and frr.player_key = fr.player_key 
											and frr.is_lended
											and frr.start_date::date < now()::date
											and frr.return_date::date > now()::date
			where fr.league_key = l_league_key
			and frr.player_key is null 
			union
			select 
				ft.id as fsr_team_id,
				ft.team_key,
				fr.owner_id as owner_id,
				fp.id as player_id,
				fp.player_key, 
				fp.player_name as name, 
				fp.team_abbr as player_team, 
				(fp.player_info->>'editorial_team_full_name')::text as player_team_full,
				fp.position,	
				fs.player_points as points,
				(fp.player_info->>'position_type')::text as position_type,
				(fp.player_info->>'url')::text as player_profile_url,
				(fp.player_info->>'primary_position')::text as primary_position ,
				(fp.player_info->'headshot'->>'url') as headshots,
				(fp.player_info->>'uniform_number')::text as uniform_number,
				(in_user_id = fr.owner_id) as is_on_team,
				null as is_on_market,
				fr.is_borrowed,
				fr.borrowed_from,
				null as borrowed_from_team,
				fr.is_lended,	
				fr.lended_to,
				null as lended_to_team,			
				TO_CHAR(fr.start_date, 'MM-DD-YYYY HH24:MI TZ') as start_date,
				TO_CHAR(fr.return_date, 'MM-DD-YYYY HH24:MI TZ') as return_date,
				null as order_id,
				null as order_type,
				null as borrow_cost,
				null as player_stats
			from fsr_repo_roster fr
			inner join fsr_user fu on fu.user_id = fr.owner_id
			inner join fsr_player fp on fp.player_key = fr.player_key and fp.league_key = fr.league_key
			inner join fsr_player_stats fs on fs.player_key = fp.player_key and fp.league_key = fr.league_key and fu.tenant_id = fs.tenant_id
			inner join fsr_teams ft on ft.team_key = fr.team_key and ft.league_key = fr.league_key and fu.tenant_id = fs.tenant_id
			where fr.league_key = l_league_key
			and fr.is_borrowed 
			and fr.start_date::date < now()::date
			and fr.return_date::date > now()::date
		;

			update temp_roster tr set borrowed_from_team = ft.team_abbr
			from fsr_user fu
			inner join fsr_team_managers ftm on ftm.manager_uid = fu.user_guid 
			inner join fsr_teams ft on ft.team_key = ftm.team_key
			where tr.is_borrowed = true
			and fu.user_id = tr.borrowed_from
			;

			update temp_roster tr set lended_to_team = ft.team_abbr
			from fsr_user fu
			inner join fsr_team_managers ftm on ftm.manager_uid = fu.user_guid 
			inner join fsr_teams ft on ft.team_key = ftm.team_key
			where tr.is_lended = true
			and fu.user_id = tr.lended_to
			;

			
			--
			--Added team_key on to player_info as temp hack.			
			insert into temp_roster
			select 
				ft.id as fsr_team_id,
				ft.team_key,		
				null as owner_id,		
				fp.id as player_id,
				fp.player_key, 
				fp.player_name as name, 
				fp.team_abbr as player_team, 	
				(fp.player_info->>'editorial_team_full_name')::text as player_team_full,	
				fp.position,	
				fs.player_points as points,
				(fp.player_info->>'position_type')::text as position_type,
				(fp.player_info->>'url')::text as player_profile_url,
				(fp.player_info->>'primary_position')::text as primary_position ,
				(fp.player_info->'headshot'->>'url') as headshots,
				(fp.player_info->>'uniform_number')::text as uniform_number,
				(l_myTeamId=ft.id) as is_on_team,
				false as is_on_market,
				false as is_borrowed,
				null as borrowed_from,
				null as borrowed_from_team,
				false as is_lended,	
				null as lended_to,
				null as lended_to_team,			
				null as start_date,
				null as return_date,
				null as order_id,
				null as order_type,
				null as borrow_cost
				from fsr_teams ft 
				inner join fsr_player fp on fp.tenant_id = ft.tenant_id 
										and fp.league_key = ft.league_key
										and (fp.player_info->>'team_key')::text = ft.team_key 
				inner join fsr_player_stats fs on fs.player_key = fp.player_key 
									and fs.league_key = ft.league_key 
									and fs.tenant_id = ft.tenant_id				
				where ft.league_key = l_league_key	
				and ft.tenant_id=l_tenant_id	
				and ft.team_key not in ( select distinct team_key from temp_roster )				
			;
				
			update temp_roster tp set 	is_on_market=true,
										order_id = fmf.order_id,
										order_type = fm.order_type
			from fsr_market_offers fmf 
			inner join fsr_market fm on fm.order_id = fmf.order_id
										and fm.order_status = 'open'::order_status_enum
			where fmf.offer_player_key = tp.player_key
			;

			update temp_roster tp set 	borrow_cost=fmb.bid_price,
										order_id = fmf.order_id,
										order_type = fm.order_type
			from fsr_market_offers fmf 
			inner join fsr_market_bids fmb on fmb.order_id = fmf.order_id
										and fmb.bid_status = 'accepted'::fb_status_enum
			inner join fsr_market fm on fm.order_id = fmf.order_id
										and fm.order_status = 'closed'::order_status_enum
			where fmf.offer_player_key = tp.player_key
			and fmf.offer_status = 'accepted'::fb_status_enum
			and tp.is_borrowed 
			;
				
			UPDATE temp_roster tp SET player_stats = ( select jsonb_agg(ttx) from (
			SELECT 	
			sc.stat_id::int,
			case when sc.game_code = 'nfl' then 
				case when sc.stat_name like 'Pass%' then 'Passing'
					when sc.stat_name like 'Int%' then 'Passing'
					when sc.stat_name like 'Rush%' then 'Rushing'
					when sc.stat_name like 'Rec%' then 'Receving'
					when sc.stat_name like 'Fum%' then 'Fum'
					else 'Misc' end 
				when sc.game_code = 'mlb' then sc.stat_info->>'group' 
				else sc.stat_name end 
			as display_category,
			case when sc.game_code = 'mlb' then sc.stat_info->>'name' else sc.stat_name end as stat_name,
			case when sc.stat_abbr='Target' then 'Trgt' else sc.stat_abbr end as stat_abbr,
			(stat_elem->'stat'->>'value') AS stat_value 
			FROM fsr_player_stats fps
			JOIN LATERAL jsonb_array_elements(fps.stats->'player_stats') AS stat_elem ON TRUE
			JOIN fsr_stat_category sc 
			ON sc.stat_id = (stat_elem->'stat'->>'stat_id')::int
			WHERE fps.player_key = tp.player_key
			and sc.game_code = l_game_code
			) ttx );

			insert into temp_team 
			select ft.team_key, 
					ft.team_abbr, 
					ft.team_name, 
					fm.manager_name, 
					(l_myTeamId=ft.id) as is_my_team,
					(select jsonb_agg(ttt) from
						(select * from temp_roster where team_key = ft.team_key) ttt )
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
