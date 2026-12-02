// Deterministic "is this comment asking the seller something" check, used at capture time.
// Mirrors the kind='question' rows of public.comment_question_rules (rule_version comment_question_rules_v1),
// which is canonical; drafts re-classify from that table. A literal '?' alone misses imperative and indirect asks
// ("Please advise if the rear quarters were replaced.").
const QUESTION_PATTERNS: RegExp[] = [
  /\?/,
  /\bplease\s+(advise|confirm|explain|clarify|share|post|tell|let\s+(us|me)\s+know)\b/i,
  /\b(can|could|would|will)\s+(you|the\s+seller)\s+(please\s+)?(explain|share|post|confirm|provide|tell|comment|describe|show|advise|elaborate)\b/i,
  /^\s*(any|is\s+there\s+any|are\s+there\s+any)\s+\w+/i,
  /^\s*(were|was|is|are|did|does|do|has|have|where|which)\b/i,
  /\bhow\s+about\b/i,
  /\b(i\s+am|i'm|im)\s+(wondering|curious)\b|\bwould\s+like\s+to\s+know\b|\binterested\s+(to\s+know|in\s+knowing)\b/i,
  /\b(concerned|concern)\s+(with|about)\b/i,
]

export function looksLikeQuestion(text: string | null | undefined): boolean {
  const s = String(text ?? '')
  return QUESTION_PATTERNS.some((re) => re.test(s))
}
