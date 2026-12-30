// A stand-in for Notion, GitHub and a recipe site, over HTTPS. Run by run.sh.
import https from 'node:https';
import http from 'node:http';
import fs from 'node:fs';
import { createHash } from 'node:crypto';
const [, , dir] = process.argv;
const pageHtml = (r) => `<html><script type="application/ld+json">${JSON.stringify(r)}</script></html>`;
const port = 8443, site = `https://localhost:${port}`;
const text = (s) => [{ plain_text: s }];
const link = (id, name, url, tags) => ({ id, properties: {
  Name: { type: 'title', title: text(name) }, URL: { type: 'url', url }, Tags: { type: 'multi_select', multi_select: tags.map((name) => ({ name })) } } });
const db = {
  pages: [
    link('p1', 'Pancake link', `${site}/pancakes`, ['Food', 'Quick']),
    link('p2', 'Dip', `${site}/wprm_print/dip-recipe`, ['Food']),
    link('p3', 'Blocked salad', `${site}/blocked`, ['Food']),
    link('p4', 'Blank', null, ['Food']),
    link('p5', 'Not food', `${site}/pancakes`, ['Tools']),
  ],
  writes: 0, limited: false,
};
const para = (s, extra = {}) => ({ id: 'b' + s, type: 'paragraph', has_children: false, paragraph: { rich_text: text(s) }, ...extra });
const blocks = {
  p3: [{ id: 'callout', type: 'callout', has_children: true, callout: { rich_text: [] } }],
  callout: [para('Ingredients'), para('2 cups all-purpose flour'), para('Instructions'), para('Toss it.')],
};
const recipe = (name, ing) => ({ '@type': 'Recipe', name, recipeYield: '4', recipeIngredient: ing, recipeInstructions: 'Mix.' });
https.createServer({ key: fs.readFileSync(`${dir}/server.key`), cert: fs.readFileSync(`${dir}/server.crt`) }, (req, res) => {
  const chunks = [];
  req.on('data', (c) => chunks.push(c)).on('end', () => {
    const body = Buffer.concat(chunks).toString();
    const send = (code, o, headers = {}) => { res.writeHead(code, headers); res.end(typeof o === 'string' ? o : JSON.stringify(o)); };
    const { pathname, searchParams } = new URL(req.url, site);
    if (pathname.startsWith('/tracker')) db.tracked = pathname;
    if (pathname === '/test/tracked') return send(200, String(db.tracked));
    if (pathname === '/test/writes') return send(200, String(db.writes));
    if (pathname === '/pancakes') return send(200, pageHtml(recipe('Pancakes', ['2 cups all-purpose flour', '1 cup milk'])));
    if (pathname === '/dip-recipe/') return send(302, '', { location: `${site}/dip` });
    if (pathname === '/dip') return send(200, pageHtml(recipe('Buffalo dip', ['8 oz cream cheese'])));
    if (pathname === '/loop') return send(302, '', { location: `${site}/loop` });
    if (pathname === '/to-router') return send(302, '', { location: 'http://127.0.0.1:8080/pancakes' });
    if (pathname === '/huge') return send(200, 'x'.repeat(7 * 1024 * 1024));
    if (pathname === '/blocked') return send(403, 'go away');
    if (pathname === '/post') return send(200, `<html><head><title>x</title><meta property="og:title" content="A Cocktail"></head><body><article><h1>A Cocktail</h1><p>My go-to evening sipper.</p>
      <p>In a mason jar, combine:</p><p>2 oz <a href="/x">Bourbon</a><br>½ oz Cherry syrup<br>8 oz Pineapple juice</p><p>Garnish with cherries.</p><p>Thanks for reading! Subscribe for free.</p></article></body></html>`);
    // The add-on's repository is the folder "repo". /test/github/404 makes GitHub answer that, and /test/github/cut damages every download.
    if (pathname.startsWith('/test/github/')) { db.github = pathname.slice(13); return send(200, 'ok'); }
    if (pathname.startsWith('/repos/')) {
      if (+db.github) return send(+db.github, { message: 'no' });
      const files = fs.readdirSync(`${dir}/repo`).map((name) => {
        const data = fs.readFileSync(`${dir}/repo/${name}`);
        return { name, type: 'file', data, sha: createHash('sha1').update(`blob ${data.length}\0`).update(data).digest('hex') };
      });
      if (pathname.endsWith('/contents/recipescreen.koplugin') && searchParams.get('ref') === 'main') return send(200, [...files.map(({ data, ...f }) => f), { name: '../../evil.lua', type: 'file', sha: 'ab' }, { name: 'old', type: 'dir', sha: 'ab' }]);
      const blob = req.headers.accept === 'application/vnd.github.raw+json' && files.find((f) => pathname.endsWith(`/git/blobs/${f.sha}`));
      return blob ? send(200, blob.data.toString() + (db.github === 'cut' ? 'x' : '')) : send(404, { message: 'no' });
    }
    if (pathname.startsWith('/test/gemini/')) { db.gemini = decodeURIComponent(pathname.slice(13)).split(','); db.asked = []; return send(200, 'ok'); }
    if (pathname === '/test/asked') return send(200, db.asked);
    if (pathname === '/test/hits') return send(200, String(db.hits ?? 0));
    if (pathname.startsWith('/v1beta/models/')) {
      db.hits = (db.hits ?? 0) + 1;
      if (req.headers['x-goog-api-key'] !== 'AQ.test_key-1') return send(400, { error: { message: 'API key not valid. Please pass a valid API key.' } });
      if (req.method === 'GET') return send(200, {});
      if (+req.headers['content-length'] !== Buffer.concat(chunks).length) return send(400, 'length');
      const q = JSON.parse(body), parts = q.contents[0].parts;
      db.asked.push({ model: pathname.slice(15), json: q.generationConfig.responseMimeType, prompt: parts.at(-1).text.length > 100,
        photos: parts.slice(0, -1).map((p) => { const b = Buffer.from(p.inline_data.data, 'base64'); return { type: p.inline_data.mime_type, size: b.length, end: b.subarray(-6).toString() }; }) });
      const how = db.gemini.shift();
      if (/^\d+$/.test(how)) return send(+how, { error: { message: 'no' } });
      if (how === 'recitation') return send(200, { candidates: [{ finishReason: 'RECITATION' }] });
      const say = (o) => send(200, { candidates: [{ content: { parts: [{ text: 'hmm', thought: true }, { text: typeof o === 'string' ? o : JSON.stringify(o) }] } }] });
      if (how === 'junk') return say('I see a cat');
      if (how === 'none') return say({ title: '', serves: '', ingredients: [], steps: [], others: false });
      return say('```json\n' + JSON.stringify({ title: how, serves: 4, ingredients: ['2 cups all-purpose flour', '[?] tsp salt', '1/2 cup\nmilk', 7], steps: ['Mix <b>well</b>.'], others: how === 'Pie' }) + '\n```');
    }
    if (!pathname.startsWith('/v1/')) return send(404, 'no');
    if (req.headers.authorization !== 'Bearer ntn_test') return send(401, { message: 'API token is invalid.' });
    if (req.method === 'PATCH' || (req.method === 'POST' && !pathname.endsWith('/query'))) db.writes++;
    if (req.headers['notion-version'] !== '2025-09-03') return send(400, { message: 'bad version' });
    if (pathname.endsWith('/query')) {
      const q = JSON.parse(body);
      if (q.filter?.multi_select?.contains !== 'Food') return send(400, { message: 'bad filter' });
      if (!db.limited) { db.limited = true; return send(429, {}, { 'retry-after': '0' }); }
      const all = db.pages.filter((p) => p.properties.Tags.multi_select.some((t) => t.name === 'Food'));
      const at = +(q.start_cursor ?? 0), more = at + 2 < all.length; // two to a page, to exercise paging
      return send(200, { results: all.slice(at, at + 2), has_more: more, next_cursor: more ? String(at + 2) : null });
    }
    const block = /^\/v1\/blocks\/(\w+)\/children$/.exec(pathname);
    if (block) return send(200, { results: blocks[block[1]] ?? [], has_more: false, next_cursor: null });
    send(404, { message: 'not found' });
  });
}).listen(port, () => http.createServer((req, res) => res.end(pageHtml(recipe('Router page', ['1 cup secrets'])))).listen(8080, () => console.log('ready')));
