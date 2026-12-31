/**
 * Reading the model's JSON answer, and asking once more when it can't be read.
 *
 * A reply cut off mid-string (the output cap) or wrapped in prose or a code fence failed the whole extraction with
 * "Failed to parse extracted JSON", and the queue row sat pending. The reply is now unfenced and the first balanced
 * object is taken; if that still fails, the model is asked once more before the failure is reported.
 */

/** The first balanced {...} object in the text, honouring strings and escapes; null if none closes. */
export function firstJsonObject(text: string): string | null {
  const start = text.indexOf('{')
  if (start < 0) return null
  let depth = 0
  let inString = false
  let escaped = false
  for (let i = start; i < text.length; i++) {
    const c = text[i]
    if (inString) {
      if (escaped) escaped = false
      else if (c === '\\') escaped = true
      else if (c === '"') inString = false
    } else if (c === '"') inString = true
    else if (c === '{') depth++
    else if (c === '}' && --depth === 0) return text.slice(start, i + 1)
  }
  return null
}

/** Parse a model reply into an object, or throw. */
export function parseModelJson(content: string): Record<string, unknown> {
  const unfenced = content.replace(/^\s*```(?:json)?\s*/i, '').replace(/\s*```\s*$/, '')
  try {
    const v = JSON.parse(unfenced)
    if (v && typeof v === 'object' && !Array.isArray(v)) return v as Record<string, unknown>
  } catch { /* try the embedded object */ }
  const obj = firstJsonObject(unfenced)
  if (obj) {
    const v = JSON.parse(obj)
    if (v && typeof v === 'object' && !Array.isArray(v)) return v as Record<string, unknown>
  }
  throw new Error('Failed to parse extracted JSON from LLM response')
}

/** Ask, parse; on a parse failure ask once more with a reminder. Provider errors are not retried here. */
export async function askForJson(
  ask: (reminder: string | null) => Promise<string>,
  log: (message: string) => void = console.log,
): Promise<Record<string, unknown>> {
  try {
    return parseModelJson(await ask(null))
  } catch (first) {
    if (!(first instanceof Error) || !/parse/i.test(first.message)) throw first
    log(`[extract-vehicle-data-ai] JSON parse failed, asking once more: ${first.message}`)
    return parseModelJson(await ask('Your previous reply was not valid JSON (it may have been cut off). Reply again with ONE complete JSON object and nothing else. Keep description under 600 characters.'))
  }
}
