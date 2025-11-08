DROP FUNCTION  IF EXISTS  post_accept_players_bid;
--select post_accept_players_bid('00000000-0000-0000-0000-000000000101',55,'outright',34,50);
CREATE OR REPLACE FUNCTION post_accept_players_bid (
  in_user_id uuid,
  in_order_id int ,
  in_order_type text ,
  in_bid_id int  ,
  in_offer_id int ,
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
					'bid_player' AS bid_type,
					fp1.player_key as bid_player_key,
					bid_players::int AS bid_player_id,
					fmf.offer_id,
					fmf.offered_by as offeredby_id,
					'offered_player' AS offer_type,
					offer_players::int AS offered_player_id,
					fp2.player_key as offer_player_key
					FROM fsr_market_bids fmb
					JOIN LATERAL jsonb_array_elements_text(fmb.bid_info->'player_list') AS bid_players ON TRUE
					JOIN fsr_player fp1 ON fp1.id = bid_players::int

					JOIN fsr_market_offers fmf ON fmb.order_id = fmf.order_id
					JOIN LATERAL jsonb_array_elements_text(fmf.offer_info->'player_list') AS offer_players ON TRUE
					JOIN fsr_player fp2 ON fp2.id = offer_players::int
				WHERE fmb.bid_id = in_bid_id 
					and fmb.order_id = in_order_id
					AND fmf.order_id = in_order_id
					AND fmf.offer_id = in_offer_id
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
		and fmb.bid_id != l_bidWinnerId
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

		--Switch Players team
		--update roster
		-- drop from bidder & add to offer team
		FOR l_playerList in 
		select distinct offeredby_id, bidder_id,  bid_player_id, bid_player_key 
		FROM temp_playerlist  LOOP
			--raise notice 'l_playerList-001 %',l_playerList;
			if ( in_order_type = 'outright' ) then
				
				--Add bidder player to offer team
				insert into fsr_roster ( owner_id, team_key, league_key, player_key)
				select   owner_id, team_key, league_key , l_playerList.bid_player_key
				from fsr_roster 
				where owner_id = l_playerList.offeredby_id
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
				select 	l_playerList.offeredby_id, 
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
				where fu.user_id = l_playerList.offeredby_id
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
						l_playerList.offeredby_id,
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
		select distinct  bidder_id, offeredby_id, offered_player_id, offer_player_key 
		FROM temp_playerlist  LOOP
			--raise notice 'l_playerList-002 %',l_playerList;
			if ( in_order_type = 'outright' ) then
				
				--Add bidder player to offer team
				insert into fsr_roster ( owner_id, team_key, league_key, player_key)
				select   owner_id, team_key, league_key , l_playerList.offer_player_key
				from fsr_roster 
				where owner_id = l_playerList.bidder_id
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
				select 	l_playerList.bidder_id, 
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
				where fu.user_id = l_playerList.bidder_id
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
						l_playerList.bidder_id,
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
