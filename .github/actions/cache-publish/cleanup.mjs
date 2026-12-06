import { rmSync } from 'node:fs';

if (process.env.STATE_directory) {
  rmSync(process.env.STATE_directory, { recursive: true, force: true });
}
