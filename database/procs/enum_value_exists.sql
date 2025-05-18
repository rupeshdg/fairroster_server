CREATE OR REPLACE FUNCTION enum_value_exists(enum_type TEXT, value TEXT)
RETURNS BOOLEAN AS $$
DECLARE
  result BOOLEAN;
BEGIN
  SELECT EXISTS (
    SELECT 1
    FROM pg_enum e
    JOIN pg_type t ON t.oid = e.enumtypid
    WHERE t.typname = enum_type
      AND e.enumlabel = value
  ) INTO result;

  RETURN result;
END;
$$ LANGUAGE plpgsql;
