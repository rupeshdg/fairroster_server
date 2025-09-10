import express from 'express';
import dotenv from 'dotenv';
import YahooFantasy from 'yahoo-fantasy';
import util from 'util';
import jwt from 'jsonwebtoken';
//import pg_pkg from 'pg';
import connectPgSimple from 'connect-pg-simple';
import cors from 'cors';
//import { getPlayerStatsForRoster } from './utils/getPlayerFantasyStats.js';
import { fetchPlayerStatsDirect } from './utils/yahooApi.js';
import { getUserRoster } from './yahoo_data/player_data.js';
import { verifyJWT } from './middleware/authJWT.js';
import { getYahooFantasyClient } from './utils/yahooTokenManager.js';
import { app_log }  from './utils/logger.js';
import { syncYahooData, syncYahooStats } from './lib/yahooDataSync.js';
import  db  from './db/index.js';
import  { queryWithTimezone, normalizeDateToUTC }  from './db/dbutils.js';

dotenv.config();

const app = express();
app.use(express.json());
app.use((req, res, next) => {
  req.timezone = req.headers['x-time-zone'] || 'UTC';
  next();
});

const port = process.env.PORT || 8080;

const yf = new YahooFantasy(
  process.env.YAHOO_CLIENT_ID,
  process.env.YAHOO_CLIENT_SECRET,
  () => {},
  process.env.YAHOO_REDIRECT_URI
);
const frontend_url = process.env.FRONTEND_URL;
const game_list = process.env.SUPPORTED_GAME_LIST;
const cxt_game_name = process.env.CONTEXT_GAME_NAME;
const tenant_code = process.env.TENANT_CODE;
const configExpiryTime = process.env.ORDER_EXPIRY_TIME;

/*
// Configure your PostgreSQL connection
const { Pool } = pg_pkg;
const pool = new Pool({
  user: process.env.PGUSER,
  host: process.env.PGHOST,
  database: process.env.PGDATABASE,
  password: process.env.PGPASSWORD,
  port: Number(process.env.PGPORT) || 5432,
});
*/

app.use(cors({
  origin: frontend_url ,
  credentials: true // crucial for cookies to work cross-origin
}));

app.get('/auth/login', (req, res) => {
  app_log('info',"inside login: ");
  yf.auth(res);
});

app.get('/auth/callback', (req, res) => {

  yf.authCallback(req, async (err) => {
    if (err) {
      console.error('OAuth callback error:', err);
      return res.redirect('/error');
    }

    // checkout client from pool
    const client = await db.pool.connect(); 
    try {

      //app_log('info',"inside callback: 002 ");
      const refreshTokenPromise = util.promisify(yf.refreshToken.bind(yf));
      const yahooResult = await refreshTokenPromise();

      //app_log('info','Yahoo Profile:', userData);
      //app_log('info',"yahooResult: ", yahooResult);
      const user = await yf.user; // Or game.meta() etc.
      //app_log('info',"Logged user :",user);
      const userInfo = await yf.user.games();

      //DB call
      const db_result = await client.query (
		  'select create_user ($1, $2, $3, $4, $5)' ,
	        [ tenant_code, userInfo.guid, yahooResult.access_token,  yahooResult.expires_in , yahooResult.refresh_token ]
      );
      app_log('info',"DB Result. user_id : ", db_result.rows[0].create_user);
      const userId = db_result.rows[0].create_user.user_id;
      const tenantId = db_result.rows[0].create_user.tenant_id;

      if  ( db_result.rows[0].create_user.isnewuser ){
	      //sycn yahoo data for the user now.
        app_log('info',"Running tenant synch for user_id : ", userId);
        const synch_status = await syncYahooData( userId, game_list, tenant_code); 
      }
      else {
        app_log('info',"Running stats synch : ", userId);
        const synch_status = await syncYahooStats( userId, game_list, tenant_code);         
      }

      const userPayload = {
        user_id : userId
      };
      const jwtToken = jwt.sign(userPayload, process.env.JWT_SECRET, {
        expiresIn: (yahooResult.expires_in*1000)
      });

      //const redirectUrl = `${frontend_url}/roster?token=${jwtToken}`;
      const redirectUrl = `${frontend_url}/home?token=${jwtToken}`;
      //const redirectUrl = `${frontend_url}/roster?token=${yahooResult.access_token}`;
      return res.redirect(redirectUrl);

    } catch (error) {
      console.error('Token refresh or meta fetch error:', error);
      return res.redirect('/error');
    }
    finally {
    	client.release(); // release the client back to the pool
    }
  });
});


