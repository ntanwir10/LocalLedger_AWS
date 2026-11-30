import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { runInNewContext } from 'node:vm';

const source = readFileSync(new URL('./rewrite.js', import.meta.url), 'utf8');
const rewrite = runInNewContext(`${source}\nhandler`);

test('serves the site for browser routes and leaves API and asset paths intact', () => {
  for (const path of ['/', '/auth/callback', '/reports/', '/reports/march']) {
    assert.equal(rewrite({ request: { uri: path } }).uri, '/index.html');
  }

  for (const path of ['/api', '/api/health', '/assets/logo', '/styles.css', '/.well-known/health', '/favicon.ico']) {
    assert.equal(rewrite({ request: { uri: path } }).uri, path);
  }

  const querystring = { code: { value: 'sample-code' }, state: { value: 'sample-state' } };
  assert.deepEqual(rewrite({ request: { uri: '/auth/callback', querystring } }).querystring, querystring);
});
