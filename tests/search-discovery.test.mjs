import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,readFile,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {UI_HINT_COOKIE,encodeUiLanguageHint} from '../app/ui-first-paint-codec.mjs';
import {createReaderServer} from '../server/server.mjs';

async function fixture(t){
  const dir=await mkdtemp(path.join(tmpdir(),'leafhour-discovery-'));
  const server=await createReaderServer({recordsPath:path.join(dir,'records.json'),translator:null,sendCode:null,chatGenerator:null});
  await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
  t.after(async()=>{await new Promise(resolve=>server.close(resolve));await rm(dir,{recursive:true,force:true});});
  return 'http://127.0.0.1:'+server.address().port;
}
const guideSlugs=['deep-reading-ai','bilingual-epub','ask-ai-about-a-passage','import-books-iphone'];
const schemas=html=>[...html.matchAll(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/g)].flatMap(match=>JSON.parse(match[1])['@graph']||[JSON.parse(match[1])]);
const pages={
  '/':{lang:'en',canonical:'https://leafhour.com/'},
  '/zh-hans':{lang:'zh-Hans',canonical:'https://leafhour.com/zh-hans'},
  '/zh-hant':{lang:'zh-Hant',canonical:'https://leafhour.com/zh-hant'},
  '/ja':{lang:'ja',canonical:'https://leafhour.com/ja'},
  '/en/beta':{lang:'en',canonical:'https://leafhour.com/en/beta'},
  '/zh-hans/beta':{lang:'zh-Hans',canonical:'https://leafhour.com/zh-hans/beta'},
  '/zh-hant/beta':{lang:'zh-Hant',canonical:'https://leafhour.com/zh-hant/beta'},
  '/ja/beta':{lang:'ja',canonical:'https://leafhour.com/ja/beta'},
  '/mcp':{lang:'en',canonical:'https://leafhour.com/mcp'},
  '/zh-hans/mcp':{lang:'zh-Hans',canonical:'https://leafhour.com/zh-hans/mcp'},
  '/zh-hant/mcp':{lang:'zh-Hant',canonical:'https://leafhour.com/zh-hant/mcp'},
  '/ja/mcp':{lang:'ja',canonical:'https://leafhour.com/ja/mcp'},
  '/privacy':{lang:'en',canonical:'https://leafhour.com/privacy'},
  '/zh-hans/privacy':{lang:'zh-Hans',canonical:'https://leafhour.com/zh-hans/privacy'},
  '/zh-hant/privacy':{lang:'zh-Hant',canonical:'https://leafhour.com/zh-hant/privacy'},
  '/ja/privacy':{lang:'ja',canonical:'https://leafhour.com/ja/privacy'}
};