app.get('/auth/user/appconfig', verifyJWT, async (req, res) => {
  // checkout client from pool
  const client = await db.pool.connect(); 
  try {
      const user_id = (req.user.user_id);
      const game_name = (req.query.game_name);

      //DB call
      const db_result = await client.query (
		      'select get_app_config ($1, $2, $3)' ,
	        [ tenant_code, user_id, game_name ]
      );
      app_log('info',"DB Result. get_app_config : ", db_result.rows[0].get_app_config);
      //app_log('info',"DB Result. get_app_config : ", db_result.rows[0].get_app_config.status);
    
      app_log('info',"Running stats synch  : ", user_id);
      const synch_status = await syncYahooStats( user_id, game_list, tenant_code);    

      res.json( { app_config:  db_result.rows[0].get_app_config} );

  } catch (err) {
    console.error('Profile error:', err);
    res.status(500).json({ error: 'Failed to fetch profile' });
  }
  finally {
    client.release(); // release the client back to the pool
  }
});

app.get('/auth/user/home', verifyJWT, async (req, res) => {
  // checkout client from pool
  const client = await db.pool.connect(); 
  app_log('info',"home.rq.query : ", req.query);
  try {
      const user_id = (req.user.user_id);
      const game_name = (req.query.game_name);
      const league_key = (req.query.league_key);
      const season = (req.query.season);

      //DB call
      //app_log('info',"Home PAram. : ", tenant_code, ",", user_id, ",",game_name, ",",league_key,",",season);
      const db_result = await client.query (
		  'select getUserHome ($1, $2, $3, $4, $5)' ,
	        [ tenant_code, user_id, game_name, league_key, season ]
      );
      //app_log('info',"DB Result. getUserHome : ", db_result.rows[0].getuserhome);
      app_log('info',"DB Result. getUserHome : ", db_result.rows[0].getuserhome.status);
      
      res.json( { league_info:  db_result.rows[0].getuserhome} );

  } catch (err) {
    console.error('Profile error:', err);
    res.status(500).json({ error: 'Failed to fetch profile' });
  }
  finally {
    client.release(); // release the client back to the pool
  }
});


app.get('/auth/user/roster', verifyJWT, async (req, res) => {
  // checkout client from pool
  const client = await db.pool.connect(); 
  try {
      const user_id = (req.user.user_id);
      const game_name = (req.query.game_name);
      const league_key = (req.query.league_key);
      const season = (req.query.season);

      //DB call
      app_log('info',"Roster PAram. : ", tenant_code, ",", user_id, ",",game_name, ",",league_key,",",season);
      
      const db_result = await client.query (
		    'select getUserRoster ($1, $2, $3, $4, $5)' ,
	        [ tenant_code, user_id, game_name, league_key, season ]
      );
      //app_log('info',"DB Result. : ", db_result.rows[0].getuserroster);
      app_log('info',"DB Result. getUserRoster : ", db_result.rows[0].getuserroster.status);
      
      res.json( { roster_data:  db_result.rows[0].getuserroster} );

  } catch (err) {
    console.error('Profile error:', err);
    res.status(500).json({ error: 'Failed to fetch profile' });
  }
  finally {
    client.release(); // release the client back to the pool
  }
});

app.get('/auth/user/market', verifyJWT, async (req, res) => {
  // checkout client from pool
  const client = await db.pool.connect(); 
  try {
      const user_id = (req.user.user_id);
      const game_name = (req.query.game_name);
      const league_key = (req.query.league_key);
      const season = (req.query.season);

      //app_log('info',"Before get_market req.timezone : ",req.timezone);
      //DB call
      const db_result = await queryWithTimezone ( client, req.timezone, 
		    'select get_market ( $1, $2, $3, $4)' ,
	          [ user_id, game_name, league_key, season ]
      );
      //app_log('info',"DB Result. : ", db_result.rows[0].getuserroster);
      app_log('info', "DB Result. get_market : ", db_result.rows[0].get_market.status);
      
      res.json( { market_orders:  db_result.rows[0].get_market} );

  } catch (err) {
    console.error('Profile error:', err);
    res.status(500).json({ error: 'Failed to fetch profile' });
  }
  finally {
    client.release(); // release the client back to the pool
  }
});

app.get('/auth/user/repomarket', verifyJWT, async (req, res) => {
  // checkout client from pool
  const client = await db.pool.connect(); 
  try {
      const user_id = (req.user.user_id);
      const game_name = (req.query.game_name);
      const league_key = (req.query.league_key);
      const season = (req.query.season);

      //DB call
      app_log('info',"RepoMarket PAram. : ", user_id, ",", game_name, ", repo ," , league_key,",",season);

      const db_result = await queryWithTimezone ( client, req.timezone, 
		    'select get_market ( $1, $2, $3, $4, $5)' ,
	        [ user_id, game_name, 'repo', league_key, season ]
      );
      //app_log('info',"DB Result. : ", db_result.rows[0].getuserroster);
      app_log('info', "DB Result. get repo market : ", db_result.rows[0].get_market.status);
      
      res.json( { market_orders:  db_result.rows[0].get_market} );

  } catch (err) {
    console.error('Profile error:', err);
    res.status(500).json({ error: 'Failed to fetch profile' });
  }
  finally {
    client.release(); // release the client back to the pool
  }
});

