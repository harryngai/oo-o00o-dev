import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath, pathToFileURL } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(__dirname, '..');
const bootstrapDir = path.join(repoRoot, 'bootstrap');
const installScriptPath = path.join(repoRoot, 'scripts', 'install.sh');
const htmlPath = path.join(bootstrapDir, 'public', 'index.html');

async function loadBundledWorker() {
  const outDir = fs.mkdtempSync(path.join(os.tmpdir(), 'oo-worker-test-'));
  try {
    execFileSync(
      'wrangler',
      ['deploy', '--dry-run', '--outdir', outDir],
      { cwd: bootstrapDir, stdio: 'pipe' },
    );
    const workerEntry = path.join(outDir, 'index.js');
    let bundle = fs.readFileSync(workerEntry, 'utf8');
    // Wrangler emits Text rules as separate *.sh modules; adapt the temp copy for plain Node ESM
    // while asserting the emitted asset matches scripts/install.sh byte-for-byte.
    const shImports = [...bundle.matchAll(/import\s+([A-Za-z0-9_$]+)\s+from\s+"(\.\/[^"]+\.sh)"/g)];
    assert.equal(shImports.length, 1, 'Expected exactly one bundled .sh text module');
    const [, ident, relPath] = shImports[0];
    const emittedSh = path.join(outDir, relPath);
    const emittedContent = fs.readFileSync(emittedSh, 'utf8');
    assert.equal(emittedContent, fs.readFileSync(installScriptPath, 'utf8'));
    const shimPath = path.join(outDir, 'install-sh-shim.mjs');
    fs.writeFileSync(shimPath, `export default ${JSON.stringify(emittedContent)};\n`);
    bundle = bundle.replace(shImports[0][0], `import ${ident} from "./install-sh-shim.mjs"`);
    const testableEntry = path.join(outDir, 'index.test.mjs');
    fs.writeFileSync(testableEntry, bundle);
    const mod = await import(pathToFileURL(testableEntry).href);
    return { worker: mod.default, cleanup: () => fs.rmSync(outDir, { recursive: true, force: true }) };
  } catch (err) {
    fs.rmSync(outDir, { recursive: true, force: true });
    throw err;
  }
}

const mockEnv = {
  ASSETS: {
    async fetch(req) {
      const url = new URL(req.url);
      if (url.pathname === '/index.html') {
        const html = fs.readFileSync(htmlPath, 'utf8');
        return new Response(html, {
          status: 200,
          headers: { 'Content-Type': 'text/html; charset=utf-8' },
        });
      }
      return new Response('Not Found', { status: 404 });
    },
  },
};

test('bootstrap Worker routing and headers', async (t) => {
  const { worker, cleanup } = await loadBundledWorker();
  t.after(cleanup);
  const expectedScript = fs.readFileSync(installScriptPath, 'utf8');

  await t.test('GET / with curl User-Agent returns install.sh', async () => {
    const res = await worker.fetch(
      new Request('https://oo.o00o.dev/', { headers: { 'User-Agent': 'curl/8.10.1' } }),
      mockEnv,
    );
    assert.equal(res.status, 200);
    assert.equal(res.headers.get('Content-Type'), 'text/plain; charset=utf-8');
    assert.equal(res.headers.get('Cache-Control'), 'no-store');
    assert.equal(res.headers.get('X-Content-Type-Options'), 'nosniff');
    assert.equal(res.headers.get('Vary'), 'User-Agent');
    assert.equal(await res.text(), expectedScript);
  });

  await t.test('GET / with browser User-Agent returns HTML page', async () => {
    const res = await worker.fetch(
      new Request('https://oo.o00o.dev/', { headers: { 'User-Agent': 'Mozilla/5.0' } }),
      mockEnv,
    );
    assert.equal(res.status, 200);
    assert.match(res.headers.get('Content-Type') ?? '', /^text\/html/);
    assert.equal(res.headers.get('Vary'), 'User-Agent');
    assert.equal(res.headers.get('X-Content-Type-Options'), 'nosniff');
    assert.equal(res.headers.get('Referrer-Policy'), 'no-referrer');
    const body = await res.text();
    assert.match(body, /curl -fsSL https:\/\/oo\.o00o\.dev \| bash/);
    for (const platform of ['Android Termux', 'Linux', 'macOS']) {
      assert.ok(body.includes(platform));
    }
  });

  await t.test('GET /install.sh returns script regardless of User-Agent', async () => {
    const res = await worker.fetch(
      new Request('https://oo.o00o.dev/install.sh', { headers: { 'User-Agent': 'Mozilla/5.0' } }),
      mockEnv,
    );
    assert.equal(res.status, 200);
    assert.equal(res.headers.get('Content-Type'), 'text/plain; charset=utf-8');
    assert.equal(await res.text(), expectedScript);
  });

  await t.test('HEAD /install.sh returns empty body with headers', async () => {
    const res = await worker.fetch(
      new Request('https://oo.o00o.dev/install.sh', { method: 'HEAD' }),
      mockEnv,
    );
    assert.equal(res.status, 200);
    assert.equal(res.headers.get('Content-Type'), 'text/plain; charset=utf-8');
    assert.equal(await res.text(), '');
  });

  await t.test('HEAD / with browser User-Agent returns empty body with HTML headers', async () => {
    const res = await worker.fetch(
      new Request('https://oo.o00o.dev/', {
        method: 'HEAD',
        headers: { 'User-Agent': 'Mozilla/5.0' },
      }),
      mockEnv,
    );
    assert.equal(res.status, 200);
    assert.match(res.headers.get('Content-Type') ?? '', /^text\/html/);
    assert.equal(res.headers.get('Vary'), 'User-Agent');
    assert.equal(await res.text(), '');
  });

  await t.test('GET /healthz returns ok', async () => {
    const res = await worker.fetch(new Request('https://oo.o00o.dev/healthz'), mockEnv);
    assert.equal(res.status, 200);
    assert.equal(await res.text(), 'ok\n');
  });

  await t.test('POST / returns 405 with Allow header', async () => {
    const res = await worker.fetch(
      new Request('https://oo.o00o.dev/', { method: 'POST' }),
      mockEnv,
    );
    assert.equal(res.status, 405);
    assert.equal(res.headers.get('Allow'), 'GET, HEAD');
  });

  await t.test('Unknown route returns 404', async () => {
    const res = await worker.fetch(new Request('https://oo.o00o.dev/nope'), mockEnv);
    assert.equal(res.status, 404);
    assert.equal(await res.text(), 'Not Found\n');
  });
});
