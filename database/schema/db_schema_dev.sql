--Clone DB
CREATE DATABASE fsr_db_bk WITH TEMPLATE fsr_db OWNER fsr_owner;
CREATE DATABASE fsr_demo_v2 WITH TEMPLATE fsr_demo OWNER fsr_owner;
drop DATABASE if EXISTS fsr_demo;
CREATE DATABASE fsr_demo WITH TEMPLATE fsr_db OWNER fsr_owner;

-- Enable UUID extension
--CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

-- ENUMs
CREATE TYPE signup_method_enum AS ENUM ('fsr','email', 'google','yahoo','espn','sleeper');
CREATE TYPE league_status_enum AS ENUM ('active', 'inactive');
CREATE TYPE yn_enum AS ENUM ('y', 'n');
CREATE TYPE user_role_enum AS ENUM ('user', 'admin');
CREATE TYPE team_status_enum AS ENUM ('onleague', 'offleague');
CREATE TYPE player_status_enum AS ENUM ('onteam', 'freepool');
CREATE TYPE league_role_enum AS ENUM ('user', 'manager', 'commissioner');

CREATE TYPE order_status_enum AS ENUM ('open', 'closed', 'canceled', 'expired');
CREATE TYPE orderby_type_enum AS ENUM ('owner', 'nonowner'); -- indicates who initiated trade. offer means owner offer to market. bid means someone else bid on player.
CREATE TYPE order_type_enum AS ENUM ('pvc', 'pvp', 'outright');
CREATE TYPE fb_status_enum AS ENUM ('pending', 'canceled','accepted', 'rejected','expired');
--alter type fb_status_enum add value 'returned';
--alter type fb_status_enum add value 'rolled';
--alter type fb_status_enum add value 'expired';

CREATE TYPE trade_status_enum AS ENUM ('executed', 'canceled','deleted', 'rolled','returned');


CREATE TYPE bid_dir_enum AS ENUM ('up', 'down', 'at');
CREATE TYPE market_type_enum AS ENUM ('cash', 'player');

CREATE TYPE wallet_txntype_enum AS ENUM ('credit', 'debit');

-- this safe 
--ALTER TYPE your_enum_type ADD VALUE 'new_value';
/*
Workaround: Fully Replace Enum (e.g., for rename/remove)
You must:
Create a new enum type
Alter all columns using the old enum to use the new enum
Drop the old enum

-- 1. Create a new enum
CREATE TYPE player_status_enum_v2 AS ENUM ('active', 'injured', 'suspended');

-- 2. Alter table to use the new enum
ALTER TABLE fsr_players
  ALTER COLUMN status TYPE player_status_enum_v2
  USING status::text::player_status_enum_v2;

-- 3. Drop the old enum
DROP TYPE player_status_enum;

-- 4. Rename new enum to old name (optional)
ALTER TYPE player_status_enum_v2 RENAME TO player_status_enum;

*/
DROP TABLE IF EXISTS  fsr_tenant;
DROP TABLE IF EXISTS  fsr_games;

DROP TABLE IF EXISTS  fsr_user;
DROP TABLE IF EXISTS  fsr_user_auth;
DROP TABLE IF EXISTS  fsr_leagues;
DROP TABLE IF EXISTS  fsr_league_users;
DROP TABLE IF EXISTS  fsr_roster;
DROP TABLE IF EXISTS  fsr_roster_audit;
DROP TABLE IF EXISTS  fsr_repo_roster;
DROP TABLE IF EXISTS  fsr_teams;
DROP TABLE IF EXISTS  fsr_team_managers;
DROP TABLE IF EXISTS  fsr_players;
DROP TABLE IF EXISTS  fsr_market;
DROP TABLE IF EXISTS  fsr_market_bids;
DROP TABLE IF EXISTS  fsr_market_offers;
DROP TABLE IF EXISTS  fsr_player;
DROP TABLE IF EXISTS  fsr_player_stats;
DROP TABLE IF EXISTS  fsr_trade;
DROP TABLE IF EXISTS  fsr_stat_category;