app.get('/auth/user/otrmarket', verifyJWT, async (req, res) => {
  // checkout client from pool
  const client = await db.pool.connect(); 
  try {
      const user_id = (req.user.user_id);
      const game_name = (req.query.game_name);
      const league_key = (req.query.league_key);
      const season = (req.query.season);

      //DB call
      app_log('info',"OtrMarket PAram. : ", user_id, ",", game_name, ", outright ," , league_key,",",season);

      const db_result = await queryWithTimezone ( client, req.timezone, 
		    'select get_market ( $1, $2, $3, $4, $5)' ,
	        [ user_id, game_name, 'outright', league_key, season ]
      );
      //app_log('info',"DB Result. : ", db_result.rows[0].getuserroster);
      app_log('info',"DB Result. get outright market : ", db_result.rows[0].get_market.status);
      
      res.json( { market_orders:  db_result.rows[0].get_market} );

  } catch (err) {
    console.error('Profile error:', err);
    res.status(500).json({ error: 'Failed to fetch profile' });
  }
  finally {
    client.release(); // release the client back to the pool
  }
});

app.get('/auth/user/cbids', verifyJWT, async (req, res) => {
  // checkout client from pool
  const client = await db.pool.connect(); 
  try {

      const user_id = (req.user.user_id);
      const order_id = parseInt(req.query.order_id);
      const order_type = (req.query.order_type);

      //DB call
      const db_result = await queryWithTimezone ( client, req.timezone, 
		    'select get_order_bidlist ( $1, $2, $3, $4)' ,
	        [ user_id, order_id, order_type, cxt_game_name ]
      );
      //app_log('info',"DB Result. : ", db_result.rows[0].getuserroster);
      app_log('info',"DB Result. get_bidlist : ", db_result.rows[0].get_order_bidlist.status);
      
      res.json( { order_bidlist:  db_result.rows[0].get_order_bidlist} );

  } catch (err) {
    console.error('Profile error:', err);
    res.status(500).json({ error: 'Failed to fetch profile' });
  }
  finally {
    client.release(); // release the client back to the pool
  }
});

app.get('/auth/user/tradeb', verifyJWT, async (req, res) => {
  // checkout client from pool
  //app_log('info',"Inside tradeb : ");
  const client = await db.pool.connect(); 
  try {

      const user_id = (req.user.user_id);
      const game_name = (req.query.game_name);
      const league_key = (req.query.league_key);
      const season = (req.query.season);

      //DB call
      app_log('info',"get_trade_history : ", user_id, ",", game_name, ", " , league_key,",",season);
      const db_result = await queryWithTimezone ( client, req.timezone, 
		    'select get_trade_history ( $1, $2, $3, $4)' ,
	        [ user_id, game_name, league_key, season ]
      );
      //app_log('info',"DB Result. : ", db_result.rows[0].getuserroster);
      app_log('info',"DB Result. get_trade_history : ", db_result.rows[0].get_trade_history.status);
      
      res.json( { trades:  db_result.rows[0].get_trade_history} );

  } catch (err) {
    console.error('Profile error:', err);
    res.status(500).json({ error: 'Failed to fetch profile' });
  }
  finally {
    client.release(); // release the client back to the pool
  }
});

app.post('/auth/user/cancelbid', verifyJWT, async (req, res) => {

  // checkout client from pool
  app_log('info',"Inside cancelbid : ");
  const client = await db.pool.connect(); 
  try {

      const user_id = (req.user.user_id);
      const { bid_id } = req.body;
      //DB call
      app_log('info',"Sending cancelbid for bid id: ", bid_id);
      const db_result = await client.query(
      		`update fsr_market_bids set bid_status='canceled'::fb_status_enum
	           where bidder_id=$1 and bid_id=$2 `,
	        [ user_id, bid_id ]
      );
      app_log('info','Rows updated:', db_result.rowCount); // number of rows affected
      
      if ( db_result.rowCount > 0 ){
     	 res.json( { status:  'success' });
      }else {
     	 res.json( { status:  'failed' });
      }

  } catch (err) {
    console.error('Profile error:', err);
    res.status(500).json({ error: 'Failed to fetch profile' });
  }
  finally {
    client.release(); // release the client back to the pool
  }
});

app.post('/auth/user/switchrmarket', verifyJWT, async (req, res) => {

  // checkout client from pool
  app_log('info',"Inside switchrmarket : ");
  const client = await db.pool.connect(); 
  try {

      const user_id = (req.user.user_id);
      const { rapid_order } = req.body;
      //DB call
      app_log('info',"Sending switchrmarket : ", rapid_order);
      const db_result = await client.query(
      		`
		update fsr_leagues fl set league_settings=JSONB_SET(league_settings,'{rapid_order}',$2)
		from fsr_league_users flu
		where flu.user_id=$1
		and flu.role = 'manager'::league_role_enum
		and fl.tenant_id = flu.tenant_id
		and fl.league_key = flu.league_key 
	        `,
	        [ user_id, rapid_order ]
      );
      app_log('info','Rows updated:', db_result.rowCount); // number of rows affected
      
      if ( db_result.rowCount > 0 ){
     	 res.json( { status:  'success' });
      }else {
     	 res.json( { status:  'failed' });
      }

  } catch (err) {
    console.error('Profile error:', err);
    res.status(500).json({ error: 'Failed to fetch profile' });
  }
  finally {
    client.release(); // release the client back to the pool
  }
});

