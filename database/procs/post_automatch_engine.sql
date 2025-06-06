DROP FUNCTION  IF EXISTS  post_automatch_engine;
-- select post_automatch_engine('00000000-0000-0000-0000-000000000003','football','2025-06-05 00:01:00');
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
	l_acceptedOfferId int;
	l_acceptedById uuid;
	l_acceptedBid int;
	l_bidWinnerId uuid;
	l_tradeId int;
	l_tradedPlayerKey text;
	l_rowCount numeric;
	l_bidCount numeric;
	l_teamKey text;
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
				select tenant_id, league_key, order_id, order_type, market_type, orderby_type 
				from fsr_market 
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
		
		FOR l_orderList IN SELECT tenant_id, league_key, order_id, order_type, market_type FROM temp_orders  LOOP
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
				RETURNING bid_id, bidder_id INTO l_acceptedBid, l_bidWinnerId
				;
	
				update fsr_market_bids fmb set bid_status = 'expired'::fb_status_enum , updated_at=now()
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
			RETURNING offer_id, offered_by, offer_player_key INTO l_acceptedOfferId, l_acceptedById, l_tradedPlayerKey
			;
			
			update fsr_market fm set order_status = l_orderStatus::order_status_enum , updated_at=now()
			from fsr_market_offers fmf
			where fm.order_id = l_orderList.order_id
			and fm.order_id = fmf.order_id
			and fmf.offer_status = l_bfStatus::fb_status_enum
			;
			
			--
			--drop player from bidder roster if any
			--Mark those as free agent on fsr_player 
			--				
			delete from fsr_roster 
			where owner_id = l_bidWinnerId
			and player_key in ( 
				select player_key from fsr_player 
				where id = ANY (
								SELECT jsonb_array_elements_text(bid_info->'drop_player_list')::int
								FROM fsr_market_bids
								WHERE order_id = l_orderList.order_id
								and bid_id = l_acceptedBid
								)
			);
		
			update fsr_player set is_on_roster = false
			where id = ANY (
							SELECT jsonb_array_elements_text(bid_info->'drop_player_list')::int
							FROM fsr_market_bids
							WHERE order_id = l_orderList.order_id
							and bid_id = l_acceptedBid
							)
			;

			if ( l_orderStatus = 'closed' ) then
				insert into fsr_trades ( order_id, offer_id, bid_id, is_automatch, trade_status )
				select l_orderList.order_id ,l_acceptedOfferId, l_acceptedBid, true, 'executed'::trade_status_enum
				RETURNING trade_id INTO l_Tradeid;
			
				--Switch Players team
				--update roster
				if ( l_orderList.order_type = 'outright'::order_type_enum ) then
					
					--move the players
					insert into fsr_roster ( owner_id, team_key, league_key ,player_key)
					select   owner_id, team_key, league_key , l_tradedPlayerKey
					from fsr_roster 
					where owner_id = l_bidWinnerId
					and league_key = l_orderList.league_key
					limit 1
					RETURNING team_key INTO l_teamKey
					;
				
					--raise notice 'l_teamKey : %',l_teamKey;

					update fsr_player set  player_info = jsonb_set(player_info, '{team_key}',to_jsonb(l_teamKey) )
					where player_key = l_tradedPlayerKey
					;

					raise notice 'delete from fsr_roster'; 
					raise notice ' where owner_id = %',l_acceptedById;
					raise notice 'and player_key = %',l_tradedPlayerKey;
					raise notice 'and league_key = %',l_orderList.league_key;
					raise notice 'and tenant_id = %',l_orderList.tenant_id;
		
					delete from fsr_roster 
					where owner_id = l_acceptedById
					and player_key = l_tradedPlayerKey
					and league_key = l_orderList.league_key
					;
			

				elsif ( l_orderList.order_type = 'pvc'::order_type_enum ) then
					--remove & add record in case or outright trade.
					-- In case repo add/update fsr_repo_roster of both brrower & lender
					update fsr_roster set is_on_market=false
					where owner_id = l_acceptedById
					and player_key = l_tradedPlayerKey
					and league_key = l_orderList.league_key
					;

					insert into fsr_repo_roster  ( owner_id, 
											  team_key,
											  league_key,
											  player_key,
											  is_borrowed,
											  borrowed_from,
											  start_date,
											  return_date
										 	)
					select 	l_bidWinnerId, 
							ft.team_key, 
							l_orderList.league_key,
							l_tradedPlayerKey,
							true,
							l_acceptedById,
							( select start_date from fsr_market_offers where offer_id = l_acceptedOfferId),
							( select end_date from fsr_market_offers where offer_id = l_acceptedOfferId)
					from fsr_user fu
					inner join fsr_team_managers ftm on ftm.manager_uid = fu.user_guid 
					inner join fsr_teams ft on ft.team_key = ftm.team_key
					where fu.user_id = l_bidWinnerId
					limit 1
					;

					insert into fsr_repo_roster  ( owner_id, 
											  team_key,
											  league_key,
											  player_key,
											  is_lended,
											  lended_to,
											  start_date,
											  return_date
										 	)
					select 	l_acceptedById, 
							ft.team_key, 
							l_orderList.league_key, 
							l_tradedPlayerKey,
							true,
							l_bidWinnerId,
							( select start_date from fsr_market_offers where offer_id = l_acceptedOfferId),
							( select end_date from fsr_market_offers where offer_id = l_acceptedOfferId)
					from fsr_user fu
					inner join fsr_team_managers ftm on ftm.manager_uid = fu.user_guid 
					inner join fsr_teams ft on ft.team_key = ftm.team_key
					where fu.user_id = l_acceptedById
					limit 1
					;

				elsif ( l_orderList.order_type = 'pvp'::order_type_enum ) then
					 RAISE EXCEPTION 'Pending implementation for: %', l_orderList.order_type;
				else 
					 RAISE EXCEPTION 'Invalid order type: %', l_orderList.order_type;
				end if;
				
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
