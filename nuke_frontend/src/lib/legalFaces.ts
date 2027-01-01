// The legal documents as served HTML. The app fetches the same public/*.md files and draws them once its script runs; a
// reader without script (a directory reviewer, a crawler) got an empty page at /privacy and /terms until 2027-01-01.
import { escapeHtml, SITE, type FacePage } from './discoveryFace';

export const LEGAL_DOCS: Record<string, { file: string; title: string }> = {
  '/privacy': { file: '/PRIVACY_POLICY.md', title: 'Privacy Policy' },
  '/terms': { file: '/TERMS_OF_SERVICE.md', title: 'Terms of Service' },
  '/eula': { file: '/EULA.md', title: 'End User License Agreement' },
  '/data-deletion': { file: '/DATA_DELETION.md', title: 'Data Deletion' },
};

const inline = (s: string) =>
  escapeHtml(s)
    .replace(/\*\*(.+?)\*\*/g, '<strong>$1</strong>')
    .replace(/(^|[^*])\*([^*]+)\*/g, '$1<em>$2</em>')
    .replace(/`([^`]+)`/g, '<code>$1</code>')
    .replace(/\[([^\]]+)\]\((https?:\/\/[^\s)]+|mailto:[^\s)]+|\/[^\s)]*)\)/g, '<a href="$2">$1</a>');

/** The markdown these documents use: headings, lists, tables, rules and paragraphs. Every other line stays as its text. */
export function legalHtml(markdown: string): string {
  const out: string[] = [];
  let para: string[] = [];
  let list: 'ul' | 'ol' | null = null;
  let table = false;
  const close = () => {
    if (para.length) out.push(`<p>${para.join('<br>')}</p>`);
    if (list) out.push(`</${list}>`);
    if (table) out.push('</table>');
    para = [];
    list = null;
    table = false;
  };
  for (const raw of markdown.split(/\r?\n/)) {
    const line = raw.trim();
    const heading = /^(#{1,6})\s+(.*)$/.exec(line);
    const item = /^(?:([-*])|\d+\.)\s+(.*)$/.exec(line);
    if (!line || /^(-{3,}|\*{3,})$/.test(line)) close();
    else if (heading) {
      close();
      out.push(`<h${heading[1].length}>${inline(heading[2])}</h${heading[1].length}>`);
    } else if (item) {
      const kind = item[1] ? 'ul' : 'ol';
      if (list !== kind) {
        close();
        out.push(`<${kind}>`);
        list = kind;
      }
      out.push(`<li>${inline(item[2])}</li>`);
    } else if (/^\|.*\|$/.test(line)) {
      if (/^[|\s:-]+$/.test(line)) continue;
      const head = !table;
      if (head) {
        close();
        out.push('<table>');
        table = true;
      }
      const cell = head ? 'th' : 'td';
      out.push(`<tr>${line.slice(1, -1).split('|').map((c) => `<${cell}>${inline(c.trim())}</${cell}>`).join('')}</tr>`);
    } else {
      if (list || table) close();
      para.push(inline(line));
    }
  }
  close();
  return out.join('\n');
}

export function legalFace(pathname: string, markdown: string): FacePage | null {
  const path = pathname.length > 1 ? pathname.replace(/\/$/, '') : pathname;
  const doc = LEGAL_DOCS[path];
  if (!doc) return null;
  return {
    title: `${doc.title} | Nuke`,
    description: `${doc.title} for nuke.ag and the Nuke apps and connectors.`,
    path,
    type: 'article',
    body: `<main><article><nav><a href="${SITE}/">Nuke</a> · <a href="${SITE}/support">Support</a></nav>${legalHtml(markdown)}</article></main>`,
  };
}
