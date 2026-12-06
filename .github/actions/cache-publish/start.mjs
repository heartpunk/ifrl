import { execFileSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { appendFileSync, copyFileSync, chmodSync, mkdirSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

const env = process.env;
const event = JSON.parse(readFileSync(env.GITHUB_EVENT_PATH, 'utf8'));
if (env.GITHUB_EVENT_NAME === 'pull_request_target' ||
    (event.pull_request && event.pull_request.head.repo?.full_name !== env.GITHUB_REPOSITORY)) {
  throw new Error('Publishing from a fork requires a trusted publisher outside the fork job.');
}
const token = env.INPUT_TOKEN;
delete env.INPUT_TOKEN;
if (!token) throw new Error('The publisher requires ATTIC_PUSH_TOKEN.');
const url = new URL(env.ATTIC_CACHE_URL);
if (!/^https?:$/.test(url.protocol) || !url.hostname.endsWith('.ts.net') ||
    url.username || url.password || url.search || url.hash || !/^\/[A-Za-z0-9_-]+$/.test(url.pathname)) {
  throw new Error('Run the cache-read action before enabling the publisher.');
}

const directory = mkdtempSync(join(env.RUNNER_TEMP, 'attic-publish-'));
appendFileSync(env.GITHUB_STATE, `directory=${directory}\n`);
execFileSync('nix', ['build', '--no-write-lock-file', '--out-link', join(directory, 'client'),
  'github:NixOS/nixpkgs/64ddccbf374aab3ea6affce4244416f3bc0028da#attic-client'], { stdio: 'inherit' });

const config = join(directory, 'attic');
mkdirSync(config, { mode: 0o700 });
const tokenPath = join(config, 'token');
writeFileSync(tokenPath, token + '\n', { mode: 0o600 });
writeFileSync(join(config, 'config.toml'),
  `[servers.ci]\nendpoint = ${JSON.stringify(url.origin + '/')}\ntoken-file = ${JSON.stringify(tokenPath)}\n`);
writeFileSync(join(directory, 'cache-name'), url.pathname.slice(1) + '\n');
const hook = join(directory, 'post-build');
copyFileSync(new URL('./post-build.sh', import.meta.url), hook);
chmodSync(hook, 0o700);
const delimiter = randomUUID();
appendFileSync(env.GITHUB_ENV,
  `NIX_CONFIG<<${delimiter}\n${env.NIX_CONFIG || ''}\npost-build-hook = ${hook}\n${delimiter}\n`);
