DROP FUNCTION  IF EXISTS  post_autoreturn_engine;
--select post_autoreturn_engine('00000000-0000-0000-0000-000000000003','football','2025-06-01 00:01:00');
CREATE OR REPLACE FUNCTION post_autoreturn_engine (
  in_user_id uuid,
  in_game TEXT default null,
  in_repo_return text default null,
  in_order_type TEXT default null,
  in_order_id int default null 
)
RETURNS JSONB AS $$
DECLARE
	l_returnDts timestamptz;
	l_returnList RECORD;
	l_returnCount numeric;
	l_return_obj jsonb;
	l_isErrMsg text ;
	l_isError boolean := false;
BEGIN
	
	if( in_repo_return is null ) then
		l_returnDts = now();
	else
		l_returnDts = in_repo_return::timestamptz;
	end if;
	
    raise notice 'l_returnDts : %',l_returnDts;

	if (( select not (count(*)>0) from fsr_user
			where user_id = in_user_id
			and role = 'admin'::user_role_enum) ) then
		l_isErrMsg = 'Unauthorize access, user is not admin';
		l_isError = true;
	end if;
	
	if ( not l_isError ) then 
		CREATE TEMP TABLE temp_return_offers ON COMMIT DROP AS
				select fm.tenant_id, fm.league_key, fm.order_id, fm.order_type, fm.orderby_type,
                        fmf.offer_id, fmf.offered_by as lended_by, 
                        fmf.offer_player_key as player_key, fmf.end_date as return_date,
                        fmb.bid_id, fmb.bidder_id as borrowed_by,
                        ftr.trade_id
				from fsr_market_offers fmf
                inner join fsr_market fm  on fm.order_id = fmf.order_id
                inner join fsr_market_bids fmb  on fmb.order_id = fmf.order_id
                inner join fsr_trades ftr on ftr.order_id = fm.order_id 
				where fmf.offer_status = 'accepted'::fb_status_enum
				and fmf.end_date < l_returnDts
                and fm.order_status = 'closed'::order_status_enum
                and fmb.bid_status = 'accepted'::fb_status_enum
                and ftr.trade_status = 'executed'::trade_status_enum  
                and fm.order_type != 'outright'::order_type_enum
				and ( case when  in_order_type is not null then fm.order_type = in_order_type::order_type_enum else true end)
				and ( case when  in_order_id is not null then fm.order_id = in_order_id else true end)
		;	
		  
		l_returnCount = ( select count(*) from temp_return_offers );
		raise notice 'l_returnCount %',l_returnCount;
        raise notice 'l_return order %', ( select jsonb_agg(t) from ( select order_id from temp_return_offers )t);

		if ( not (l_returnCount > 0) ) then
			l_isErrMsg = 'No returnable offers found';
		    l_isError = true;
		end if;
	end if;
	
	if ( not l_isError ) then 
		
		FOR l_returnList IN SELECT order_id, 
                        offer_id, lended_by, 
                        player_key, return_date,
                        bid_id, borrowed_by , trade_id
            FROM temp_return_offers  LOOP

			RAISE NOTICE 'Processing return offer: % ', l_returnList.order_id;
			
            update fsr_trades  set trade_status = 'returned'::trade_status_enum , 
                                            rr_date=now(), 
                                            updated_at=now()
			where trade_id = l_returnList.trade_id
            and   bid_id = l_returnList.bid_id
            and offer_id = l_returnList.offer_id
			;
            
            update fsr_repo_roster set is_lended = false , 
                                    updated_at=now()
			where owner_id = l_returnList.lended_by
            and   player_key = l_returnList.player_key
          	;

            update fsr_repo_roster set is_borrowed = false , 
                                    updated_at=now()
			where owner_id = l_returnList.borrowed_by
            and   player_key = l_returnList.player_key
          	;
			
		END LOOP;
		
		l_return_obj = ( select row_to_json(x) from (
						select 'success' as status,
							   l_returnCount as return_trades							   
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
