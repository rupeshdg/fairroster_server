CREATE OR REPLACE FUNCTION format_duration_label(
  start_ts TIMESTAMPTZ,
  end_ts TIMESTAMPTZ,
  round_type TEXT DEFAULT 'd'  -- 'w', 'd', 'h', 'm'
)
RETURNS TEXT AS $$
DECLARE
  duration_seconds DOUBLE PRECISION;
  label TEXT;
BEGIN
  IF start_ts IS NULL OR end_ts IS NULL THEN
    RETURN NULL;
  END IF;

  duration_seconds := EXTRACT(EPOCH FROM end_ts - start_ts);

  CASE round_type
    WHEN 'w' THEN
      label := CEIL(duration_seconds / 604800)::INT || 'w';  -- 7 days
    WHEN 'd' THEN
      label := CEIL(duration_seconds / 86400)::INT || 'd';   -- 1 day
    WHEN 'h' THEN
      label := CEIL(duration_seconds / 3600)::INT || 'h';    -- 1 hour
    WHEN 'm' THEN
      label := CEIL(duration_seconds / 60)::INT || 'm';      -- 1 minute
    ELSE
      RAISE EXCEPTION 'Invalid round_type: %, expected w/d/h/m', round_type;
  END CASE;

  RETURN label;
END;
$$ LANGUAGE plpgsql IMMUTABLE;
