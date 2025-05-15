import pg_pkg from 'pg';
const { Pool } = pg_pkg;

const pool = new Pool({
  //connectionString: process.env.DATABASE_URL,
  user: process.env.PGUSER,
  host: process.env.PGHOST,
  database: process.env.PGDATABASE,
  password: process.env.PGPASSWORD,
  port: Number(process.env.PGPORT) || 5432,
  max: 20, // adjust per load
  idleTimeoutMillis: 30000,
  connectionTimeoutMillis: 10000,
});

const db = {
  query: (text, params) => pool.query(text, params),
  pool,
};

export default db;
