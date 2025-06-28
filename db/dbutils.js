
export async function queryWithTimezone(client, tz, sql, params = []) {
  //   Sanitize Time Zone
    const safeTimezone = /^[\w/]+$/.test(tz) ? tz : 'UTC';
    const validTz = await client.query(
                `SELECT name FROM pg_timezone_names WHERE name = $1 LIMIT 1`,
                [safeTimezone]
        );

    if (validTz.rowCount === 0) {
        throw new Error('Invalid time zone: ' + safeTimezone);
    }

    //console.log('req.timezone : ',validTz.rows[0].name);

    await client.query(`SET TIME ZONE '${safeTimezone}'`);

    const zoneCheck = await client.query('SHOW TIME ZONE');
    //console.log('DB session time zone:', zoneCheck.rows[0].TimeZone);


    const results = client.query(sql, params);
    //console.log('queryWithTimezone.results :',JSON.stringify(results));
    return results;
}

export function normalizeDateToUTC(input) {
  if (!input) return null;

  const date = new Date(input);

  if (isNaN(date.getTime())) {
    throw new Error(`Invalid date: ${input}`);
  }

  // Return ISO string (always UTC)
  return date.toISOString(); // e.g., "2025-05-09T20:00:00.000Z"
}

