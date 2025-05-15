import dotenv from 'dotenv';
import YahooFantasy from 'yahoo-fantasy';
import axios from 'axios';
import  db  from '../db/index.js';
dotenv.config();

async function refreshYahooToken(refreshToken) {
  const basicAuth = Buffer.from(
    `${process.env.YAHOO_CLIENT_ID}:${process.env.YAHOO_CLIENT_SECRET}`
  ).toString('base64');

  const response = await axios.post(
    'https://api.login.yahoo.com/oauth2/get_token',
    new URLSearchParams({
      grant_type: 'refresh_token',
      redirect_uri: process.env.YAHOO_REDIRECT_URI,
      refresh_token: refreshToken,
    }),
    {
      headers: {
        Authorization: `Basic ${basicAuth}`,
        'Content-Type': 'application/x-www-form-urlencoded',
      },
    }
  );

  return response.data; // includes access_token, expires_in, and maybe a new refresh_token
}

export async function getYahooFantasyClient(userId) {
  try {
    // Fetch user token info from the database
    const user_auth_info = await db.query(
      'select * from validate_user($1)',
      [userId]
    );

    //console.log("DB Result. user_id:", user_auth_info.rows);
    const userTokenInfo = user_auth_info.rows[0];
    console.log("YahooFantasyClient.userTokenInfo :",userTokenInfo);
    if (!userTokenInfo || userTokenInfo.token_not_found) {
      throw new Error('No Yahoo refresh token found for this user.');
    }

    let accessToken = userTokenInfo.access_token;

    // Refresh token if expired
    if (userTokenInfo.is_expired) {
      const refreshed = await refreshYahooToken(userTokenInfo.refresh_token);
      accessToken = refreshed.access_token;

      let newRefreshToken = null;
      if (refreshed.refresh_token && refreshed.refresh_token !== userTokenInfo.refresh_token) {
        newRefreshToken = refreshed.refresh_token;
      }

      // Update tokens in the database
      await db.query(
        'select set_user_auth($1, $2, $3, $4)',
        [userId, refreshed.access_token, refreshed.expires_in, newRefreshToken]
      );
    }

    const yf = new YahooFantasy(process.env.YAHOO_CLIENT_ID, process.env.YAHOO_CLIENT_SECRET);
    yf.setUserToken(accessToken);
    return yf;
  } catch (err) {
    console.error("Failed to get Yahoo Fantasy client:", err.message);
    throw err;
  }
}

