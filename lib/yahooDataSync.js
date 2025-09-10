import YahooFantasy from 'yahoo-fantasy';
import { fetchPlayerStatsDirect } from '../utils/yahooApi.js';
import { getYahooFantasyClient } from '../utils/yahooTokenManager.js';
import  db  from '../db/index.js';
/**
 * @param {YahooFantasy} yf - Yahoo Fantasy instance
 * @param {string} token - OAuth access token
 * @returns {Promise<any>} Roster data
 */
export async function syncYahooData(userId, gameNames, tenantCode) {

  const yf = await getYahooFantasyClient(userId); 
  
  const gameList = gameNames.split(",").map(name => name.trim().toLowerCase());
  const groupedByType = {};

  
  console.log("Inside synchYahooData...2");
  try {

    const user = await yf.user; // Or game.meta() etc.
    const userInfo = await yf.user.games();
    const userGuid = userInfo.guid;
    
    console.log("synData.userInfo :",userInfo);
    /*
      const userGames = userInfo.games
            .filter(game => game.name.toLowerCase() === gameName );

      // Sort football games by season (descending)
      userGames.sort((a, b) => parseInt(b.season) - parseInt(a.season));

      // Get the most recent football game
      const latestGame = userGames[0];
    */

    // Assume userInfo.games is available and is an array
    userInfo.games.forEach(game => {
      const name = game.name.toLowerCase();
      if (gameList.includes(name)) {
        if (!groupedByType[name]) {
          groupedByType[name] = [];
        }
        groupedByType[name].push(game);
      }
    });

    // Gather latest season games per type
    let userGames = [];

    Object.keys(groupedByType).forEach(type => {
      const games = groupedByType[type];
      const seasons = games.map(g => parseInt(g.season));
      const latestSeason = Math.max.apply(null, seasons);

      const latestGames = games.filter(g => parseInt(g.season) === latestSeason);
      userGames = userGames.concat(latestGames);
    });

    // Final result in userGames
    console.log("List of latest games:", userGames);
    for (const latestGame of userGames) {
      if (latestGame) {
          const latestSeason = latestGame.season;
          const latestGameKey = latestGame.game_key;
          const currentWeek = latestGame.current_week || 1;

          const game_league = await yf.user.game_leagues(latestGameKey);
          console.log("List of latest game key:", latestGameKey);
          console.log("List of latest game_league:", game_league);
          if ( !game_league || game_league === undefined ){
            console.log("League not found for game_key : ", latestGameKey);
            continue;
          }
          
          const leagueList = game_league.games[0].leagues;
          
          if (leagueList && leagueList.length === 0 ){
            console.log("No League found for game_key : ", latestGameKey);
            continue
          }

          else {
            for (const league of leagueList) {
                const leagueKey = league.league_key;
              
                const leagueStanding = await yf.league.teams( leagueKey );
                const leagueSetting = await yf.league.settings( leagueKey );

                if ( !leagueStanding || leagueStanding === undefined ){            
                  console.log("League standing not found for league_key : ", leagueKey);
                  continue;
                } 

                console.log("tenantCode ",tenantCode);
                //DB call
                const db_results = await db.query (
                          'select syn_user_game_league ($1, $2, $3, $4, $5 )' ,
                          [ tenantCode, userId, leagueKey, latestGame, game_league ]
                );
                const tenant_id =  db_results.rows[0].syn_user_game_league;
                //console.log("DB Result. tenant_id : ", db_results.rows[0].syn_user_game_league);
              
                for (const scat of leagueSetting.settings.stat_categories ) {

                  //synch the league setting stats
                  const st_results = await db.query (
                          `insert into fsr_stat_category (game_code, tenant_id, season ,
                        stat_id, stat_name, stat_abbr, stat_info )  
                      values($1, $2, $3, $4, $5, $6, $7 )
                      ON CONFLICT (tenant_id, game_code, stat_id, season) DO UPDATE SET
                      stat_abbr = EXCLUDED.stat_abbr,
                      stat_info = EXCLUDED.stat_info
                          RETURNING *`,
                          [ leagueSetting.game_code, tenant_id, 
                      leagueSetting.season, scat.stat_id , scat.display_name, scat.abbr, JSON.stringify(scat) ]
                    );
                    //console.log("DB Result. st_results : ", st_results.rows[0]);
                  }
              
                
                  let teamCount=0;
                  for (const team of leagueStanding.teams) {

                    //synch the team data
                    const team_results = await db.query (
                          `insert into fsr_teams (team_key, league_key, tenant_id, team_name, team_info)  
                            values($1, $2, $3, $4, $5 )
                            ON CONFLICT (team_key, tenant_id) DO UPDATE SET
                            team_name = EXCLUDED.team_name,
                            team_info = EXCLUDED.team_info
                            RETURNING *`,
                            [ team.team_key, leagueKey, tenant_id, team.name , JSON.stringify(team) ]
                    );
                    //console.log("DB Result. team_results : ", team_results.rows[0]);

                    //synh team manaers
                    const mgr_list=[] 
                    for (const mgr of team.managers) {
                      const isCommissioner = Boolean(Number(mgr.is_commissioner));
                      const mgr_results = await db.query (
                          `insert into fsr_team_managers (team_key, tenant_id, manager_name, 
                          manager_uid, is_commissioner, manager_info ) 
                          values($1, $2, $3, $4, $5, $6 )
                          ON CONFLICT (team_key, tenant_id) DO UPDATE SET
                          is_commissioner = EXCLUDED.is_commissioner,
                          manager_name = EXCLUDED.manager_name,
                          manager_uid = EXCLUDED.manager_uid,
                          manager_info = EXCLUDED.manager_info
                          RETURNING *`,
                          [ team.team_key, tenant_id, mgr.nickname , mgr.guid, isCommissioner , JSON.stringify(mgr) ]
                      );
                      mgr_list.push(mgr.guid);
                      //debug
                      //console.log("DB Result. mgr_result : ", mgr_results.rows[0]);
                  } 

                  const team_roster = await yf.team.roster(team.team_key);
                  //console.log('user roster :', JSON.stringify(team_roster));

                  const playerKeys = team_roster.roster.map(p => p.player_key);

                  //There is issue with yahoo-fantasy library for fetching stats,
                  //so making a direct API call
                  const playerStatdata = await fetchPlayerStatsDirect( yf.yahooUserToken , leagueKey, playerKeys, {
                      sort_type: 'season'
                  });
                  const rawPlayers = playerStatdata.fantasy_content.league[1].players;

                  // Convert object with numeric keys to array
                  const playerArray = Object.values(rawPlayers);

                  console.log("Synching team count :",++teamCount);
                  //Loop through each player
                  //asynch function does not work inside foreach
                  let playerCount=0;
                  for (const p of playerArray) {
                      if ( p.player && p.player.length ) {
                        console.log("Synching player  count :",++playerCount);
                        //convert array into flat json 
                        //const playerMeta =  Object.assign({} , ...(p.player[0]));
                        //temporary hack to link player with team if roster not available	
                        const playerMeta =  Object.assign({ team_key: team.team_key } , ...(p.player[0]));
                        const playerStatsSeason =  p.player[1]?.player_stats["0"].season;
                        const playerStats =  ((p.player[1])?.player_stats?.stats);
                        const playerAdvancedStats = ((p.player[1])?.player_advanced_stats?.stats);
                        const playerPoints = p.player[1]?.player_points.total;
                        //debug
                        //console.log("Player data : ", JSON.stringify(playerMeta));
                        const p_results = await db.query (
                          `insert into fsr_player (player_key, tenant_id, league_key, player_name, 
                                        team_abbr, position, player_status, player_info ) 
                              values($1, $2, $3, $4, $5, $6, $7, $8 )
                              ON CONFLICT (player_key, tenant_id, league_key) DO UPDATE SET
                            player_name = EXCLUDED.player_name,
                            team_abbr = EXCLUDED.team_abbr,
                            position = EXCLUDED.position,
                            player_status = EXCLUDED.player_status,
                            player_info = EXCLUDED.player_info
                              RETURNING *`,
                            [ playerMeta.player_key, tenant_id, leagueKey, playerMeta.name.full , 
                              playerMeta.editorial_team_abbr, playerMeta.primary_position, 'onteam', JSON.stringify(playerMeta)  ]

                  );
                          //console.log("DB Result. p_result : ", p_results.rows[0]);

                          //console.log("Player stat : ", JSON.stringify((p.player[1])?.player_stats?.stats));
                          //console.log("Player advance stat : ", JSON.stringify((p.player[1])?.player_advanced_stats?.stats));

                          const statsToSynch = ({ player_stats: playerStats, player_advanced_stats: playerAdvancedStats });
                          const ps_results = await db.query (
                          `insert into fsr_player_stats (player_key, tenant_id, league_key, season, 
                                        player_points, stats ) 
                            values($1, $2, $3, $4, $5, $6 )
                            ON CONFLICT (player_key, tenant_id, league_key, season) DO UPDATE SET
                            player_points = EXCLUDED.player_points,
                            stats = EXCLUDED.stats
                            RETURNING *`,
                            [ playerMeta.player_key, tenant_id, leagueKey, playerStatsSeason,
                              playerPoints, JSON.stringify(statsToSynch)  ]

                );
                    //console.log("DB Result. ps_result : ", ps_results.rows[0]);

                    //synch roster if user id manafer of team
                    if ( mgr_list.includes( userGuid ) ) {
                        const r_results = await db.query (
                        `insert into fsr_roster ( owner_id, team_key, player_key, league_key) 
                        values($1, $2, $3, $4  )
                          ON CONFLICT (owner_id, team_key, player_key, league_key) DO NOTHING
                                RETURNING *`,
                          [ userId, team.team_key, playerMeta.player_key, leagueKey ]
                        );
                        //console.log("DB Result. r_result : ", r_results.rows[0]);
                    }
                  }
                }
              }

              const synchStatus = ({ syn_status : "success" }); 
              console.log("getRosterData.sending roster :",synchStatus);
              //return synchStatus;
          }
        }
      } else {
        console.log("No football games found.");
        //return null;
      }

    }

  } catch (err) {
    console.error('Profile error:', err);
    return null;
  }

};

