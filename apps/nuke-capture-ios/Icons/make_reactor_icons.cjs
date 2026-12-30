// Draws the four Reactor*.icon marbles: one glass ball with one bent line of light, at four energies.
//   node apps/nuke-capture-ios/Icons/make_reactor_icons.cjs
// bend_marble.html is the shader (the living-bend study's glass, drawn as a circle). Each state writes
// Reactor<State>.icon/Assets/marble.png, 1024 px on a clear ground; icon.json holds the fill behind it.
const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');

const BASE = { size: 0.8, glow: 0.6, thick: 0.075, dim: 1 };
const STATES = {
  Active: { heat: 0.22, lev: 0, ph: 1.9, curve: 0.15 },
  Goated: { heat: 1.0, glow: 0.97, size: 0.78, lev: 0, ph: 1.9, thick: 0.05, curve: 0.15 },
  Dormant: { heat: 0.06, dim: 0.42, thick: 0.05, lev: -0.02, ph: 2.6, curve: 0.12 },
  Chopped: { heat: 0 },
};

(async () => {
  const args = ['--use-angle=swiftshader', '--enable-unsafe-swiftshader', '--ignore-gpu-blocklist'];
  const browser = await chromium.launch({ args });
  const page = await browser.newPage();
  await page.goto('file://' + path.join(__dirname, 'bend_marble.html'));
  for (const [state, look] of Object.entries(STATES)) {
    const url = await page.evaluate((o) => window.icon(o), { ...BASE, ...look });
    fs.writeFileSync(path.join(__dirname, `Reactor${state}.icon/Assets/marble.png`), Buffer.from(url.split(',')[1], 'base64'));
  }
  await browser.close();
})();