test('discovery files return the right formats and list only public canonical pages',async t=>{
  const base=await fixture(t),robots=await fetch(base+'/robots.txt');
  assert.equal(robots.status,200);assert.match(robots.headers.get('content-type'),/^text\/plain/);
  const rules=await robots.text();assert.match(rules,/Sitemap: https:\/\/leafhour.com\/sitemap.xml/);
  assert.match(rules,/Disallow: \/api\//);assert.doesNotMatch(rules,/Disallow: \/\s*$/m);
  const response=await fetch(base+'/sitemap.xml');assert.equal(response.status,200);assert.match(response.headers.get('content-type'),/xml/);
  const sitemap=await response.text(),urls=[...sitemap.matchAll(/<loc>([^<]+)<\/loc>/g)].map(m=>m[1]);
  assert.deepEqual(urls.sort(),[...Object.keys(pages),...guideSlugs.flatMap(slug=>['/guides/','/zh-hans/guides/'].map(prefix=>prefix+slug))].map(route=>'https://leafhour.com'+route).sort());
  for(const url of urls){assert.equal(new URL(url).search,'');const r=await fetch(base+new URL(url).pathname);assert.equal(r.status,200);assert.doesNotMatch(await r.text(),/<meta name="robots" content="noindex/);}
});

test('every language discovery page exposes usable content and metadata before JavaScript runs',async t=>{
  const base=await fixture(t);
  for(const [route,{lang,canonical}]of Object.entries(pages)){
    const response=await fetch(base+route),html=await response.text();assert.equal(response.status,200);
    assert.match(html,new RegExp('<html\\b[^>]*\\blang="'+lang+'"[^>]*>'));assert.equal(new RegExp('<link rel="canonical" href="'+canonical.replace(/[/.]/g,'\\$&')+'">').test(html),true);
    assert.match(html,/<h1[^>]*>(?:[^<]|<br\s*\/?>|<em>[^<]+<\/em>)+<\/h1>/);assert.match(html,/<meta name="description" content="[^"]{24,}"/);
    const home=['/','/zh-hans','/zh-hant','/ja'].includes(route);
    const entry=home?'/read?book=gutenberg-alice':'/library';
    if(route==='/'){assert.ok(html.includes('href="'+entry+'"'),'the root lets the reader resolve its own interface language');assert.ok(!html.includes('href="'+entry+'&amp;ui=en"'),'the root does not pin its public language in the reader');}
    else assert.ok(html.includes('href="'+entry+(home?'&amp;':'?')+'ui='+lang+'"'),route+' preserves its authored locale in canonical navigation');
    if(home){
      assert.match(html,/<section class="ownership-section"[^>]*>[^]*?<a class="text-link" href="https:\/\/github\.com\/getyak\/leafhour">GitHub/);
      assert.match(html,/<meta property="og:image" content="https:\/\/leafhour\.com\/brand-assets\/leafhour-social\.jpg">/);
      assert.match(html,/href="#platforms">(?:Platforms|各端体验|各端體驗|対応プラットフォーム)<\/a>/);
      assert.match(html,/href="https:\/\/apps\.apple\.com\/us\/app\/leafhour\/id6828101923"/);
    }
    assert.ok(schemas(html).some(s=>s['@type']==='WebPage'||s['@type']==='TechArticle'));
    assert.doesNotMatch(html,/aggregateRating|reviewCount|"offers"/);
  }
});

test('homepages link every public language and declare hreflang alternates',async t=>{
  const base=await fixture(t);
  for(const route of ['/','/zh-hans','/zh-hant','/ja']){
    const html=await (await fetch(base+route)).text();
    for(const [other,lang]of [['/','en'],['/zh-hans','zh-Hans'],['/zh-hant','zh-Hant'],['/ja','ja']])assert.ok(html.includes('hreflang="'+lang+'" href="https://leafhour.com'+other+'"'),route+' must alternate '+other);
    assert.ok(html.includes('hreflang="x-default" href="https://leafhour.com/"'));
    assert.ok(schemas(html).some(s=>s['@type']==='SoftwareApplication'&&s.name==='Leafhour'));
    for(const other of ['/','/zh-hans','/zh-hant','/ja'])assert.ok(html.includes('href="'+other+'"'),route+' must link '+other);
    const prefix=route==='/'?'/en':route;
    assert.ok(html.includes('href="'+prefix+'/mcp"'),route+' must link its MCP guide');
    assert.ok(html.includes('href="'+prefix+'/privacy"'),route+' must link its privacy notice');
  }
  const english=await (await fetch(base+'/')).text();
  assert.match(english,/Chinese/);assert.match(english,/PDF/);assert.match(english,/Markdown/);
  const alias=await (await fetch(base+'/en')).text();
  assert.match(alias,/<link rel="canonical" href="https:\/\/leafhour.com\/">/);
  assert.match(await (await fetch(base+'/en/mcp')).text(),/<link rel="canonical" href="https:\/\/leafhour.com\/mcp">/);
});

test('the canonical homepage serves stable English and links the public reading guides',async t=>{
  const base=await fixture(t),english=await (await fetch(base+'/')).text();
  for(const language of ['en-US','zh-CN','zh-TW','ja-JP']){
    const response=await fetch(base+'/?utm_source=search',{headers:{'Accept-Language':language}});
    assert.equal(response.status,200);
    assert.equal((await response.text())===english,true,'canonical HTML varied for '+language);
  }
  const profiled=await fetch(base+'/',{headers:{'Accept-Language':'ja','Sec-Fetch-Site':'cross-site',Cookie:UI_HINT_COOKIE+'='+encodeUiLanguageHint({preference:'ja',browserLocale:'ja'})}});
  assert.match(profiled.headers.get('cache-control'),/^public/);
  assert.equal((await profiled.text())===english,true,'canonical HTML varied with a cross-site arrival');
  assert.match(english,/<h1>Stay with<br><em>a book\.<\/em><\/h1>/);
  assert.doesNotMatch(english,/src="\/home-entry-bootstrap\.mjs"/);
  for(const slug of guideSlugs)assert.ok(english.includes('href="/guides/'+slug+'"'));
});

test('each guide language serves a canonical article and working reader links',async t=>{
  const base=await fixture(t),sitemap=await (await fetch(base+'/sitemap.xml')).text();
  const stylesheet=await fetch(base+'/reading-guide.css');
  assert.equal(stylesheet.status,200);assert.match(stylesheet.headers.get('content-type'),/^text\/css/);
  const headings=new Set(),descriptions=new Set();
  for(const slug of guideSlugs)for(const [prefix,lang] of [['','en'],['/zh-hans','zh-Hans']]){
    const route=prefix+'/guides/'+slug,response=await fetch(base+route),html=await response.text();
    assert.equal(response.status,200,route);
    assert.equal(response.headers.get('x-robots-tag'),null);
    assert.match(html,new RegExp('<html lang="'+lang+'">'));
    assert.ok(html.includes('<link rel="canonical" href="https://leafhour.com'+route+'">'));
    assert.ok(sitemap.includes('<loc>https://leafhour.com'+route+'</loc>'));
    assert.ok(html.includes('hreflang="en" href="https://leafhour.com/guides/'+slug+'"'));
    assert.ok(html.includes('hreflang="zh-Hans" href="https://leafhour.com/zh-hans/guides/'+slug+'"'));
    assert.ok(html.includes('hreflang="x-default" href="https://leafhour.com/guides/'+slug+'"'));
    const discovery=sitemap.match(new RegExp('<url><loc>https://leafhour\\.com'+route+'</loc>([\\s\\S]*?)</url>'))?.[1];
    for(const [alternatePrefix,alternateLang] of [['','en'],['/zh-hans','zh-Hans']]){
      assert.ok(discovery?.includes('hreflang="'+alternateLang+'" href="https://leafhour.com'+alternatePrefix+'/guides/'+slug+'"'));
    }
    const heading=html.match(/<h1>([^<]+)<\/h1>/)?.[1];
    const description=html.match(/<meta name="description" content="([^"]{30,})">/)?.[1];
    assert.ok(heading&&description&&html.includes('<article'));
    headings.add(heading);descriptions.add(description);
    assert.ok(schemas(html).some(item=>item['@type']==='Article'&&item.inLanguage===lang&&item.mainEntityOfPage==='https://leafhour.com'+route));
    const sample=html.match(/href="(\/read\?book=gutenberg-alice[^"]*)"/)?.[1];
    assert.ok(sample,route);
    assert.equal((await fetch(base+sample.replaceAll('&amp;','&'))).status,200);
    assert.ok(html.includes('href="'+prefix+'/guides/'+guideSlugs.find(other=>other!==slug)+'"'));
  }
  assert.equal(headings.size,8);assert.equal(descriptions.size,8);
  assert.equal((await fetch(base+'/guides/missing')).status,404);
});

test('the hosted build ships the same canonical guides and sitemap as self-hosting',async t=>{
  const appDir=fileURLToPath(new URL('../app/',import.meta.url));
  const outputDir=await mkdtemp(path.join(tmpdir(),'leafhour-build-guides-'));
  t.after(()=>rm(outputDir,{recursive:true,force:true}));
  const {buildReadingGuides}=await import('../tools/build-vercel.mjs');
  await buildReadingGuides({appDir,outputDir});
  const base=await fixture(t);
  for(const slug of guideSlugs)for(const prefix of ['/guides/','/zh-hans/guides/']){
    const route=prefix+slug;
    const built=await readFile(path.join(outputDir,route.slice(1)+'.html'),'utf8');
    assert.equal(built===await (await fetch(base+route)).text(),true,route);
  }
  assert.equal(await readFile(path.join(outputDir,'sitemap.xml'),'utf8'),await (await fetch(base+'/sitemap.xml')).text());
});

test('private shells and API responses remain excluded from search even with query parameters',async t=>{
  const base=await fixture(t);
  for(const route of ['/library?login=1','/read?book=gutenberg-alice','/gift-preview','/gift/'+'A'.repeat(43),'/evals','/api/auth/session','/api/library']){
    const response=await fetch(base+route);assert.equal(response.status,200);
    assert.match(response.headers.get('x-robots-tag'),/noindex/);
    const body=await response.text();
    if(response.headers.get('content-type').includes('text/html')){
      assert.match(body,/<meta name="robots" content="noindex/);
      assert.doesNotMatch(body.split('</head>')[0],/application\/ld\+json|hreflang=/,'private shells must not inherit public product discovery data');
    }
  }
});

test('search crawlers see the same public facts as people and no private data',async t=>{
  const base=await fixture(t),human=await (await fetch(base+'/')).text();
  for(const agent of ['Googlebot','OAI-SearchBot','Claude-SearchBot','PerplexityBot']){
    const response=await fetch(base+'/',{headers:{'User-Agent':agent}});assert.equal(response.status,200);assert.equal(await response.text(),human);
  }
  const denied=await fetch(base+'/api/library/export');assert.equal(denied.status,401);
});
