import YahooFantasy from 'yahoo-fantasy';
import dotenv from 'dotenv';
import { fetchPlayerStatsDirect } from '../utils/yahooApi.js';

dotenv.config();
const cxt_game_name = process.env.CONTEXT_GAME_NAME;

/**
 * @param {YahooFantasy} yf - Yahoo Fantasy instance
 * @param {string} token - OAuth access token
 * @returns {Promise<any>} Roster data
 */
export async function getUserRoster(yf) {
  /*
  if (!token) {
    return null;
  }
  console.log("Inside getUserRoster...1", token);
  yf.setUserToken(token);
  */
  console.log("Inside getUserRoster...2");
  try {

    const user = await yf.user; // Or game.meta() etc.
    console.log("Inside getUserRoster...3", user);
    const userInfo = await yf.user.games();
    console.log("Inside getUserRoster...4");
    const userGuid = userInfo.guid;
    const footballGames = userInfo.games
  			  .filter(game => game.name.toLowerCase() === cxt_game_name );

    // Sort football games by season (descending)
    footballGames.sort((a, b) => parseInt(b.season) - parseInt(a.season));

    // Get the most recent football game
    const latestFootballGame = footballGames[0];

    let player_list = [];
    if (latestFootballGame) {
      const latestSeason = latestFootballGame.season;
      const latestGameKey = latestFootballGame.game_key;
      const currentWeek = latestFootballGame.current_week || 1;

      const game_league = await yf.user.game_leagues(latestGameKey);
      const leagueKey = game_league.games[0].leagues[0].league_key;
      const leagueStanding = await yf.league.teams( game_league.games[0].leagues[0].league_key );

      const userTeam = [];
      for (const team of leagueStanding.teams) {
        const isUserTeam = team.managers.some(manager =>  manager.guid === userGuid )
        if (isUserTeam) {
          userTeam.push({
            team_key: team.team_key.trim(),
            team_name: team.name,
            league_info: game_league.games[0].leagues[0],
          });
        }
      }

      //console.log("userTeam:", userTeam);

      const team_roster = await yf.team.roster(userTeam[0].team_key);
      //console.log('user roster :', team_roster);
      const playerKeys = team_roster.roster.map(p => p.player_key);

      //There is issue with yahoo-fantasy library for fetching stats, 
      //so making a direct API call
      const playerStatdata = await fetchPlayerStatsDirect(yf.yahooUserToken  , leagueKey, playerKeys, {
         sort_type: 'season'
      });
      const rawPlayers = playerStatdata.fantasy_content.league[1].players;

	// Convert object with numeric keys to array
      const playerArray = Object.values(rawPlayers);

      // Loop through each player
      //asynch function does not work inside foreach
      for (const p of playerArray) {
         if ( p.player && p.player.length ) {
            const playerMeta =  p.player[0];
  	    const playerPoints = p.player[1]?.player_points.total;
  	    const statBlock = p.player[1]?.player_stats?.stats || [];
    	    const player_stats = await yf.player.stats(playerMeta[0].player_key);

    	    player_list.push({
	        player_id: player_stats.player_id,
                player_key: player_stats.player_key,
                name: player_stats.name.full,
                player_team: player_stats.editorial_team_abbr,
                player_team_full: player_stats.editorial_team_full_name,
                position: player_stats.display_position,
                primary_position: player_stats.primary_position,
                selected_position: player_stats.selected_position,
                position_type: player_stats.position_type,
                headshots: player_stats.image_url,
                uniform_number: player_stats.uniform_number,
                player_profile_url: player_stats.url,
                points : playerPoints,

    	     });
	 }
      };

      const rosterData = ({ team_info : userTeam, manager: team_roster.managers[0].nickname, player_list : player_list }); 
	
      console.log("getRosterData.sending roster :",rosterData);
      return rosterData;

    } else {
      console.log("No football games found.");
      return null;
    }

  } catch (err) {
    console.error('Profile error:', err);
    return null;
  }

};
