-- Enable UUID extension
--CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

-- ENUMs
CREATE TYPE signup_method_enum AS ENUM ('email', 'google','yahoo','espn','sleeper');
CREATE TYPE order_type_enum AS ENUM ('buy', 'sell');
CREATE TYPE order_status_enum AS ENUM ('open', 'closed', 'expired');
CREATE TYPE league_status_enum AS ENUM ('active', 'inactive');
CREATE TYPE bid_status_enum AS ENUM ('pending', 'accepted', 'rejected');
CREATE TYPE bid_type_enum AS ENUM ('up', 'down', 'at');
CREATE TYPE yn_enum AS ENUM ('y', 'n');
CREATE TYPE user_role_enum AS ENUM ('user', 'admin');
CREATE TYPE team_status_enum AS ENUM ('onleague', 'offleague');
CREATE TYPE player_status_enum AS ENUM ('onteam', 'freepool');
CREATE TYPE league_role_enum AS ENUM ('user', 'manager', 'commissioner');


DROP TABLE IF EXISTS  fsr_user_leagues;
DROP TABLE IF EXISTS  fsr_roster;
DROP TABLE IF EXISTS  fsr_team;
DROP TABLE IF EXISTS  fsr_market;
DROP TABLE IF EXISTS  fsr_market_bids;
DROP TABLE IF EXISTS  fsr_player;
DROP TABLE IF EXISTS  fsr_trade;
DROP TABLE IF EXISTS  fsr_user_auth;
DROP TABLE IF EXISTS  fsr_user;
DROP TABLE IF EXISTS  fsr_tenant;


-- fsr_tenant
CREATE TABLE fsr_tenant (
    tenant_id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
	code TEXT NOT NULL,
    name TEXT NOT NULL,
    logo TEXT,
    platform TEXT,
    platform_url TEXT,
    platform_auth_info JSONB, --{client_id, key, callback}
	created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP
);
--manual setup
insert into fsr_tenant ( name, code,platform_auth_info) values ('Yahoo Fantasy Sports', 'yahoo', '{"client_id":"test123","secret_key":"xxxx","redirect_url":"https://api.example.com/auth/callback"}');
---yahoo : 00000000-0000-0000-0000-000000000002

-- fsr_user
CREATE TABLE fsr_user (
    user_id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    tenant_id UUID NOT NULL REFERENCES fsr_tenant(tenant_id), -- ON DELETE CASCADE, -- for production
    user_name TEXT,
	full_name text,
    user_guid TEXT UNIQUE,
    email TEXT ,
    phone TEXT,
	is_league_mgr boolean DEFAULT false not null,
	role user_role_enum not null,
    signup_method signup_method_enum not null,
	created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP
);

-- use proc
-- store create user id not exis from login
-- store access token

-- fsr_user_auth
CREATE TABLE fsr_user_auth (
    user_id UUID PRIMARY KEY REFERENCES fsr_user(user_id), -- ON DELETE CASCADE, -- for production
    access_token TEXT NOT NULL,
	refresh_token TEXT ,
    expires_at  TIMESTAMP NOT NULL,
	created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP
);

-- fsr_games
DROP TABLE IF EXISTS fsr_games;
CREATE TABLE fsr_games (
    game_key TEXT NOT NULL,
    tenant_id UUID NOT NULL 
    game_info JSONB,
    created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (game_key, tenant_id)
);

-- fsr_leagues
CREATE TABLE fsr_leagues (
  id SERIAL PRIMARY KEY,
  league_key TEXT not null ,
  tenant_id UUID not null,
  game_key TEXT not null ,
  season TEXT,
  league_status league_status_enum not null,
  league_info jsonb,
  created_at TIMESTAMP DEFAULT NOW(),
  updated_at TIMESTAMP DEFAULT NOW(),
  unique (league_key, tenant_id)
  FOREIGN KEY (league_key, tenant_id)
    REFERENCES fsr_games (game_key, tenant_id)
    ON DELETE CASCADE
);

CREATE TABLE fsr_league_users (
  id SERIAL PRIMARY KEY,
  league_key TEXT NOT NULL,
  tenant_id UUID NOT NULL,
  user_id UUID REFERENCES fsr_user(user_id), -- ON DELETE CASCADE,
  role league_role_enum not null, 
  joined_at TIMESTAMP DEFAULT NOW(),
  UNIQUE (league_key, user_id)
  FOREIGN KEY (league_key, tenant_id)
    REFERENCES fsr_leagues (league_key, tenant_id)
    ON DELETE CASCADE
);

