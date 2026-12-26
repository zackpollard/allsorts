// The start page of everyfin.org, and what goes along with all of its files. Run by tool/test_site.sh.
import assert from 'node:assert/strict';
import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { test } from 'node:test';

const HOME = 'https://everyfin.org';
const REPOSITORY = 'https://github.com/zackpollard/everyfin';
const root = new URL('../', import.meta.url);
const read = (path) => readFileSync(new URL(path, root), 'utf8');
const findAll = (text, pattern) => [...text.matchAll(pattern)].map(([, found]) => found);

const page = read('site/public/index.html');
const lost = read('site/public/404.html');
const style = read('site/public/style.css');
const files = readdirSync(new URL('site/public', root), { recursive: true, withFileTypes: true })
  .filter((entry) => entry.isFile())
  .map(({ parentPath, name }) => `${parentPath}/${name}`.split('/site/public')[1]);

const ids = findAll(page, /\sid="([^"]+)"/g);
const links = findAll(page, /<a [^>]*href="([^"]+)"/g);

/** The file that Cloudflare answers with. */
const findFile = (path) => [path, `${path}index.html`, `${path}.html`].find((file) => files.includes(file));

/** Everything a page loads by itself or shows to others, as addresses. */
function getLoaded(text, address) {
  const named = [
    ...findAll(text, /<(?:img|script|link)\s[^>]*?(?:src|href)="([^"]+)"/g),
    ...findAll(text, /srcset="([^"]+)"/g).flatMap((set) => set.split(', ').map((one) => one.split(' ')[0])),
    ...findAll(text, /<meta property="og:(?:image|url)" content="([^"]+)"/g),
  ];
  return named.map((name) => new URL(name, address));
}

const loaded = [
  ...getLoaded(page, `${HOME}/`),
  ...getLoaded(lost, `${HOME}/an/address/that/nobody/has`),
  ...findAll(style, /url\(([^)]+)\)/g).map((name) => new URL(name, `${HOME}/style.css`)),
];

test('answers where people and phones look', () => {
  assert.equal(findFile('/'), '/index.html');
  assert.equal(findFile('/in'), '/in.html');
  assert.ok(findFile('/.well-known/assetlinks.json'));
});

test('loads what is there, and nothing from anybody else', () => {
  for (const { origin, pathname } of loaded) {
    assert.equal(origin, HOME);
    assert.ok(findFile(pathname), pathname);
  }

  assert.doesNotMatch(style, /@import/);
});

test('has no file that nobody asks for', () => {
  const asked = [...loaded.map(({ pathname }) => pathname), ...links.map((link) => `/${link}`), '/in', '/404', '/robots.txt', '/.well-known/assetlinks.json'];
  const needed = new Set(asked.map(findFile));
  assert.deepEqual(files.filter((file) => !needed.has(file)), []);
});

test('has links that lead somewhere', () => {
  assert.equal(new Set(ids).size, ids.length);
  for (const link of links.filter((link) => !link.startsWith('https://'))) {
    assert.ok(link.startsWith('#') ? ids.includes(link.slice(1)) : findFile(`/${link}`), link);
  }

  for (const kind of findAll(read('site/public/page.js'), /\['(\w+)', \//g)) {
    assert.ok(ids.includes(kind), kind);
  }
});

test('leads to parts of the README and files of the repository that are there', () => {
  const parts = findAll(read('README.md'), /^#+ (.+)$/gm).map((title) => title.toLowerCase().replace(/[^\w -]/g, '').replaceAll(' ', '-'));
  for (const link of links.filter((link) => link.startsWith(REPOSITORY))) {
    const [, part, file] = /^(?:#(.+)|\/blob\/main\/(.+))$/.exec(link.slice(REPOSITORY.length)) ?? [];
    assert.ok(!part || parts.includes(part), link);
    assert.ok(!file || existsSync(new URL(file, root)), link);
  }
});

// The release has every package a second time without its version, see .github/workflows/release.yml.
test('offers the packages by the names that a release gives them', () => {
  const windows = read('tool/build_windows.ps1');
  const [, name] = /\$name = "(.+)"/.exec(windows);
  const scripts = ['release', 'build_macos', 'build_ios'].map((script) => read(`tool/${script}.sh`)).join() + windows.replaceAll('$name', name);
  const packages = findAll(page + read('README.md'), /\/releases\/latest\/download\/([\w.-]+)/g);

  assert.ok(packages.length);
  for (const file of packages) {
    // Inno Setup adds the .exe by itself.
    assert.ok(scripts.includes(file.replace('everyfin', 'everyfin-$version').replace(/\.exe$/, '')), file);
  }
});

test('names no version, which would be wrong after the next one', () => {
  assert.doesNotMatch(page, /\d+\.\d+\.\d+/);
});

test('comes with headers that let in only our own files, and leave the page for QR codes alone', () => {
  const rules = Object.fromEntries(
    read('site/_headers')
      .split(/\n(?=\/)/)
      .slice(1)
      .map((rule) => [rule.split('\n')[0], rule]),
  );
  const [policy] = findAll(rules['/*'], /Content-Security-Policy: (.+)/g);
  assert.match(policy, /^default-src 'none';.* frame-ancestors 'none'$/);
  for (const part of policy.split('; ')) {
    assert.match(part, /^[\w-]+ '(self|none)'$/);
  }

  for (const text of [page, lost]) {
    assert.doesNotMatch(text, /<style|\s(style|on\w+)="|<script(?! src=)/);
  }

  // Its own script stands in it, and would no longer run.
  assert.match(rules['/in'], /! Content-Security-Policy\n/);
  assert.doesNotMatch(rules['/in'], /(default|script|style)-src/);
});
