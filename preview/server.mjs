// Local, read-only API for the iOS simulator. No hosting credentials required.
import {loadNodeRuntime} from '@php-wasm/node';
import {PHP} from '@php-wasm/universal';
import {readFileSync} from 'node:fs';
import {createServer} from 'node:http';

const php = new PHP(await loadNodeRuntime('8.3', {emscriptenOptions: {processId: 1}}));
const testing = process.argv.includes('--test');
for (const dir of ['src', 'database', 'public_html', 'tests']) php.mkdir('/' + dir);
const files = ['src/catalog.php', 'public_html/api.php', 'database/games.json',
    'database/series.json', 'database/schema.sql', 'tests/catalog.php'];
if (!testing) files.push('database/catalog.sqlite');
for (const path of files) php.writeFile('/' + path, readFileSync(new URL('../' + path, import.meta.url)));
if (testing) {
    const result = await php.run({scriptPath: '/tests/catalog.php'});
    console.log(result.text);
    if (result.errors) console.error(result.errors);
    process.exit(result.errors || !result.text.includes('Catalog checks passed') ? 1 : 0);
}
php.writeFile('/config.local.php', "<?php return ['dsn'=>'sqlite:/database/catalog.sqlite','user'=>null,'password'=>null];");
// Serve only the image files referenced by the local export.
const images = new Map();
const series = JSON.parse(readFileSync(new URL('../database/series.json', import.meta.url)));
const games = JSON.parse(readFileSync(new URL('../database/games.json', import.meta.url)));
for (const item of series) {
    const paths = [item.logo, item.cover_logo, ...games.filter(g => g.game === item.id).map(g => g.logo)];
    for (const path of paths.filter(Boolean)) {
        const key = '/artwork/' + item.repository + '/' + path;
        const file = new URL('../../Extracted GTA Radio/GTARadioStorage1/' + item.repository + '/' + path, import.meta.url);
        images.set(key, file);
    }
}
createServer(async (req, res) => {
    if (req.method === 'GET' && req.url.startsWith('/artwork/')) {
        try {
            const file = images.get(decodeURIComponent(req.url));
            if (!file) throw new Error('Unknown artwork');
            const image = readFileSync(file);
            const ext = file.pathname.split('.').pop().toLowerCase();
            res.writeHead(200, {'Content-Type': 'image/' + (ext === 'jpg' ? 'jpeg' : ext)}).end(image);
        } catch {
            res.writeHead(404).end();
        }
        return;
    }
    if (req.method !== 'GET' || !/^\/api\/(search|stations)(\?|$)/.test(req.url)) {
        res.writeHead(404).end();
        return;
    }
    try {
        const response = await php.run({scriptPath: '/public_html/api.php', relativeUri: req.url, method: 'GET'});
        res.writeHead(response.httpStatusCode, {'Content-Type': 'application/json', 'Cache-Control': 'no-store'});
        res.end(response.text);
    } catch (error) {
        console.error(error);
        res.writeHead(500).end();
    }
}).listen(8787, '127.0.0.1', () => console.log('http://127.0.0.1:8787/api/search?q=rock'));
