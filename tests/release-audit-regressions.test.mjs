import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

test("mobile coach roster declares and handles load state", async () => {
  const source = await readFile("AthleteN-Mobile/src/app/coach-athletes.tsx", "utf8");
  assert.match(source, /const \[loadError, setLoadError\]/);
  assert.match(source, /const \[loading, setLoading\]/);
  assert.match(source, /if \(links\.error\) throw links\.error/);
  assert.match(source, /if \(p\.error\) throw p\.error/);
  assert.match(source, /finally \{\s*setLoading\(false\)/);
});

test("dashboard-only CSS does not globally hide unrelated page content", async () => {
  const source = await readFile("public/dashboard-lower-fix.css", "utf8");
  assert.match(source, /main:has\(\.athlete-command-center\)/);
  assert.doesNotMatch(source, /\.app-shell main > \.hero\.card\s*\{/);
  assert.doesNotMatch(source, /\.app-shell main > \.grid\.two > \.panel:nth-child\(2\)\s*\{/);
});

test("mobile navigation is visible, fixed and safe-area aware", async () => {
  const source = await readFile("src/styles/main.css", "utf8");
  assert.match(source, /\.sidebar\{position:fixed;z-index:1000/);
  assert.match(source, /\.sidebar nav\{display:flex/);
  assert.match(source, /safe-area-inset-bottom/);
  assert.doesNotMatch(source, /\.sidebar\{display:none\}/);
});

test("global form styles do not force component overrides with important", async () => {
  const source = await readFile("src/styles/main.css", "utf8");
  const block = source.match(/input,textarea,select\{[^}]*\}\s*input:focus,textarea:focus,select:focus\{[^}]*\}/);
  assert.ok(block, "global form style block exists");
  assert.doesNotMatch(block[0], /!important/);
});

test("edited release CSS files have balanced braces", async () => {
  for (const path of ["src/styles/main.css", "public/dashboard-lower-fix.css"]) {
    const source = await readFile(path, "utf8");
    let depth = 0;
    for (const char of source) {
      if (char === "{") depth++;
      if (char === "}") depth--;
      assert.ok(depth >= 0, `extra closing brace in ${path}`);
    }
    assert.equal(depth, 0, `unclosed CSS block in ${path}`);
  }
});

test("admin panel typography keeps labels at a readable minimum", async () => {
  for (const path of ["src/components/admin/AdminControlCenter.css", "src/components/admin/PlatformAdminExtensions.css"]) {
    const source = await readFile(path, "utf8");
    const sizes = [...source.matchAll(/font-size:\\s*(\\d+(?:\\.\\d+)?)(px|rem|em)/g)].map(m => Number(m[1]) * (m[2] === "px" ? 1 : 16));
    assert.ok(sizes.every(size => size >= 10), `sub-10px admin text remains in ${path}`);
  }
});
