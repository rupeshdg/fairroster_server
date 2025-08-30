DROP FUNCTION  IF EXISTS  getUserRoster;
--select getUserRoster('yahoo','00000000-0000-0000-0000-000000000101','football');
--select getUserRoster('yahoo','00000000-0000-0000-0000-000000000102','football','461.l.10001','2025');
CREATE OR REPLACE FUNCTION getUserRoster (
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
	l_team_mgr text;
	l_league_mgr text;
	l_league_info jsonb;
	l_team_info jsonb;
	l_player_list jsonb;
	l_return_obj jsonb;
	l_isError boolean := false;
BEGIN

	l_tenant_id = ( select tenant_id from fsr_tenant where code = in_tenant_code);	
		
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
	
	if ( not l_isError ) then 
		select ftm.manager_name, ftm.team_key into l_team_mgr, l_team_key
		from fsr_team_managers ftm 
		inner join fsr_teams ft on ft.team_key = ftm.team_key
			where ftm.tenant_id=l_tenant_id
			and ft.league_key = l_league_key
			and ftm.manager_uid = ( select user_guid 
								from fsr_user 
								where user_id=in_user_id)
		;
/*		
		l_league_mgr = ( select manager_name from fsr_team_managers fm
						inner join fsr_leagues fl on fl.tenant_id = fm.tenant_id
												  and (fl.league_info->>'guid')::text = fm.manager_uid 
						where fm.tenant_id=l_tenant_id
						and fl.league_key = l_league_key
					  );
*/		

		l_league_mgr = ( select	ftm.manager_name as manager 
				from fsr_leagues fl 
				inner join fsr_league_users flu on flu.league_key = fl.league_key 
											and flu.tenant_id = fl.tenant_id
											and flu.role = 'manager'
				inner join fsr_user fu on fu.user_id = flu.user_id		
				inner join fsr_team_managers ftm on ftm.manager_uid = fu.user_guid
				where fl.league_key = l_league_key
				and fl.tenant_id = l_tenant_id )
		;
		
		-- Create temporary table
		CREATE TEMP TABLE temp_team (
			team_key text,
			team_name text,
			manager text 
		) ON COMMIT DROP;

		l_league_info = ( select row_to_json(t) from ( select league_key ,
			id as league_id ,
			(case when upper(league_info->'games'->0->'leagues'->0->>'name') = 'RBC CFG FFBL'
						then 'Fantasy Sports Repo' ELSE league_info->'games'->0->'leagues'->0->>'name' END ) as league_name ,
			league_info->'games'->0->>'name' as name ,
			league_info->'games'->0->>'season' as season ,
			l_league_mgr as manager  ,			
			league_info->'games'->0->>'code' game_code ,
			league_info->'games'->0->>'url' as url ,
			fs.game_settings,
			fl.league_settings
		from fsr_leagues fl 
		--inner join fsr_game_settings fs on fs.tenant_id = fl.tenant_id
		--								  and fs.game_code = lower(league_info->'games'->0->>'code')
		inner join fsr_games fs on fs.tenant_id = fl.tenant_id
									and lower(fs.game_info->>'code') = lower(league_info->'games'->0->>'code')
									and case when in_season is not null then fs.game_info->>'season'=in_season else true end
		where fl.league_key = l_league_key
		and fl.tenant_id = l_tenant_id
		) t ) ;

		insert into temp_team 
		 select team_key, team_name, null
		 from fsr_teams
		 where tenant_id=l_tenant_id
		 and team_key=l_team_key	
		;
		update temp_team set manager = ( 
			select manager_name from fsr_team_managers 
			where tenant_id=l_tenant_id
			and team_key=l_team_key	
			limit 1
		);
		
		l_team_info = ( select jsonb_agg(tt) from ( select * from temp_team ) tt );
		

		CREATE TEMP TABLE temp_roster ON COMMIT DROP AS
			select 
				ft.id as fsr_team_id,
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
				true as is_on_team,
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
											 and fs.league_key = fp.league_key 
											 and fs.tenant_id = fu.tenant_id
			inner join fsr_teams ft on ft.team_key = fr.team_key 
									and ft.league_key = fr.league_key 
									and ft.tenant_id = fu.tenant_id
			left join fsr_repo_roster frr on frr.owner_id = fr.owner_id 
											and frr.player_key = fr.player_key 
											and frr.is_lended
											and frr.start_date::date < now()::date
											and frr.return_date::date > now()::date
			where fr.owner_id = in_user_id
			and fr.league_key = l_league_key
			and fr.team_key = l_team_key
			and frr.player_key is null 
			union
			select 
				ft.id as fsr_team_id,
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
				true as is_on_team,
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
			inner join fsr_player fp on fp.player_key = fr.player_key 
										and fp.league_key = fr.league_key
			inner join fsr_player_stats fs on fs.player_key = fp.player_key 
											 and fs.league_key = fp.league_key 
											 and fs.tenant_id = fu.tenant_id
			inner join fsr_teams ft on ft.team_key = fr.team_key 
									and ft.league_key = fr.league_key 
									and ft.tenant_id = fu.tenant_id
			where fr.owner_id = in_user_id
			and fr.league_key = l_league_key
			and fr.team_key = l_team_key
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
		and fm.market_type = 'cash'::market_type_enum
		and tp.is_borrowed 
		;

		UPDATE temp_roster tp SET borrow_cost = sub.bid_price,
			order_id = sub.order_id,
			order_type = sub.order_type
		FROM (
		SELECT 
			fmb.bid_price,
			fmb.bid_id,
			fmb.order_id,
			fm.order_type,
			fp.player_key
		FROM fsr_market_offers fmf 
		INNER JOIN fsr_market_bids fmb 
			ON fmb.order_id = fmf.order_id
			AND fmb.bid_status = 'accepted'::fb_status_enum
		INNER JOIN fsr_market fm 
			ON fm.order_id = fmf.order_id
			AND fm.order_status = 'closed'::order_status_enum
		INNER JOIN fsr_player fp 
			ON fp.id = ANY (
			SELECT jsonb_array_elements_text(bid_info->'player_list')::int
			FROM fsr_market_bids
			WHERE order_id = fmb.order_id AND bid_id = fmb.bid_id
			)
		WHERE fmf.offer_status = 'accepted'::fb_status_enum
			AND fm.market_type = 'player'::market_type_enum
		) AS sub
		WHERE tp.player_key = sub.player_key
		AND tp.is_borrowed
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

		l_player_list= ( select jsonb_agg(ttt) from ( select * from temp_roster ) ttt );
		
		l_return_obj = ( select row_to_json(x) from (
						select 'success' as status,
							   l_team_mgr as manager ,
							   l_league_info as league_info,
							   l_team_info as team_info,
							   l_player_list as player_list
						) x );
	else 
				l_return_obj = ( select row_to_json(x) from (
						select 'failed' as status							   
						) x );
	end if;
	
	RETURN l_return_obj;
	
END;
$$ LANGUAGE plpgsql;
