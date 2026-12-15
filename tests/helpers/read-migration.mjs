import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const migrationsDirectory = fileURLToPath(new URL("../../supabase/migrations/", import.meta.url));

/** Load a migration by its stable descriptive suffix, not its ledger timestamp. */
export function readMigration(suffix) {
  if (typeof suffix !== "string" || !/^[a-z0-9_]+$/.test(suffix)) {
    throw new TypeError("Migration suffix must contain only lowercase letters, digits, and underscores.");
  }

  const matches = readdirSync(migrationsDirectory).filter((name) => name.endsWith(`_${suffix}.sql`));
  if (matches.length !== 1) {
    throw new Error(`Expected exactly one migration ending in _${suffix}.sql; found ${matches.length}.`);
  }

  return readFileSync(join(migrationsDirectory, matches[0]), "utf8").replace(/\r\n/g, "\n");
}
