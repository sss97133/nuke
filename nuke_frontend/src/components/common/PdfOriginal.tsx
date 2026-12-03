import { useEffect, useRef, useState, type ReactNode } from 'react';
import type { PDFDocumentProxy } from 'pdfjs-dist';
import pdfWorkerUrl from 'pdfjs-dist/build/pdf.worker.min.mjs?url';

export default function PdfOriginal({ blob, leading, trailing }: {
  blob: Blob | null; leading?: ReactNode; trailing?: ReactNode;
}) {
  const [pdf, setPdf] = useState<PDFDocumentProxy | null>(null);
  const [page, setPage] = useState(1), [width, setWidth] = useState(0), [error, setError] = useState('');
  const [painted, setPainted] = useState(0);
  const frame = useRef<HTMLDivElement>(null), canvas = useRef<HTMLCanvasElement>(null);
  useEffect(() => {
    let cancelled = false, task: ReturnType<typeof import('pdfjs-dist')['getDocument']> | undefined;
    setPdf(null); setPage(1); setError('');
    if (!blob) return;
    void (async () => {
      const [library, data] = await Promise.all([
        import('pdfjs-dist'), blob.arrayBuffer(),
      ]);
      if (cancelled) return;
      library.GlobalWorkerOptions.workerSrc = pdfWorkerUrl;
      task = library.getDocument({ data });
      const document = await task.promise;
      if (!cancelled) setPdf(document);
    })().catch(() => { if (!cancelled) setError('This PDF could not be displayed.'); });
    return () => { cancelled = true; void task?.destroy(); };
  }, [blob]);
  useEffect(() => {
    if (!frame.current) return;
    const observer = new ResizeObserver(() => setWidth(frame.current?.clientWidth ?? 0));
    observer.observe(frame.current);
    setWidth(frame.current.clientWidth);
    return () => observer.disconnect();
  }, []);
  useEffect(() => {
    if (!pdf || !width || !canvas.current) return;
    let cancelled = false, render: ReturnType<Awaited<ReturnType<PDFDocumentProxy['getPage']>>['render']> | undefined;
    const target = canvas.current;
    setPainted(0); setError('');
    void pdf.getPage(page).then(source => {
      if (cancelled) return;
      const original = source.getViewport({ scale: 1 });
      // Preserve detail for a phone's native pinch zoom, including full-width
      // spreads, while bounding the canvas for unusually large PDF pages.
      const fit = width * Math.min(window.devicePixelRatio || 1, 2) / original.width;
      const scale = Math.min(Math.max(fit, 1.5), 4096 / Math.max(original.width, original.height));
      const viewport = source.getViewport({ scale });
      target.width = viewport.width; target.height = viewport.height;
      render = source.render({ canvas: target, viewport });
      return render.promise.then(() => { if (!cancelled) setPainted(page); });
    }).catch(() => { if (!cancelled) setError('This PDF page could not be displayed.'); });
    return () => { cancelled = true; render?.cancel(); };
  }, [pdf, page, width]);
  return <div ref={frame} className="accounting-original-pdf">
    <nav aria-label="Original document pages">
      {leading}
      <button type="button" aria-label="Previous page" disabled={!pdf || page === 1} onClick={() => setPage(value => value - 1)}>Previous</button>
      <span aria-live="polite">{pdf ? `Page ${page} of ${pdf.numPages}` : 'Opening PDF…'}</span>
      <button type="button" aria-label="Next page" disabled={!pdf || page === pdf.numPages} onClick={() => setPage(value => value + 1)}>Next</button>
      {trailing}
    </nav>
    {error && <p role="status">{error}</p>}
    {pdf && <canvas hidden={!!error} ref={canvas} role="img" aria-busy={painted !== page} aria-label={`Original document, page ${page}`} />}
  </div>;
}
