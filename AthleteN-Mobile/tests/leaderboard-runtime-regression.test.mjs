import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';

const source = fs.readFileSync(new URL('../src/app/leaderboard.tsx', import.meta.url), 'utf8');

test('Daily Leaderboard normalizes API collections before rendering', () => {
  assert.match(source, /function normalizeLeaderboardPayload\(value: unknown\): Payload/);
  assert.match(source, /Array\.isArray\(source\.categories\)/);
  assert.match(source, /Array\.isArray\(source\.leaderboard\)/);
  assert.match(source, /const payload = normalizeLeaderboardPayload\(rawPayload\)/);
  assert.match(source, /\(data\?\.categories \?\? \[\]\)\.find/);
  assert.match(source, /\(data\.leaderboard \?\? \[\]\)\.map/);
});

test('Daily Leaderboard catches preference-save failures and always clears the saving state', () => {
  assert.match(source, /catch \(saveFailure\)/);
  assert.match(source, /finally \{\s*setSaving\(false\);\s*\}/);
});
