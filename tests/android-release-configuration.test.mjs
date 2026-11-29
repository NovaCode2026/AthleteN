import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");

test("mobile application identifiers are branded and consistent", () => {
  const app = JSON.parse(read("../AthleteN-Mobile/app.json"));
  assert.equal(app.expo.android.package, "com.novacode.athleten");
  assert.equal(app.expo.ios.bundleIdentifier, "com.novacode.athleten");
});

test("EAS production profile generates an Android App Bundle", () => {
  const eas = JSON.parse(read("../AthleteN-Mobile/eas.json"));
  assert.equal(eas.cli.appVersionSource, "remote");
  assert.equal(eas.build.production.autoIncrement, true);
  assert.equal(eas.build.production.android.buildType, "app-bundle");
});

test("standalone APK workflow is manual or PR-triggered and verifies embedded bundle", () => {
  const workflow = read("../.github/workflows/android-apk.yml");
  assert.match(workflow, /workflow_dispatch:/);
  assert.match(workflow, /assembleRelease --no-daemon/);
  assert.match(workflow, /assets\/index\.android\.bundle/);
  assert.match(workflow, /AthleteN-standalone-apk/);
  assert.doesNotMatch(workflow, /assembleDebug/);
});

test("pull-request APK is standalone and verifies the embedded React Native bundle", () => {
  const workflow = read("../.github/workflows/android-apk-build.yml");
  assert.ok(workflow.includes("AthleteN Android Standalone APK Build"));
  assert.ok(workflow.includes("assembleRelease --no-daemon"));
  assert.ok(workflow.includes("assets/index.android.bundle"));
  assert.ok(workflow.includes("AthleteN-standalone-apk"));
  assert.doesNotMatch(workflow, /assembleDebug/);
});

test("diagnostic-only native build disables OTA and production startup defers automatic OTA checks", () => {
  const app = JSON.parse(read("../AthleteN-Mobile/app.json"));
  const config = read("../AthleteN-Mobile/app.config.js");

  assert.equal(app.expo.updates.enabled, true);
  assert.equal(app.expo.updates.checkAutomatically, "NEVER");
  assert.match(config, /ATHLETEN_BOOT_DIAGNOSTIC === '1'/);
  assert.match(config, /enabled: false/);
  assert.match(config, /checkAutomatically: 'NEVER'/);
});
