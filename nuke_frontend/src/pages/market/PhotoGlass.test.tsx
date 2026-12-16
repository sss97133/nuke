// @vitest-environment jsdom
import { act } from 'react';
import { createRoot } from 'react-dom/client';
import { afterEach, expect, it, vi } from 'vitest';
import { PhotoGlass } from './PhotoGlass';

afterEach(() => {
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
});

it.each([
  // A 1200w candidate with a 360px slot. naturalWidth has already
  // accounted for the density. A 320px frame crops 20px from each side.
  { fit: 'cover', intrinsic: [360, 240], rect: [320, 240], visible: [-286, -12, 360, 240] },
  // A portrait leaves two 80px margins in the same frame.
  { fit: 'contain', intrinsic: [240, 360], rect: [320, 240], visible: [-186, -12, 160, 240] },
])('aligns the $fit photo behind the lens without cropping in density-adjusted units', ({ fit, intrinsic, rect, visible }) => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true);
  vi.stubGlobal('ResizeObserver', class { observe() {} disconnect() {} });
  vi.stubGlobal('requestAnimationFrame', (cb: FrameRequestCallback) => { cb(0); return 1; });
  vi.stubGlobal('cancelAnimationFrame', vi.fn());
  const drawImage = vi.fn();
  const context = { drawImage, beginPath: vi.fn(), clip: vi.fn(), scale: vi.fn(), roundRect: vi.fn() };
  const canvas: { getContext(kind: '2d'): Partial<CanvasRenderingContext2D> | null } = HTMLCanvasElement.prototype;
  vi.spyOn(canvas, 'getContext').mockReturnValue(context);
  const host = document.createElement('div');
  const root = createRoot(host);
  try {
    act(() => root.render(<div className="df-stage">
      <img className="df-photo" alt="Truck" sizes="360px" srcSet="truck.jpg 1200w" />
      <PhotoGlass />
    </div>));
    const photo = host.querySelector('img')!;
    const lens = host.querySelector('.df-lens')!;
    photo.style.objectFit = fit;
    Object.defineProperties(photo, {
      complete: { value: true }, naturalWidth: { value: intrinsic[0] }, naturalHeight: { value: intrinsic[1] },
    });
    vi.spyOn(photo, 'getBoundingClientRect').mockReturnValue(new DOMRect(30, 50, ...rect));
    vi.spyOn(lens, 'getBoundingClientRect').mockReturnValue(new DOMRect(296, 62, 44, 44));
    photo.dispatchEvent(new Event('load'));
    expect(drawImage).toHaveBeenLastCalledWith(photo, ...visible);
    // Only the edge magnifies the source. All passes use the same image.
    expect(drawImage.mock.calls[0][3]).toBeGreaterThan(visible[2]);
    expect(drawImage.mock.calls.every(([image]) => image === photo)).toBe(true);
    expect(lens.querySelectorAll('canvas')).toHaveLength(1);
  } finally {
    act(() => root.unmount());
  }
});