app.post('/auth/user/posttrade', verifyJWT, async (req, res) => {

  // checkout client from pool
  const client = await db.pool.connect(); 

  try {
    const user_id = req.user?.user_id;
    const {
      owner_id, 
      team_id,
      player_key,
      order_type,
      askPrice,
      expiryDate
    } = req.body;

    //  Basic validation
    if (!user_id) return res.status(401).json({ error: 'Unauthorized: Missing user ID' });
    if (user_id !== owner_id) return res.status(401).json({ error: 'Unauthorized: Not a roster owner.' });

    if (!team_id || typeof team_id !== 'number') {
      return res.status(400).json({ error: 'Invalid or missing team_id' });
    }

    if (!player_key || typeof player_key !== 'string') {
      return res.status(400).json({ error: 'Invalid or missing player_key' });
    }

    if (!order_type || typeof order_type !== 'string' ) {
      return res.status(400).json({ error: 'Invalid or missing order_type' });
    }

    if (!askPrice || isNaN(Number(askPrice))) {
      return res.status(400).json({ error: 'Invalid askPrice' });
    }

    if (!expiryDate || isNaN(Date.parse(expiryDate))) {
      return res.status(400).json({ error: 'Invalid expiryDate' });
    }

    //const expiryDateOnly = new Date(expiryDate).toISOString().split('T')[0]; // → '2025-05-12'
    //const expiryDateTimeString = `${expiryDateOnly}T${configExpiryTime}`; // '2025-05-12T23:59:00'
    //const expiryDateTime = new Date(expiryDateTimeString); // final Date object for DB
    const expiryDateTime = new Date(expiryDate); // final Date object for DB

    //FIXME Why this?
    //const tenant_code = 'your_tenant'; // TODO: load dynamically
    //const game_name = 'nfl'; // TODO: derive from context or config
   
    //const timeNow = await queryWithTimezone(client, req.timezone, "SELECT TO_CHAR(NOW(), 'YYYY-MM-DD HH24:MI:SS TZ') AS local_time");
    //app_log('info',"DB Time (formatted):", timeNow.rows[0].local_time);

    const db_result = await client.query(
      'select post_trade_order ($1, $2, $3, $4, $5, $6)',
      [
        user_id,
        team_id,
        player_key,
        order_type,
        Number(askPrice),
        expiryDateTime
      ]
    );

    app_log('info','select post_trade_order (', user_id,',',team_id,',',player_key,',',order_type,',',askPrice,',',expiryDateTime, ');' );

    const response = db_result.rows?.[0]?.post_trade_order;

    app_log('info','DB post_trade_order result:', response);

    res.json({ trade_order: response });
    //handlred on client side
    //const redirectUrl = `${frontend_url}/market?token=${jwtToken}`;
    //return res.redirect(redirectUrl);

  } catch (err) {
    console.error('posttrade error:', err);
    res.status(500).json({ error: 'Internal server error' });
  }
  finally {
    client.release(); // release the client back to the pool
  }
});

