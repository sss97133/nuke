/** Stands between what a person typed in the notes box and what a pasted link added below it. */
export const AD_NOTES_MARK = '--- Scraped Data ---';

/** The notes box without the lines a pasted link put in it: what the person typed. Ad lines they edited count as theirs. */
export function ownWords(notes: string | null | undefined, adLines: string): string {
  if (!notes) return '';
  const typed = adLines ? notes.split(adLines).join('') : notes;
  return typed.split(AD_NOTES_MARK).join('').trim();
}
