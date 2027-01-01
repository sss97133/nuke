/** The marble: clear glass with one line of light bent inside it. The line is a string held at both sides; real events pluck it. */
const FS = `#extension GL_OES_standard_derivatives:enable
precision highp float;
uniform vec2 S,Z;uniform float lev,ph,hit,press,heat,tm,glow;uniform sampler2D tex;uniform vec4 tr;uniform float thick,dim,curve;uniform vec3 ma,mb;
float wave(float x){float u=clamp((x+1.)*.5,0.,1.)*3.14159;return ma.x*sin(u)+ma.y*sin(2.*u)+ma.z*sin(3.*u)+mb.x*sin(4.*u)+mb.y*sin(5.*u)+mb.z*sin(6.*u);}
float sd(vec2 p,vec2 b,float r){vec2 q=abs(p)-b+r;return length(max(q,0.))+min(max(q.x,q.y),0.)-r;}
float hs(vec2 p){p=fract(p*vec2(123.34,456.21));p+=dot(p,p+45.32);return fract(p.x*p.y);}
float ns(vec2 p){vec2 i=floor(p),f=fract(p);f=f*f*(3.-2.*f);return mix(mix(hs(i),hs(i+vec2(1,0)),f.x),mix(hs(i+vec2(0,1)),hs(i+vec2(1,1)),f.x),f.y);}
float fb(vec2 p){return ns(p)*.55+ns(p*2.1+7.)*.3+ns(p*4.3+3.)*.15;}
/* iron-in-the-forge colours: dull red, orange, yellow, white */
vec3 forge(float t){return vec3(smoothstep(.02,.5,t),.93*pow(smoothstep(.26,1.62,t),1.15),.86*pow(smoothstep(.95,1.9,t),1.25));}
void main(){
 vec2 p=gl_FragCoord.xy-S*.5;float swell=1.+max(heat-1.05,0.)*(.035+.03*sin(tm*7.)*sin(tm*3.1))+hit*.035*min(heat+.25,1.);
 vec2 b=Z*.5*swell;float H=b.y-1.,W=b.x-1.;b=vec2(W,H);
 float d=sd(p,b,H),cover=clamp(.5-d,0.,1.);
 float hot=smoothstep(.32,1.5,heat);
 vec3 halo=(vec3(1.,.36,.06)*exp(-max(d,0.)/(H*.16))*.9+vec3(1.,.24,.03)*exp(-max(d,0.)/(H*.62))*.62)*hot*(1.+hit*.6)*(1.-press*.5)*smoothstep(.5,1.,glow);
 float far=1.-smoothstep(.55,1.,max(abs(p.x)/(S.x*.5),abs(p.y)/(S.y*.5))*step(0.,d));halo*=.62*mix(1.,1.-smoothstep(.72,.99,length(p)/(S.x*.5)),step(0.,d));
 if(cover<=0.){float a=max(halo.r,halo.g);gl_FragColor=vec4(min(halo,1.),clamp(a*.75,0.,1.));return;}
 vec2 e=vec2(1.,0.);vec2 g=vec2(sd(p+e.xy,b,H)-sd(p-e.xy,b,H),sd(p+e.yx,b,H)-sd(p-e.yx,b,H));g/=max(length(g),1e-4);
 float s=clamp(-d/H,0.,1.),c=1.-clamp(s/.42,0.,1.),nz=sqrt(max(1.-c*c,0.));
 vec2 q=p/H-g*(1.-nz)*1.75*mix(1.,-1.,press);
 vec2 k=vec2(H/Z.x,H/Z.y);vec2 uv=tr.xy+(vec2(.5)+q*k)*tr.zw;vec3 bk=vec3(0.);for(int i=0;i<5;i++){float a=float(i)*1.2566;bk+=texture2D(tex,uv+vec2(cos(a),sin(a))*.004,.6).rgb;}bk/=5.;
 float on=smoothstep(0.,.05,heat);
 /* cold: clear glass, drained of colour, nothing lit */
 float lum=dot(bk,vec3(.3,.59,.11));vec3 cold=mix(vec3(lum)*vec3(1.15,1.28,1.5),bk,.45+.55*on)*mix(.86,1.04,on)*mix(1.,.9,press);
 vec3 col=mix(cold,mix(vec3(.27,.28,.30),vec3(.09,.092,.105),.6),smoothstep(.12,1.,c)*.55);
 /* the bend: wakes with the first bid */
 float x=q.x*H/W,y=lev-curve*sin(x*2.5)+wave(x);
 float v=q.y-y,gr=length(vec2(dFdx(v),dFdy(v)))*H,n=v/clamp(gr,.42,6.);
 float w=max(thick*(1.+hit*.9),1.6/H),lit=on*.9*dim*(1.+hit*.6)*(.72+.28*smoothstep(0.,.6,c));
 vec3 L=vec3(exp(-pow((n-.62*w)/w,2.)),exp(-pow((n-.05*w)/(w*.95),2.)),exp(-pow((n+.62*w)/w,2.)));
 vec3 G=vec3(1.,.62,.42)*exp(-pow((n-2.2*w)/(3.2*w),2.))*.24+vec3(.42,.66,1.)*exp(-pow((n+2.2*w)/(3.2*w),2.))*.24;
 col+=(L*1.12+G)*lit*mix(vec3(1.),vec3(1.,.8,.55),smoothstep(.3,.9,heat));
 /* the heat: starts at the edge, eats inward, churns */
 vec2 f=(p/H-g*(1.-nz)*.9)*vec2(.42,.95);float t2=ph*.16;vec2 wr=vec2(fb(f+vec2(t2,-t2)),fb(f+vec2(4.7-t2,2.1+t2)));float m=ns(f*1.1+wr*1.7+vec2(-t2*.6,t2*.8))*.75+fb(f*2.+wr*1.2)*.25;
 float full=smoothstep(.65,1.35,heat);
 float edgeIn=heat*1.12-s*(.62-.10*heat),core=.36+heat*.47+.42*(1.-pow(1.-s,2.))-.26*pow(c,2.);
 float T=mix(edgeIn,core,full)+(m-.5)*mix(.62*min(heat*1.3,1.),.62,full)+hit*.2*on*(.35+c);
 T*=smoothstep(.2,.55,heat)*(1.-press*.18);
 float a=smoothstep(.06,.52,T);
 float gw=smoothstep(.56,1.,glow);T*=mix(.72,1.,gw);vec3 mo=forge(T)*mix(vec3(.7,.35,.5),vec3(1.),gw);
 /* still glass while it burns: a soft reflection on the top shoulder, deeper colour where it curves away */
 float sheen=exp(-pow((p.y/H-.60+.10*x*x)/.13,2.))*smoothstep(1.,.55,abs(x));
 col=mix(col,mo,a);col+=vec3(1.,.93,.8)*sheen*.22*a*(1.-press);float hl=exp(-pow(n/(w*1.25),2.));col+=a*dim*(vec3(1.,.95,.72)*hl*(1.-.55*smoothstep(.2,.9,c))+vec3(1.,.42,.06)*exp(-pow(n/(w*4.2),2.))*.5);col*=1.-.16*a*smoothstep(.1,-1.,p.y/H)*c;
 float rim=smoothstep(-3.2*Z.y/300.-1.,-.5,d);
 col=mix(col,mix(mix(vec3(.30,.31,.34),vec3(.93,.95,1.),smoothstep(.5,-1.,p.y/H*mix(1.,-1.,press))),vec3(1.,.93,.75),hot),rim*mix(.42,.7,hot));
 vec3 o=clamp(col,0.,1.);gl_FragColor=vec4(mix(min(halo,1.),o,cover),mix(clamp(max(halo.r,halo.g)*.75,0.,1.),1.,cover));}`;
