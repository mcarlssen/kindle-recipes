import { convertLine, convertStep, scaleServes, extractRecipe } from '/home/user/app/recipe.js';
import fs from 'node:fs';
const out = [], p = (...a) => out.push(a.join('\t'));
const show = (l) => {
  for (const u of ['orig', 'metric', 'weight']) for (const k of [0.5, 1, 1.5, 2, 3]) { const r = convertLine(l, k, u); p(l, u, k, r.text + ' | ' + r.note); }
  p(l, 'step', convertStep(l, 'metric')); p(l, 'serves', scaleServes(l, 2));
};
const [, , list, ...pages] = process.argv;
fs.readFileSync(list, 'utf8').trimEnd().split('\n').forEach(show);
for (const f of pages) {
  const r = extractRecipe(fs.readFileSync(f, 'utf8'));
  p(f.split('/').pop(), r ? r.title : 'nil', r ? r.serves : 'nil', r ? r.time : 'nil');
  r?.ingredients.forEach(show);
  r?.steps.forEach((l) => { p('STEP', l); p(convertStep(l, 'metric')); });
}
console.log(out.join('\n'));
