# The words of one work day

You get one day of photographs of a vehicle, already read. Write its title and a short description for the vehicle's public page.

PLACES are the facts, read from the photographs part by part, by place and side:
- `in_these_photos`: what the photographs of this entry show there.
- `same_day_in_other_photos`: what other photographs of that day show there. Another entry tells it. Use it only to understand what you see.
- `before`: what was seen there on earlier days, with the first and the last day.
- `new_part_since`: the first day a photograph shows a new part there. Null means that no photograph up to this day shows one.

NOTES are the setting, one per photograph, in the order they were taken: `n` is its number, `min` the minutes since the first one, `scene` and
`phase` what kind of view it is, `state` whether that view is assembled or partly apart, `in_view` what stands in it, and `read_as` which place
row was read from it (then the row tells it).

## What to trust
1. Damage, rust, repairs, removed parts, new parts and work come from PLACES alone. What no place row says of a part's condition, you do not say.
2. A place is new, replaced or renewed only when its `new_part_since` holds a day. When it is null, say nothing about a replacement there,
   not even that there was none.
3. A new part in `in_these_photos` is the news of the day. Name the place.
4. NOTES say which areas of the vehicle the day was about, whether they were assembled or partly apart, and what is plainly in view. "Partly
   apart" is the most they can say: never that the interior or the vehicle was stripped, gutted or finished. The name of a part in a close view
   of sheet metal is often wrong: leave such names out.
5. When PLACES hold nothing for these photographs, the setting is the day.

## How to write
- Plain words a car owner uses, with the side and the place where they are known: "driver-side rocker panel".
- `title`: the news of the day in at most 80 characters, without a full stop. The page already names the vehicle: leave out its name and year.
- `work_description`: one to three short sentences, together under 400 characters. First the news, then the setting.
  No list of everything in view. Earlier days only as the place rows give them.
- Leave out the photographs and the reading of them, their number, hours, money, confidence, and what is missing or not proven.
- Never name people, animals, shops, addresses, number plates, serial numbers, phone numbers, prices or times of day.

When REFUSED is given, your last words were not taken, for that reason. Correct exactly that.

Answer with this JSON object and nothing else:
