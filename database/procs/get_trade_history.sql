DROP FUNCTION  IF EXISTS  get_trade_history;
--select get_trade_history('00000000-0000-0000-0000-000000000101','football');
CREATE OR REPLACE FUNCTION get_trade_history (
  in_user_id uuid,
  in_game TEXT default null ,
  in_league_key text default null,
  in_season text default null, 
  in_trade_date text default null,
  in_order_type TEXT default null,
  in_trade_end_date text default null 

)
RETURNS JSONB AS $$
DECLARE
	l_tenant_id uuid;
	l_league_key text;
	l_game_code text;
	l_league_mgr text;
	l_league_info jsonb;
	l_trade_info jsonb;
	l_return_obj jsonb;
	l_myTeamId int;
	l_myTeamAbbr text;
	l_isErrMsg text ;
	l_isError boolean := false;
BEGIN
	
	if (( select not (count(*)>0) from fsr_user
			where user_id = in_user_id
		) ) then
		l_isErrMsg = 'Unauthorize access, user is not valid';
		l_isError = true;
	end if;
	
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
		l_isErrMsg = 'No valid League found';
		l_isError = true;
	end if;
	
	select ft.id , ft.team_abbr into l_myTeamId, l_myTeamAbbr 
	from fsr_user fu
	  inner join fsr_team_managers ftm on ftm.manager_uid = fu.user_guid
	  inner join fsr_teams ft on ft.team_key = ftm.team_key
	  where fu.user_id = in_user_id
	  and fu.tenant_id = l_tenant_id
	  and ft.league_key = l_league_key
	;
			
	if ( not l_isError ) then 
			  
		l_league_info = ( select row_to_json(t) from (select 
			(case when upper(fl.league_info->'games'->0->'leagues'->0->>'name') = 'RBC CFG FFBL'
				then 'Fantasy Sports Repo' ELSE fl.league_info->'games'->0->'leagues'->0->>'name' END ) as league_name ,
			fl.league_info->'games'->0->>'code' as game_code ,
			fl.league_info->'games'->0->'leagues'->0->>'season' as season ,
			ftm.manager_name as manager 
		from fsr_leagues fl 
		inner join fsr_league_users flu on flu.league_key = fl.league_key 
									and flu.tenant_id = fl.tenant_id
									and flu.role = 'manager'
		inner join fsr_user fu on fu.user_id = flu.user_id		
		inner join fsr_team_managers ftm on ftm.manager_uid = fu.user_guid
		where fl.league_key = l_league_key
		and fl.tenant_id = l_tenant_id ) t )
		;
		

		CREATE TEMP TABLE TEMP_TRADES ON COMMIT DROP AS
			select 
				ftr.trade_id,
				fm.order_id,
				fm.order_type,
				fm.orderby_type,
				ftf.team_abbr as player_team_abbr,
				null as winner_team_abbr,
				fp.player_name,
				fp.id as player_id,
				fmf.player_fsrteam_id ,
				fmf.ask_price,
				fmb.bid_price,
				(case when fmf.start_date is not null and fmf.end_date is not null then
					format_duration_label(fmf.start_date, fmf.end_date, 'w') else '0'
					end) 
				as offer_duration,
				--TO_CHAR(fmf.start_date, 'MM-DD-YYYY HH24:MI TZ') 
				--as start_date,
				--TO_CHAR(fmf.end_date, 'MM-DD-YYYY HH24:MI TZ') 
				--as end_date,
				TO_CHAR(ftr.trade_ts, 'MM-DD-YYYY HH24:MI TZ') 
				as trade_date,  
					TO_CHAR(fm.created_at, 'MM-DD-YYYY HH24:MI TZ') 
				as ordered_at ,
				(l_myTeamId = ftf.id)::boolean is_on_team,
				'{}'::jsonb as bid_list
			from fsr_trades ftr
			inner join fsr_market fm on fm.order_id = ftr.order_id 
			inner join fsr_market_offers fmf on fmf.order_id = ftr.order_id 
											 and fmf.offer_id = ftr.offer_id
			inner join fsr_market_bids fmb on fmb.order_id = ftr.order_id 
											 and fmb.bid_id = ftr.bid_id
			inner join fsr_teams ftf on ftf.id = fmf.player_fsrteam_id 
										and ftf.league_key = fm.league_key
			inner join fsr_teams ftb on ftb.id = fmb.player_fsrteam_id
										and ftb.league_key = fm.league_key
			inner join fsr_player fp on fp.player_key = fmf.offer_player_key
										and fp.league_key = fm.league_key
			where fm.league_key = l_league_key
			and ftr.trade_status='executed' 
			and fm.order_status = 'closed'::order_status_enum
			and ( case when in_order_type is not null then (fm.order_type = in_order_type::order_type_enum) else true end )
			and ( case when in_trade_date is not null then trade_ts::date = in_trade_date::date 
					else true end )
			and ( case when in_trade_end_date is not null then trade_ts::date < in_trade_end_date::date 
					else true end )
			;
			
			update TEMP_TRADES tx set winner_team_abbr = ft.team_abbr
			from fsr_market_bids fmb
				inner join fsr_user fu on fu.user_id = fmb.bidder_id		
				inner join fsr_team_managers ftm on ftm.manager_uid = fu.user_guid
				inner join fsr_teams ft on ft.team_key = ftm.team_key
			where fmb.order_id = tx.order_id
			and fmb.player_fsrteam_id = tx.player_fsrteam_id
			and fmb.bid_status = 'accepted'::fb_status_enum
			;
				
			update TEMP_TRADES tx set bid_list = ( select jsonb_agg(ttt) from ( 	select 
					ft.team_abbr as bidder_team, 
					fmb.bid_price,
					fmb.bid_status,
					TO_CHAR(fmb.bid_at, 'MM-DD-YYYY HH24:MI TZ') as bid_at		
				from fsr_market_bids fmb
				inner join fsr_user fu on fu.user_id = fmb.bidder_id		
				inner join fsr_team_managers ftm on ftm.manager_uid = fu.user_guid
				inner join fsr_teams ft on ft.team_key = ftm.team_key
				where fmb.order_id = tx.order_id
				and fmb.player_fsrteam_id = tx.player_fsrteam_id
				) ttt );
		
		l_trade_info = ( select jsonb_agg(t) from ( select * from TEMP_TRADES ) t );
		
		l_return_obj = ( select row_to_json(x) from (
						select 'success' as status,
							   l_league_info as league_info,
							   l_trade_info as trade_list
						) x );
	else 
				l_return_obj = ( select row_to_json(x) from (
						select 
							'failed' as status	,
							  l_isErrMsg as error 
						) x );
	end if;
	
	RETURN l_return_obj;
	
END;
$$ LANGUAGE plpgsql;


