#!/usr/bin/env node
// Print a TLC counterexample one step per block, showing only the variables
// each step changed. The first state is printed in full.
//
// Usage: node trace.mjs <tlc-output-file>
//        java ... tlc2.TLC ... | node trace.mjs

import { readFileSync } from 'node:fs';

const text = readFileSync(process.argv[2] ?? 0, 'utf8');

// TLC prints each state as a header line followed by "/\ var = value"
// conjuncts, a value sometimes running over several lines.
const header = /^State (\d+): (.*)$/;
const loopBack = /^Back to state (\d+)/;

const steps = [];
let current = null;
let variable = null;

for (const line of text.split('\n')) {
  const h = line.match(header);
  if (h) {
    current = { number: h[1], action: actionName(h[2]), vars: new Map() };
    steps.push(current);
    variable = null;
    continue;
  }
  const back = line.match(loopBack);
  if (back) {
    steps.push({ number: null, action: `back to state ${back[1]}`, vars: new Map() });
    current = null;
    continue;
  }
  if (!current) continue;
  if (line.trim() === '') {
    current = null;
    continue;
  }
  const conjunct = line.match(/^\/\\ (\w+) = (.*)$/);
  if (conjunct) {
    variable = conjunct[1];
    current.vars.set(variable, conjunct[2]);
  } else if (variable) {
    current.vars.set(variable, `${current.vars.get(variable)} ${line.trim()}`);
  }
}

if (steps.length === 0) {
  console.error('No counterexample found in the input.');
  process.exit(1);
}

let previous = new Map();
for (const step of steps) {
  if (step.number === null) {
    console.log(`-- ${step.action}\n`);
    continue;
  }
  console.log(`${step.number}. ${step.action}`);
  for (const [name, value] of step.vars) {
    if (previous.get(name) !== value) console.log(`     ${name} = ${squash(value)}`);
  }
  console.log('');
  if (step.vars.size > 0) previous = step.vars;
}

// "<Deliver line 12, col 3 to line 20, col 9 of module M>" -> "Deliver"
function actionName(rest) {
  const m = rest.match(/^<(\w+)(?: line .*)?>$/);
  if (m) return m[1];
  return rest.replace(/^<|>$/g, '');
}

function squash(value) {
  return value.replace(/\s+/g, ' ').trim();
}
