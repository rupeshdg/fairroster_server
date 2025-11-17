DROP FUNCTION  IF EXISTS  post_repo_order;
--select post_repo_order('00000000-0000-0000-0000-000000000101','football');
CREATE OR REPLACE FUNCTION post_repo_order (
  in_initiator_id uuid,
  in_owner_id uuid,
  in_team_id int,
  in_player_key text,
  in_order_type text,
  in_ask_price numeric,
  in_start_date text,  
  in_end_date text,  
  in_expiry TIMESTAMPTZ     
)
RETURNS JSONB AS $$
DECLARE	
	l_tenant_id uuid;
	l_league_key text;
	l_order_id int;
	l_offer_id int;
	l_bid_id int;
	l_return_obj jsonb;
	l_isError boolean := false;
	l_errMsg text;
BEGIN
	
	l_tenant_id = ( select tenant_id from fsr_user where user_id=in_initiator_id);
	if ( l_tenant_id is null ) then
		l_errMsg='User not linked with any platform.';
		l_isError=true;	
	end if;
		
	l_league_key = ( select league_key from fsr_roster 
					 where player_key = in_player_key
					 and team_key = ( select team_key from fsr_teams where id=in_team_id) 
					);
 
 	if ( l_league_key is null ) then
		l_errMsg='User not linked with valid league.';
		l_isError=true;	
	end if;
	
	if ( in_initiator_id is null or 
		( select not(count(*)>0) from fsr_user where user_id=in_initiator_id)  or
		( select not(count(*)>0) from fsr_league_users where user_id=in_initiator_id) 
	) then 
		l_errMsg='Invalid user to send trade on Fantasy Repo';
		l_isError=true;
	elsif ( in_owner_id is null or 
		( select not(count(*)>0) from fsr_user where user_id=in_owner_id)  or
		( select not(count(*)>0) from fsr_league_users where user_id=in_owner_id) 
	) then 
		l_errMsg='Invalid user to send offer on Fantasy Repo';
		l_isError=true;
	elsif ( in_team_id is null or 
		( select not(count(*)>0) from fsr_teams where id=in_team_id) 
	) then 
		l_errMsg='Team not found on Fantasy Repo';
		l_isError=true;
	elsif ( in_player_key is null or 
		( select not(count(*)>0) from fsr_player where player_key=in_player_key and league_key=l_league_key) or
		( select not(count(*)>0) from fsr_teams where  team_key=(
			select player_info->>'team_key' from fsr_player where league_key=l_league_key and player_key=in_player_key))
	) then 	
		l_errMsg='Player not found or not on Team';
		l_isError=true;
	elsif ( not(select enum_value_exists('order_type_enum',in_order_type))
	) then
		l_errMsg='Invalid offer type';
		l_isError=true;
	elsif ( in_expiry is null or 
			(select in_expiry::date < now()::date) 
	) then 
		l_errMsg='Invalid expiry date';
		l_isError=true;	
	elsif ( in_start_date is null or 
			(select in_start_date::date < now()::date) 
	) then 
		l_errMsg='Invalid start date';
		l_isError=true;	
	elsif ( in_end_date is null or 
			(select in_end_date::date < now()::date) 
	) then 
		l_errMsg='Invalid end date';
		l_isError=true;	
	elsif ( in_end_date::date < in_start_date::date 
	) then 
		l_errMsg='End date can not earlier than start date';
		l_isError=true;	
	else 
		l_errMsg='Success';
		l_isError=false;
	end if;
	
	
	
		
	if ( not l_isError ) then 	

		--raise notice 'l_league_key %', l_league_key;
		INSERT INTO fsr_market (tenant_id , league_key,
								initiator_id , owner_id, order_type,
								order_status, order_expiry)
		VALUES ( l_tenant_id, l_league_key,
				in_initiator_id, in_owner_id, in_order_type::order_type_enum, 
				(case when (in_initiator_id != in_owner_id) then 'pending_ack'::order_status_enum
					else 'open'::order_status_enum end ), 
				in_expiry
				)
		RETURNING order_id INTO l_order_id
		;
	
		INSERT INTO fsr_market_offers ( order_id , player_fsrteam_id, 
										offered_by,  offer_player_key,  
										offer_status, start_date, end_date										
									)
		VALUES (	l_order_id, in_team_id, 
					in_initiator_id, in_player_key,
					'pending'::fb_status_enum,
					in_start_date::TIMESTAMPTZ, in_end_date::TIMESTAMPTZ					)
		RETURNING offer_id INTO l_offer_id
		;

		if ( in_initiator_id != in_owner_id ) then
		
			update fsr_market_offers set offered_to = in_owner_id where offer_id = l_offer_id;
		
			INSERT INTO fsr_market_bids ( order_id , player_fsrteam_id, 
										bidder_id, bid_player_key, bid_price, 
										bid_status										
									)
			VALUES (	l_order_id, in_team_id, 
						in_initiator_id, in_player_key, in_ask_price,
						'pending'::fb_status_enum )
			RETURNING bid_id INTO l_bid_id
			;

			--
			--Update roster to show player on market.
			--
			update fsr_roster set is_on_market=true, updated_at=now()
			where owner_id = in_owner_id
			and player_key = in_player_key
			;
		else 
			update fsr_market_offers set ask_price = in_ask_price where offer_id = l_offer_id;
			--
			--Update roster to show player on market.
			--
			update fsr_roster set is_on_market=true, updated_at=now()
			where owner_id = in_initiator_id
			and player_key = in_player_key
			;
		end if;
		
		
		l_return_obj = ( select row_to_json(x) from (
						select 'success' as status ,
								l_order_id as order_id,
								l_offer_id as offer_id
						) x );
	else 
		l_return_obj = ( select row_to_json(x) from (
				select 'failed' as status , l_errMsg as error							   
				) x );
	
	end if;

	RETURN l_return_obj;
END;
$$ LANGUAGE plpgsql;
