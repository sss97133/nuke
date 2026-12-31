import React, { useState } from 'react';
import { openPrivatePaper, privateStoragePath } from '../../lib/privateStorage';

/** A link to a stored paper. A file in a private bucket has no address that opens by itself: it is signed for this viewer at the
 *  click, and a refusal is said beside the link. Every other address is a plain link. */
export function PaperLink({ url, children, ...link }: { url: string } & React.AnchorHTMLAttributes<HTMLAnchorElement>) {
  const [refused, setRefused] = useState(false);
  const target = privateStoragePath(url);
  const open = target ? async (event: React.MouseEvent) => {
    event.preventDefault();
    setRefused(false);
    setRefused(!await openPrivatePaper(target));
  } : undefined;
  return <>
    <a {...link} href={url} target="_blank" rel="noopener noreferrer" onClick={open}>{children}</a>
    {refused && <span role="status"> Not available to this viewer</span>}
  </>;
}
