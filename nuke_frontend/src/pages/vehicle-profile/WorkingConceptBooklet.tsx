import { useEffect, useRef, useState } from 'react';
import PdfOriginal from '../../components/common/PdfOriginal';

export default function WorkingConceptBooklet({ url, title, onClose }: { url: string; title: string; onClose: () => void }) {
  const dialog = useRef<HTMLDialogElement>(null);
  const [blob, setBlob] = useState<Blob | null>(null);
  const [failed, setFailed] = useState(false);
  useEffect(() => {
    const element = dialog.current;
    element?.showModal();
    const abort = new AbortController();
    void (async () => {
      const response = await fetch(url, { signal: abort.signal, cache: 'no-store', credentials: 'omit' });
      if (!response.ok || response.headers.get('Content-Type')?.split(';')[0] !== 'application/pdf') throw Error('Unavailable');
      const document = await response.blob();
      if (!abort.signal.aborted) setBlob(document);
    })().catch(() => { if (!abort.signal.aborted) setFailed(true); });
    return () => { abort.abort(); };
  }, [url]);
  return <dialog className="concept-booklet-dialog" ref={dialog} aria-label={title + ' booklet'} onClose={onClose}>
    <header><strong>{title}</strong><button autoFocus onClick={() => dialog.current?.close()}>Close</button></header>
    {failed ? <p role="status">This booklet is currently unavailable.</p> : blob ? <PdfOriginal blob={blob} /> : <p role="status">Opening booklet…</p>}
    {blob && <a href={url} download>Download PDF</a>}
  </dialog>;
}
