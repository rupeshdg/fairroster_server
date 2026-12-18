DROP FUNCTION  IF EXISTS  get_market;
--select get_market('00000000-0000-0000-0000-000000000102','football','outright', '461.l.10001' , '2025');
--select get_market('00000000-0000-0000-0000-000000000104','football','outright', '461.l.10003' , '2025');
CREATE OR REPLACE FUNCTION get_market (
  in_user_id uuid,
  in_game TEXT default null,
  in_mkttype TEXT default 'repo',
  in_league_key text default null,
  in_season text default null     
)
RETURNS JSONB AS $$
DECLARE
	l_tenant_id uuid;
	l_league_key text;
	l_game_code text;
	l_league_mgr text;
	l_league_info jsonb;
	l_market_list jsonb;
	l_expiryTime text;
	l_return_obj jsonb;
	l_myTeamId int;
	l_isError boolean := false;
BEGIN

	l_tenant_id = ( select tenant_id from fsr_user where user_id=in_user_id);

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

	raise notice 'l_tenant_id %', l_tenant_id;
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
			team_name text,
			manager text 
		) ON COMMIT DROP;
		
			  
		l_league_info = ( select row_to_json(t) from (select 
			(case when upper(fl.league_info->'games'->0->'leagues'->0->>'name') = 'RBC CFG FFBL'
				then 'Fantasy Sports Repo' ELSE fl.league_info->'games'->0->'leagues'->0->>'name' END ) as name ,
			fl.league_info->'games'->0->'leagues'->0->>'season' as season ,
			ftm.manager_name as manager 
		from fsr_leagues fl 
		inner join fsr_league_users flu on flu.league_key = fl.league_key 
									and flu.tenant_id = fl.tenant_id
		inner join fsr_user fu on fu.user_id = flu.user_id	and fu.tenant_id = fl.tenant_id	
		inner join fsr_teams ft on ft.league_key = fl.league_key	
		inner join fsr_team_managers ftm on ftm.manager_uid = fu.user_guid and ftm.team_key = ft.team_key
		where fl.league_key = l_league_key
		and fl.tenant_id = l_tenant_id
		and fu.user_id = in_user_id ) t )
		;
		
		l_expiryTime = ( select distinct 
                (fl.league_settings->>'order_expiry_time')		
			from fsr_leagues fl 
			inner join fsr_games fs on fs.tenant_id = fl.tenant_id
									and lower(fs.game_info->>'code') = lower(league_info->'games'->0->>'code')
			where fl.league_key = l_league_key
			and fl.tenant_id = l_tenant_id
		);


		CREATE TEMP TABLE TEMP_MARKET ON COMMIT DROP AS
			select 
				fm.order_id,
				fm.order_type,
				fm.market_type,
				fm.initiator_id,
				fm.order_status,
				ft.team_abbr, -- this is player team abbr
				fp.player_name,
				fp.id as player_id,
				fmf.player_fsrteam_id ,
				fmf.ask_price,
					(case when (select (count(*)>0) from fsr_market_bids where order_id=fm.order_id 
															and bid_price is not null) 
									then ( select max(bid_price) 
											from fsr_market_bids 
											where order_id=fm.order_id 
											and bid_status = 'pending'::fb_status_enum
											and bid_price is not null) 
									else null end )
				as best_bid,
					(select count(*) from fsr_market_bids where order_id=fm.order_id 
															and (case when fm.market_type = 'cash'::market_type_enum 
																	then bid_price is not null 
																else true end )
															and bid_status = 'pending'::fb_status_enum ) 
				as bid_count,
					(case when (select (count(*)>0) from fsr_market_bids where order_id=fm.order_id 
																	and bid_price is not null) 
																then ( SELECT TO_CHAR(MAX(bid_at), 'MM-DD-YYYY HH24:MI TZ') AS max_offer_time 
																FROM fsr_market_bids 
																where order_id=fm.order_id 
																and bid_status = 'pending'::fb_status_enum
																and bid_price is not null) 
																else NULL end ) 
				as last_bid_at ,
				(case when fmf.start_date is not null and fmf.end_date is not null then
					format_duration_label(fmf.start_date, fmf.end_date, 'w') else '0'
					end) 
				as offer_duration,
				TO_CHAR(fmf.start_date, 'MM-DD-YYYY HH24:MI TZ') 
				as start_date,
				TO_CHAR(fmf.end_date, 'MM-DD-YYYY HH24:MI TZ') 
				as end_date,
					TO_CHAR(fm.order_expiry, 'MM-DD-YYYY HH24:MI TZ')
				as order_expiry,  
					TO_CHAR(fm.created_at, 'MM-DD-YYYY HH24:MI TZ') 
				as ordered_at ,
				(l_myTeamId = ft.id)::boolean is_on_team,
				'{}'::jsonb as player_info,
				'{}'::jsonb as player_list,
				'{}'::jsonb as bid_player_list,
				null as inititor_abbr
			from fsr_market fm 
			inner join fsr_market_offers fmf on fmf.order_id = fm.order_id
			inner join fsr_teams ft on ft.id = fmf.player_fsrteam_id 
			inner join fsr_player fp on fp.player_key = fmf.offer_player_key
			where  fp.league_key = l_league_key
			and fp.tenant_id = l_tenant_id
			and fm.order_status = ANY (
									CASE 
										WHEN fm.initiator_id != fm.owner_id 
											AND fm.owner_id = in_user_id 
										THEN ARRAY['open','pending_ack']::order_status_enum[]
										ELSE ARRAY['open']::order_status_enum[]
									END
								)
			
			and ((
					lower(in_mkttype) = 'outright' AND fm.order_type = 'outright'::order_type_enum
				)
				OR (
					lower(in_mkttype) = 'repo' AND fm.order_type IN ('pvc'::order_type_enum, 'pvp'::order_type_enum)
				))
			;
			
			update TEMP_MARKET tx set inititor_abbr = ( select team_abbr from fsr_teams
				where team_key = ( select distinct team_key from fsr_roster 
									where owner_id = tx.initiator_id
									and league_key = l_league_key
									limit 1) )
			;

			update TEMP_MARKET tx set player_info = ( select row_to_json(t) from ( 	select 
					(case when tx.is_on_team then false else true end) as is_accepting_bid ,
					tx.is_on_team,
					true as is_on_market,
					tx.player_id,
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
					(fp.player_info->>'uniform_number')::text as uniform_number		
				from fsr_player fp
				inner join fsr_player_stats fs on fs.player_key = fp.player_key 
												and fs.league_key = fp.league_key 
												and fs.tenant_id = fp.tenant_id
				where fp.id = tx.player_id
				and fp.league_key = l_league_key
				and fp.tenant_id = l_tenant_id 
				) t );

			update TEMP_MARKET tx set player_list = ( select jsonb_agg(tt) from ( 	select 
					(case when tx.is_on_team then false else true end) as is_accepting_bid ,
					tx.is_on_team,
					true as is_on_offer,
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
					(fp.player_info->>'uniform_number')::text as uniform_number		
				from fsr_player fp
				inner join fsr_player_stats fs on fs.player_key = fp.player_key 
												 and fs.league_key = fp.league_key 
												 and fs.tenant_id = fp.tenant_id
				where tx.market_type = 'player'::market_type_enum
				AND fp.id = ANY (
									SELECT jsonb_array_elements_text(offer_info->'player_list')::int
									FROM fsr_market_offers
									WHERE order_id = tx.order_id
								)
				and fp.league_key = l_league_key
				and fp.tenant_id = l_tenant_id 
				) tt );

				update TEMP_MARKET tx set bid_player_list = ( 
						select jsonb_agg(tt) from ( 	
							select 
							true as is_on_bid,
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
							(fp.player_info->>'uniform_number')::text as uniform_number		
						from fsr_player fp
						inner join fsr_player_stats fs on fs.player_key = fp.player_key 
											and fs.league_key = fp.league_key 
											and fs.tenant_id = fp.tenant_id
						where fp.id = ANY (
											SELECT jsonb_array_elements_text(bid_info->'player_list')::int
											FROM fsr_market_bids
											WHERE order_id = tx.order_id
											and bid_status = 'pending'::fb_status_enum
											order by bid_at desc limit 1
										)										
						and fp.league_key = l_league_key
						and fp.tenant_id = l_tenant_id 
						) tt ) ;

		l_market_list = ( select jsonb_agg(t) from ( select * from TEMP_MARKET ) t );
		
		l_return_obj = ( select row_to_json(x) from (
						select 'success' as status,
							   l_league_info as league_info,
							   l_market_list as order_list
						) x );
	else 
				l_return_obj = ( select row_to_json(x) from (
						select 'failed' as status							   
						) x );
	end if;
	
	RETURN l_return_obj;
	
END;
$$ LANGUAGE plpgsql;
