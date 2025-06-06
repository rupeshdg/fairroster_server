DROP FUNCTION  IF EXISTS  post_cash_bid;
-- select post_cash_bid('00000000-0000-0000-0000-000000000101',31, 176, 34, 'outright', 33,ARRAY[208]::int[]);

CREATE OR REPLACE FUNCTION post_cash_bid (
  in_user_id uuid,
  in_order_id int,
  in_player_id int,
  in_player_fsrteam_id int,
  in_order_type text,
  in_bid_price numeric ,
  drop_player_list int[] default null  
)
RETURNS JSONB AS $$
DECLARE	
	l_tenant_id uuid;
	l_league_key text;
	l_bid_id int;
	l_player_key text;
	l_return_obj jsonb;
	l_isError boolean := false;
	l_errMsg text;
BEGIN

	if ( in_user_id is null or 
		( select not(count(*)>0) from fsr_user where user_id=in_user_id)  or
		( select not(count(*)>0) from fsr_league_users where user_id=in_user_id) 
	) then 
		l_errMsg='Invalid user to send trade on Fantasy Repo';
		l_isError=true;
	elsif ( in_order_id is null or 
		( select not(count(*)>0) from fsr_market where order_id=in_order_id)  or
		( select not(count(*)>0) from fsr_market_offers where order_id=in_order_id) 
	) then 
		l_errMsg='Invalid order to bid on Fantasy Repo';
		l_isError=true;
	elsif ( in_player_fsrteam_id is null or 
		( select not(count(*)>0) from fsr_market_offers where  order_id=in_order_id
			and player_fsrteam_id = in_player_fsrteam_id) 
	) then 
		l_errMsg='Invalid Team found on order';
		l_isError=true;
	elsif ( in_player_id is null or 
		( select not(count(*)>0) from fsr_player where id=in_player_id) or
		( select not(count(*)>0) from fsr_teams where id = in_player_fsrteam_id and team_key=(
			select player_info->>'team_key' from fsr_player where id=in_player_id))
	) then 
		l_errMsg='Player not found or not on Team';
		l_isError=true;
	elsif ( not(select enum_value_exists('order_type_enum',in_order_type))
	) then
		l_errMsg='Invalid offer type';
		l_isError=true;
	elsif (  
			(select (order_expiry<now()) from fsr_market where order_id=in_order_id) 
	) then 
		l_errMsg='Order expired.';
		l_isError=true;	
	else 
		l_errMsg='Success';
		l_isError=false;
	end if;
	
	
	l_tenant_id = ( select tenant_id from fsr_user where user_id=in_user_id);
	if ( not l_isError and l_tenant_id is null ) then
		l_errMsg='User not linked with any platform.';
		l_isError=true;	
	end if;
	
	l_league_key = (select ft.league_key from fsr_user fu		
		inner join fsr_team_managers ftm on ftm.manager_uid = fu.user_guid 
		inner join fsr_teams ft on ft.team_key = ftm.team_key 
		where fu.user_id = in_user_id
	);
	
	if ( not l_isError and l_league_key is null ) then
		l_errMsg='User not linked with valid league.';
		l_isError=true;	
	end if;
	
	--Validate the player offer belong to user roster/team
	if ( not l_isError and (select (count(ft.*)>0) from fsr_user fu		
			inner join fsr_team_managers ftm on ftm.manager_uid = fu.user_guid 
			inner join fsr_teams ft on ft.team_key = ftm.team_key 
			inner join fsr_player fp on fp.player_info->>'team_key' = ft.team_key		
			where fu.user_id = in_user_id
			and fp.id= in_player_id ) 
	) then 
			l_errMsg='User can not bid own player.';
			l_isError=true;	
	end if;
		
	if ( not l_isError ) then 	
		
		l_player_key = ( select player_key from fsr_player where id=in_player_id );
		
		INSERT INTO fsr_market_bids ( order_id , player_fsrteam_id, 
										bidder_id, bid_player_key, bid_price, 
										bid_status										
									)
		VALUES (	in_order_id, in_player_fsrteam_id, 
					in_user_id, l_player_key, in_bid_price,
					'pending'::fb_status_enum )
		RETURNING bid_id INTO l_bid_id
		;
		
		
		if ( drop_player_list is not null and (array_length(drop_player_list, 1) > 0 ) ) then
		--raise notice 'drop_player_list :%',drop_player_list;
		--raise notice 'drop_player_list :%',(array_length(drop_player_list, 1));
		
			UPDATE fsr_market_bids
				SET bid_info = jsonb_set(
				COALESCE(bid_info, '{}'),  -- handle null bid_info
				'{drop_player_list}',
				to_jsonb(drop_player_list),
				true  -- create key if it doesn't exist
				)
				WHERE bid_id = l_bid_id;
		end if;

		l_return_obj = ( select row_to_json(x) from (
						select 'success' as status ,
								in_order_id as order_id,
								l_bid_id as bid_id
						) x );
	else 
		l_return_obj = ( select row_to_json(x) from (
				select 'failed' as status,
					   l_errMsg as error	
				) x );
	
	end if;

	raise notice 'l_errMsg %', l_errMsg;	
	RETURN l_return_obj;
	
END;
$$ LANGUAGE plpgsql;
