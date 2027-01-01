import { describe, expect, it } from 'vitest';
import { Body } from './body';

const run = (b: Body, s: number, w = 400, h = 800) => { let hit = 0; for (let t = 0; t < s; t += .016) hit = Math.max(hit, b.step(.016, w, h)); return hit; };
describe('Body', () => {
  it('rolls on when thrown, bounces, and comes to rest inside the screen', () => {
    const b = new Body(76); b.put(200, 300); b.vx = 2500; expect(run(b, 4)).toBeGreaterThan(.3);
    expect(b.x).toBeGreaterThanOrEqual(0); expect(b.x).toBeLessThanOrEqual(324); expect(b.moving).toBe(false);
  });
  it('springs back round after a squeeze', () => { const b = new Body(76); b.put(100, 100); b.pinch(1.6, .3); expect(b.stretch).toBeGreaterThan(.2); run(b, 3); expect(b.stretch).toBe(0); });
  it('stays where it is put', () => { const b = new Body(76); b.put(120, 240); run(b, 2); expect([b.x, b.y]).toEqual([120, 240]); });
  it('runs the light toward the low side when the phone is tipped, and back when level', () => {
    const b = new Body(76); b.tilt(1, 0); run(b, 3); expect(b.lean.x).toBeCloseTo(.7, 1); b.tilt(0, 0); run(b, 3); expect(Math.abs(b.lean.x)).toBeLessThan(.02);
  });
  it('comes back inside when the window shrinks', () => { const b = new Body(76); b.put(900, 700); run(b, 1, 390, 600); expect(b.x).toBeLessThanOrEqual(314); expect(b.y).toBeLessThanOrEqual(524); });
});
