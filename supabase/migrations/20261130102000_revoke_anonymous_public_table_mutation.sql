-- Defense in depth: anonymous API clients must never receive table mutation
-- privileges in the public schema. RLS remains the row-level authorization
-- layer for authenticated users; anon keeps only explicitly intended SELECT.
REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER
ON ALL TABLES IN SCHEMA public
FROM anon;

-- Prevent future public-schema tables created by the migration owner from
-- inheriting anonymous mutation privileges.
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public
REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER ON TABLES FROM anon;