-- fsr_team
CREATE TABLE fsr_teams (
  team_key TEXT NOT NULL,
  league_key TEXT NOT NULL,
  tenant_id UUID NOT NULL,
  team_name TEXT,
  team_status team_status_enum not null,
  manager_id UUID REFERENCES fsr_user(user_id),
  team_info jsonb,
  PRIMARY KEY (team_key, tenant_id),
  FOREIGN KEY (league_key, tenant_id)
    REFERENCES fsr_leagues (league_key, tenant_id)
    ON DELETE CASCADE
);

-- fsr_player
CREATE TABLE fsr_player (
    id SERIAL PRIMARY KEY,
    player_id INT,
    player_key TEXT,
    player_name TEXT,
	player_status player_status_enum not null,
    team_abbr TEXT,
	player_info jsonb,
	created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP
);

-- fsr_roster
CREATE TABLE fsr_rosters (
  id SERIAL PRIMARY KEY,
  tenant_id UUID NOT NULL,

  -- Foreign keys (composite)
  team_key TEXT NOT NULL,
  league_key TEXT NOT NULL,
  player_key TEXT NOT NULL,
  owner_id UUID not null,

  is_borrowed BOOLEAN,
  start_date TIMESTAMP,
  return_date TIMESTAMP,
  is_lended BOOLEAN,
  is_on_market BOOLEAN DEFAULT FALSE,
  
  -- Lending relationships
  borrowed_from UUID,  -- FK to fsr_user
  lended_to UUID,      -- FK to fsr_user
  roster_info jsonb,
  PRIMARY KEY (owner_id, team_key, player_key, tenant_id),
  -- Composite foreign keys
  FOREIGN KEY (league_key, tenant_id)
    REFERENCES fsr_leagues (league_key, tenant_id) ON DELETE CASCADE,

  FOREIGN KEY (team_key, tenant_id)
    REFERENCES fsr_teams (team_key, tenant_id) ON DELETE CASCADE,

  FOREIGN KEY (player_key, tenant_id)
    REFERENCES fsr_players (player_key, tenant_id) ON DELETE CASCADE
	
 FOREIGN KEY (owner_id)
    REFERENCES fsr_user (user_id) ON DELETE CASCADE,

  FOREIGN KEY (borrowed_from)
    REFERENCES fsr_user (user_id) ON DELETE SET NULL,

  FOREIGN KEY (lended_to)
    REFERENCES fsr_user (user_id) ON DELETE SET NULL
);


-- One proc to call from roster api
-- store/update leagure 
-- store/update team
-- store/update player_id
-- store/updat roster

-- fsr_market
CREATE TABLE fsr_market (
    order_id SERIAL PRIMARY KEY,
    order_type order_type_enum not null,
    offered_by UUID REFERENCES fsr_user(user_id),
    offer_type order_type_enum,
    ask_price NUMERIC,
    start_date TIMESTAMP,
    end_date TIMESTAMP,
    offer_exp TIMESTAMP, --default now().day + '2day':'23:59:00'
    offer_player JSONB, --{"player_list":[{"player_id":123,"player_key":"xx-xx-xx"}]}
    bid_type bid_type_enum not null,
    order_status order_status_enum not null,
	created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP
);

-- fsr_market_bids
CREATE TABLE fsr_market_bids (
    bid_id SERIAL PRIMARY KEY,
    order_id INT REFERENCES fsr_market(order_id), -- ON DELETE CASCADE, -- for production
    bidder_id UUID REFERENCES fsr_user(user_id),
    bid_price NUMERIC ,
    ask_price NUMERIC ,
    bid_ts TIMESTAMP not null,
    bid_status bid_status_enum not null,
    bid_players JSONB,
	    created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP
);

-- fsr_trade
CREATE TABLE fsr_trade (
    trade_id SERIAL PRIMARY KEY,
    order_id INT REFERENCES fsr_market(order_id),
    bid_id INT REFERENCES fsr_market_bids(bid_id),
    is_automatch yn_enum not null,
    trade_ts TIMESTAMP not null,
	created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP
);
