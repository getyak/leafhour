import test from 'node:test';
import assert from 'node:assert/strict';

test('authored beta languages stay authoritative after the public shell starts',async()=>{
 const {classifyUiRoute}=await import('../app/ui-locale-codec.mjs');
 for(const [slug,locale]of [['en','en'],['zh-hans','zh-Hans'],['zh-hant','zh-Hant'],['ja','ja']]){
  const route=classifyUiRoute('/'+slug+'/beta');assert.equal(route.code,locale);
  assert.notEqual(route.kind,'canonical');
 }
 assert.equal(classifyUiRoute('/beta').code,'en');
});

test('only genuine public TestFlight destinations can become installation actions',async()=>{
 const {publicTestFlightUrl}=await import('../app/beta-channel.mjs');
 assert.equal(publicTestFlightUrl('https://testflight.apple.com/join/Ab12Cd34'),'https://testflight.apple.com/join/Ab12Cd34');
 for(const value of ['',null,'javascript:alert(1)','https://testflight.apple.com.evil.test/join/Ab12Cd34','https://name:secret@testflight.apple.com/join/Ab12Cd34','https://testflight.apple.com/join/Ab12Cd34?token=secret','https://testflight.apple.com/join/Ab12Cd34#fragment','https://appstoreconnect.apple.com/apps/123'])assert.equal(publicTestFlightUrl(value),null);
});

test('feedback uses one direct email action with no form or draft preparation in any locale',async()=>{
 const {betaPage}=await import('../app/beta-page.mjs');
 for(const locale of ['en','zh-Hans','zh-Hant','ja']){
  const html=betaPage({locale}),feedback=html.match(/<section class="beta-feedback"[\s\S]*?<\/section>/)?.[0];
  assert.ok(feedback);
  assert.doesNotMatch(feedback,/<form|<input|<select|<textarea|<button/);
  const actions=[...feedback.matchAll(/<a\b[^>]*href="([^"]+)"/g)];assert.equal(actions.length,1);
  assert.ok(actions[0][1].startsWith('mailto:support@leafhour.com'));
  assert.doesNotMatch(html,/src="\/beta-feedback\.mjs"/);
 }
});

test('invalid or missing beta invitations leave the public channels usable',async()=>{
 const {betaPage}=await import('../app/beta-page.mjs');
 for(const locale of ['en','zh-Hans','zh-Hant','ja']){
  const html=betaPage({locale,testflightUrl:null});
  assert.doesNotMatch(html,/<a[^>]*data-beta-install/);
  assert.match(html,/href="https:\/\/apps\.apple\.com\/app\/leafhour\/id6828101923"/);
  assert.ok(html.includes('href="/read?book=gutenberg-alice&amp;ui='+locale+'"'));
  assert.match(html,/mailto:support@leafhour\.com/);
  assert.doesNotMatch(html,/<input[^>]*type="email"/,'Direct installation has no signup form');
 }
 const available=betaPage({locale:'zh-Hans',testflightUrl:'https://testflight.apple.com/join/Ab12Cd34'});
 assert.match(available,/<a[^>]*data-beta-install[^>]*href="https:\/\/testflight\.apple\.com\/join\/Ab12Cd34"/);
 assert.match(available,/href="https:\/\/apps\.apple\.com\/app\/leafhour\/id6828101923"/);
});

test('all download platforms are named and available on the first render',async()=>{
 const {betaPage}=await import('../app/beta-page.mjs');
 const {macReleaseVersion}=await import('../app/beta-channel.mjs');
 const macDownloadUrl=`https://github.com/getyak/leafhour/releases/download/macos-v${macReleaseVersion}/Leafhour.dmg`;
 for(const [locale,slug] of [['en','en'],['zh-Hans','zh-hans'],['zh-Hant','zh-hant'],['ja','ja']]){
  const html=betaPage({locale,testflightUrl:null});
  const downloads=html.match(/<section[^>]*id="downloads"[\s\S]*?<\/section>/)?.[0];
  assert.ok(downloads);
  assert.ok(downloads.includes(`href="/library?ui=${locale}"`));
  assert.ok(downloads.includes(`href="/read?book=gutenberg-alice&amp;ui=${locale}"`));
  assert.ok(downloads.includes(`href="/${slug}/mcp"`));
  assert.match(downloads,/href="https:\/\/github\.com\/getyak\/leafhour#running-locally"/);
  assert.match(downloads,/href="https:\/\/apps\.apple\.com\/app\/leafhour\/id6828101923"/);
  assert.ok(downloads.includes(`href="${macDownloadUrl}"`));
  assert.deepEqual([...downloads.matchAll(/<h2 lang="en">([^<]+)<\/h2>/g)].map(match=>match[1]),['macOS','iOS / iPadOS','Web']);
  assert.doesNotMatch(downloads,/TestFlight|\bundefined\b/);
 }
});
