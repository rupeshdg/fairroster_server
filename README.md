# FairRoster Server

The backend API for a **fantasy sports player exchange**: managers in a fantasy league can trade, borrow, and lend players with each other, using cash or other players.

It is a Node.js / Express server that:

- signs users in with **Yahoo! Fantasy (OAuth 2.0)** and issues its own JWTs,
- syncs each user's leagues, teams, rosters and player stats from the Yahoo Fantasy API into PostgreSQL,
- serves the market, order, bid and trade endpoints that the web client uses.

This repository also contains the **PostgreSQL schema, stored functions and triggers** in [`database/`](database/). Most of the business logic lives there, as PL/pgSQL functions: order matching, bids, trades, borrow/return, rosters and user sign-up.

The web client lives in a separate repository: [fairroster_webapp](https://github.com/rupeshdg/fairroster_webapp).

---

## Tech stack

| Area        | Library                                                     |
|-------------|-------------------------------------------------------------|
| Runtime     | Node.js (ES modules)                                        |
| HTTP        | Express 4, cors                                             |
| Auth        | Yahoo OAuth 2.0 (`yahoo-fantasy`), `jsonwebtoken`           |
| Database    | PostgreSQL (`pg`)                                           |
| Config      | `dotenv`                                                    |
| CLI         | `yargs` (data-sync script)                                  |
| Process mgr | [pm2](https://pm2.keymetrics.io/) (optional, for deployment) |

## Getting started

### Prerequisites

- Node.js 18 or later and npm
- PostgreSQL 13 or later, with the `uuid-ossp` extension. Set up the schema and stored functions first (see [Database setup](#database-setup))
- A Yahoo Developer app with **Fantasy Sports** read permission. Create one at <https://developer.yahoo.com/apps/> and set its redirect URI to `<your-server-url>/auth/callback`.

### Install and run

```bash
git clone https://github.com/rupeshdg/fairroster_server.git
cd fairroster_server
npm install
# set up the database first, see "Database setup" below
cp .env.example .env     # then fill in your values
npm start                # starts the API on http://localhost:8080
```

To run it under pm2 in production:

```bash
./start_server      # pm2 start ./server.js --name fsr_server
./server_status     # status and logs
./restart_server
./stop_server
```

## Configuration

All configuration comes from environment variables, normally set in a `.env` file. Copy [`.env.example`](.env.example) to `.env` and fill it in. `.env` is ignored by git, so **never commit real credentials**.

| Variable               | Description                                                              |
|------------------------|--------------------------------------------------------------------------|
| `PORT`                 | Port to listen on (default `8080`)                                       |
| `FRONTEND_URL`         | Web client URL. Used for CORS and as the post-login redirect             |
| `JWT_SECRET`           | Secret used to sign JWTs. Use a long random value                        |
| `YAHOO_CLIENT_ID`      | Yahoo app client ID                                                      |
| `YAHOO_CLIENT_SECRET`  | Yahoo app client secret                                                  |
| `YAHOO_REDIRECT_URI`   | OAuth callback URL, `<server-url>/auth/callback`                         |
| `TENANT_CODE`          | Fantasy platform code (for example `yahoo`)                              |
| `SUPPORTED_GAME_LIST`  | Comma-separated Yahoo games to sync (for example `football`)             |
| `CONTEXT_GAME_NAME`    | Default game for the current context (for example `football`)            |
| `ORDER_EXPIRY_TIME`    | Default order expiry time of day (`HH:MM:SS`)                            |
| `PGHOST`, `PGPORT`, `PGDATABASE`, `PGUSER`, `PGPASSWORD` | PostgreSQL connection settings         |

## Database

The server keeps users, OAuth tokens, rosters, orders, bids and trades in PostgreSQL, and calls stored functions such as `create_user`, `validate_user` and `set_user_auth` for most operations. `db/dbutils.js` runs queries with the session time zone set to the caller's time zone, which the client sends in the `X-Time-Zone` header.

### Layout

```
database/
├── schema/
│   ├── db_schema_dev.sql   # current schema: enums, tables, setup data
│   └── db_schema_prod.sql  # earlier, smaller version of the schema (kept for reference)
├── procs/                  # stored functions, one per file
└── triggers/               # roster audit trigger
```

### Database setup

> **Note:** the schema files are working development scripts, not one-shot migrations. They contain `DROP TABLE` statements, commented-out experiments and optional setup sections. **Read through them before running anything**, and run the parts you need section by section.

1. Create a database and an owner role. Use your own names and a strong password:

   ```sql
   CREATE ROLE fsr_owner LOGIN PASSWORD 'change-me';
   CREATE DATABASE fsr_db OWNER fsr_owner;
   \c fsr_db
   CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
   ```

2. Create the enums and tables from [`database/schema/db_schema_dev.sql`](database/schema/db_schema_dev.sql). Skip the "Clone DB" statements at the top; they're only for copying an existing database.

3. Insert a tenant row for your platform. Put your own OAuth redirect URL in `platform_auth_info`, and **keep real client secrets out of SQL files**:

   ```sql
   INSERT INTO fsr_tenant (name, code, platform_auth_info)
   VALUES ('Yahoo Fantasy Sports', 'yahoo',
           '{"redirect_url": "https://your-server.example.com/auth/callback"}');
   ```

4. Load the stored functions and the trigger:

   ```bash
   for f in database/procs/*.sql; do psql -d fsr_db -f "$f"; done
   psql -d fsr_db -f database/triggers/trg_def_fsr_roster   # trigger function
   psql -d fsr_db -f database/triggers/trg_fun_fsr_roster   # CREATE TRIGGER on fsr_roster
   ```

5. Optionally, apply the game and league settings from the "Manual Setup" section of the schema, such as player order, stat categories and league rules.

Then set the `PG*` variables in `.env` to point the server at the database.

### Data model

| Table | Holds |
|---|---|
| `fsr_tenant` | Fantasy platforms (for example Yahoo) and their OAuth settings |
| `fsr_user`, `fsr_user_auth` | Users and their platform OAuth tokens |
| `fsr_games`, `fsr_game_settings`, `fsr_stat_category` | Games (NFL, MLB, and so on), seasons and stat categories |
| `fsr_leagues`, `fsr_league_users` | Leagues and league membership |
| `fsr_teams`, `fsr_team_managers` | Fantasy teams and their managers |
| `fsr_player`, `fsr_player_stats` | Players and their stats |
| `fsr_roster`, `fsr_repo_roster`, `fsr_roster_audit` | Rosters, borrowed/lent players, roster history |
| `fsr_market`, `fsr_market_offers`, `fsr_market_bids` | Orders on the market, their offered players, and bids |
| `fsr_trades` | Executed trades |
| `fsr_wallets`, `fsr_wallet_txns` | User wallet balances and transactions |

Order types are `pvc` (player vs cash), `pvp` (player vs player) and `outright`.

### Stored functions

| Function | Purpose |
|---|---|
| `create_user`, `validate_user`, `set_user_auth` | Sign-up or login, token lookup, token refresh |
| `syn_user_game_league` | Store a user's games and leagues synced from the platform |
| `get_app_config` | League and game configuration for a user |
| `getUserHome`, `getUserRoster` | Home dashboard and roster data |
| `get_market`, `get_order_playerlist`, `get_order_bidlist` | Market listings, players on an order, bids on an order |
| `get_trade_history` | Trade blotter |
| `post_trade_order`, `post_player_trade_order`, `post_repo_order` | Create cash, player-for-player, and borrow/lend orders |
| `post_cash_bid`, `post_player_bid`, `post_accept_players_bid` | Place and accept bids |
| `post_order_action`, `post_cancel_order` | Accept, reject, counter or cancel orders and offers |
| `post_automatch_engine` | Match orders and bids automatically |
| `post_autoreturn_engine` | Return borrowed players when their term ends |
| `generate_team_abbr`, `format_duration_label`, `enum_value_exists` | Helpers |

Each file in `database/procs/` begins with a commented example call. The UUIDs and league keys in those examples are placeholders.

## Authentication flow

1. The client sends the user to `GET /auth/login`, which redirects to Yahoo.
2. Yahoo redirects back to `GET /auth/callback`. The server exchanges the code for tokens, then creates or looks up the user with `create_user`. New users get a full Yahoo data sync; existing users get a stats refresh.
3. The server signs a JWT (`{ user_id }`) and redirects to `FRONTEND_URL/home?token=<jwt>`.
4. The client sends `Authorization: Bearer <jwt>` on every `/auth/user/*` call, and `middleware/authJWT.js` verifies it.
5. When a stored Yahoo access token expires, `utils/yahooTokenManager.js` refreshes it automatically.

## API

All `/auth/user/*` routes require a valid JWT.

| Method | Path                          | Purpose                                  |
|--------|-------------------------------|------------------------------------------|
| GET    | `/auth/login`                 | Start Yahoo OAuth sign-in                |
| GET    | `/auth/callback`              | OAuth callback; issues JWT, redirects    |
| GET    | `/auth/user/appconfig`        | League and game configuration for user   |
| GET    | `/auth/user/home`             | Home dashboard data                      |
| GET    | `/auth/user/roster`           | User's roster                            |
| GET    | `/auth/user/market`           | Market listing                           |
| GET    | `/auth/user/repomarket`       | Borrow / lend (repo) market              |
| GET    | `/auth/user/otrmarket`        | Outright trade market                    |
| GET    | `/auth/user/cbids`            | Bids on an order                         |
| GET    | `/auth/user/tradeb`           | Trade history (blotter)                  |
| POST   | `/auth/user/posttrade`        | Post a player-for-cash trade             |
| POST   | `/auth/user/postplayertrade`  | Post a player-for-player trade           |
| POST   | `/auth/user/postrepo`         | Post a borrow / lend order               |
| POST   | `/auth/user/postbid`          | Place a bid                              |
| POST   | `/auth/user/postacceptbid`    | Accept a bid                             |
| POST   | `/auth/user/cancelbid`        | Cancel a bid                             |
| POST   | `/auth/user/cancelorder`      | Cancel an order                          |
| POST   | `/auth/user/switchrmarket`    | Toggle rapid market for an order         |
| GET    | `/auth/user/yhome`, `/auth/user/yroster`, `/auth/user` | Live Yahoo data (legacy)  |

> **Note:** the latest web client also calls a few endpoints that aren't in this repository yet, such as `/auth/check-user` and the `/api/wallet` routes.

## Syncing Yahoo data manually

```bash
npm run sync -- --user <user-id> --game football --tenant yahoo
# or
scripts/runCmd <user-id> football yahoo
```

## Project structure

```
├── server.js                  # Express app and all routes
├── testapi.js                 # minimal server for testing a subset of routes
├── db/
│   ├── index.js               # PostgreSQL connection pool
│   └── dbutils.js             # time-zone-aware query helper
├── middleware/authJWT.js      # JWT verification
├── lib/yahooDataSync.js       # sync leagues, teams, rosters and stats from Yahoo
├── utils/
│   ├── yahooTokenManager.js   # per-user Yahoo client with token refresh
│   ├── yahooApi.js            # direct Yahoo Fantasy API calls
│   ├── getPlayerFantasyStats.js
│   └── logger.js
├── yahoo_data/player_data.js  # roster helpers
├── scripts/                   # data-sync CLI
├── database/                  # PostgreSQL schema, stored functions, triggers
├── start_server, stop_server, restart_server, server_status   # pm2 helpers
└── .env.example
```

## Security notes

- The repository contains **no credentials**. Keep every secret in `.env` or in your deployment's secret store.
- Use a strong, unique `JWT_SECRET`, and serve the API over HTTPS in production.
- Some log statements print user and token details. Review or remove them before running in production.
- The example IDs in `database/` are placeholders, and the seed `platform_auth_info` values (`test123`, `xxxx`) are dummies.
- `fsr_user_auth` stores OAuth access and refresh tokens. Restrict access to the database, and consider encrypting these columns in production.

## Contributing

Contributions are welcome.

1. Fork the repository and create a feature branch: `git checkout -b feature/my-change`
2. Make your changes. Keep them focused, and follow the existing code style.
3. Open a pull request that describes the change.

To report a bug or request a feature, open an issue.

## License

Released under the [MIT License](LICENSE).

"Yahoo!" is a trademark of its owner. This project is not affiliated with or endorsed by Yahoo.
