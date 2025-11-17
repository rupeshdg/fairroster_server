DROP FUNCTION  IF EXISTS  get_order_bidlist;
--select get_order_bidlist('00000000-0000-0000-0000-000000000102',2,'outright','football');
CREATE OR REPLACE FUNCTION get_order_bidlist (
  in_user_id uuid,
  in_order_id int ,
  in_order_type TEXT ,
  in_game TEXT default null   
)
RETURNS JSONB AS $$
DECLARE
	l_tenant_id uuid;
	l_league_key text;
	l_league_mgr text;
	l_league_info jsonb;
	l_order_info jsonb;
	l_return_obj jsonb;
	l_myTeamId int;
	l_myTeamAbbr text;
	l_isErrMsg text ;
	l_isError boolean := false;
BEGIN

	l_tenant_id = ( select tenant_id from fsr_user where user_id=in_user_id);
	
	l_league_key = ( select league_key from fsr_market where order_id=in_order_id);
 		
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
/*
	--alternate approuch
	select distinct ft.id , ft.team_abbr 
	from fsr_roster fr 
	  inner join fsr_teams ft on ft.team_key = fr.team_key
	where fr.owner_id = in_user_id
	  and ft.league_key = l_league_key
	;
*/
	if ( not l_isError ) then 
			  
		l_league_info = ( select row_to_json(t) from (select 
			fl.league_info->'games'->0->'leagues'->0->>'name' as name ,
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
		

		CREATE TEMP TABLE TEMP_ORDER ON COMMIT DROP AS
			select 
				fm.order_id,
				fmf.offer_id,
				fm.order_type,
				fm.order_status,
				fm.market_type,
				ft.team_abbr as player_team_abbr,
				fp.player_name,
				fp.id as player_id,
				fmf.player_fsrteam_id ,
				fmf.ask_price,
				(case when fmf.start_date is not null and fmf.end_date is not null then
					format_duration_label(fmf.start_date, fmf.end_date, 'w') else '0'
					end) 
				as offer_duration,
				TO_CHAR(fmf.start_date, 'MM-DD-YYYY HH24:MI TZ') 
				as start_date,
				TO_CHAR(fmf.end_date, 'MM-DD-YYYY HH24:MI TZ') 
				as end_date,
				TO_CHAR(fm.order_expiry, 'MM-DD-YYYY HH24:MI') 
				as order_expiry,  
					TO_CHAR(fm.created_at, 'MM-DD-YYYY HH24:MI TZ') 
				as ordered_at ,
				(select count(*) from fsr_market_bids where order_id=fm.order_id and bid_price is not null) 
				as bid_count,
				(l_myTeamId = ft.id)::boolean is_on_team,
				(order_expiry < now() ) as is_expired,
				'{}'::jsonb as bid_list
			from fsr_market fm 
			inner join fsr_market_offers fmf on fmf.order_id = fm.order_id
			inner join fsr_teams ft on ft.id = fmf.player_fsrteam_id
			inner join fsr_player fp on fp.player_key = fmf.offer_player_key and fp.league_key = l_league_key
			where fm.order_id = in_order_id
			and fm.league_key = l_league_key
			and fm.tenant_id = l_tenant_id 
			and fm.order_status = ANY (
									CASE 
										WHEN fm.initiator_id != fm.owner_id 
											AND fm.owner_id = in_user_id 
										THEN ARRAY['open','pending_ack']::order_status_enum[]
										ELSE ARRAY['open']::order_status_enum[]
									END
								)
			and fm.order_type = in_order_type::order_type_enum
			;
/*			
			and ((
					lower(in_order_type) = 'outright' AND fm.order_type = 'outright'::order_type_enum
				)
				OR (
					lower(in_order_type) = 'repo' AND fm.order_type IN ('pvc'::order_type_enum, 'pvp'::order_type_enum)
				))
*/
		
			update TEMP_ORDER tx set bid_list = ( select jsonb_agg(ttt) from ( 	select 
					fmb.bid_id,
					ft.team_abbr as bidder_team, 
					fmb.bid_price,
					TO_CHAR(fmb.bid_at, 'MM-DD-YYYY HH24:MI TZ') as bid_at,
					(fmb.bidder_id=in_user_id)  as is_my_bid,
					( 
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
						where 
						 	fp.league_key = l_league_key
						and fp.tenant_id = l_tenant_id 
						and fp.id = ANY (
											SELECT jsonb_array_elements_text(bid_info->'player_list')::int
											FROM fsr_market_bids
											WHERE order_id = fmb.order_id
											and bid_id = fmb.bid_id
										)

						) tt ) 
					as player_list	
				from fsr_market_bids fmb
				inner join fsr_market fm on fm.order_id = fmb.order_id
				inner join fsr_user fu on fu.user_id = fmb.bidder_id		
				inner join fsr_team_managers ftm on ftm.manager_uid = fu.user_guid
				inner join fsr_teams ft on ft.team_key = ftm.team_key and ft.league_key = fm.league_key
				where fmb.order_id = tx.order_id
				and fmb.bid_status = 'pending'::fb_status_enum
				and fmb.player_fsrteam_id = tx.player_fsrteam_id
				) ttt );
		
		l_order_info = ( select row_to_json(t) from ( select * from TEMP_ORDER ) t );
		
		l_return_obj = ( select row_to_json(x) from (
						select 'success' as status,
							   l_league_info as league_info,
							   l_order_info as order_info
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