--Manuel Setup
--  Player Order per game code 
--  PLayer Stats per game code
--  Team abbr per league
--  league_setting
--
--
update fsr_games set game_settings = '{"player_limit": 15, "player_order": ["QB", "WR", "RB", "TE", "K", "DEF"]}'
where game_info->>'code' = 'nfl';
update fsr_games set game_settings = game_settings || '{"player_stats": [ {"Passing":["Yds","TD","Int"]}, {"Rushing":["Att","Tds","TD"]}, {"Receiving":["Rec","Yds","TD"]}, {"Misc":["2Pt","Trgt"]}, {"Fum":["Fum"]}] }'
where game_info->>'code' = 'nfl';

update fsr_games set game_settings = '{"player_limit": 26, "player_order": ["C", "RP", "SP", "1B", "2B", "3B","OF","SS","Util"]}'
where game_info->>'code' = 'mlb';
update fsr_games set game_settings = game_settings || '{"player_stats": [ {"Batting":["H/AB","R","1B","2B","3B","HR","RBI","SB","BB","HBP"]}, {"Pitching":["OUT","K","IP","W","SV","H","ER","BB"]} ]}'
where game_info->>'code' = 'mlb';

update fsr_leagues set league_settings = '{
                        "rapid_order": true,
                        "order_on_market": "1 day",
                        "rapid_order_on_market": "30 min",
                        "order_expiry_time": "23:59",
                        "player_limit": 15
}'::jsonb
where league_key in ('461.l.10001','461.l.10002');

update fsr_leagues set league_settings = '{
                        "rapid_order": true,
                        "order_on_market": "1 day",
                        "rapid_order_on_market": "30 min",
                        "order_expiry_time": "23:59",
                        "player_limit": 23
                }'::jsonb
where league_key='458.l.10004';

--set up a team abbrivations
update fsr_teams set team_abbr='TOS' where id=3;
update fsr_teams set team_abbr='SBW' where id=4;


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
insert into fsr_tenant ( name, code,platform_auth_info) values ('Yahoo Fantasy Sports', 'yahoo',
'{"client_id":"test123","secret_key":"xxxx","redirect_url":"https://api.example.com/auth/callback"}' , 
);
---yahoo : 00000000-0000-0000-0000-000000000002

/* added game_setting on fsr_games
CREATE TABLE fsr_game_settings (
  game_code TEXT not null ,
  tenant_id uuid not null,
  game_name TEXT ,
  settings JSONB,
  created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
  unique ( game_code, tenant_id)
);

insert into fsr_game_settings (game_code, tenant_id, game_name,settings) values ('nfl','00000000-0000-0000-0000-000000000001','football','{"player_order":["QB","WR","RB","TE","K","DEF"]}');
*/


-- fsr_games
DROP TABLE IF EXISTS fsr_games;
CREATE TABLE fsr_games (
    game_key TEXT NOT NULL,
    tenant_id UUID NOT NULL, -- REFERENCES fsr_tenant(tenant_id),
    game_info JSONB,
    game_settings jsonb, 
    created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (game_key, tenant_id)
);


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

insert into fsr_user (tenant_id, user_name, role,signup_method) values ('00000000-0000-0000-0000-000000000001','FSR Admin','admin'::user_role_enum, 'email'::signup_method_enum);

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




-- fsr_leagues
DROP TABLE IF EXISTS fsr_leagues;
CREATE TABLE fsr_leagues (
  id SERIAL PRIMARY KEY,
  league_key TEXT not null ,
  tenant_id UUID not null,
  game_key TEXT NOT NULL,
  manager uuid ,
  league_status league_status_enum not null,
  league_settings jsonb, 
  league_info jsonb,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  updated_at TIMESTAMPTZ DEFAULT NOW(),
  unique (league_key, tenant_id)
);


