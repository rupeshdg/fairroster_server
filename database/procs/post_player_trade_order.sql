DROP FUNCTION  IF EXISTS  post_player_trade_order;
--select post_player_trade_order('00000000-0000-0000-0000-000000000101','football');
CREATE OR REPLACE FUNCTION post_player_trade_order (
  in_league_key text,
  in_initiator_id uuid,
  in_owner_id uuid,
  in_team_id int,
  in_player_key text,
  in_player_list int[],
  in_order_type text,  
  in_expiry TIMESTAMPTZ ,
  in_start_date text default null,  
  in_end_date text default null,
  borrow_player_list int[] default null,
  drop_player_list int[] default null           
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
    raise notice 'borrow_player_list : %',borrow_player_list;
	


	l_tenant_id = ( select tenant_id from fsr_user where user_id=in_initiator_id);
	if ( l_tenant_id is null ) then
		l_errMsg='User not linked with any platform.';
		l_isError=true;	
	end if;
	
		
	if ( not l_isError ) then 	

		--raise notice 'in_league_key %', in_league_key;
		INSERT INTO fsr_market (tenant_id , league_key,
								initiator_id , owner_id, order_type, market_type,
								order_status, order_expiry)
		VALUES ( l_tenant_id, in_league_key,
				in_initiator_id, in_owner_id, in_order_type::order_type_enum, 'player'::market_type_enum,
				(case when (in_initiator_id != in_owner_id) then 'pending_ack'::order_status_enum
					else 'open'::order_status_enum end ),  
				in_expiry
				)
		RETURNING order_id INTO l_order_id
		;
	
		if ( in_order_type = 'outright' ) then 
			INSERT INTO fsr_market_offers ( order_id , player_fsrteam_id, 
											offered_by, offer_status,
											offer_player_key , offer_info
										)
			VALUES (	l_order_id, in_team_id, 
						in_initiator_id, 'pending'::fb_status_enum ,
						in_player_key ,
						(SELECT jsonb_build_object('player_list', to_jsonb(in_player_list)))						
					)
			RETURNING offer_id INTO l_offer_id
			;
		else 
			INSERT INTO fsr_market_offers ( order_id , player_fsrteam_id, 
											offered_by,  offer_status, offer_player_key,
											start_date, end_date, offer_info
										)
			VALUES (	l_order_id, in_team_id, 
						in_initiator_id, 'pending'::fb_status_enum ,in_player_key,
						in_start_date::TIMESTAMPTZ, in_end_date::TIMESTAMPTZ,
						(SELECT jsonb_build_object('player_list', to_jsonb(in_player_list)))
					)
			RETURNING offer_id INTO l_offer_id
			;
			 
			
		end if;

		if ( in_initiator_id != in_owner_id ) then
		
			update fsr_market_offers set offered_to = in_owner_id where offer_id = l_offer_id;
		
			INSERT INTO fsr_market_bids ( order_id , player_fsrteam_id, 
										bidder_id,  
										bid_status , bid_info										
									)
			VALUES (	l_order_id, in_team_id, 
						in_initiator_id,'pending'::fb_status_enum,
						(SELECT jsonb_build_object('player_list', to_jsonb(in_player_list))) 
					)
			RETURNING bid_id INTO l_bid_id
			;

			if ( borrow_player_list is not null ) then
				update fsr_market_offers set offer_info = (SELECT jsonb_build_object('player_list', to_jsonb(borrow_player_list))) 
				where offer_id = l_offer_id;

				--Put player on market even if offer pending_ack 
				--That way the player will be highlighted on roster 
				update fsr_roster set is_on_market=true, updated_at=now()
				where owner_id = in_owner_id
				and player_key in ( select player_key from fsr_player where id in  
									( select * FROM unnest(borrow_player_list)))
				;
				
			end if;

			if ( drop_player_list is not null and (array_length(drop_player_list, 1) > 0 ) ) then
				UPDATE fsr_market_bids
					SET bid_info = jsonb_set(
					COALESCE(bid_info, '{}'),  -- handle null bid_info
					'{drop_player_list}',
					to_jsonb(drop_player_list),
					true  -- create key if it doesn't exist
					)
					WHERE bid_id = l_bid_id;
			end if;
						
		else 
			update fsr_market_offers set offer_info = (SELECT jsonb_build_object('player_list', to_jsonb(in_player_list))) 
			where offer_id = l_offer_id;
			
		end if;
		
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
