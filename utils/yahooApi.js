// utils/yahooApi.js
import axios from 'axios';

/**
 * Call Yahoo Fantasy API directly with access token.
 * @param {string} accessToken - OAuth2 access token
 * @param {string} leagueKey - e.g., '449.l.120581'
 * @param {string[]} playerKeys - e.g., ['449.p.5479', '449.p.32193']
 * @param {object} options - { sort_type?: 'season' | 'week', sort_week?: number }
 */
export async function fetchPlayerStatsDirect(accessToken, leagueKey, playerKeys, options = {}) {
  const baseUrl = 'https://fantasysports.yahooapis.com/fantasy/v2';
  const filters = [
    `player_keys=${playerKeys.join(',')}`,
    `sort_type=${options.sort_type || 'season'}`
  ];

  if (options.sort_type === 'week' && options.sort_week) {
    filters.push(`sort_week=${options.sort_week}`);
  }

  const url = `${baseUrl}/league/${leagueKey}/players;${filters.join(';')}/stats?format=json`;

  const response = await axios.get(url, {
    headers: {
      Authorization: `Bearer ${accessToken}`
    }
  });

  return response.data;
}