CREATE TABLE fsr_league_users (
  id SERIAL PRIMARY KEY,
  league_key TEXT NOT NULL,
  tenant_id UUID NOT NULL,
  user_id UUID, 
  role league_role_enum not null, 
  joined_at TIMESTAMPTZ DEFAULT NOW(),
  UNIQUE (league_key, user_id)
);

-- fsr_team
DROP TABLE IF EXISTS fsr_teams;
CREATE TABLE fsr_teams (
  id SERIAL PRIMARY KEY,
  team_key TEXT NOT NULL,
  league_key TEXT NOT NULL,
  tenant_id UUID NOT NULL,
  team_abbr text,  
  team_name TEXT,  
  team_info jsonb,
  created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
  UNIQUE(team_key, tenant_id)
);

DROP TABLE IF EXISTS fsr_team_managers;
CREATE TABLE fsr_team_managers (  
  id SERIAL PRIMARY KEY,
  team_key TEXT NOT NULL,
  tenant_id UUID NOT NULL,
  manager_name text,
  manager_uid text,   
  manager_info jsonb,
  is_commissioner boolean DEFAULT false,
  joined_at TIMESTAMPTZ DEFAULT NOW() ,
  UNIQUE(team_key, tenant_id) 
);

--team = roster : list of all players draft

-- fsr_player
DROP TABLE IF EXISTS fsr_player;
CREATE TABLE fsr_player (
    id SERIAL PRIMARY KEY,
    player_key TEXT NOT NULL,
	tenant_id UUID NOT NULL,
	league_key TEXT not null,	
    player_name TEXT,
	team_abbr text,
	position text,
    is_on_roster BOOLEAN DEFAULT true,
	player_status player_status_enum not null,
	player_info jsonb, --includes meta	
    created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
	UNIQUE (player_key, league_key, tenant_id)
);
alter table fsr_player add column is_on_roster boolean default true;

DROP TABLE IF EXISTS fsr_player_stats;
CREATE TABLE fsr_player_stats (
    id SERIAL PRIMARY KEY,
    player_key TEXT NOT NULL,
	tenant_id UUID NOT NULL,
	season text not null,
	league_key TEXT not null ,		
    player_points numeric,    
	player_rank numeric,    	
	stats jsonb, --includes stats
    created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
	UNIQUE (player_key, league_key, tenant_id, season)
);
alter table fsr_player_stats rename column player_stats to stats;

DROP TABLE IF EXISTS fsr_stat_category;
CREATE TABLE fsr_stat_category (
    id SERIAL PRIMARY KEY,
	game_code TEXT not null ,
    tenant_id UUID NOT NULL,	
    stat_id numeric not null,     
	stat_name text not null,
    stat_abbr text not null,
    season text,	
	stat_info jsonb , 	
	UNIQUE (tenant_id, game_code, stat_id,season)
);
alter table fsr_stat_category drop column league_key;
ALTER TABLE fsr_stat_category
ADD CONSTRAINT fsr_stat_category_ukey UNIQUE (tenant_id, game_code, stat_id,season);

-- fsr_roster
DROP TABLE IF EXISTS fsr_roster;
CREATE TABLE fsr_roster (
  id SERIAL PRIMARY KEY,
  owner_id UUID not null,  
  team_key TEXT not null,
  league_key TEXT not null,
  player_key TEXT not null,  
  is_on_market BOOLEAN DEFAULT false,
  roster_info jsonb,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  updated_at TIMESTAMPTZ DEFAULT NOW(),
  -- no FKs for speed
  UNIQUE (owner_id, team_key, player_key, league_key)
);

CREATE TABLE fsr_roster_audit (
  audit_id SERIAL PRIMARY KEY,
  deleted_at TIMESTAMPTZ DEFAULT NOW(),
  deleted_by UUID,  -- optional: populate via session context if needed
  action TEXT DEFAULT 'DELETE',  
  -- Snapshot of deleted data
  roster_id INT,
  owner_id UUID,
  team_key TEXT,
  league_key TEXT,
  player_key TEXT,
  is_on_market BOOLEAN,
  roster_info JSONB,
  created_at TIMESTAMPTZ,
  updated_at TIMESTAMPTZ
);


