CREATE OR REPLACE FUNCTION generate_team_abbr(
  in_team_name text,
  in_league_key text
)
RETURNS text
LANGUAGE plpgsql
AS $$
DECLARE
  base_abbr text;
  new_abbr text;
  suffix char(1);
  attempt int := 0;
BEGIN
  -- 1️⃣ Normalize and split the team name
  -- e.g. "New York Giants" → 'NEWYORKGIANTS'
  base_abbr := upper(regexp_replace(in_team_name, '[^A-Za-z]', '', 'g'));

  -- 2️⃣ Build initial abbreviation from first letters of words if possible
  IF regexp_count(in_team_name, '\s+') > 0 THEN
    -- Take first character of each word up to 3
    SELECT upper(string_agg(substr(word, 1, 1), ''))
    INTO base_abbr
    FROM regexp_split_to_table(in_team_name, '\s+') AS word
    LIMIT 3;
  ELSE
    -- Single word → take first 3 letters
    base_abbr := upper(substr(base_abbr, 1, 3));
  END IF;

  -- 3️⃣ Trim or pad to 3 characters
  base_abbr := substr(base_abbr, 1, 3);

  -- 4️⃣ Check uniqueness within league
  new_abbr := base_abbr;

  WHILE EXISTS (
    SELECT 1 FROM fsr_teams
    WHERE league_key = in_league_key
      AND team_abbr = new_abbr
  ) LOOP
    attempt := attempt + 1;
    -- Generate variant: e.g., NYA, NYB, NYC, etc.
    suffix := chr(64 + attempt);  -- A=65 in ASCII
    new_abbr := substr(base_abbr, 1, 2) || suffix;

    -- Prevent infinite loop if more than 26 conflicts
    IF attempt > 26 THEN
      RAISE EXCEPTION 'Could not generate unique team abbreviation for %', in_team_name;
    END IF;
  END LOOP;

  RETURN new_abbr;
END;
$$;
