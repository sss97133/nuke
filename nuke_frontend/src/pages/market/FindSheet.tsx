import { useEffect, useLayoutEffect, useRef, type ReactNode } from 'react';
import { ChevronLeft, X } from 'lucide-react';

export function Sheet({ children, close, title, back, backLabel = 'Previous find', changed }: {
  children: ReactNode; close: () => void; title: string; back?: () => void; backLabel?: string; changed: string;
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  const scroll = useRef<HTMLDivElement>(null);
  // Close while the element is still attached so the browser can
  // return keyboard focus to the button or link that opened it.
  useLayoutEffect(() => {
    const node = dialog.current!;
    node.showModal();
    return () => node.close();
  }, []);
  useEffect(() => {
    if (scroll.current) scroll.current.scrollTop = 0;
    dialog.current?.querySelector('button')?.focus({ preventScroll: true });
  }, [changed]);
  return <dialog ref={dialog} aria-label={title} className="df-sheet"
    onCancel={e => { e.preventDefault(); close(); }}
    onClick={e => { if (e.target === e.currentTarget) close(); }}>
    <div className="df-sheet-inner">
      <div className="df-sheet-tools">
        {back && <button type="button" onClick={back} aria-label={backLabel}><ChevronLeft />Back</button>}
        <button type="button" onClick={close} aria-label="Close"><X /></button>
      </div>
      <div className="df-scroll" ref={scroll}>{children}</div>
    </div>
  </dialog>;
}
