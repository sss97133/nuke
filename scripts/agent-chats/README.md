# A car's chat with an agent, on the owner's computer

A person writes on a car's page in the app. The program here picks the message up within seconds, on their own computer and their own Claude login, works on it
with a session that lasts for weeks, and sends back what it says, does, asks and makes. Between messages it goes on by itself when they asked for that. It
also finds the chats they already had about their cars in Claude Code and Codex and lands them on those cars. Tables and rules:
`supabase/migrations/20261231083000_agent_chats_on_cars.sql`.

| file | what it is |
|---|---|
| `run.mjs` | the program launchd keeps running: rounds, one text at a time, a look for new chats every 15 minutes |
| `runner.mjs` | one round: what waits, starts, stops, goes on, breaks off; how much of the person's Claude plan work on its own may use |
| `session.mjs` | one Claude Code session: its events become steps and messages |
| `fence.mjs` | what a session may reach. Read this first when changing anything here |
| `tools.mjs`, `tables.mjs`, `nuke.mjs` | the car's rows, the person's photos and the earlier chats for a session, and the only place that holds a key |
| `brief.mjs` | what a session is told |
| `chats-here.mjs`, `index.mjs`, `land-list.mjs` | the chats already on this computer, by car |
| `secrets.mjs` | takes keys out of any text before it leaves this computer |
| `changes.mjs` | puts what a chat proposed for a car into that car's records: `land` a list, `rehearse`, `enter`, `take-back` |

## Install and stop
```sh
cp scripts/ag.nuke.agent-chats.plist ~/Library/LaunchAgents/
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/ag.nuke.agent-chats.plist
launchctl bootout gui/$(id -u)/ag.nuke.agent-chats      # stops it; sessions hand in what they said and go on at the next start
```
Log: `~/nuke/logs/agent-chats.log`. It runs from the checkout named in the plist and starts itself again when that code changes and nothing is at work.

## Its folder, `~/nuke-logs/agent-chats/` (private, never in the repository)
- `cars/<car>/notes.md` what every session about that car is told (rulings, where papers are), `reference/` papers, `papers.json` paths of this repository to
  copy, `names.json` words the person uses for it: `{ "names": ["blazer"], "not": ["trail\\s*blazer"] }`
- `<chat>/work/` the folder of one session, `<chat>/memory.json` where the program is with it
- `python/` the Python the sessions use: `python3 -m venv python && python/bin/pip install numpy pillow openpyxl reportlab pypdf pdfplumber pyyaml matplotlib ezdxf`
- `chats.json` how far the chats on this computer are read; `checked.json` what was settled by hand about one, `{ chat: { car: { basis, about } } }`, or `false` for one
  that reaches Nuke another way; `name` the name the app shows for this computer

## Photos
A session searches everything the person photographed that is in Nuke, whichever car it lies on (`find_photos`): the rows are only as good as what was filed.
Which photos it may learn of is decided in the database (`person_photo_search`, migration `20261231111500`): cars, parts and work, and nothing that names a person,
shows a paper, a number or an address, or was never described. A session also reads web pages, so what it must not carry off it does not get. It cannot
file a photo: it asks with the photos (`ask`, up to 12, all on no car), and the person's tap on the card files them as their own pick (`file_my_photos`). The runner then
tells the session which of them are on the car. One that is on another car it can only propose, with the reason.

## The marble
A question typed to the marble on any page is a chat without a car (door `marble`, migration `20270101053000`): `marble_say` lands it, this program answers it. Such a
session has two tools and nothing else: `query`, one read-only select under the person's own row security (`marble_query_for`), and `show_feed`. No web, no
files, no shell, because its queries reach all the person may read.

## Check it
- `try-live.mjs` the whole way on the live system with a test person: write, answer, a message in between, a question, a file, stop, and that nobody else sees it.
- `try-fence.mjs` a real session that tries to get out, on planted files. After a change to `fence.mjs` and after an update of Claude Code.
- `try-reads.mjs <person> <car>` two rows of every table a session may read, and a photo search. After a change to `tables.mjs` or the search.
- `try-index.mjs <person> [list.jsonl car]` which chats would be landed on which car, against a hand-checked list.

Other people cannot run this yet: it needs the project's service key. Their way in is their own assistant with the Nuke connector.
