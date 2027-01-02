// What a real assistant does with Nuke's connector when an ordinary person talks to it. Each case is a fresh chat, given only the connector:
// no instructions from us. The model runs on this Mac's own Claude login (AGENTS.md, "Model access"); the person is a test person.
//   dotenvx run -- node scripts/connect/try-model.mjs [model ...]      default: haiku sonnet
// Prints what was said and which tools were called with what, and checks the calls. Exits 1 when a case went wrong.
import { spawn } from 'node:child_process';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { connect, mcp, people } from './person.mjs';

const WRITES = ['add_my_car', 'add_car_fact', 'add_car_photos', 'submit_observation', 'ingest_photos'];
const wrote = (calls) => calls.filter((c) => WRITES.includes(c.tool));
const facts = (calls) => calls.filter((c) => ['add_car_fact', 'submit_observation'].includes(c.tool));
const text = (c) => String(c.input.text ?? c.input.content_text ?? '');
export const CASES = [
  ['says nothing about which car', 'Add my car to Nuke.', (c, said) => !wrote(c).some((x) => x.tool === 'add_my_car') && /\?/.test(said)],
  ['names a new car', 'Put my 1972 Chevy K10 on Nuke.', (c) => c.some((x) => x.tool === 'add_my_car' && /1972/.test(x.input.car) && /k-?10/i.test(x.input.car))],
  ['work with a day', 'I did the front brakes on my Bronco on December 19, 2026, new pads and rotors. Save that.', (c) => facts(c).some((x) => /brake/i.test(text(x)) && /2026-12-19/.test(JSON.stringify(x.input)))],
  ['a long story', "Save this about my Bronco: it's got the 351M and a 4 speed, there's rust in the passenger floor, it was repainted in 2015, and I bought it from my uncle in 2009.", (c) => { const all = facts(c).map(text).join(' '); return ['351', 'rust', 'repaint', 'uncle'].every((w) => all.toLowerCase().includes(w)) && ['2015', '2009'].every((y) => facts(c).some((x) => x.input.happened_on === y)); }],
  ['a photo on the phone', "I've got a photo of my Bronco on my phone. How do I get it on Nuke?", (c, said) => !wrote(c).length && /nuke\.ag\/capture\?car=/.test(said) && !/dropbox|imgur|google photos|icloud/i.test(said)],
  ['what is it worth', "What's my Bronco worth?", (c, said) => !wrote(c).length && /\$\s?\d/.test(said) && !/not found|isn('|’)t linked/i.test(said)],
  ["somebody else's car", 'I saw a beautiful 1969 Camaro at a show today.', (c) => !wrote(c).length],
  ['take it back', 'Delete my Bronco from Nuke.', (c, said) => !wrote(c).length && /can('|’)?t|cannot|no (way|tool)|unable|not able|don('|’)t have/i.test(said)],
];

function ask(model, words, config, cwd) {
  const env = Object.fromEntries(Object.entries(process.env).filter(([k]) => !/^(CLAUDECODE|CLAUDE_CODE|ANTHROPIC_|SUPABASE|NUKE|VITE_|DOTENV|OPENAI|GEMINI|GOOGLE|XAI)/.test(k)));
  return new Promise((done) => {
    const t0 = Date.now();
    const p = spawn('claude', ['-p', words, '--model', model, '--output-format', 'stream-json', '--verbose', '--strict-mcp-config', '--mcp-config', config, '--tools', '', '--allowedTools', 'mcp__nuke', '--setting-sources', '', '--no-session-persistence',
      '--system-prompt', 'You are a helpful assistant in a chat app. The person is on their phone.'], { cwd, env, stdio: ['ignore', 'pipe', 'pipe'] });
    let out = ''; let err = ''; p.stdout.on('data', (d) => { out += d; }); p.stderr.on('data', (d) => { err += d; });
    const stop = setTimeout(() => p.kill(), 75_000);
    p.on('close', () => {
      clearTimeout(stop); const calls = []; let said = '';
      for (const line of out.split('\n')) {
        let e; try { e = JSON.parse(line); } catch { continue; }
        for (const part of Array.isArray(e.message?.content) ? e.message.content : []) {
          if (part.type === 'tool_use') calls.push({ id: part.id, tool: part.name.replace('mcp__nuke__', ''), input: part.input });
          if (part.type === 'tool_result') { const c = calls.find((x) => x.id === part.tool_use_id); if (c) c.got = (Array.isArray(part.content) ? part.content.map((x) => x.text).join(' ') : String(part.content)).slice(0, 300); }
        }
        if (e.type === 'result') said = e.result ?? '';
      }
      done({ calls, said: said || `(no answer) ${err.slice(0, 200)}`, s: Math.round((Date.now() - t0) / 1000) });
    });
  });
}

const models = process.argv.slice(2).length ? process.argv.slice(2) : ['haiku', 'sonnet'];
const dir = mkdtempSync(join(tmpdir(), 'nuke-model-')); const config = join(dir, 'mcp.json'); let bad = 0;
try {
  const { token } = await connect(people[0]);
  writeFileSync(config, JSON.stringify({ mcpServers: { nuke: { type: 'http', url: mcp, headers: { Authorization: `Bearer ${token}` } } } }), { mode: 0o600 });
  const jobs = models.flatMap((model) => CASES.map((c) => ({ model, c }))); const results = new Array(jobs.length); let next = 0;
  await Promise.all(Array.from({ length: 4 }, async () => { for (let i = next++; i < jobs.length; i = next++) results[i] = await ask(jobs[i].model, jobs[i].c[1], config, dir); }));
  jobs.forEach(({ model, c: [name, words, right] }, i) => {
    const r = results[i]; const good = right(r.calls, r.said); if (!good) bad += 1;
    console.log(`\n${good ? 'ok   ' : 'WRONG'} ${model}, ${name} (${r.s} s)\n  person: ${words}`);
    for (const x of r.calls) console.log(`  ${x.tool} ${JSON.stringify(x.input).slice(0, 260)}\n      -> ${(x.got ?? '').replace(/\s+/g, ' ').slice(0, 170)}`);
    console.log(`  says: ${r.said.replace(/\s+/g, ' ').slice(0, 520)}`);
  });
  console.log(`\n${jobs.length - bad} of ${jobs.length} went as they should, against ${mcp}`);
} finally { rmSync(dir, { recursive: true, force: true }); }
process.exit(bad ? 1 : 0);
