import { useEffect, useRef } from 'react';

// Project the already displayed, centre-aligned photo into this control.
// No second request or pixel reads. Cross-origin listing images can be
// drawn, but the browser still forbids reading or exporting the canvas.
function project(holder: HTMLSpanElement, photo: HTMLImageElement) {
  const box = holder.getBoundingClientRect();
  const frame = photo.getBoundingClientRect();
  if (!box.width || !box.height || !frame.width || !frame.height || !photo.naturalWidth || !photo.naturalHeight) return;
  const fit = getComputedStyle(photo).objectFit === 'contain' ? Math.min : Math.max;
  const scale = fit(frame.width / photo.naturalWidth, frame.height / photo.naturalHeight);
  const imageWidth = photo.naturalWidth * scale;
  const imageHeight = photo.naturalHeight * scale;
  const x = box.left - frame.left + (imageWidth - frame.width) / 2;
  const y = box.top - frame.top + (imageHeight - frame.height) / 2;
  const { width, height } = box;
  const lens = document.createElement('canvas');
  const ctx = lens.getContext('2d');
  if (!ctx || !ctx.roundRect) return;
  const density = Math.min(window.devicePixelRatio || 1, 2);
  lens.width = Math.ceil(width * density);
  lens.height = Math.ceil(height * density);
  ctx.scale(lens.width / width, lens.height / height);

  // Trace the curved perimeter from the outside in. At the rim each
  // ray reaches further into the photograph. The flat centre maps 1:1.
  // Keep the displacement in points independent of the capsule length.
  const radius = Math.min(width, height) / 2;
  const rim = Math.min(radius * .4, 9);
  for (let d = 0; d < rim + 1; d++) {
    const bend = .58 * radius * Math.max(0, 1 - d / rim) ** 2.4;
    ctx.beginPath();
    ctx.roundRect(d, d, width - d * 2, height - d * 2, radius - d);
    ctx.clip();
    // A srcset image can report a naturalWidth of 351 for a 1200px
    // bitmap. Position the whole image in display units and let the
    // lens clip it. A source rectangle would crop the wrong pixels.
    const zoomX = width / (width - 2 * bend);
    const zoomY = height / (height - 2 * bend);
    ctx.drawImage(photo, -(x + bend) * zoomX, -(y + bend) * zoomY,
      imageWidth * zoomX, imageHeight * zoomY);
  }
  holder.replaceChildren(lens);
}

// Only the control has a lens. The original photograph, its accessible
// name and its tap/swipe target stay intact underneath.
export function PhotoGlass() {
  const ref = useRef<HTMLSpanElement>(null);
  useEffect(() => {
    const holder = ref.current!;
    const stage = holder.closest<HTMLElement>('.df-stage, .df-gallery, .df-card');
    if (!stage || typeof ResizeObserver === 'undefined') return;
    let frame = 0;
    const paint = () => {
      cancelAnimationFrame(frame);
      frame = requestAnimationFrame(() => {
        const image = stage.querySelector<HTMLImageElement>('img.df-photo');
        if (image?.complete && image.naturalWidth) project(holder, image);
        else holder.replaceChildren();
      });
    };
    const resize = new ResizeObserver(paint);
    const changed = (event: Event) => {
      if ((event.target as Element).matches('img.df-photo')) paint();
    };
    const stop = () => {
      cancelAnimationFrame(frame);
      resize.disconnect();
      stage.removeEventListener('load', changed, true);
      stage.removeEventListener('error', changed, true);
      holder.replaceChildren();
    };
    const start = () => {
      resize.observe(stage);
      resize.observe(holder);
      stage.addEventListener('load', changed, true);
      stage.addEventListener('error', changed, true);
    };
    // A long shelf can contain dozens of cars. Only nearby controls need
    // drawing surfaces. The first resize observation covers cached photos.
    if (!stage.classList.contains('df-card') || typeof IntersectionObserver === 'undefined') {
      start();
      return stop;
    }
    const nearby = new IntersectionObserver(([entry]) => {
      if (entry.isIntersecting) start();
      else stop();
    }, { rootMargin: '160px' });
    nearby.observe(holder);
    return () => { nearby.disconnect(); stop(); };
  }, []);
  return <span aria-hidden="true" className="df-lens" ref={ref} />;
}