export async function syncYahooStats(userId, gameNames, tenantCode) {

  const yf = await getYahooFantasyClient(userId); 
  
  const gameList = gameNames.split(",").map(name => name.trim().toLowerCase());
  const groupedByType = {};

  
  console.log("Inside syncYahooStats...2");
  try {

    const user = await yf.user; // Or game.meta() etc.
    const userInfo = await yf.user.games();
    const userGuid = userInfo.guid;
    
    console.log("synStat.userInfo :",userInfo);


    // Assume userInfo.games is available and is an array
    userInfo.games.forEach(game => {
      const name = game.name.toLowerCase();
      if (gameList.includes(name)) {
        if (!groupedByType[name]) {
          groupedByType[name] = [];
        }
        groupedByType[name].push(game);
      }
    });

    // Gather latest season games per type
    let userGames = [];

    Object.keys(groupedByType).forEach(type => {
      const games = groupedByType[type];
      const seasons = games.map(g => parseInt(g.season));
      const latestSeason = Math.max.apply(null, seasons);

      const latestGames = games.filter(g => parseInt(g.season) === latestSeason);
      userGames = userGames.concat(latestGames);
    });

    // Final result in userGames
    console.log("List of latest games:", userGames);
    for (const latestGame of userGames) {
      if (latestGame) {
          const latestSeason = latestGame.season;
          const latestGameKey = latestGame.game_key;
          const currentWeek = latestGame.current_week || 1;

          const game_league = await yf.user.game_leagues(latestGameKey);
          console.log("List of latest game key:", latestGameKey);
          console.log("List of latest game_league:", game_league);
          if ( !game_league || game_league === undefined ){
            console.log("League not found for game_key : ", latestGameKey);
            continue;
          }
          
          const leagueList = game_league.games[0].leagues;
          
          if (leagueList && leagueList.length === 0 ){
            console.log("No League found for game_key : ", latestGameKey);
            continue
          }

          else {
            for (const league of leagueList) {
                const leagueKey = league.league_key;
              
                const leagueStanding = await yf.league.teams( leagueKey );
                const leagueSetting = await yf.league.settings( leagueKey );

                if ( !leagueStanding || leagueStanding === undefined ){            
                  console.log("League standing not found for league_key : ", leagueKey);
                  continue;
                } 

                console.log("tenantCode ",tenantCode);
                //DB call
                const db_results = await db.query (
                          'select tenant_id from fsr_tenant where code = $1 ' ,
                          [ tenantCode ]
                );
                const tenant_id =  db_results.rows[0].tenant_id;
                //console.log("DB Result. tenant_id : ", db_results.rows[0].syn_user_game_league);
              
                for (const scat of leagueSetting.settings.stat_categories ) {

                  //synch the league setting stats
                  const st_results = await db.query (
                          `insert into fsr_stat_category (game_code, tenant_id, season ,
                        stat_id, stat_name, stat_abbr, stat_info )  
                      values($1, $2, $3, $4, $5, $6, $7 )
                      ON CONFLICT (tenant_id, game_code, stat_id, season) DO UPDATE SET
                      stat_abbr = EXCLUDED.stat_abbr,
                      stat_info = EXCLUDED.stat_info
                          RETURNING *`,
                          [ leagueSetting.game_code, tenant_id, 
                      leagueSetting.season, scat.stat_id , scat.display_name, scat.abbr, JSON.stringify(scat) ]
                    );
                    //console.log("DB Result. st_results : ", st_results.rows[0]);

                    
                  }
                
                  let teamCount=0;
                  for (const team of leagueStanding.teams) 
                  {
                   //synh team manaers
                    const mgr_list=[] 
                    for (const mgr of team.managers) {
                      const isCommissioner = Boolean(Number(mgr.is_commissioner));
                      const mgr_results = await db.query (
                          `insert into fsr_team_managers (team_key, tenant_id, manager_name, 
                          manager_uid, is_commissioner, manager_info ) 
                          values($1, $2, $3, $4, $5, $6 )
                          ON CONFLICT (team_key, tenant_id) DO UPDATE SET
                          is_commissioner = EXCLUDED.is_commissioner,
                          manager_name = EXCLUDED.manager_name,
                          manager_uid = EXCLUDED.manager_uid,
                          manager_info = EXCLUDED.manager_info
                          RETURNING *`,
                          [ team.team_key, tenant_id, mgr.nickname , mgr.guid, isCommissioner , JSON.stringify(mgr) ]
                      );
                      mgr_list.push(mgr.guid);
                      //debug
                      //console.log("DB Result. mgr_result : ", mgr_results.rows[0]);
                    } 



                    const team_roster = await yf.team.roster(team.team_key);
                    //console.log('user roster :', JSON.stringify(team_roster));

                    const playerKeys = team_roster.roster.map(p => p.player_key);

                    //There is issue with yahoo-fantasy library for fetching stats,
                    //so making a direct API call
                    const playerStatdata = await fetchPlayerStatsDirect( yf.yahooUserToken , leagueKey, playerKeys, {
                        sort_type: 'season'
                    });
                    const rawPlayers = playerStatdata.fantasy_content.league[1].players;

                    // Convert object with numeric keys to array
                    const playerArray = Object.values(rawPlayers);

                    console.log("Synching team count :",++teamCount);
                    //Loop through each player
                    //asynch function does not work inside foreach
                    let playerCount=0;
                    for (const p of playerArray) {
                      if ( p.player && p.player.length ) {
                        console.log("Synching player  count :",++playerCount);
                        //convert array into flat json 
                        //const playerMeta =  Object.assign({} , ...(p.player[0]));
                        //temporary hack to link player with team if roster not available	
                        const playerMeta =  Object.assign({ team_key: team.team_key } , ...(p.player[0]));
                        const playerStatsSeason =  p.player[1]?.player_stats["0"].season;
                        const playerStats =  ((p.player[1])?.player_stats?.stats);
                        const playerAdvancedStats = ((p.player[1])?.player_advanced_stats?.stats);
                        const playerPoints = p.player[1]?.player_points.total;
                        //debug
                        //console.log("Player data : ", JSON.stringify(playerMeta));
                        const p_results = await db.query (
                          `insert into fsr_player (player_key, tenant_id, league_key, player_name, 
                                        team_abbr, position, player_status, player_info ) 
                              values($1, $2, $3, $4, $5, $6, $7, $8 )
                              ON CONFLICT (player_key, tenant_id, league_key) DO UPDATE SET
                            player_name = EXCLUDED.player_name,
                            team_abbr = EXCLUDED.team_abbr,
                            position = EXCLUDED.position,
                            player_status = EXCLUDED.player_status,
                            player_info = EXCLUDED.player_info
                              RETURNING *`,
                            [ playerMeta.player_key, tenant_id, leagueKey, playerMeta.name.full , 
                              playerMeta.editorial_team_abbr, playerMeta.primary_position, 'onteam', JSON.stringify(playerMeta)  ]

                          );
                          //console.log("DB Result. p_result : ", p_results.rows[0]);

                          //console.log("Player stat : ", JSON.stringify((p.player[1])?.player_stats?.stats));
                          //console.log("Player advance stat : ", JSON.stringify((p.player[1])?.player_advanced_stats?.stats));

                          const statsToSynch = ({ player_stats: playerStats, player_advanced_stats: playerAdvancedStats });
                          const ps_results = await db.query (
                          `insert into fsr_player_stats (player_key, tenant_id, league_key, season, 
                                        player_points, stats ) 
                            values($1, $2, $3, $4, $5, $6 )
                            ON CONFLICT (player_key, tenant_id, league_key, season) DO UPDATE SET
                            player_points = EXCLUDED.player_points,
                            stats = EXCLUDED.stats
                            RETURNING *`,
                            [ playerMeta.player_key, tenant_id, leagueKey, playerStatsSeason,
                              playerPoints, JSON.stringify(statsToSynch)  ]

                          );
                          //console.log("DB Result. ps_result : ", ps_results.rows[0]);

                          //synch roster if user id manafer of team
                          if ( mgr_list.includes( userGuid ) ) {
                              const r_results = await db.query (
                              `insert into fsr_roster ( owner_id, team_key, player_key, league_key) 
                              values($1, $2, $3, $4  )
                                ON CONFLICT (owner_id, team_key, player_key, league_key) DO NOTHING
                                      RETURNING *`,
                                [ userId, team.team_key, playerMeta.player_key, leagueKey ]
                              );
                              //console.log("DB Result. r_result : ", r_results.rows[0]);
                          }
                  }
                }
              }

              const synchStatus = ({ syn_status : "success" }); 
              console.log("getRosterData.sending roster :",synchStatus);
              return synchStatus;
          }
        }
      } else {
        console.log("No football games found.");
        return null;
      }

    }

  } catch (err) {
    console.error('Profile error:', err);
    return null;
  }

};
