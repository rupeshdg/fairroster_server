// utils/getPlayerStatsForRoster.js

/**
 * Fetch full player stats from Yahoo API using manual URI (fixes yahoo-fantasy bug).
 * @param {YahooFantasy} yf - YahooFantasy instance with token set
 * @param {string} leagueKey - e.g., '449.l.120581'
 * @param {string[]} playerKeys - Array of player keys
 * @param {Object} options - e.g., { sort_type: 'season', sort_week: 1 }
 * @returns {Promise<Array>} Array of player objects with stats
 */
export async function getPlayerStatsForRoster(yf, leagueKey, playerKeys, options = {}) {
  const {
    sort_type = 'season',
    sort_week = null
  } = options;

  try {
    const filterParts = [
      `player_keys=${playerKeys.join(',')}`,
      `sort_type=${sort_type}`
    ];

    if (sort_type === 'week' && sort_week) {
      filterParts.push(`sort_week=${sort_week}`);
    }

    //const uri = `league/${leagueKey}/players;${filterParts.join(';')}/stats`;
    //const response = await yf.api(uri, { format: 'json' });
  ///The yf.api() method expects the url (1st argument) to be a full absolute URL string, not a relative path /
    const uri = `https://fantasysports.yahooapis.com/fantasy/v2/league/${leagueKey}/players;${filterParts.join(';')}/stats?format=json`;
    const response = await yf.api( 'GET', uri);

    const players = response.fantasy_content.league[1].players;

    // Flatten stats into readable format using statCategory map
    const statMeta = await yf.game.statCategories(leagueKey.split('.')[0]);
    const statMap = Object.fromEntries(statMeta.map(s => [s.stat_id, s.name]));

    return Object.values(players).map(p => {
      const player = p.player[0];
      const stats = (p.player[1]?.player_stats?.stats || []).reduce((acc, stat) => {
        acc[statMap[stat.stat_id] || stat.stat_id] = stat.value;
        return acc;
      }, {});

      return {
        player_key: player.player_key,
        name: player.name.full,
        team: player.editorial_team_abbr,
        position: player.display_position,
        stats
      };
    });
  } catch (err) {
    console.error('Error fetching player stats:', err);
    return [];
  }
}

/*
the yahoo-fantasy package incorrectly joins multiple filter strings with commas (,) instead of semicolons (;), which violates Yahoo's Fantasy API spec.
Solution 1: Monkey Patch the Package (Quick Fix)
You can override the .buildCollectionSubresourceURI() or intercept the filter joining logic.

But a faster fix is to manually construct the full path and use yf.api() directly:
*/
function buildLeaguePlayerURI(leagueKey, playerKeys, filters = {}) {
  const base = `league/${leagueKey}/players`;

  const filterParts = [
    `player_keys=${playerKeys.join(',')}`,
    ...Object.entries(filters).map(([k, v]) => `${k}=${v}`)
  ];

  return `${base};${filterParts.join(';')}/stats`;
}

// Usage
//const uri = buildLeaguePlayerURI('449.l.120581', playerKeys, { sort_type: 'season' });
//const result = await yf.api(uri, { format: 'json' });