app.post('/auth/user/postplayertrade', verifyJWT, async (req, res) => {

  // checkout client from pool
  const client = await db.pool.connect(); 

  try {
    const user_id = req.user?.user_id;

    app_log('info','postplayertrade.req.body :',req.body);

    const {
      league_key,
      owner_id, 
      team_id,
      player_key,
      player_list,
      order_type,
      expiryDate,
      start_date,
      end_date
    } = req.body;

    //  Basic validation
    if (!user_id) return res.status(401).json({ error: 'Unauthorized: Missing user ID' });
    if (user_id !== owner_id) return res.status(401).json({ error: 'Unauthorized: Not a roster owner.' });

    if (!team_id || typeof team_id !== 'number') {
      return res.status(400).json({ error: 'Invalid or missing team_id' });
    }

    if (!player_list ) {
      return res.status(400).json({ error: 'Invalid or missing player_list' });
    }

    if (!order_type || typeof order_type !== 'string' ) {
      return res.status(400).json({ error: 'Invalid or missing order_type' });
    }

    if (!expiryDate || isNaN(Date.parse(expiryDate))) {
      return res.status(400).json({ error: 'Invalid expiryDate' });
    }

    if ( order_type !== 'outright' && (!end_date || isNaN(Date.parse(end_date)))) {
      return res.status(400).json({ error: 'Invalid end_date' });
    }
    if ( order_type !== 'outright' && (!start_date || isNaN(Date.parse(start_date)))) {
      return res.status(400).json({ error: 'Invalid start_date' });
    }


    //const expiryDateOnly = new Date(expiryDate).toISOString().split('T')[0]; // → '2025-05-12'
    //const expiryDateTimeString = `${expiryDateOnly}T${configExpiryTime}`; // '2025-05-12T23:59:00'
    //const expiryDateTime = new Date(expiryDateTimeString); // final Date object for DB
    const expiryDateTime = new Date(expiryDate); // final Date object for DB

    //FIXME Why this?
    //const tenant_code = 'your_tenant'; // TODO: load dynamically
    //const game_name = 'nfl'; // TODO: derive from context or config
   
    //const timeNow = await queryWithTimezone(client, req.timezone, "SELECT TO_CHAR(NOW(), 'YYYY-MM-DD HH24:MI:SS TZ') AS local_time");
    //app_log('info',"DB Time (formatted):", timeNow.rows[0].local_time);

    let db_result = {};

    if ( order_type === 'outright' ) {
    	db_result = await client.query(
      	   'select post_player_trade_order ($1, $2, $3, $4, $5, $6, $7)',
      		[
		league_key,
	        user_id,
	        team_id,
	        player_key,
	        player_list,
	        order_type,
	        expiryDateTime
	      ]
	    );
    }
    else {
    	db_result = await client.query(
      	   'select post_player_trade_order ($1, $2, $3, $4, $5, $6, $7, $8, $9)',
      		[
		league_key,
	        user_id,
	        team_id,
	        player_key,
	        player_list,
	        order_type,
	        expiryDateTime,
		start_date,
		end_date
	      ]
	    );
    }

    app_log('info','select post_player_trade_order (', user_id,',',team_id,',',player_list,',',order_type,',',expiryDateTime, ');' );

    const response = db_result.rows?.[0]?.post_player_trade_order;

    app_log('info','DB post_player_trade_order result:', response);

    res.json({ trade_order: response });
    //handlred on client side
    //const redirectUrl = `${frontend_url}/market?token=${jwtToken}`;
    //return res.redirect(redirectUrl);

  } catch (err) {
    console.error('posttrade error:', err);
    res.status(500).json({ error: 'Internal server error' });
  }
  finally {
    client.release(); // release the client back to the pool
  }
});

app.post('/auth/user/postrepo', verifyJWT, async (req, res) => {

  // checkout client from pool
  const client = await db.pool.connect(); 

  try {
    const user_id = req.user?.user_id;
    const {
      owner_id, 
      team_id,
      player_key,
      order_type,
      askPrice,
      start_date,
      end_date,
      expiryDate
    } = req.body;

    app_log('info',"postrepo. req.body :",req.body);

    //  Basic validation
    if (!user_id) return res.status(401).json({ error: 'Unauthorized: Missing user ID' });
    if (user_id !== owner_id) return res.status(401).json({ error: 'Unauthorized: Not a roster owner.' });

    if (!team_id || typeof team_id !== 'number') {
      return res.status(400).json({ error: 'Invalid or missing team_id' });
    }

    if (!player_key || typeof player_key !== 'string') {
      return res.status(400).json({ error: 'Invalid or missing player_key' });
    }

    if (!order_type || typeof order_type !== 'string' ) {
      return res.status(400).json({ error: 'Invalid or missing order_type' });
    }

    if (!askPrice || isNaN(Number(askPrice))) {
      return res.status(400).json({ error: 'Invalid askPrice' });
    }
    if (!start_date  || isNaN(Date.parse(start_date))) {
      return res.status(400).json({ error: 'Invalid startDate' });
    }
    if (!end_date || isNaN(Date.parse(end_date))) {
      return res.status(400).json({ error: 'Invalid endDate' });
    }
    if (!expiryDate || isNaN(Date.parse(expiryDate))) {
      return res.status(400).json({ error: 'Invalid expiryDate' });
    }

    //const expiryDateOnly = new Date(expiryDate).toISOString().split('T')[0]; // → '2025-05-12'
    //const expiryDateTimeString = `${expiryDateOnly}T${configExpiryTime}`; // '2025-05-12T23:59:00'
    //const expiryDateTime = new Date(expiryDateTimeString); // final Date object for DB
    const expiryDateTime = new Date(expiryDate); // final Date object for DB

    //FIXME Why this?
    //const tenant_code = 'your_tenant'; // TODO: load dynamically
    //const game_name = 'nfl'; // TODO: derive from context or config

    const startDate = normalizeDateToUTC(start_date);
    const endDate = normalizeDateToUTC(end_date);

    const db_result = await client.query(
      'select post_repo_order ($1, $2, $3, $4, $5, $6, $7, $8)',
      [
        user_id,
        team_id,
        player_key,
        order_type,
        Number(askPrice),
        startDate,
	endDate,
        expiryDateTime
      ]
    );

    const response = db_result.rows?.[0]?.post_repo_order;

    app_log('info','DB post_repo_order result:', response);

    res.json({ trade_order: response });

  } catch (err) {
    console.error('posttrade error:', err);
    res.status(500).json({ error: 'Internal server error' });
  }
  finally {
    client.release(); // release the client back to the pool
  }
});

