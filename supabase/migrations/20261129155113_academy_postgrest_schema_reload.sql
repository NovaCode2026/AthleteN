-- Refresh PostgREST after Academy Management Suite schema changes.
-- This candidate migration must only run after migration-history reconciliation
-- and staging replay. It does not create the Academy tables itself.
notify pgrst, 'reload schema';
