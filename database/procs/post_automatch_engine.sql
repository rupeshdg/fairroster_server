DROP FUNCTION  IF EXISTS  post_automatch_engine;
--select post_automatch_engine('00000000-0000-0000-0000-000000000003','2025-05-17 00:01:00');
CREATE OR REPLACE FUNCTION post_automatch_engine (
  in_user_id uuid,
  in_game TEXT default null,
  in_order_expiry text default null,
  in_order_type TEXT default null,
  in_order_id int default null 
)
RETURNS JSONB AS $$
DECLARE
	l_expiryDts timestamptz;
	l_orderList RECORD;
	l_orderCount numeric;
	l_orderStatus text;
	l_bfStatus text;
	l_acceptedOffer int;
	l_acceptedBid int;
	l_tradeId int;
	l_rowCount numeric;
	l_bidCount numeric;
	l_return_obj jsonb;
	l_isErrMsg text ;
	l_isError boolean := false;
BEGIN
	
	if( in_order_expiry is null ) then
		l_expiryDts = now();
	else
		l_expiryDts = in_order_expiry::timestamptz;
	end if;
	
	if (( select not (count(*)>0) from fsr_user
			where user_id = in_user_id
			and role = 'admin'::user_role_enum) ) then
		l_isErrMsg = 'Unauthorize access, user is not admin';
		l_isError = true;
	end if;
	
	if ( not l_isError ) then 
		CREATE TEMP TABLE temp_orders ON COMMIT DROP AS
				select order_id from fsr_market 
				where order_status = 'open'::order_status_enum
				and order_expiry < l_expiryDts
				and ( case when  in_order_type is not null then order_type = in_order_type::order_type_enum else true end)
				and ( case when  in_order_id is not null then order_id = in_order_id else true end)
		;	
		  
		l_orderCount = ( select count(*) from temp_orders );	
		
		raise notice 'l_orderCount %',l_orderCount;
	
		if ( not (l_orderCount > 0) ) then
			l_isErrMsg = 'No expiring offers found';
		l_isError = true;
		end if;
	end if;
	
	if ( not l_isError ) then 
		
		FOR l_orderList IN SELECT order_id FROM temp_orders  LOOP
			RAISE NOTICE 'Processing order: % ', l_orderList.order_id;
			
			l_bidCount = ( select count(fmb.*) from fsr_market_bids fmb
							inner join fsr_market fm on fm.order_id = fmb.order_id
							inner join fsr_market_offers fmf on fmf.order_id = fm.order_id
											and fmf.offer_status = 'pending'::fb_status_enum
							where fm.order_id = l_orderList.order_id
							and fm.order_id = fmb.order_id
							and fmb.bid_status = 'pending'::fb_status_enum
					);
		
			if ( l_bidCount = 0 ) then
				l_orderStatus = 'expired';
				l_bfStatus = 'canceled';
			else 
				l_orderStatus = 'closed';
				l_bfStatus = 'accepted';
				
				update fsr_market_bids fmb set bid_status = 'accepted'::fb_status_enum, updated_at=now()
				from fsr_market fm
				inner join fsr_market_offers fmf on fmf.order_id = fm.order_id
												and fmf.offer_status = 'pending'::fb_status_enum
				where fm.order_id = l_orderList.order_id
				and fm.order_id = fmb.order_id
				and fmb.bid_status = 'pending'::fb_status_enum
				and fmb.bid_price = ( select max(bid_price) from fsr_market_bids 
											where order_id = fm.order_id )
				RETURNING bid_id INTO l_acceptedBid
				;
	
				update fsr_market_bids fmb set bid_status = 'rejected'::fb_status_enum , updated_at=now()
					from fsr_market fm
					inner join fsr_market_offers fmf on fmf.order_id = fm.order_id
														and fmf.offer_status = 'pending'::fb_status_enum
					where fm.order_id = l_orderList.order_id
					and fm.order_id = fmb.order_id
					and fmb.bid_status = 'pending'::fb_status_enum
					and ( select (count(*)=1) from fsr_market_bids 
										where order_id = fm.order_id 
										and bid_status = 'accepted'::fb_status_enum )
					;
					
			end if;
				
			update fsr_market_offers fmf set offer_status = l_bfStatus::fb_status_enum , updated_at=now()
			from fsr_market fm
			where fm.order_id = l_orderList.order_id
			and fm.order_id = fmf.order_id
			and fmf.offer_status = 'pending'::fb_status_enum
			RETURNING offer_id INTO l_acceptedOffer
			;
			
			update fsr_market fm set order_status = l_orderStatus::order_status_enum , updated_at=now()
			from fsr_market_offers fmf
			where fm.order_id = l_orderList.order_id
			and fm.order_id = fmf.order_id
			and fmf.offer_status = l_bfStatus::fb_status_enum
			;
			
			if ( l_orderStatus = 'closed' ) then
				insert into fsr_trades ( order_id, offer_id, bid_id, is_automatch )
				select l_orderList.order_id ,l_acceptedOffer, l_acceptedBid, true
				RETURNING trade_id INTO l_Tradeid;
			
				//Switch Players team
				//update roster
			
			end if;
			
		END LOOP;
		
		l_return_obj = ( select row_to_json(x) from (
						select 'success' as status,
							  l_tradeId as trade_id,
							   l_orderCount as match_trades							   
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
