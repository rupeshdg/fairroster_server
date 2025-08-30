DROP FUNCTION  IF EXISTS  post_player_trade_order;
--select post_player_trade_order('00000000-0000-0000-0000-000000000101','football');
CREATE OR REPLACE FUNCTION post_player_trade_order (
  in_league_key text,
  in_order_by uuid,
  in_team_id int,
  in_player_key text,
  in_player_list int[],
  in_order_type text,  
  in_expiry TIMESTAMPTZ ,
  in_start_date text default null,  
  in_end_date text default null     
)
RETURNS JSONB AS $$
DECLARE	
	l_tenant_id uuid;
	l_league_key text;
	l_order_id int;
	l_offer_id int;
 	l_orderby_type text;
	l_return_obj jsonb;
	l_isError boolean := false;
	l_errMsg text;
BEGIN

	
	if ( in_order_by is null or 
		( select not(count(*)>0) from fsr_user where user_id=in_order_by)  or
		( select not(count(*)>0) from fsr_league_users where user_id=in_order_by) 
	) then 
		l_errMsg='Invalid user to send trade on Fantasy Repo';
		l_isError=true;
    elsif ( in_league_key is null or 
		( select not(count(*)>0) from fsr_leagues where league_key=in_league_key) 
	) then 
		l_errMsg='League not found on Fantasy Repo';
		l_isError=true;
	elsif ( in_team_id is null or 
		( select not(count(*)>0) from fsr_teams where id=in_team_id) 
	) then 
		l_errMsg='Team not found on Fantasy Repo';
		l_isError=true;
	elsif ( in_player_key is null or 
		( select not(count(*)>0) from fsr_player where player_key=in_player_key and league_key=in_league_key) or
		( select not(count(*)>0) from fsr_teams where  team_key=(
			select player_info->>'team_key' from fsr_player where league_key=in_league_key and player_key=in_player_key))
	) then 
		l_errMsg='Player not found or not on Team';
		l_isError=true;
	elsif ( in_player_list is null and not(array_length(in_player_list, 1) > 0)
	) then 
		l_errMsg='Player list not found ';
		l_isError=true;
	elsif ( not(select enum_value_exists('order_type_enum',in_order_type))
	) then
		l_errMsg='Invalid offer type';
		l_isError=true;
	elsif ( in_expiry is null or 
			(select in_expiry < now()) 
	) then 
		l_errMsg='Invalid expiry date';
		l_isError=true;	
	elsif ( in_order_type != 'outright' and (in_start_date is null or 
			(select in_start_date::date < now()::date) ) 
	) then 
		l_errMsg='Invalid start date';
		l_isError=true;	
	elsif ( in_order_type != 'outright' and ( in_end_date is null or 
			(select in_end_date::date < now()::date)) 
	) then 
		l_errMsg='Invalid end date';
		l_isError=true;	
	elsif ( in_order_type != 'outright' and  (in_end_date::date < in_start_date::date) 
	) then 
		l_errMsg='End date can not earlier than start date';
		l_isError=true;	
	else 
		l_errMsg='Success';
		l_isError=false;
	end if;
	
    raise notice 'in_player_list : %',in_player_list;
	
	l_tenant_id = ( select tenant_id from fsr_user where user_id=in_order_by);
	if ( l_tenant_id is null ) then
		l_errMsg='User not linked with any platform.';
		l_isError=true;	
	end if;
	
		
	if ( not l_isError ) then 	

		--Validate the player offer belong to user roster/team
		if ( not l_isError and (select (count(ft.*)>0) from fsr_user fu		
			inner join fsr_team_managers ftm on ftm.manager_uid = fu.user_guid 
			inner join fsr_teams ft on ft.team_key = ftm.team_key 
			inner join fsr_player fp on fp.player_info->>'team_key' = ft.team_key		
			where fu.user_id = in_order_by
			and ft.id = in_team_id
			and fp.id in ( select * FROM unnest(in_player_list)) 
            and ft.league_key = in_league_key
            ) 
		) then 
			l_orderby_type = 'owner';
		else 
			l_orderby_type = 'nonowner';
		end if;

		--raise notice 'in_league_key %', in_league_key;
		INSERT INTO fsr_market (tenant_id , league_key,
								orderby_id , order_type, market_type, orderby_type,
								order_status, order_expiry)
		VALUES ( l_tenant_id, in_league_key,
				in_order_by, in_order_type::order_type_enum, 'player'::market_type_enum,
				l_orderby_type::orderby_type_enum,
				'open'::order_status_enum, in_expiry
				)
		RETURNING order_id INTO l_order_id
		;
	
		if ( in_order_type = 'outright' ) then 
			INSERT INTO fsr_market_offers ( order_id , player_fsrteam_id, 
											offered_by,offer_status,offer_player_key,offer_info
										)
			VALUES (	l_order_id, in_team_id, 
						in_order_by, 'pending'::fb_status_enum ,in_player_key,
						(SELECT jsonb_build_object('player_list', to_jsonb(in_player_list)))
					)
			RETURNING offer_id INTO l_offer_id
			;
		else 
			INSERT INTO fsr_market_offers ( order_id , player_fsrteam_id, 
											offered_by,offer_status,offer_player_key,
											start_date, end_date,		
											offer_info
										)
			VALUES (	l_order_id, in_team_id, 
						in_order_by, 'pending'::fb_status_enum ,in_player_key,
						in_start_date::TIMESTAMPTZ, in_end_date::TIMESTAMPTZ,		
						(SELECT jsonb_build_object('player_list', to_jsonb(in_player_list)))
					)
			RETURNING offer_id INTO l_offer_id
			;
		end if;
		--
		--Update roster to show player on market.
		--
		update fsr_roster set is_on_market=true, updated_at=now()
		where owner_id = in_order_by
		and player_key in ( select player_key from fsr_player where id in  
							( select * FROM unnest(in_player_list)))
        ;
		
		l_return_obj = ( select row_to_json(x) from (
						select 'success' as status ,
								l_order_id as order_id,
								l_offer_id as offer_id
						) x );
	else 
		l_return_obj = ( select row_to_json(x) from (
				select 
					'failed' as status,
					l_errMsg as error							   
				) x );
	
	end if;

	RETURN l_return_obj;
END;
$$ LANGUAGE plpgsql;
