# FairRoster Database

The PostgreSQL schema, stored functions and triggers behind a **fantasy sports player exchange**: managers in a fantasy league can trade, borrow, and lend players with each other, using cash or other players.

Most of the business logic lives here, as PL/pgSQL functions: order matching, bids, trades, borrow/return, rosters and user sign-up. The API server calls these functions directly.

| Repository | Purpose |
|---|---|
| [fairroster_webapp](https://github.com/rupeshdg/fairroster_webapp) | React web client |
| [fairroster_server](https://github.com/rupeshdg/fairroster_server) | Node.js / Express API (Yahoo OAuth, data sync) |
| **fairroster_db** (this repo) | PostgreSQL schema and stored functions |

---

## Requirements

- PostgreSQL 13 or later
- The `uuid-ossp` extension, for `uuid_generate_v4()`

## Repository layout

```
├── schema/
│   ├── db_schema_dev.sql   # current schema: enums, tables, setup data
│   └── db_schema_prod.sql  # earlier, smaller version of the schema (kept for reference)
├── procs/                  # stored functions, one per file
└── triggers/               # roster audit trigger
```

## Setting up a database

> **Note:** the schema files are working development scripts, not one-shot migrations. They contain `DROP TABLE` statements, commented-out experiments and optional setup sections. **Read through them before running anything**, and run the parts you need section by section.

1. Create a database and an owner role. Use your own names and a strong password:

   ```sql
   CREATE ROLE fsr_owner LOGIN PASSWORD 'change-me';
   CREATE DATABASE fsr_db OWNER fsr_owner;
   \c fsr_db
   CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
   ```

2. Create the enums and tables from [`schema/db_schema_dev.sql`](schema/db_schema_dev.sql). Skip the "Clone DB" statements at the top; they're only for copying an existing database.

3. Insert a tenant row for your platform. Put your own OAuth redirect URL in `platform_auth_info`, and **keep real client secrets out of SQL files**:

   ```sql
   INSERT INTO fsr_tenant (name, code, platform_auth_info)
   VALUES ('Yahoo Fantasy Sports', 'yahoo',
           '{"redirect_url": "https://your-server.example.com/auth/callback"}');
   ```

4. Load the stored functions and the trigger:

   ```bash
   for f in procs/*.sql; do psql -d fsr_db -f "$f"; done
   psql -d fsr_db -f triggers/trg_def_fsr_roster   # trigger function
   psql -d fsr_db -f triggers/trg_fun_fsr_roster   # CREATE TRIGGER on fsr_roster
   ```

5. Optionally, apply the game and league settings from the "Manual Setup" section of the schema, such as player order, stat categories and league rules.

Then point the API server at the database with its `PG*` environment variables (see the server's `.env.example`).

## Data model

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

## Stored functions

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

Each file in `procs/` begins with a commented example call. The UUIDs and league keys in those examples are placeholders.

## Security notes

- The repository contains **no credentials or user data**. The example IDs are placeholders, and the seed `platform_auth_info` values (`test123`, `xxxx`) are dummies.
- `fsr_user_auth` stores OAuth access and refresh tokens. Restrict access to the database, and consider encrypting these columns in production.

## Contributing

Contributions are welcome. Fork the repository, create a feature branch, and open a pull request that describes the change. To report a bug or request a feature, open an issue.

## License

Released under the [MIT License](LICENSE).

"Yahoo!" is a trademark of its owner. This project is not affiliated with or endorsed by Yahoo.
