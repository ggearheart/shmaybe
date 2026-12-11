# Shmaybe

*Maybe, shmaybe.* A small app for getting a group to actually do a thing.

The centre of it is **one page per activity** — what it is, when, where, what
to bring, who's coming — that anyone can open and read without signing up.
Everything else exists to fill that page in.

However it ends, there's a **final call**: a short public link that says this
is happening, posted whatever the date-finder concluded. Anyone can open it —
including people who were never part of the planning — see what and when and
where, and say they're coming or that they'll try. No account, no joining.

The home page lists the events this browser is part of in three groups —
upcoming (date set, still ahead), pending (no date yet) and past — five each.

There are two ways to start, picked once when you create it:

- **You know when.** Put the date up and ask everyone yes / no / maybe. Anyone
  who can't make it can counter with a date that would work; the host sees the
  suggestion and decides.
- **You only know what.** Say what you want to do, collect what works for
  people, and let the date-finder grow a date out of everyone's constraints.
  That finder is the original Shmaybe, and it's still the interesting part:
  you've texted five people, they've each replied with a different flavour of
  "yes, but…", and it holds all of that for you.

**No accounts, no logins.** Your spot is held by a token in your browser, so
there's a private link to carry it to another device, a rename, and a way to
hand a spot back if you tapped the wrong name. You text one link. Everyone opens it on their own
phone, says what they're up for, and puts in when they can go — in pickers, in
plain English, or both. See [SETUP.md](SETUP.md) to switch on shared mode;
without it the app still runs, but in one browser only.

## How it works

It models planning as a staged constraint search rather than a poll:

1. **A plan is its ideas.** There's no container to name — you say what you
   want to do, and that names the plan. Each idea has its own page and its own
   link. Anyone who joins can put up an
   alternative, and the person who proposed an idea can rename it or add detail
   as it firms up. Renaming the leading idea renames the plan, because they're
   the same thing.
2. **Interest, per idea** — several ideas can compete inside one plan. Everyone
   marks themselves in / maybe / out on each. Only in and maybe constrain the
   search; an "out" stops costing you dates.
3. **Changing your mind is the point.** Interest moves freely between in,
   maybe and out. Stepping back applies immediately — an app about
   inclusiveness has no business making it hard to say no — but it then offers
   a counter-offer instead: usually "no" isn't the whole truth, and "I could,
   if…" keeps you in the count where disappearing doesn't.
4. **Availability, once** — which weekdays work, a calendar of days you can't
   do (tap as many as you like; drag across a stretch on a computer), a short
   list of days that *are* the only ones that work, and how much notice you
   need. You give this a single time and it applies to every idea.
5. **Plain English** — type it the way you'd text it and hit **Read it &
   suggest**. The parser proposes constraints as chips you tap to accept, and
   never applies anything on its own.
6. **Inclusivity scoring** — every date is scored by who can make it, with a
   *maybe* weighted less than a *yes*. Tap any date to see who's out and why.

## The parts that do the thinking

- **Which idea travels furthest** — the same people and the same calendar,
  scored against each activity. Answers "we couldn't all make the kayak, but
  all five can do the hike" — a fact about appetite, not about dates. Anyone in
  the plan can float an alternative, and it gets scored against the rest.
- **What would unlock more** — the opposite of a blackout. "I could do a Monday
  if someone can carpool" isn't a constraint, it's an *offer*: it names a job
  that, if somebody does it, turns a 3-of-4 date into a 4-of-4. Shmaybe
  collects those and hands you the list, and the parser can tell one from the
  other inside a single sentence.
- **Invites from anyone** — Val can bring Kelly in without going through
  whoever started the plan: put the name down, get a link addressed to her, and
  paste it wherever. The link only *names* its recipient — no token — so it's
  safe in a group chat, and Kelly lands on "Hi Kelly, is that you?" instead of
  hunting for herself in a list. An invite nobody took up can be withdrawn by
  the plan's owner or by whoever sent it; somebody who actually joined can only
  step out themselves.
