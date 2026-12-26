import { readFileSync, writeFileSync, existsSync, mkdirSync, renameSync } from 'node:fs';
import { dirname } from 'node:path';

// "I moved the money to Checking", shared by everyone in the household so nobody moves it a second time.
export function createMoveNote(path) {
  return {
    get() {
      try {
        return existsSync(path) ? JSON.parse(readFileSync(path, 'utf8')) : null;
      } catch {
        return null; // unreadable: asking again is safer than failing the forecast
      }
    },
    set(note) {
      mkdirSync(dirname(path), { recursive: true });
      writeFileSync(`${path}.tmp`, JSON.stringify(note));
      renameSync(`${path}.tmp`, path);
    },
  };
}
