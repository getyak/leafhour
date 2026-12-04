import { createServer } from 'node:http';
import { mkdir, readFile } from 'node:fs/promises';
import { createRequire } from 'node:module';
import { extname, join, resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';
import { formats } from './posters.mjs';

const kit = import.meta.dirname;
const root = fileURLToPath(new URL('../../../', import.meta.url));
const output = resolve(process.argv[2] ?? join(kit, 'exports'));
const posterPath = '/docs/design/leafhour-promotion/';
const require = createRequire(import.meta.url);
const { chromium } = require(process.env.LEAFHOUR_PLAYWRIGHT || 'playwright');

const mime = {
  '.html':'text/html; charset=utf-8', '.mjs':'text/javascript; charset=utf-8',
  '.css':'text/css; charset=utf-8', '.svg':'image/svg+xml', '.webp':'image/webp',
  '.jpg':'image/jpeg', '.woff2':'font/woff2',
};

const mounts = new Map([
  [posterPath, kit],
  ['/app/brand-assets/', join(root, 'app/brand-assets')],
  ['/app/book-covers/', join(root, 'app/book-covers')],
  ['/app/fonts/', join(root, 'app/fonts')],
  ['/fonts/', join(root, 'app/fonts')],
]);

const server = createServer(async (request, response) => {
  try {
    const path = decodeURIComponent(new URL(request.url, 'http://localhost').pathname);
    for (const [prefix, folder] of mounts) {
      if (!path.startsWith(prefix)) continue;
      const filename = resolve(folder, path.slice(prefix.length) || 'index.html');
      const type = mime[extname(filename)];
      if (!filename.startsWith(folder + sep) || !type) break;
      const body = await readFile(filename);
      response.writeHead(200, { 'Content-Type': type });
      response.end(body);
      return;
    }
  } catch (error) {
    if (error.code !== 'ENOENT') console.error(error.message);
  }
  response.writeHead(404).end();
});

await mkdir(output, { recursive:true });
await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
const origin = `http://127.0.0.1:${server.address().port}`;
let browser;
try {
  browser = await chromium.launch(process.env.CHROME_BIN
    ? { executablePath:process.env.CHROME_BIN }
    : { channel:'chrome' });
  const page = await browser.newPage({ deviceScaleFactor:1 });
  for (const [format, [width, height]] of Object.entries(formats)) {
    for (const lang of ['zh', 'en']) {
      await page.setViewportSize({ width, height });
      const assetsMissing = [];
      const recordFailure = response => {
        if (response.status() >= 400) assetsMissing.push(new URL(response.url()).pathname);
      };
      page.on('response', recordFailure);
      try {
        await page.goto(`${origin}${posterPath}?format=${format}&lang=${lang}`);
        const check = await page.evaluate(async () => {
          await document.fonts.ready;
          await Promise.all([...document.images].map(image => image.decode()));
          const canvas = document.querySelector('.poster');
          const heading = canvas.querySelector('h1');
          const copy = canvas.querySelector('.copy').getBoundingClientRect();
          const footer = canvas.querySelector('footer').getBoundingClientRect();
          const art = canvas.querySelector('.artwork');
          const image = new Image();
          image.src = getComputedStyle(art).backgroundImage.slice(5,-2);
          await image.decode();
          const lines = [...heading.children].map(line => {
            const range = document.createRange();
            range.selectNodeContents(line);
            return range.getBoundingClientRect();
          });
          return {
            width:canvas.offsetWidth, height:canvas.offsetHeight,
            layout:copy.bottom < footer.top && lines.every(line => line.left >= 0 && line.right <= canvas.offsetWidth),
            typography:[...document.fonts].filter(face => face.status === 'loaded').map(face => face.family),
          };
        });
        if (assetsMissing.length || !check.layout || check.width !== width || check.height !== height ||
            !check.typography.includes('Newsreader') || (lang === 'zh' && !check.typography.includes('Leafhour CJK'))) {
          throw Error(JSON.stringify({ format, lang, check, assetsMissing }));
        }
        const filename = `${format}-${lang}.jpg`;
        await page.screenshot({ path:join(output, filename), type:'jpeg', quality:94, animations:'disabled' });
        console.log(`${filename} ${width} × ${height}`);
      } finally {
        page.off('response', recordFailure);
      }
    }
  }
  if (process.env.LEAFHOUR_PREVIEW === '1') {
    console.log(`${origin}${posterPath}`);
    await new Promise(resolve => process.once('SIGINT', resolve));
  }
} finally {
  await browser?.close();
  server.close();
}