app.post('/auth/user/postbid', verifyJWT, async (req, res) => {

  // checkout client from pool
  const client = await db.pool.connect(); 

  try {
    const user_id = req.user?.user_id;
    const {
      league_key,
      order_id, 
      player_id,
      player_fsrteam_id,
      player_list,
      drop_player_list,
      order_type,
      market_type,
      bidPrice
    } = req.body;

    app_log('info',"postbid. user_id :",user_id);
    app_log('info',"postbid. req.body :",req.body);

    //  Basic validation
    if (!user_id) return res.status(401).json({ error: 'Unauthorized: Missing user ID' });

    if (!order_id || typeof order_id !== 'number') {
      return res.status(400).json({ error: 'Invalid or missing order_id' });
    }

    if (!market_type || typeof market_type !== 'string') {
      return res.status(400).json({ error: 'Invalid or missing market_type' });
    }

    if (market_type === 'cash' && (!player_id || typeof player_id !== 'number')) {
      return res.status(400).json({ error: 'Invalid or missing player_id' });
    }

    if (market_type === 'player' && !player_list ) {
      return res.status(400).json({ error: 'Missing player_list' });
    }

    if (!player_fsrteam_id || typeof player_fsrteam_id !== 'number') {
      return res.status(400).json({ error: 'Invalid or missing player fsrteam_id' });
    }

    if (!order_type || typeof order_type !== 'string' ) {
      return res.status(400).json({ error: 'Invalid or missing order_type' });
    }

    if (market_type === 'cash' && (!bidPrice || isNaN(Number(bidPrice)))) {
      return res.status(400).json({ error: 'Invalid bidPrice' });
    }

    let db_result = {};

    if ( market_type === 'cash' ) {
	    db_result = await client.query(
	      'select post_cash_bid ($1, $2, $3, $4, $5, $6, $7 )',
	      [
	        user_id,
	        order_id,
	        player_id,
	        player_fsrteam_id,
	        order_type,
	        Number(bidPrice),
		drop_player_list
	      ]
	    );
    	const response = db_result.rows?.[0]?.post_cash_bid;
    	app_log('info','DB post_cash_bid result:', response);
    	res.json({ cash_bid: response });
    }
    else {
	    db_result = await client.query(
	      'select post_player_bid ($1, $2, $3, $4, $5, $6, $7, $8 )',
	      [
                league_key,
	        user_id,
	        order_id,
	        player_list,
	        player_fsrteam_id,
	        order_type,
                market_type,
		drop_player_list
	      ]
	    );
    	const response = db_result.rows?.[0]?.post_player_bid;
    	app_log('info','DB post_player_bid result:', response);
    	res.json({ player_bid: response });
    }

  } catch (err) {
    console.error('cash_bid error:', err);
    res.status(500).json({ error: 'Internal server error' });
  }
  finally {
    client.release(); // release the client back to the pool
  }
});

app.post('/auth/user/postacceptbid', verifyJWT, async (req, res) => {

  // checkout client from pool
  const client = await db.pool.connect(); 

  try {
    const user_id = req.user?.user_id;
    const {
      order_id, 
      order_type,
      bid_id, 
      offer_id, 
    } = req.body;

    app_log('info',"postbid. user_id :",user_id);
    app_log('info',"postbid. req.body :",req.body);

    //  Basic validation
    if (!user_id) return res.status(401).json({ error: 'Unauthorized: Missing user ID' });

    if (!order_id || typeof order_id !== 'number') {
      return res.status(400).json({ error: 'Invalid or missing order_id' });
    }

    if (!order_type || typeof order_type !== 'string' ) {
      return res.status(400).json({ error: 'Invalid or missing order_type' });
    }

    if (!bid_id || isNaN(Number(bid_id))) {
      return res.status(400).json({ error: 'Invalid bid_id' });
    }

    if (!offer_id || isNaN(Number(offer_id))) {
      return res.status(400).json({ error: 'Invalid offer_id' });
    }

    let db_result = {};

    db_result = await client.query(
	'select post_accept_players_bid ($1, $2, $3, $4, $5 )',
	[
	user_id,
	order_id,
	order_type,
	bid_id,
	offer_id
	]
    );

    const response = db_result.rows?.[0]?.post_accept_players_bid;

    app_log('info','DB post_accept_players_bid result:', response);

    res.json({ accept_bid: response });

  } catch (err) {
    console.error('cash_bid error:', err);
    res.status(500).json({ error: 'Internal server error' });
  }
  finally {
    client.release(); // release the client back to the pool
  }
});