const W = [2.3, 3.7, 5.0, 6.2, 7.4, 8.5], G = [.34, .45, .6, .8, 1.0, 1.25];
const lim = (v: number, m: number) => m * Math.tanh(v / m);

export class Marble {
  private gl: WebGLRenderingContext; private P: WebGLProgram; private M = [0, 0, 0, 0, 0, 0]; private V = [0, 0, 0, 0, 0, 0];
  private heat = .22; private hit = 0; private ph = 0; private side = 1; private pace = 0; private b = document.createElement('canvas');
  private cv: HTMLCanvasElement;
  /** Which way the light runs inside the glass, -1 to 1 each way (Body.lean). */
  lean = { x: 0, y: 0 };
  constructor(cv: HTMLCanvasElement) {
    this.cv = cv;
    const gl = cv.getContext('webgl', { premultipliedAlpha: true, antialias: false }); if (!gl) throw new Error('no webgl');
    this.gl = gl; gl.getExtension('OES_standard_derivatives');
    const sh = (t: number, s: string) => { const o = gl.createShader(t)!; gl.shaderSource(o, s); gl.compileShader(o); return o; };
    const P = this.P = gl.createProgram()!; gl.attachShader(P, sh(gl.VERTEX_SHADER, 'attribute vec2 a;void main(){gl_Position=vec4(a,0.,1.);}')); gl.attachShader(P, sh(gl.FRAGMENT_SHADER, FS));
    gl.bindAttribLocation(P, 0, 'a'); gl.linkProgram(P); if (!gl.getProgramParameter(P, gl.LINK_STATUS)) throw new Error('marble shader'); gl.useProgram(P);
    gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer()); gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW); gl.enableVertexAttribArray(0); gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
    this.b.width = this.b.height = 256; gl.bindTexture(gl.TEXTURE_2D, gl.createTexture()); gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, true);
    const x = this.b.getContext('2d')!, g = x.createLinearGradient(0, 0, 0, 256);
    for (const [at, c] of [[0, '#5b6f99'], [.45, '#1d2740'], [.62, '#0b1020'], [1, '#33456f']] as const) g.addColorStop(at, c);
    x.fillStyle = g; x.fillRect(0, 0, 256, 256); this.upload();
  }
  private upload() { const gl = this.gl; gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, this.b); gl.generateMipmap(gl.TEXTURE_2D); }
  /** What the glass sits on: the part of the picture under it. A picture from a site that refuses reading leaves the last one. */
  under(img: HTMLImageElement, at: DOMRect) {
    const r = img.getBoundingClientRect(); if (!img.naturalWidth || !r.width) return;
    const k = Math.max(r.width / img.naturalWidth, r.height / img.naturalHeight), ox = r.left + (r.width - img.naturalWidth * k) / 2, oy = r.top + (r.height - img.naturalHeight * k) / 2;
    const x = this.b.getContext('2d')!; const keep = x.getImageData(0, 0, 256, 256);
    try { x.fillStyle = getComputedStyle(this.cv).backgroundColor; x.fillRect(0, 0, 256, 256); x.drawImage(img, (at.left - ox) / k, (at.top - oy) / k, at.width / k, at.height / k, 0, 0, 256, 256); this.upload(); } catch { this.b.width = 256; this.b.getContext('2d')!.putImageData(keep, 0, 0); }
  }
  /** What the glass sits on, painted by the caller: the page itself (pageUnder.ts). */
  paint(draw: (x: CanvasRenderingContext2D, size: number) => void) { const x = this.b.getContext('2d')!; try { x.save(); draw(x, 256); x.restore(); this.upload(); } catch { this.b.width = 256; } }
  /** size 0 to 1: how unusual the thing is. hot: it is near the bottom of its market. */
  pluck(size: number, hot = false) {
    const f = .42 + .9 * Math.tanh(Math.max(size, .005) * 3) + (hot ? .3 : 0); this.side = -this.side;
    for (let k = 0; k < 6; k++) this.V[k] += this.side * f * 1.3 * Math.sin((k + 1) * Math.PI * (.2 + .6 * size)) / (1 + k * .42);
    this.hit = Math.min(1.15, this.hit + .35 + f * .4); if (hot) this.heat = Math.min(1.12, this.heat + .5); this.pace = Math.min(1, this.pace + .16);
  }
  frame(dt: number) {
    for (let n = Math.max(1, Math.ceil(dt / .008)), h = dt / n; n--;) { this.ph += h; for (let k = 0; k < 6; k++) { this.V[k] += h * (-W[k] * W[k] * this.M[k] - 2 * G[k] * this.V[k]); this.M[k] += h * this.V[k]; } }
    this.hit *= Math.exp(-dt * 2.4); this.heat += (.22 - this.heat) * (1 - Math.exp(-dt * .5)); this.pace *= Math.exp(-dt * .12);
    const { gl, P, ph, heat, hit } = this, N = this.cv.width, u = (n: string) => gl.getUniformLocation(P, n), q = .055 + .06 * this.pace, a = this.M.map((v, k) => lim(v, .42 / (1 + k * .35)));
    a[0] += q * Math.sin(ph * .7); a[1] += q * Math.sin(ph * 1.13 + 1); a[2] += q * .5 * Math.sin(ph * 1.9 + 2); a[1] += this.lean.x * .3;
    gl.viewport(0, 0, N, N); gl.clearColor(0, 0, 0, 0); gl.clear(gl.COLOR_BUFFER_BIT); gl.uniform2f(u('S'), N, N); gl.uniform2f(u('Z'), N * .8, N * .8); gl.uniform4f(u('tr'), 0, 0, 1, 1);
    const o: Record<string, number> = { lev: this.lean.y * .38, ph: ph * (1 + heat * 2), hit: hit * .7, heat, glow: .6 + .4 * Math.min(1, Math.max(0, heat - .3) * 1.6), thick: .07, dim: 1, curve: .15, tm: ph, press: 0 };
    for (const n in o) gl.uniform1f(u(n), o[n]);
    gl.uniform3f(u('ma'), a[0], a[1], a[2]); gl.uniform3f(u('mb'), a[3], a[4], a[5]); gl.drawArrays(gl.TRIANGLES, 0, 3);
  }
}
