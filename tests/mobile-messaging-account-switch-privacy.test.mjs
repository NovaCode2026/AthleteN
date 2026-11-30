import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const source=readFileSync(new URL("../AthleteN-Mobile/src/app/(tabs)/messages.tsx",import.meta.url),"utf8");

test("Mobile Messaging invalidates stale loads and clears private state when account changes",()=>{
  assert.match(source,/currentUserRef\.current=session\?\.user\.id/);
  assert.match(source,/openRequest\.current\+\+;loadRequest\.current\+\+;setSelected\(null\)/);
  assert.match(source,/setConversations\(\[\]\);setRecentContacts\(\[\]\);setMessages\(\[\]\)/);
  assert.match(source,/const isCurrent=\(\)=>currentUserRef\.current===ownerUserId&&loadRequest\.current===requestId/);
  assert.match(source,/const isCurrent=\(\)=>currentUserRef\.current===ownerUserId&&openRequest\.current===requestId/);
  assert.match(source,/if\(!isCurrent\(\)\)return/);
  assert.match(source,/if\(session\)void load\(\)/);
});
