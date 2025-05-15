// syncYahooData.js
import yargs from 'yargs';
import { hideBin } from 'yargs/helpers';
import { syncYahooData } from '../lib/yahooDataSync.js'; // your actual sync logic

// Parse CLI arguments
const argv = yargs(hideBin(process.argv))
  .option('user', {
    alias: 'u',
    type: 'string',
    demandOption: true,
    describe: 'User ID (UUID from fsr_user)'
  })
  .option('game', {
    alias: 'g',
    type: 'string',
    demandOption: true,
    describe: 'Yahoo game key (e.g., nba, mlb, nfl)'
  })
  .option('tenant', {
    alias: 't',
    type: 'string',
    demandOption: true,
    describe: 'Platform name (e.g., yahoo, espn, sleeper)'
  })
  .help()
  .argv;

const { user, game, tenant } = argv;

console.log(`🔁 Starting sync for user: ${user}, game: ${game}`);

syncYahooData(user, game, tenant)
  .then(() => {
    console.log('✅ Yahoo sync complete');
    process.exit(0);
  })
  .catch((err) => {
    console.error('❌ Sync failed:', err.message);
    process.exit(1);
  });

