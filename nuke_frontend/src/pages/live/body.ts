/** The marble's body: it has weight. Thrown, it rolls on and bounces off the edges; squeezed, it springs back round; tipped, the light inside runs. */
export class Body {
  x = 0; y = 0; vx = 0; vy = 0; held = false; stretch = 0; along = 0; lean = { x: 0, y: 0 };
  private vs = 0; private lx = 0; private ly = 0; private tip = { x: 0, y: 0 }; private size: number;
  constructor(size: number) { this.size = size; }
  put(x: number, y: number) { this.x = x; this.y = y; }
  /** Follow the finger; its speed is what the marble leaves with. */
  carry(x: number, y: number, dt: number) {
    const k = Math.min(1, dt * 18), t = Math.max(dt, .004); this.vx += ((x - this.x) / t - this.vx) * k; this.vy += ((y - this.y) / t - this.vy) * k; this.x = x; this.y = y;
  }
  /** Two fingers: how far apart they are against where they started, and the line between them. */
  pinch(ratio: number, along: number) { this.stretch = Math.max(-.45, Math.min(.45, Math.log(Math.max(.1, ratio)) * .6)); this.along = along; this.vs = 0; }
  /** Gravity from the phone, -1 to 1 each way. */
  tilt(x: number, y: number) { this.tip = { x: Math.max(-1, Math.min(1, x)), y: Math.max(-1, Math.min(1, y)) }; }
  /** One step. Returns how hard it hit an edge, 0 when it did not. */
  step(dt: number, w: number, h: number, squeezed = false): number {
    let struck = 0; const ax = this.vx, ay = this.vy;
    if (this.held) { const d = Math.exp(-dt * 9); this.vx *= d; this.vy *= d; }
    else {
      const slow = Math.exp(-dt * 2.6); this.x += this.vx * dt; this.y += this.vy * dt; this.vx *= slow; this.vy *= slow;
      const edge = (at: number, max: number, v: number): [number, number, boolean] => at < 0 ? [0, Math.abs(v) * .55, true] : at > max ? [max, -Math.abs(v) * .55, true] : [at, v, false];
      const [x, vx, bx] = edge(this.x, Math.max(0, w - this.size), this.vx), [y, vy, by] = edge(this.y, Math.max(0, h - this.size), this.vy);
      if (bx || by) { const hard = Math.min(1, Math.hypot(bx ? this.vx : 0, by ? this.vy : 0) / 1400); if (hard > .04) { struck = hard; this.along = bx ? 0 : Math.PI / 2; this.vs -= hard * 7; } }
      this.x = x; this.y = y; this.vx = vx; this.vy = vy; if (Math.hypot(vx, vy) < 6) this.vx = this.vy = 0;
    }
    if (!squeezed) { this.vs += (-this.stretch * 260 - this.vs * 9) * dt; this.stretch = Math.max(-.45, Math.min(.45, this.stretch + this.vs * dt)); if (Math.abs(this.stretch) < .001 && Math.abs(this.vs) < .01) this.stretch = this.vs = 0; }
    // the light lags behind the glass: it runs toward where the marble was, and downhill
    const run = (v: number) => Math.tanh(v / 900), gx = this.tip.x * .7 - run(ax), gy = this.tip.y * .5 - run(ay);
    this.lx += ((gx - this.lean.x) * 60 - this.lx * 7) * dt; this.ly += ((gy - this.lean.y) * 60 - this.ly * 7) * dt; this.lean.x += this.lx * dt; this.lean.y += this.ly * dt;
    return struck;
  }
  get moving() { return this.held || this.stretch !== 0 || Math.hypot(this.vx, this.vy) > 0; }
  transform() { const a = this.along, s = Math.exp(this.stretch); return `translate3d(${this.x.toFixed(1)}px,${this.y.toFixed(1)}px,0) rotate(${a.toFixed(3)}rad) scale(${s.toFixed(4)},${(1 / s).toFixed(4)}) rotate(${(-a).toFixed(3)}rad)`; }
}
