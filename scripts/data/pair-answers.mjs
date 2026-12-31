/** An answer the record functions can file: a decision, a confidence from 0 to 1 and a reason. */
const complete = (a) => ['MERGE', 'SKIP', 'REVIEW'].includes(a.decision) && Number.isFinite(a.confidence)
  && a.confidence >= 0 && a.confidence <= 1 && typeof a.reasoning === 'string' && a.reasoning.trim().length >= 10;

/** Asks once more, on their own, for pairs answered with a part missing. Nothing is filled in for the reader: a pair still
 *  incomplete stays unanswered. A failed second ask keeps the first answers. ask(pairs) gives { model, answers }. */
export async function askUntilComplete(pairs, id, ask, count) {
  const tag = ({ model, answers }) => answers.map((a) => ({ ...a, reader: model }));
  const first = tag(await ask(pairs));
  const good = first.filter(complete);
  const partial = new Set(first.filter((a) => !complete(a)).map((a) => a[id]));
  if (!partial.size) return good;
  count('incomplete answers', partial.size);
  try {
    return [...good, ...tag(await ask(pairs.filter((p) => partial.has(p[id])))).filter(complete)];
  } catch (e) {
    count('second ask failed');
    console.error('second ask failed:', e.message);
    return good;
  }
}
