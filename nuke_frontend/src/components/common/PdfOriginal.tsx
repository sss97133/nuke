import { useEffect, useRef, useState } from 'react';
import type { PDFDocumentProxy } from 'pdfjs-dist';
import pdfWorkerUrl from 'pdfjs-dist/build/pdf.worker.min.mjs?url';

export default function PdfOriginal({ blob }: { blob: Blob }) {
  const [pdf, setPdf] = useState<PDFDocumentProxy | null>(null);
  const [page, setPage] = useState(1), [width, setWidth] = useState(0), [error, setError] = useState('');
  const frame = useRef<HTMLDivElement>(null), canvas = useRef<HTMLCanvasElement>(null);
  useEffect(() => {
    let cancelled = false, task: ReturnType<typeof import('pdfjs-dist')['getDocument']> | undefined;
    setPdf(null); setPage(1); setError('');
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
    void pdf.getPage(page).then(source => {
      if (cancelled) return;
      const scale = width / source.getViewport({ scale: 1 }).width;
      const viewport = source.getViewport({ scale: scale * Math.min(window.devicePixelRatio || 1, 2) });
      target.width = viewport.width; target.height = viewport.height;
      render = source.render({ canvas: target, viewport });
      return render.promise;
    }).catch(() => { if (!cancelled) setError('This PDF page could not be displayed.'); });
    return () => { cancelled = true; render?.cancel(); };
  }, [pdf, page, width]);
  return <div ref={frame} className="accounting-original-pdf">
    {error ? <p role="status">{error}</p> : !pdf ? <p role="status">Reading PDF…</p> : <>
      <nav aria-label="Original document pages">
        <button type="button" disabled={page === 1} onClick={() => setPage(value => value - 1)}>Previous page</button>
        <span aria-live="polite">Page {page} of {pdf.numPages}</span>
        <button type="button" disabled={page === pdf.numPages} onClick={() => setPage(value => value + 1)}>Next page</button>
      </nav>
      <canvas ref={canvas} role="img" aria-label={`Original document, page ${page}`} />
    </>}
  </div>;
}
