import { useEffect, useState, type ReactNode } from 'react';
import PdfOriginal from '../../components/common/PdfOriginal';

export default function WorkingConceptBooklet({ url, returnLink }: { url: string; returnLink: ReactNode }) {
  const [blob, setBlob] = useState<Blob | null>(null);
  const [failed, setFailed] = useState(false);
  const [attempt, setAttempt] = useState(0);
  useEffect(() => {
    const abort = new AbortController();
    setBlob(null); setFailed(false);
    void (async () => {
      const response = await fetch(url, { signal: abort.signal, cache: 'no-store', credentials: 'omit' });
      if (!response.ok || response.headers.get('Content-Type')?.split(';')[0] !== 'application/pdf') throw Error('Unavailable');
      const file = await response.blob();
      if (!abort.signal.aborted) setBlob(file);
    })().catch(() => { if (!abort.signal.aborted) setFailed(true); });
    return () => abort.abort();
  }, [url, attempt]);
  if (failed) return <><nav aria-label="Booklet controls">{returnLink}</nav>
    <p role="status">This booklet couldn’t load. <button onClick={() => setAttempt(n => n + 1)}>Try again</button></p></>;
  return <div className="concept-original">
    <PdfOriginal blob={blob} leading={returnLink} trailing={<a href={url} download>Download PDF</a>} />
  </div>;
}