app.post('/auth/user/cancelorder', verifyJWT, async (req, res) => {

  // checkout client from pool
  const client = await db.pool.connect(); 

  try {
    const user_id = req.user?.user_id;
    const {
      order_id,
      player_key
    } = req.body;

    app_log('info',"postcancelorder. user_id :",user_id);
    app_log('info',"postcancelorder. req.body :",req.body);

    //  Basic validation
    if (!user_id) return res.status(401).json({ error: 'Unauthorized: Missing user ID' });

    if (!order_id || typeof order_id !== 'number') {
      return res.status(400).json({ error: 'Invalid or missing order_id' });
    }

    if (!player_key || typeof player_key !== 'string') {
      return res.status(400).json({ error: 'Invalid or missing player_key' });
    }

    const db_result = await client.query(
      'select post_cancel_order ($1, $2, $3 )',
      [
        user_id,
        order_id,
        player_key
      ]
    );

    const response = db_result.rows?.[0]?.post_cancel_order;

    app_log('info','DB post_cancel_order result:', response);

    res.json({ cancel_order: response });

  } catch (err) {
    console.error('cash_bid error:', err);
    res.status(500).json({ error: 'Internal server error' });
  }
  finally {
    client.release(); // release the client back to the pool
  }
});



/////////////////////////API to get data from Yahoo /////////////////////////////////////////////
app.get('/auth/user/yhome', verifyJWT, async (req, res) => {
  try {
    //const { access_token } = req.user;
    //yf.setUserToken(access_token);

    const yf = await getYahooFantasyClient(req.user.user_id);

    //const user = await yf.user; // Or game.meta() etc.
    const userInfo = await yf.user.games();
    const userGuid = userInfo.guid;
    const fsGames = userInfo.games
  			  .filter(game => game.name.toLowerCase() === cxt_game_name );

    // Sort football games by season (descending)
    fsGames.sort((a, b) => parseInt(b.season) - parseInt(a.season));

    // Get the most recent football game
    const latestGame = fsGames[0];

    //debug
    app_log('info',"Latest Game :",latestGame);

    if (latestGame) {
      const latestSeason = latestGame.season;
      const latestGameKey = latestGame.game_key;
      const currentWeek = latestGame.current_week || 1;

      const game_league = await yf.user.game_leagues(latestGameKey);

      app_log('info',"Latest League :",JSON.stringify(game_league));
      const leagueKey = game_league.games[0].leagues[0].league_key;
      const league_setting = await yf.league.settings(leagueKey);
      //debug
      //app_log('info',"Debug : League Setting :", JSON.stringify(league_setting));

      const leagueStanding = await yf.league.teams( game_league.games[0].leagues[0].league_key );
      const league_info = game_league.games[0].leagues[0];
      const leagueData = {
            league_key: league_info.league_key,
	    league_id : league_info.league_id,
            league_name: league_info.name,
            //league_manager: league_info.manager,
	    num_team : league_info.num_teams,
            game_code : league_info.game_code,            
	    season : league_info.season,
	    url : league_info.url,
	};
      //debug
      const teamData = [];
      for (const team of leagueStanding.teams) {
        //debug
         const team_roster_x = await yf.team.roster(team.team_key);

         //app_log('info',"userTeam:", JSON.stringify(team));
   
         const team_roster = await yf.team.roster(team.team_key);
         //app_log('info','user roster :', JSON.stringify(team_roster));
	     
         const playerKeys = team_roster.roster.map(p => p.player_key);
   
         //There is issue with yahoo-fantasy library for fetching stats, 
         //so making a direct API call
         const playerStatdata = await fetchPlayerStatsDirect( yf.yahooUserToken , leagueKey, playerKeys, {
            sort_type: 'season'
         });
         const rawPlayers = playerStatdata.fantasy_content.league[1].players;
   
   	// Convert object with numeric keys to array
         const playerArray = Object.values(rawPlayers);
   
         // Loop through each player
         //asynch function does not work inside foreach
         let player_list = [];
         for (const p of playerArray) {
            if ( p.player && p.player.length ) {
               const playerMeta =  p.player[0];
     	       const playerPoints = p.player[1]?.player_points.total;
     	       const statBlock = p.player[1]?.player_stats?.stats || [];
       	       const player_stats = await yf.player.stats(playerMeta[0].player_key);
               //debug
	       /*
               app_log('info',"Player dara : ", JSON.stringify(p.player[1]));
               app_log('info',"Player season : ", JSON.stringify(p.player[1]?.player_stats["0"].season));
               app_log('info',"Player stats : ", JSON.stringify(p.player[1]?.player_stats.stats));
               app_log('info',"Player advacd stats : ", JSON.stringify(p.player[1]?.player_advanced_stats.stats));
               //app_log('info',"Player stat : ", JSON.stringify(player_stats));
  		*/ 
       	       player_list.push({
         		player_id: player_stats.player_id,
         		player_key: player_stats.player_key,
         		name: player_stats.name.full,
         		player_team: player_stats.editorial_team_abbr,
         		position: player_stats.display_position,
         		headshots: player_stats.image_url,
         		player_profile_url: player_stats.url,
   		points : playerPoints,
       	     });
   	   }
         };

         teamData.push({
            team_key: team.team_key.trim(),
            team_name: team.name,
            manager: team.manager,
            player_list: player_list,
         });
      }
      //debug
      app_log('info',"League data : ", JSON.stringify(leagueData));
      res.json( {league_info : { league_data : leagueData, team_data: teamData }});

    } else {
      app_log('info',"No football games found.");
      res.json({ error: "No football game found for in users game list"});
    }

  } catch (err) {
    console.error('Profile error:', err);
    res.status(500).json({ error: 'Failed to fetch profile' });
  }

});

