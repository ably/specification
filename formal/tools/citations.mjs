#!/usr/bin/env node
// Check the spec points the formal models cite, and find the models a spec
// change touches.
//
//   node citations.mjs check
//     Fails if a model cites a spec point that doesn't exist, or one marked
//     as deleted or replaced.
//
//   node citations.mjs affected <base-ref>
//     Prints, as Markdown, each model that cites a spec point changed between
//     <base-ref> and HEAD. A change to any line of a spec item counts as a
//     change to that item.
//
// A citation is any token in a model that looks like a spec point ID and
// uses a prefix the spec defines, such as RTL3d2 or RTO5c.

import { execFileSync } from 'node:child_process';
import { readdirSync, readFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '../..');
const modelsDir = join(root, 'formal/models');
const specFiles = ['features', 'chat-features', 'objects-features'].map((f) => `specifications/${f}.md`);

// A spec item opens with its ID in code-formatted parentheses: `(RTN1a)`.
const ID = '[A-Z]+(?:-[A-Z]+)?[0-9]+[a-z0-9]*';
const definition = new RegExp('`\\((' + ID + ')\\)`');
const retired = /This clause has been (deleted|replaced)/i;

const [command, base] = process.argv.slice(2);
if (command === 'check') process.exit(check());
if (command === 'affected' && base) process.exit(affected(base));
console.error('Usage: citations.mjs check | citations.mjs affected <base-ref>');
process.exit(2);

function check() {
  const spec = specItems(specFiles.map((f) => readFileSync(join(root, f), 'utf8')));
  const prefixes = new Set([...spec.keys()].map(prefixOf));
  let failed = false;
  for (const [model, cited] of citations(prefixes)) {
    const problems = [];
    for (const id of cited) {
      const item = spec.get(id);
      if (!item) problems.push(`${id} is not in the spec`);
      else if (retired.test(item)) problems.push(`${id} is ${item.match(retired)[1].toLowerCase()}`);
    }
    if (problems.length === 0) {
      console.log(`ok    ${model}: ${cited.size} spec points cited, all current`);
    } else {
      failed = true;
      console.log(`FAIL  ${model}: ${problems.join('; ')}`);
    }
  }
  return failed ? 1 : 0;
}

function affected(baseRef) {
  const changed = new Set();
  for (const file of specFiles) {
    const diff = git('diff', '--unified=0', `${baseRef}...HEAD`, '--', file);
    if (!diff) continue;
    const before = owners(gitShow(`${baseRef}:${file}`));
    const after = owners(readFileSync(join(root, file), 'utf8'));
    for (const m of diff.matchAll(/^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@/gm)) {
      addRange(changed, before, Number(m[1]), m[2] === undefined ? 1 : Number(m[2]));
      addRange(changed, after, Number(m[3]), m[4] === undefined ? 1 : Number(m[4]));
    }
  }

  const prefixes = new Set([...changed].map(prefixOf));
  const hits = [];
  for (const [model, cited] of citations(prefixes)) {
    const ids = [...cited].filter((id) => changed.has(id)).sort();
    if (ids.length > 0) hits.push(`- \`${model}\` cites ${ids.map((id) => `\`${id}\``).join(', ')}`);
  }
  if (hits.length === 0) {
    console.log('No spec point cited by a formal model changed.');
  } else {
    console.log('These formal models cite spec points this change touches:\n');
    console.log(hits.join('\n'));
    console.log('\nCheck whether each model still matches the spec. If it no longer does, update it in this PR or open an issue.');
  }
  return 0;
}

// Map each spec ID to the text of the line that defines it.
function specItems(texts) {
  const items = new Map();
  for (const text of texts) {
    for (const line of text.split('\n')) {
      const m = line.match(definition);
      if (m) items.set(m[1], line);
    }
  }
  return items;
}

// For each line number (1-based), the ID of the spec item that line belongs to:
// the nearest item definition at or above it.
function owners(text) {
  const result = [undefined];
  let current;
  for (const line of text.split('\n')) {
    const m = line.match(definition);
    if (m) current = m[1];
    else if (/^#/.test(line)) current = undefined;
    result.push(current);
  }
  return result;
}

function addRange(set, lineOwners, start, count) {
  // A pure insertion or deletion has a count of 0 on one side; the owner of
  // the line it sits next to is then the item it changed.
  const last = count === 0 ? start : start + count - 1;
  for (let n = Math.max(start, 1); n <= last; n++) {
    if (lineOwners[n]) set.add(lineOwners[n]);
  }
}

// Map each model to the set of spec IDs it cites with one of the given prefixes.
function citations(prefixes) {
  const result = new Map();
  for (const model of readdirSync(modelsDir).sort()) {
    const source = readFileSync(join(modelsDir, model, `${model}.tla`), 'utf8');
    const cited = new Set();
    for (const m of source.matchAll(new RegExp('\\b' + ID + '\\b', 'g'))) {
      if (prefixes.has(prefixOf(m[0]))) cited.add(m[0]);
    }
    result.set(model, cited);
  }
  return result;
}

function prefixOf(id) {
  return id.match(/^[A-Z]+(?:-[A-Z]+)?/)[0];
}

function git(...args) {
  return execFileSync('git', args, { cwd: root, encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 });
}

function gitShow(spec) {
  try {
    return git('show', spec);
  } catch {
    return '';
  }
}
