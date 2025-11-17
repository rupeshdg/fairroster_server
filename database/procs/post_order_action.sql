DROP FUNCTION  IF EXISTS  post_order_action;
--select post_cancel_order('00000000-0000-0000-0000-000000000101',20, 268, 34, 'outright', 40);
CREATE OR REPLACE FUNCTION post_order_action (
  in_user_id uuid,
  in_order_id  int,
  in_player_key text,
  in_action_type char(1)  --A-Acknowledge , C-Cancel , R-Reject
)
RETURNS JSONB AS $$
DECLARE	
	l_league_key text;
	l_return_obj jsonb;
  l_order_status order_status_enum;
  l_bo_status fb_status_enum;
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
    elsif ( in_player_key is null or 
		( select not(count(*)>0) from fsr_market_offers where offer_player_key=in_player_key) 
	) then 
		l_errMsg='No offer exist for player ';
		l_isError=true;
    else 
		l_errMsg='Success';
		l_isError=false;
	end if;
	
 l_league_key = ( select league_key from fsr_market where order_id=in_order_id);
	
	if ( not l_isError and l_league_key is null ) then
		l_errMsg='User not linked with valid league.';
		l_isError=true;	
	end if;
	
	--Validate the player offer belong to user roster/team
	if ( not l_isError and (select not (count(ft.*)>0) from fsr_user fu		
			inner join fsr_team_managers ftm on ftm.manager_uid = fu.user_guid 
			inner join fsr_teams ft on ft.team_key = ftm.team_key 
			inner join fsr_player fp on fp.player_info->>'team_key' = ft.team_key		
			where fu.user_id = in_user_id
			and fp.player_key= in_player_key ) 
	) then 
			l_errMsg='Player not found on user roster.';
			l_isError=true;	
	end if;
		
	if ( not l_isError ) then 	

        if ( upper(in_action_type) = 'A') then
          l_order_status = 'open'::order_status_enum;
        elsif ( upper(in_action_type) = 'C') then
          l_order_status = 'canceled'::order_status_enum;
          l_bo_status = 'canceled'::fb_status_enum;
        elsif ( upper(in_action_type) = 'R') then
          l_order_status = 'rejected'::order_status_enum;
          l_bo_status = 'rejected'::fb_status_enum;
        end if; 
		
        IF ( upper(in_action_type) = 'A' ) then

            update fsr_market fm set order_status=l_order_status, updated_at=now()
            from fsr_market_offers fmf
            where fm.order_id = in_order_id
            and fmf.offer_status = 'pending'::fb_status_enum
            and fmf.offer_player_key = in_player_key
            and fmf.order_id = fm.order_id
            and fm.order_status = 'pending_ack'::order_status_enum
            ;

        END IF;
        --
        -- Cancel all bids
        --
        IF ( upper(in_action_type) = 'C' OR upper(in_action_type) = 'R'  ) then
            
            if ( ( select (count(fmb.*)>0) 
                    from fsr_market_bids fmb
                    inner join fsr_market_offers fmf on fmf.order_id = fmb.order_id
                    where fmf.order_id = in_order_id
                    and fmf.offer_status = 'pending'::fb_status_enum
                    and fmf.offer_player_key = in_player_key
                    and fmb.bid_status = 'pending'::fb_status_enum
                ) 
            ) then 
                update fsr_market_bids fmb set bid_status=l_bo_status, updated_at=now()
                from fsr_market_offers fmf
                where fmf.order_id = in_order_id
                and fmf.offer_status = 'pending'::fb_status_enum
                and fmf.offer_player_key = in_player_key
                and fmb.order_id = fmf.order_id
                and fmb.bid_status = 'pending'::fb_status_enum
                ;
            end if;
        --
        --Pull from the market
        --
            update fsr_market fm set order_status=l_order_status, updated_at=now()
            from fsr_market_offers fmf
            where fm.order_id = in_order_id
            and fmf.offer_status = 'pending'::fb_status_enum
            and fmf.offer_player_key = in_player_key
            and fmf.order_id = fm.order_id
            and ( fm.order_status = 'open'::order_status_enum OR 
                  fm.order_status = 'pending_ack'::order_status_enum )
            ;

        --
        -- update roster
        --        
            update fsr_roster fr set is_on_market=false , updated_at=now()
            from fsr_market_offers fmf
            inner join fsr_market fm on fm.order_id = fmf.order_id
            where fmf.order_id = in_order_id
            and fmf.offer_status = 'pending'::fb_status_enum
            and case when fm.market_type = 'cash'::market_type_enum then (fmf.offer_player_key = in_player_key)
                          else fmf.offer_player_key in (
                            select player_key from fsr_player
                            where id = ANY (
                                SELECT jsonb_array_elements_text(fmf.offer_info->'player_list')::int
                              )
                            ) end
            and fr.owner_id = fmf.offered_by
        ;
        

        --
        --Cancel Offer
        --
            update fsr_market_offers set offer_status=l_bo_status, updated_at=now()
            where order_id = in_order_id
            and offer_status = 'pending'::fb_status_enum
            and offer_player_key = in_player_key
            ;

        END IF;
        
		l_return_obj = ( select row_to_json(x) from (
						select 'success' as status 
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
