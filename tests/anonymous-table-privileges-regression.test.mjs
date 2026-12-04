import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const migration=readFileSync(new URL("../supabase/migrations/20261130102000_revoke_anonymous_public_table_mutation.sql",import.meta.url),"utf8");

test("anonymous role receives no public-schema table mutation privileges",()=>{
  assert.match(migration,/REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER/i);
  assert.match(migration,/ON ALL TABLES IN SCHEMA public/i);
  assert.match(migration,/FROM anon/i);
  assert.match(migration,/ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public/i);
});