app.get('/auth/user/yroster', verifyJWT, async (req, res) => {
  try {
    //const { access_token } = req.user;
    //yf.setUserToken(access_token);
    const yf = await getYahooFantasyClient(req.user.user_id);
    //debug
    //app_log('info',"debug.roaster.yf :",yf.yahooUserToken);

    const user = await yf.user; // Or game.meta() etc.
    const userInfo = await yf.user.games();
    const userGuid = userInfo.guid;
    const footballGames = userInfo.games
  			  .filter(game => game.name.toLowerCase() === cxt_game_name );

    // Sort football games by season (descending)
    footballGames.sort((a, b) => parseInt(b.season) - parseInt(a.season));

    // Get the most recent football game
    const latestFootballGame = footballGames[0];
    //debug
    app_log('info',"Latest Gane :",latestFootballGame);

    let player_list = [];
    if (latestFootballGame) {
      const latestSeason = latestFootballGame.season;
      const latestGameKey = latestFootballGame.game_key;
      const currentWeek = latestFootballGame.current_week || 1;

      const game_league = await yf.user.game_leagues(latestGameKey);
      app_log('info',"Latest League :",JSON.stringify(game_league));
      const leagueInfo = game_league.games[0].leagues[0];
      const leagueKey = game_league.games[0].leagues[0].league_key;
      const leagueStanding = await yf.league.teams( game_league.games[0].leagues[0].league_key );

      const league_setting = await yf.league.settings(leagueKey);
      //debug
      //app_log('info',"Debug : League Setting :", JSON.stringify(league_setting));

      const userTeam = [];
      for (const team of leagueStanding.teams) {
        const team_roster_x = await yf.team.roster(team.team_key);
        const isUserTeam = team.managers.some(manager =>  manager.guid === userGuid )
        if (isUserTeam) {
          userTeam.push({
            team_key: team.team_key.trim(),
            team_name: team.name,
          });
        }
      }

      //app_log('info',"userTeam:", userTeam);

      const team_roster = await yf.team.roster(userTeam[0].team_key);
      //app_log('info','user roster :', team_roster);
      const playerKeys = team_roster.roster.map(p => p.player_key);

      //There is issue with yahoo-fantasy library for fetching stats, 
      //so making a direct API call
      const playerStatdata = await fetchPlayerStatsDirect( yf.yahooUserToken, leagueKey, playerKeys, {
         sort_type: 'season'
      });
      const rawPlayers = playerStatdata.fantasy_content.league[1].players;

	// Convert object with numeric keys to array
      const playerArray = Object.values(rawPlayers);

      // Loop through each player
      //asynch function does not work inside foreach
      //playerArray.forEach((p, index) => {
      for (const p of playerArray) {
         if ( p.player && p.player.length ) {
            const playerMeta =  p.player[0];
  	    const playerPoints = p.player[1]?.player_points.total;
  	    const statBlock = p.player[1]?.player_stats?.stats || [];
    	    const player_stats = await yf.player.stats(playerMeta[0].player_key);
            //debug
            //app_log('info',"Player data : ", JSON.stringify(p.player));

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

      const rosterData = ({ league_info: leagueInfo, team_info : userTeam, manager: team_roster.managers[0].nickname, player_list : player_list }); 
      res.json( { roster_data: rosterData});

    } else {
      app_log('info',"No football games found.");
      res.json({ error: "No football game found for in users game list"});
    }

  } catch (err) {
    console.error('Profile error:', err);
    res.status(500).json({ error: 'Failed to fetch profile' });
  }

});

app.get('/auth/user', verifyJWT, async (req, res) => {
  console.error('/auth/user error:', req.user);
  try {
    //const { access_token } = req.user;
    const yf = await getYahooFantasyClient(req.user.user_id);
    const roster = await getUserRoster(yf);
    res.json(roster);
  } catch (err) {
    res.status(500).json({ error: 'Failed to fetch roster' });
  }
});


app.get('/error', (req, res) => {
  res.status(500).send('Authentication failed.');
});


//example from https://developer.yahoo.com/sign-in-with-yahoo/

/////////////////////////////////
app.listen(port, () => {
  app_log('info',`Server running at http://localhost:${port}`);
});

