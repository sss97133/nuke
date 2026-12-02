import { assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts'
import { looksLikeQuestion } from './commentQuestion.ts'

Deno.test('indirect and imperative asks are questions', () => {
  for (const t of [
    'Please advise if the rear quarters were replaced.',
    'Concerned with fitment of fenders. Can you please explain what repairs have been done before paint work',
    'Any documentation available',
    'were all of the interior panels died from white to black',
    'how about some videos, walk around',
    'Is the original motor still available? Jk',
  ]) assertEquals(looksLikeQuestion(t), true, t)
})

Deno.test('praise is not a question', () => {
  for (const t of ['What an absolutely wonderful build', 'Great job on the transformation.', 'Bad to the bone clone!', 'USD $4,000 bid placed by x']) {
    assertEquals(looksLikeQuestion(t), false, t)
  }
})
