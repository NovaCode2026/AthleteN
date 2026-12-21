import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';

const read = path => fs.readFileSync(new URL(path, import.meta.url), 'utf8');

test('profile header keeps the brand logo sized and avatar control inside its own frame', () => {
  const source = read('../src/app/profile.tsx');
  assert.match(source, /AthleteNLogo symbolOnly width=\{92\} height=\{56\} style=\{s\.logo\}/);
  assert.match(source, /logo:\{width:92,height:56\}/);
  assert.match(source, /accessibilityLabel="Change profile photo"[\s\S]*?style=\{s\.avatarWrap\}/);
  assert.doesNotMatch(source, /Pressable[^\n]*style=\{s\.profileHero\}/);
});

test('More quick access tiles expose their labels and accessible actions', () => {
  const source = read('../src/app/explore.tsx');
  assert.match(source, /accessibilityLabel=\{`\$\{item\.title\} quick access`\}/);
  assert.match(source, /minHeight: 104/);
  assert.match(source, /numberOfLines=\{1\} adjustsFontSizeToFit/);
  assert.match(source, /<Icon name="arrow" size=\{14\}/);
});

test('dashboard stacks compact branding above actions so the full brand subtitle can wrap', () => {
  const source = read('../src/app/home.tsx');
  assert.match(source, /stackedHeader=screenWidth<430/);
  assert.match(source, /headerStacked:\{flexDirection:'column'/);
  assert.match(source, /brandSub,compactHeader&&s\.brandSubCompact\]\}>ATHLETE PERFORMANCE/);
  assert.doesNotMatch(source, /brandSub,compactHeader&&s\.brandSubCompact\]\} numberOfLines=\{1\}/);
});

test('auth content respects bottom safe areas and keeps account switching reachable while scrolling', () => {
  const source = read('../src/components/auth-screen.tsx');
  assert.match(source, /<SafeAreaView style=\{styles\.screen\} edges=\{\['top','bottom'\]\}>/);
  assert.match(source, /<ScrollView contentContainerStyle=\{styles\.scrollContent\}[^>]*keyboardShouldPersistTaps="handled"/);
  assert.match(source, /paddingBottom:shortScreen\?34:40/);
  assert.match(source, /accessibilityLabel=\{register \? 'Sign in to your account' : 'Create an account'\}/);
  assert.match(source, /styles\.switch/);
});

test('shared More screen uses both safe-area edges and scroll content clears the navigation bar', () => {
  const source = read('../src/components/mobile-ui.tsx');
  assert.match(source, /SafeAreaView style=\{s\.screen\} edges=\{\['top','bottom'\]\}/);
  assert.match(source, /paddingBottom:190/);
  assert.match(source, /paddingBottom:88/);
});

test('global render-error fallback keeps exception details out of the Android UI', () => {
  const source = read('../src/app/_layout.tsx');
  assert.match(source, /console\.error\('\[AthleteN\] render error', error\)/);
  assert.match(source, /A temporary app error stopped this screen from loading/);
  assert.doesNotMatch(source, /this\.state\.error\.message/);
  assert.match(source, /RETRY SCREEN/);
});

test('Profile and competition content clear the Android status bar and tournament date uses the full row width', () => {
  const profile = read('../src/app/profile.tsx');
  const compete = read('../src/app/compete.tsx');
  assert.match(profile, /useSafeAreaInsets/);
  assert.match(profile, /paddingTop:Math\.max\(insets\.top,16\)/);
  assert.match(compete, /<SafeAreaView[^>]*edges=\{\['top'\]\}/);
  assert.match(compete, /<\/ScrollView><\/SafeAreaView>/);
  assert.match(compete, /<DateField label="DATE" value=\{date\} onChange=\{setDate\} placeholder="Select tournament date"\/><Field label="LOCATION"/);
});

test('compact headers use the symbol without clipped duplicate wordmarks', () => {
  const logo = read('../src/components/athleten-logo.tsx');
  const home = read('../src/app/home.tsx');
  const shared = read('../src/components/mobile-ui.tsx');
  assert.match(logo, /symbolOnly \? Math\.min\(width, height\)/);
  assert.match(logo, /!symbolOnly \? <View/);
  assert.match(home, /<AthleteNLogo symbolOnly width=\{compactHeader\?64:104\}/);
  assert.match(shared, /<AthleteNLogo symbolOnly width=\{compact\?54:104\}/);
});
