import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const source=readFileSync(new URL("../src/components/messaging/MessagingPage.tsx",import.meta.url),"utf8");

test("Messaging clears account-specific state and invalidates in-flight requests on account changes",()=>{
  assert.match(source,/currentUserRef\.current = effectiveUserId/);
  assert.match(source,/messageLoadRequest\.current\+\+;conversationLoadRequest\.current\+\+;setSelectedId\(""\)/);
  assert.match(source,/setMessages\(\[\]\);setConversations\(\[\]\);setRecentContacts\(\[\]\)/);
  assert.match(source,/const isCurrent=\(\)=>currentUserRef\.current===ownerUserId&&messageLoadRequest\.current===requestId/);
  assert.match(source,/const isCurrent=\(\)=>currentUserRef\.current===ownerUserId&&conversationLoadRequest\.current===requestId/);
  assert.match(source,/if\(!isCurrent\(\)\)return/);
});

test("Web Messaging updates username and account code through the server identity RPC",()=>{
  const saveBlock=source.slice(source.indexOf("async function saveUsername"),source.indexOf("async function loadConversations"));
  assert.match(saveBlock,/supabase\.rpc\("set_my_username"/);
  assert.doesNotMatch(saveBlock,/\.from\("profiles"\)\.update\(\{username/);
  assert.match(saveBlock,/setAccountCode\(saved\)/);
});
