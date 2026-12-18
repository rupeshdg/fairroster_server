# FairRoster Server

The backend API for a **fantasy sports player exchange**: managers in a fantasy league can trade, borrow, and lend players with each other, using cash or other players.

It is a Node.js / Express server that:

- signs users in with **Yahoo! Fantasy (OAuth 2.0)** and issues its own JWTs,
- syncs each user's leagues, teams, rosters and player stats from the Yahoo Fantasy API into PostgreSQL,
- serves the market, order, bid and trade endpoints that the web client uses.

Related repositories: the web client, [fairroster_webapp](https://github.com/rupeshdg/fairroster_webapp), and the database schema, [fairroster_db](https://github.com/rupeshdg/fairroster_db).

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
- PostgreSQL 13 or later, with the application's schema and stored functions installed (see [Database](#database))
- A Yahoo Developer app with **Fantasy Sports** read permission. Create one at <https://developer.yahoo.com/apps/> and set its redirect URI to `<your-server-url>/auth/callback`.

### Install and run

```bash
git clone https://github.com/rupeshdg/fairroster_server.git
cd fairroster_server
npm install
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

The server keeps users, OAuth tokens, rosters, orders, bids and trades in PostgreSQL. Most business logic is in **PostgreSQL stored functions** that the server calls, such as `create_user`, `validate_user` and `set_user_auth`. The schema, stored functions and setup steps are in the [fairroster_db](https://github.com/rupeshdg/fairroster_db) repository. Install them in your database before starting the server.

`db/dbutils.js` runs queries with the session time zone set to the caller's time zone, which the client sends in the `X-Time-Zone` header.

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
├── start_server, stop_server, restart_server, server_status   # pm2 helpers
└── .env.example
```

## Security notes

- The repository contains **no credentials**. Keep every secret in `.env` or in your deployment's secret store.
- Use a strong, unique `JWT_SECRET`, and serve the API over HTTPS in production.
- Some log statements print user and token details. Review or remove them before running in production.

## Contributing

Contributions are welcome.

1. Fork the repository and create a feature branch: `git checkout -b feature/my-change`
2. Make your changes. Keep them focused, and follow the existing code style.
3. Open a pull request that describes the change.

To report a bug or request a feature, open an issue.

## License

Released under the [MIT License](LICENSE).

"Yahoo!" is a trademark of its owner. This project is not affiliated with or endorsed by Yahoo.