-- fsr_repo_roster
DROP TABLE IF EXISTS fsr_repo_roster;
CREATE TABLE fsr_repo_roster (
  id SERIAL PRIMARY KEY,
  owner_id UUID not null,  
  team_key TEXT not null,
  league_key TEXT not null,
  player_key TEXT not null,  
  borrowed_from UUID,
  lended_to UUID,
  start_date TIMESTAMPTZ,
  return_date TIMESTAMPTZ,
  is_borrowed BOOLEAN DEFAULT false,
  is_lended BOOLEAN DEFAULT false,
  roster_info jsonb,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- One proc to call from roster api
-- store/update leagure 
-- store/update team
-- store/update player_id
-- store/updat roster

-- fsr_market
DROP TABLE IF EXISTS fsr_market;
CREATE TABLE fsr_market (
    order_id SERIAL PRIMARY KEY,
	tenant_id UUID NOT NULL,
	league_key TEXT not null,
    orderby_id UUID not null ,
    orderby_type orderby_type_enum not null,
	order_type order_type_enum not null,
    market_type market_type_enum not null default 'cash' ,
    order_status order_status_enum not null,
	order_expiry TIMESTAMPTZ not null,
	order_info jsonb,
	created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP
);
--alter table fsr_market add column market_type market_type_enum not null default 'cash'::market_type_enum

DROP TABLE IF EXISTS fsr_market_offers;
CREATE TABLE fsr_market_offers (
	offer_id SERIAL PRIMARY KEY,
    order_id int not null,
	player_fsrteam_id int not null, -- own team/roster. ideally should be roster id.
    offered_by UUID not null ,
	offer_player_key text, 
    ask_price NUMERIC,
    start_date TIMESTAMPTZ,
    end_date TIMESTAMPTZ,
    offer_status fb_status_enum not null,
    offer_info jsonb,
	offered_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
	updated_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP
);

-- fsr_market_bids
DROP TABLE IF EXISTS fsr_market_bids;
CREATE TABLE fsr_market_bids (
    bid_id SERIAL PRIMARY KEY,
    order_id INT not null, 
	player_fsrteam_id int not null,  -- other team/roster ideally should be roster id.
    bidder_id UUID not null,
	bid_player_key text,
    bid_price NUMERIC ,
    start_date TIMESTAMPTZ,
    end_date TIMESTAMPTZ,
    bid_status fb_status_enum not null,    
    bid_info jsonb,
	bid_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
	updated_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP
);

-- fsr_trade
DROP TABLE IF EXISTS fsr_trades;
CREATE TABLE fsr_trades (
    trade_id SERIAL PRIMARY KEY,
    order_id INT not null,
	offer_id INT not null,
    bid_id INT not null,
    is_automatch boolean not null,
    trade_status trade_status_enum not null,    
    rr_date TIMESTAMPTZ,
	trade_info jsonb,
    trade_ts TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP
);


CREATE TABLE fsr_wallets (
  tenant_id UUID NOT NULL,
  league_key TEXT not null,
  user_id UUID not null,
  currency text  default 'USD',
  balance NUMERIC(12, 2) DEFAULT 0,
  updated_at TIMESTAMP DEFAULT now(),
  created_at TIMESTAMP DEFAULT now(),
  PRIMARY KEY (tenant_id, league_key, user_id,currency)
);

-- wallet transactions
CREATE TABLE fsr_wallet_txns (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL,
  league_key TEXT not null,
  user_id UUID not null,
  currency text  default 'USD',
  txntype wallet_txntype_enum not null,
  amount NUMERIC(12, 2) NOT NULL,
  description TEXT,
  updated_at TIMESTAMP DEFAULT now(),
  created_at TIMESTAMP DEFAULT now()
);