# Island practical places

Who a guest of St Barth calls or walks into: emergency numbers, doctors, taxis, car rental, flights, cash, fuel. Schema `island` is
private; the app reads `public.v_island_service`, which has the column names of `v_island_place`.

| Term | Grain | Meaning |
|---|---|---|
| `island.service_member` | organization | A practical business that shows: its heading (`label`) and what the directory gets wrong about it. An empty column means the directory is right. |
| `island.service_left_out` | organization | A practical row of the directory that doesn't show, and the reason. |
| `island.service_point` | place | What no organization stands for: emergency numbers, the taxi stands, a gas station, a vet, the launderettes. |
| `island.place_phone_check` | organization | Which number in `organizations.phone` is the business line (1 or 2, 0 for neither), the page that shows it and the day it was read. Shared with `v_island_place`. |
| `by_person` | member | The directory lists a practitioner by name. Shown as "Dr Firstname Surname", with a landline or no number. People who share a landline are one row, one practice. |
| `own_mobile` | member | The business prints this mobile as its own line, under a trade name that is neither a person's nor made from one. Without it a mobile never shows. |
| `place` | member | How much of the directory's place to show: `point`, `address` (no point, it is wrong or missing) or `none` (they come to the guest, or it is a home or an address the business borrows). |
| `at_org_id` | member or point | It stands in another organization's place: an airport desk in the terminal, a spa in its hotel. |
| `short_number` | point | An emergency number as it is dialled. A CHECK wants its page to be the French state's, its health service's, the hospital's or the Collectivité's. |
| `contact_read_on` | row | The day a second page printed the number, or showed that the business is there. |

Reasons in `service_left_out`: `duplicate` (`same_as` stands for both), `closed`, `person` (a private driver, or only a person's own
mobile), `unconfirmed` (no second page shows that it exists, and a website that still answers is not one, or none agrees with its number), `covered` (a `service_point` stands for
it), `not_for_guests`.

No check, no row. Editing `organizations.phone` hides the number until a new check judges it. When the business itself or the tourist
office prints another number than the directory, `own_no` is 0 and the row shows none until someone settles it: so with the taxi line. To read the numbers again, compare each
with the business's own page or an official one and land the new day by migration, by organization id: numbers and people's names never
go in this public repository. The French company register (`recherche-entreprises.api.gouv.fr`) says whether a business still trades; it
holds no numbers. Three `done_checks` rows ring: `sbh-practical-places-judged` when the directory gains a practical row that nobody
judged, `sbh-practical-numbers-read-again` when a number is more than six months old, `sbh-practical-taxi-line` while the taxi stands
show no number.
