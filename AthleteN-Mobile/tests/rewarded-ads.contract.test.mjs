import test from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';

const cwd = process.cwd();
const mobileRoot = existsSync(join(cwd, 'AthleteN-Mobile')) ? join(cwd, 'AthleteN-Mobile') : cwd;
const read = (path) => readFileSync(join(mobileRoot, path), 'utf8');

test('native rewarded ads use consent, test inventory and server-side verification data', () => {
  const source = read('src/lib/rewarded-ads.native.ts');
  assert.ok(source.includes('AdsConsent.gatherConsent()'));
  assert.ok(source.includes('AgeRestrictedTreatment.TEEN'), 'rewarded ads use conservative teen-safe treatment');
  assert.ok(source.includes('AdsConsent.requestInfoUpdate'));
  assert.ok(source.includes('AdsConsentPrivacyOptionsRequirementStatus.REQUIRED'));
  assert.ok(source.includes('AdsConsent.showPrivacyOptionsForm'));
  assert.ok(source.includes('consent.canRequestAds'));
  assert.ok(source.includes('MaxAdContentRating.PG'));
  assert.ok(source.includes('TestIds.REWARDED'));
  assert.ok(source.includes('serverSideVerificationOptions: { customData }'));
  assert.ok(source.includes('RewardedAdEventType.EARNED_REWARD'));
  assert.ok(source.includes("finish(earned ? 'earned' : 'closed')"), 'closing before EARNED_REWARD must not count');
  assert.ok(source.includes('Closing/skipping before that event is never a reward.'));

  assert.ok(source.includes("only AdMob's verified SSV callback"));
  assert.ok(!source.includes('grant_rewarded_ad_credit'));
});

test('Rewards Centre uses a server-issued session for live ads, after the test-only branch', () => {
  const source = read('src/app/rewards.tsx');
  const sessionIndex = source.indexOf('create-reward-ad-session');
  const showIndex = source.indexOf('presentRewardedAd(payload.customData)');
  assert.ok(sessionIndex >= 0, 'server session endpoint must be used');
  assert.ok(showIndex > sessionIndex, 'the ad must not show before server session issuance');
  assert.ok(source.includes('Ad · Not endorsed'));
  assert.ok(source.includes('pending Google’s server-side verification'));
  assert.ok(source.includes('No ad is available right now. You have not lost your reward opportunity'));
  assert.ok(source.includes('const deliveryFailure = adPresentationStarted;'));
});

test('rewarded-test EAS profile is an internal APK using only Google sample AdMob IDs', () => {
  const eas = JSON.parse(read('eas.json'));
  const profile = eas.build['rewarded-test'];
  assert.equal(profile.distribution, 'internal');
  assert.equal(profile.environment, 'preview');
  assert.equal(profile.channel, 'preview');
  assert.equal(profile.android.buildType, 'apk');
  assert.equal(profile.env.ADMOB_ANDROID_APP_ID, 'ca-app-pub-3940256099942544~3347511713');
  assert.equal(profile.env.ADMOB_IOS_APP_ID, 'ca-app-pub-3940256099942544~1458002511');
  assert.equal(profile.env.EXPO_PUBLIC_ADMOB_REWARDED_AD_UNIT_ID, 'ca-app-pub-3940256099942544/5224354917');
  assert.equal(profile.env.EXPO_PUBLIC_ATHLETEN_ADS_TEST_MODE, 'true');
  assert.equal(profile.env.EXPO_PUBLIC_ATHLETEN_REWARDED_ADS_ENABLED, 'true');
});

test('test mode never creates a production reward session or reads the production wallet', () => {
  const source = read('src/app/rewards.tsx');
  assert.match(source, /const adsTestMode = __DEV__ \|\| process\.env\.EXPO_PUBLIC_ATHLETEN_ADS_TEST_MODE === 'true'/);
  assert.match(source, /if \(adsTestMode\) \{[\s\S]*?presentRewardedAd\(\)/);
  assert.match(source, /if \(!adsTestMode\) void load\(\)/);
  assert.match(source, /do not contact the production rewards API/);
});

test('test ad builds use sample inventory and cannot attach production SSV custom data', () => {
  const native = read('src/lib/rewarded-ads.native.ts');
  const config = read('app.config.js');
  assert.match(native, /EXPO_PUBLIC_ATHLETEN_ADS_TEST_MODE === 'true'/);
  assert.match(native, /if \(testAdBuild && customData !== undefined\)/);
  assert.match(native, /serverSideVerificationOptions: \{ customData \}/);
  assert.match(config, /TEST_REWARDED_AD_UNIT_ID/);
  assert.match(config, /TEST_ADS_MODE\s*\?\s*TEST_ANDROID_APP_ID/);
});

test('Rewards Centre hides the ad entry unless feature flag and age eligibility pass', () => {
  const source = read('src/app/rewards.tsx');
  assert.ok(source.includes('EXPO_PUBLIC_ATHLETEN_REWARDED_ADS_ENABLED'));
  assert.ok(source.includes('isRewardAgeEligibleDateOfBirth(profile?.date_of_birth)'));
  assert.ok(source.includes('return age >= 13;'), 'teen 13+ can enter the Rewards Centre');
  assert.ok(source.includes('parent/guardian-approved teen eligibility (13–17)'));
});

test('web platform does not import or attempt to load the native ads SDK', () => {
  const source = read('src/lib/rewarded-ads.web.ts');
  assert.ok(!source.includes('react-native-google-mobile-ads'));
  assert.ok(source.includes('Android only'));
});

test('native build config delays measurement and validates app/ad-unit publisher identity', () => {
  const source = read('app.config.js');
  assert.ok(source.includes('delayAppMeasurementInit: true'));
  assert.ok(source.includes('validateRewardedAdUnitId'));
  assert.ok(source.includes('publisher ID must match ADMOB_ANDROID_APP_ID'));
});

test('Rewards Centre exposes a user-controlled UMP privacy-options action', () => {
  const source = read('src/app/rewards.tsx');
  assert.ok(source.includes('Manage advertising privacy choices'));
  assert.ok(source.includes('MANAGE AD PRIVACY'));
  assert.ok(source.includes('openAdsPrivacyOptions'));
});

test('platform resolver re-exports the privacy-options action', () => {
  const source = read('src/lib/rewarded-ads.ts');
  assert.ok(source.includes('openAdsPrivacyOptions'));
  assert.ok(source.includes('presentRewardedAd'));
});

test('AdMob app configuration rejects a publisher ID mismatch and accepts a matching publisher', () => {
  const script = "require('./app.config.js')({ config: require('./app.json').expo })";
  const baseEnv = { ...process.env, ADMOB_ANDROID_APP_ID: 'ca-app-pub-1234567890123456~1234567890' };

  const valid = spawnSync(process.execPath, ['-e', script], {
    cwd: mobileRoot,
    env: { ...baseEnv, EXPO_PUBLIC_ADMOB_REWARDED_AD_UNIT_ID: 'ca-app-pub-1234567890123456/1234567890' },
    encoding: 'utf8',
  });
  assert.equal(valid.status, 0, valid.stderr);

  const mismatch = spawnSync(process.execPath, ['-e', script], {
    cwd: mobileRoot,
    env: { ...baseEnv, EXPO_PUBLIC_ADMOB_REWARDED_AD_UNIT_ID: 'ca-app-pub-9999999999999999/1234567890' },
    encoding: 'utf8',
  });
  assert.notEqual(mismatch.status, 0, 'mismatched publisher IDs must fail native config');
  assert.match(mismatch.stderr, /publisher ID must match ADMOB_ANDROID_APP_ID/);

  const testModeScript = "const c = require('./app.config.js')({ config: require('./app.json').expo }); const p = c.plugins.find((v) => Array.isArray(v) && v[0] === 'react-native-google-mobile-ads'); console.log(p[1].androidAppId)";
  const testMode = spawnSync(process.execPath, ['-e', testModeScript], {
    cwd: mobileRoot,
    env: {
      ...baseEnv,
      EXPO_PUBLIC_ATHLETEN_ADS_TEST_MODE: 'true',
      EXPO_PUBLIC_ADMOB_REWARDED_AD_UNIT_ID: 'ca-app-pub-1234567890123456/1234567890',
    },
    encoding: 'utf8',
  });
  assert.equal(testMode.status, 0, testMode.stderr);
  assert.equal(testMode.stdout.trim(), 'ca-app-pub-3940256099942544~3347511713',
    'test mode must override any production publisher app ID');
});

test('only AdMob signed server-side verification can grant reward credits', () => {
  const native = read('src/lib/rewarded-ads.native.ts');
  const screen = read('src/app/rewards.tsx');
  const callback = read('../netlify/functions/admob-reward-ssv.mjs');
  assert.ok(native.includes("finish(earned ? 'earned' : 'closed')"));
  assert.ok(screen.includes('pending Google’s server-side verification'));
  assert.ok(screen.includes('Closing or skipping before Google marks it earned gives 0 credits.'));
  assert.ok(callback.includes('verifySignature'));
  assert.ok(callback.includes('grant_rewarded_ad_credit'));
  assert.ok(!native.includes('grant_rewarded_ad_credit'));
  assert.ok(!screen.includes('grant_rewarded_ad_credit'));
});
