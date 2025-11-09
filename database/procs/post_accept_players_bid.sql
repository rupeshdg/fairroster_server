DROP FUNCTION  IF EXISTS  post_accept_players_bid;
--select post_accept_players_bid('00000000-0000-0000-0000-000000000101',55,'outright',34,50);
CREATE OR REPLACE FUNCTION post_accept_players_bid (
  in_user_id uuid,
  in_order_id int ,
  in_order_type text ,
  in_bid_id int  ,
  in_offer_id int ,
  in_drop_player_list int[] default null,
  in_game TEXT default null   
)
RETURNS JSONB AS $$
DECLARE
	l_expiryDts timestamptz;
	l_leagueKey text;
	l_playerList RECORD;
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

	l_offeredById uuid;
	l_BidById uuid;
	
	l_return_obj jsonb;
	l_isErrMsg text ;
	l_isError boolean := false;
BEGIN
	
	if (( select (count(*)>0) from fsr_user
			where user_id = in_user_id
			and role = 'admin'::user_role_enum) OR
        ( select not (count(*)>0) from fsr_market_offers
			where offered_by = in_user_id
			and offer_id = in_offer_id
			) 
     ) then
		l_isErrMsg = 'Unauthorize access, only offer owner or admin can accept the bid';
		l_isError = true;
	end if; 
	
    if ( not l_isError and ( select not (count(*)>0) from fsr_market_bids
			where order_id = in_order_id
			and bid_id = in_bid_id
            and bid_status =  'pending'::fb_status_enum )
     ) then
		l_isErrMsg = 'Not a valid bid';
		l_isError = true;
	end if; 
	
	if ( not l_isError ) then 
		
		CREATE TEMP TABLE temp_playerlist ON COMMIT DROP AS
					SELECT
						fmb.bid_id,
						fmb.bidder_id,
						'bid_player' AS player_type,
						fp.player_key as bid_player_key,
						fp.id AS bid_player_id,
						NULL::text as offer_player_key,
						NULL::int as offer_player_id,
						fmb.order_id,
						NULL::int AS offer_id,
						NULL::uuid AS offeredby_id
						FROM fsr_market_bids fmb
						CROSS JOIN LATERAL jsonb_array_elements_text(fmb.bid_info -> 'player_list') AS bid_players(player_id)
						JOIN fsr_player fp ON fp.id = bid_players.player_id::int
						WHERE fmb.bid_id = in_bid_id
						AND fmb.order_id = in_order_id
					UNION ALL
						SELECT
						NULL::int AS bid_id,
						NULL::uuid AS bidder_id,
						'offered_player' AS player_type,
						NULL::text as bid_player_key,
						NULL::int as bid_player_id,
						fp.player_key as offer_player_key,
						fp.id AS offered_player_id,
						fmf.order_id,
						fmf.offer_id,
						fmf.offered_by AS offeredby_id
						FROM fsr_market_offers fmf
						CROSS JOIN LATERAL jsonb_array_elements_text(fmf.offer_info -> 'player_list') AS offer_players(player_id)
						JOIN fsr_player fp ON fp.id = offer_players.player_id::int
						WHERE fmf.offer_id = in_offer_id
						AND fmf.order_id = in_order_id
						ORDER BY player_type, bid_player_id, offer_player_id
				;		
	
		RAISE NOTICE 'Processing order: % ', in_order_id;

		l_orderStatus = 'closed';
		l_bfStatus = 'accepted';
		
		update fsr_market_bids fmb set bid_status = 'accepted'::fb_status_enum, updated_at=now()
		where fmb.order_id = in_order_id
		and fmb.bid_id = in_bid_id
		RETURNING bidder_id INTO l_bidWinnerId
		;

		--
		-- Expire all other bids
		--
		update fsr_market_bids fmb set bid_status = 'expired'::fb_status_enum, updated_at=now()
		where fmb.order_id = in_order_id
		and fmb.bid_id != in_bid_id
		--and fmb.bidder_id != l_bidWinnerId
		;
							
		update fsr_market_offers fmf set offer_status = 'accepted'::fb_status_enum , updated_at=now()
		where fmf.order_id = in_order_id
		and fmf.offer_id = in_offer_id
		and fmf.offer_status = 'pending'::fb_status_enum
		RETURNING  offered_by, offer_player_key INTO l_acceptedById, l_tradedPlayerKey
		;
		
		update fsr_market fm set order_status = 'closed'::order_status_enum , updated_at=now()
		from fsr_market_offers fmf
		where fm.order_id = in_order_id
		RETURNING league_key into l_leagueKey
		;
		


		insert into fsr_trades ( order_id, offer_id, bid_id, is_automatch, trade_status )
		select in_order_id ,in_offer_id, in_bid_id, true, 'executed'::trade_status_enum
		RETURNING trade_id INTO l_Tradeid;
	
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
							WHERE order_id = in_order_id
							and bid_id = in_bid_id
							)
		);
		
		update fsr_player set is_on_roster = false
		where id = ANY (
						SELECT jsonb_array_elements_text(bid_info->'drop_player_list')::int
						FROM fsr_market_bids
						WHERE order_id = in_order_id
						and bid_id = in_bid_id
						)
		;

		if ( in_drop_player_list is not null and (array_length(in_drop_player_list, 1) > 0 ) ) then
			UPDATE fsr_market_offers
				SET offer_info = jsonb_set(
				COALESCE(offer_info, '{}'),  -- handle null bid_info
				'{drop_player_list}',
				to_jsonb(in_drop_player_list),
				true  -- create key if it doesn't exist
				)
				WHERE order_id = in_order_id;

			update fsr_player set is_on_roster = false
			where id = ANY ( in_drop_player_list )
			;

			--RAISE NOTICE 'League Key: % ', l_leagueKey;
			--RAISE NOTICE 'Accepted By id: % ', l_acceptedById;
			--RAISE NOTICE 'Player Key: % ', ( select jsonb_agg(t) from (select player_key from fsr_player where id = ANY (in_drop_player_list) )t );

			--remove drop player from offer team roster
			delete from fsr_roster 
			where owner_id = l_acceptedById
			and league_key = l_leagueKey
			and player_key in ( select player_key from fsr_player where id = ANY (in_drop_player_list)  )
			;
	
		end if;


		--Switch Players team
		--update roster
		-- drop from bidder & add to offer team
		select distinct offeredby_id into l_offeredById from temp_playerlist where offeredby_id is not null;
		select distinct bidder_id into l_BidById  from temp_playerlist where bidder_id is not null;
	
		FOR l_playerList in 
		select distinct  bidder_id,  bid_player_id, bid_player_key 
		FROM temp_playerlist  where bidder_id is not null
		LOOP
			--raise notice 'l_playerList-001 %',l_playerList;
			if ( in_order_type = 'outright' ) then
				
				--Add bidder player to offer team
				insert into fsr_roster ( owner_id, team_key, league_key, player_key)
				select   owner_id, team_key, league_key , l_playerList.bid_player_key
				from fsr_roster 
				where owner_id = l_offeredById
				and league_key = l_leagueKey
				limit 1
				RETURNING team_key INTO l_teamKey
				;
			
				--raise notice 'l_teamKey : %',l_teamKey;

				update fsr_player set  player_info = jsonb_set(player_info, '{team_key}',to_jsonb(l_teamKey) )
				where player_key = l_playerList.bid_player_key
				;

				--remove player from bidding team
				delete from fsr_roster 
				where owner_id = l_playerList.bidder_id
				and player_key = l_playerList.bid_player_key
				and league_key = l_leagueKey
				;
		

			elsif ( in_order_type = 'pvp' ) then
				--remove & add record in case or outright trade.
				-- In case repo add/update fsr_repo_roster of both brrower & lender
				update fsr_roster set is_on_market=false
				where owner_id = l_playerList.bidder_id
				and player_key = l_playerList.bid_player_key
				and league_key = l_leagueKey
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
				select 	l_offeredById, 
						ft.team_key, 
						l_leagueKey,
						l_playerList.bid_player_key,
						true,
						l_playerList.bidder_id,
						( select start_date from fsr_market_offers where offer_id = in_offer_id ),
						( select end_date from fsr_market_offers where offer_id = in_offer_id )
				from fsr_user fu
				inner join fsr_team_managers ftm on ftm.manager_uid = fu.user_guid 
				inner join fsr_teams ft on ft.team_key = ftm.team_key
				where fu.user_id = l_offeredById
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
				select 	l_playerList.bidder_id, 
						ft.team_key, 
						l_leagueKey,
						 l_playerList.bid_player_key,
						true,
						l_offeredById,
						( select start_date from fsr_market_offers where offer_id = in_offer_id ),
						( select end_date from fsr_market_offers where offer_id = in_offer_id )
				from fsr_user fu
				inner join fsr_team_managers ftm on ftm.manager_uid = fu.user_guid 
				inner join fsr_teams ft on ft.team_key = ftm.team_key
				where fu.user_id = l_playerList.bidder_id
				limit 1
				;
			end if;
		END LOOP;
		
		FOR l_playerList in 
		select distinct  offeredby_id, offer_player_id, offer_player_key 
		FROM temp_playerlist  where offeredby_id is not null
		LOOP
			--raise notice 'l_playerList-002 %',l_playerList;
			if ( in_order_type = 'outright' ) then
				
				--Add bidder player to offer team
				insert into fsr_roster ( owner_id, team_key, league_key, player_key)
				select   owner_id, team_key, league_key , l_playerList.offer_player_key
				from fsr_roster 
				where owner_id = l_BidById
				and league_key = l_leagueKey
				limit 1
				RETURNING team_key INTO l_teamKey
				;
			
				--raise notice 'l_teamKey : %',l_teamKey;

				update fsr_player set  player_info = jsonb_set(player_info, '{team_key}',to_jsonb(l_teamKey) )
				where player_key = l_playerList.offer_player_key
				;

				--remove player from bidding team
				delete from fsr_roster 
				where owner_id = l_playerList.offeredby_id
				and player_key = l_playerList.offer_player_key
				and league_key = l_leagueKey
				;
		

			elsif ( in_order_type = 'pvp' ) then
				--remove & add record in case or outright trade.
				-- In case repo add/update fsr_repo_roster of both brrower & lender
				update fsr_roster set is_on_market=false
				where owner_id = l_playerList.offeredby_id
				and player_key = l_playerList.offer_player_key
				and league_key = l_leagueKey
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
				select 	l_BidById, 
						ft.team_key, 
						l_leagueKey, 
						l_playerList.offer_player_key,
						true,
						l_playerList.offeredby_id,
						( select start_date from fsr_market_offers where offer_id = in_offer_id),
						( select end_date from fsr_market_offers where offer_id = in_offer_id)
				from fsr_user fu
				inner join fsr_team_managers ftm on ftm.manager_uid = fu.user_guid 
				inner join fsr_teams ft on ft.team_key = ftm.team_key
				where fu.user_id = l_BidById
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
				select 	l_playerList.offeredby_id, 
						ft.team_key, 
						l_leagueKey, 
						l_playerList.offer_player_key,
						true,
						l_BidById,
						( select start_date from fsr_market_offers where offer_id = in_offer_id),
						( select end_date from fsr_market_offers where offer_id = in_offer_id)
				from fsr_user fu
				inner join fsr_team_managers ftm on ftm.manager_uid = fu.user_guid 
				inner join fsr_teams ft on ft.team_key = ftm.team_key
				where fu.user_id = l_playerList.offeredby_id
				limit 1
				;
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