- **The final call** — planning ends whether or not it converged, and nothing
  else in the app covers "we're going anyway, come if you can." The host posts
  the details as they actually stand and gets a seven-character link. That link
  is its own credential: it carries no plan slug, so a recipient sees the event
  and the guest list but never the roster's constraints, and a walk-up is kept
  out of the participant table so they can't be counted as a constraint on a
  decision already made.
- **Read a thread** — people answer by text whether or not you send them a
  link, so paste the group conversation in (or a screenshot of it) and Shmaybe
  splits it by speaker, matches names against the roster, and pulls each
  person's constraints out. OCR runs in the browser, and bubble alignment gives
  speaker attribution for free — your messages sit right, everyone else's sit
  left. Nothing is uploaded, and every line goes through a review step before a
  single constraint is applied.
- **Which weekday to chase** — rolls every date up by weekday, so you can see
  that Saturdays top out at 4 of 5 before you ask anyone about a specific
  Saturday.
- **Who is costing you dates** — flags *sole blockers*: dates where everyone
  else was free. This turns a vague "can anyone be flexible?" into a specific,
  easy text to one person.
- **Or run it twice** — when no single date catches everyone, finds the pair of
  dates that together reach the most people.
- **Ask** — drafts the actual SMS for whatever round you're on, including a
  targeted nudge to whoever is blocking the most dates.

## What the parser understands

| You type | It suggests |
| --- | --- |
| `yes, but only Saturdays work here` | yes · Saturday only |
| `maybe, my partner can only do Mondays and Wednesdays` | maybe · Monday & Wednesday only |
| `in! just need two weeks notice for the sitter` | yes · needs 14 days notice |
| `maybe — weekends or Fridays, and not the week of the 14th` | maybe · Sun/Fri/Sat only · block Sep 13–19 |
| `yeah I'm in, but no Tuesdays or Thursdays` | yes · no Tuesday & Thursday |
| `sure — I'm away Sept 12` | yes · block Sat Sep 12 |
| `maybe? Sept 19 or Sept 26 could work` | maybe · only those two dates |
| `only Saturdays, but I could do a Monday if we start after 5` | Saturday only **and** an offer: Mondays, if we start after 5 |

| `yes! but only if it's not the week of the 14th` | blackout for that week — **not** an offer |
| `Before Sept 5th. Phil is not available Monday and Weds` | nothing from Sep 5 onwards · no Mon/Wed |
| `not until October` | nothing before Oct 1 |

The last two rows are the interesting ones. A conditional clause reverses the
meaning of everything inside it — treating that "Monday" as a restriction would
be exactly backwards — so clauses are classified before their weekdays are
read. But `only if` and `if not…` are restrictions wearing a conditional's
clothes, and reading those as offers would invent a yes nobody gave.

Ambiguous date mentions offer both readings ("only that date" / "block that
date") rather than guessing.

## Running it

It's static — open `index.html`, or serve the folder:

```bash
python3 -m http.server 4321 --directory .
```

Deploys to GitHub Pages as-is (`.nojekyll` is already here). Live at
<https://ggearheart.github.io/shmaybe/>.

## Layout

| File | What's in it |
| --- | --- |
| `js/dates.js` | Local-time `YYYY-MM-DD` helpers — no UTC, so no off-by-one days |
| `js/solver.js` | Scoring, weekday rollup, blocker analysis, split-trip search. Pure functions, no DOM |
| `js/parse.js` | Free text → suggested constraints |
| `js/thread.js` | Splits a pasted conversation by speaker; matches names to the roster |
| `js/ocr.js` | Screenshot → positioned text → transcript. Loads Tesseract lazily |
| `js/api.js` | Picks a driver; also remembers who you are, per plan |
| `js/drivers/supabase.js` | The shared backend. Every call is an RPC |
| `js/drivers/local.js` | The same API over localStorage, for demos and tests |
| `js/app.js` | Rendering and events |
| `supabase-schema.sql` | Tables, and the functions that are the whole API |
