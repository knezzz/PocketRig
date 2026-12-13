# Questions tab in Agent details: spec (2026-12-13)

For approval before anything is built. This follows the [redesign design doc](redesign-2026-12-08.md): its tokens, its
status icons, its request card and its standing rules (items hug the left or right edge; terminal tiles have square
corners).

**The idea in one line:** every agent's details keeps everything it has asked you and what you answered, with the open
ones answerable right there.

**Why:** bug-sweep's lead asked you 25 questions over two days, all still open. Its team's row said "25", but opening
the lead showed an idle agent and no questions, so they were never found there. Needs you shows only what is open now,
and an answered ask disappears from the app.

## Decisions

| # | Decision | Why |
|---|---|---|
| 1 | One **Questions** tab per agent: in the Mac dock after Info, and first in the phone's panels sheet | It sits where the agent's other records (Files, Images) already are |
| 2 | Open asks first, under **Waiting for you**, each the same card as Needs you. Then **Answered and closed**, newest first | Answering is the most frequent job (design doc §1). An open ask should never be under 24 old ones |
| 3 | A past ask is folded to two lines (summary, then the answer). Tapping it opens the questions, the options and who answered when | 25 asks of up to 4 questions each would make a list nobody can scan |
| 4 | The recommended option is the card's one filled button, and "Recommended by lead: …" is written under the buttons. In history the option row says **Recommended** at its right | One filled button per card is already the rule. Writing it out keeps the meaning without colour |
| 5 | **Permission prompts and AskUserQuestion menus stay out** (see below) | They have no durable record of who answered, they are many times more frequent, and Chat already shows them where they happened |
| 6 | Each place that shows Agent details gets a **Questions** row ("25 asked, 1 waiting for you") that opens the tab, plus a "25 questions" pill above the phone's message field | The original miss was about finding them. The tab alone sits behind one more tap |
| 7 | Agents outside a team get no tab and no row | They have no queue to send asks through |
| 8 | **An agent with open asks shows Needs you, even when it is idle**: the amber status icon in its header and its sidebar or list row, and an amber line under its header, "1 question waiting for you", with **Answer** at the right | The person opened an idle lead with 25 open asks and saw nothing. The page itself must say it, not only the tab |
| 9 | **Open agent** on an ask's Needs you card opens the agent with the Questions tab showing, scrolled to that ask | The card already sends you there; it should land on the ask, not on an idle chat |

## Where it sits

### Mac: the agent dock

```
┌ Info │ ⚠ Questions 25 │ Files 3 │ Images 0 │ plugin tabs… ┐
│ Waiting for you                                             │
│ ┌ lead has a question                         12 min ┐      │
│ │ …the Needs you card, answerable here…              │      │
│ └────────────────────────────────────────────────────┘      │
│ Answered and closed, 24                                     │
│ ┌──────────────────────────────────────────────────────┐    │
│ │ Which card for the staging tests?          3 h  ✓    │    │
│ │ (unfolded: question, options, who answered and when) │    │
│ ├──────────────────────────────────────────────────────┤    │
│ │ Name for the retry setting                 1 d  ✓    │    │
│ │ You replied: "maxRetries, default 3"                 │    │
│ └──────────────────────────────────────────────────────┘    │
│ Show older                                                  │
└─────────────────────────────────────────────────────────────┘
```

- `DockTab.questions` goes after Info, so the order is Info, Questions, Files, Images, then plugins. Its label is
  **Questions N**, where N is every ask, open or closed, like "Files 3". While any ask is open, the amber warning icon
  sits before the word. Its spoken label is "Questions, 25, 1 waiting for you".
- The dock's Info tab gets a **Questions** row ("25 asked, 1 waiting for you") that switches to the tab.
- The dock keeps its width (320 by default, dragged at its left edge). At 320 the card's option buttons stack one per
  line, as in the mockup.

### Phone

- **Pill:** "25 questions" is the first pill over the message field (`PanelsStrip`), with the amber icon while any ask
  is open. It opens the panels sheet on Questions. There is no pill when the agent has asked nothing.
- **Panels sheet:** Questions is the sheet's first tab, before Files, Images, Subagents and Shells.
- **Agent details (the ⋯ seat sheet):** in its **Now** section, under Status, a **Questions** row: "25 asked, 1 waiting
  for you", with the amber icon at the right while any ask is open, and a chevron. It opens the panels sheet on
  Questions. With none: "None yet", and no chevron.

### The agent's page: the waiting line

While the agent has any open ask to you, its page says so above the conversation or terminal, whether the agent is
idle, working or stopped:

- **Status icon:** the header's status icon, and the agent's row in the Mac sidebar, the phone Agents list and the team
  page, show Needs you (the amber warning triangle), even when the session is idle. Its spoken label is "Waiting for
  you, 25 questions". A permission prompt keeps meaning the same thing. Nothing else changes colour.
- **The line:** directly under the header (Mac: under the header row, the full width of the main area; phone: under
  Chat | Terminal | Changes, 48 px tall), on the wait fill with the wait line above and below it: the triangle, then "1
  question waiting for you" or "25 questions waiting for you" at the left, and **Answer** at the right. Answer, or a
  click anywhere on the line, opens the Questions tab (Mac: the dock, opened if it was closed; phone: the panels
  sheet). The line goes away when the last ask closes.
- **Why a line and not only the badge:** the tab's badge is in the dock, which can be closed or hidden in a narrow
  window, and on the phone it is in a sheet. The line is on every view of the agent.
- A live permission prompt or AskUserQuestion menu still shows its own card above the message field. When both exist,
  the line stays and the card stays: they are different asks.

The team's "25" (the person's screenshot: bug-sweep-bugfixes with 25 and "No active agents") must lead to an agent: the
sidebar's team row lists its agents with open asks even when the active-only view hides idle agents. A request is
never hidden (design doc, "Teams collapse").

## One ask

### Open (Waiting for you)

This is exactly the card Needs you shows for that ask (`NeedsYouCard` / `CoreAskCard`, `lib/ui/inbox/`), with the same
answering flow, saved-answer recovery and errors. Two changes:

- No **Open agent** link: you are already in the agent.
- The recommended option is the filled button. Under the buttons, in text2: "Recommended by lead: <label>". This change
  also applies to the card in Needs you and in Chat, so the card means the same in all three places.

When the answer is recorded, the card leaves with the existing card exit animation, and the ask appears at the top of
Answered and closed. A partial answer (the first of several questions) keeps the card and moves to the next question,
as Needs you does now.

### Past (Answered and closed), folded

One row of the bordered list. Line 1: the summary (600, cut to one line) at the left; the age (small, text2) and the
status icon at the right. Line 2 (text2, one line): what happened.

| Ask state | Icon (spoken label) | Line 2 |
|---|---|---|
| You answered with an option | grey tick (Answered) | You chose Use the sandbox key |
| Several questions | grey tick (Answered) | 2 questions. You chose Split it, Keep the old URL |
| You typed a reply | grey tick (Answered) | You replied: "maxRetries, default 3" |
| Someone else answered | grey tick (Answered) | sam chose Use the sandbox key |
| Decided for you by your mode | grey tick (Answered) | Decided for you by lead in Auto: Use the sandbox key |
| Withdrawn or canceled by the agent | grey square (Withdrawn) | Withdrawn by lead before an answer |
| Closed with no answer this computer knows of | grey square (Closed) | Closed. No answer recorded on this computer |

The tick is the grey Done mark from the redesign's status set, not green: an answered ask is history, not news.

### Past, unfolded

A tap (or Return on the focused row) unfolds it in place on a `side` background, and a second tap folds it. Only one
row is open at a time. It shows:

1. The ask's text (`body`) when it says more than the question, up to 6 lines, then **Show all**.
2. Each question (600), then its options, one per line: the chosen one with a green tick and 600 weight, the others
   in text2 with the same indent, and **Recommended** (small, text2) at the right end of the recommended option. A typed
   reply appears as "You replied:" followed by the words, under the question it answered.
3. One small text2 line: "Answered by you, Dec 13 at 19:02, 17 min after it asked". Someone else gets their name, and a
   withdrawn ask says "Withdrawn by lead, Dec 12 at 10:40".

Screen readers hear a folded row as "<summary>, answered, 3 hours ago, you chose <label>, collapsed".

## States

| State | What shows |
|---|---|
| Loading | "Loading questions…" (text2), in the list's place |
| Empty | **lead hasn't asked you anything yet**, then in text2: "When it sends you a question, the question and your answer stay here." The tab and its count ("Questions 0") stay, so people learn it exists |
| Computer offline | "Can't reach studio-mac. Last seen 3 min ago." and **Retry**, as on other screens. Asks already loaded stay, read only |
| More than 50 | The newest 50, then **Show older**, which loads 50 more |
| Answering fails | The Needs you card's own errors and Retry, unchanged |

## What stays out: live prompts

**Recommendation: permission prompts and AskUserQuestion menus stay out of this tab.** They still appear, as now, in
Chat where they happened, and in Needs you while they wait.

- They are answered by a keypress in the terminal. OpenRig keeps no record of the prompt or of who answered it, so a
  history would be rebuilt from the chat log and could be wrong about who answered.
- A working agent asks permission dozens of times an hour. Mixed in, they would bury the 25 decisions this tab exists
  to find.
- The person's words were "their questions and responses", which are the decisions sent to them.

If wanted later, AskUserQuestion menus alone (not permissions) could join as a separate, read-only group read from the
chat cache. That isn't part of this spec.

## Data (for the build)

All of it comes from the agent's own computer, the daemon its team runs on.

| Shown | Source |
|---|---|
| The asks | `GET /api/queue/list` with `sourceSession=<the agent's session>`, every state (open and closed), full fields. Keep the rows whose destination is a person's address (`OpenRigClient._person`) and whose `humanIntent` isn't `update`; FYIs are not questions. The build must confirm the list route takes `sourceSession` and closed states, as `rig queue list --source … -a` does |
| Summary, asked at, age | `summary`, `tsCreated` |
| Questions, options, recommended | `humanQuestions[].question`, `.options[].label`, `.options[].recommended` |
| The choice | `humanAnswers` (question id → option id, or a typed reply) |
| Who and when | `GET /api/queue/<id>` → `answers[]` `{by, at, text}`. With no answer row, the row's closing transition (`/transitions`) gives who closed it and when |
| Decided for you | The answer result's `decidedForThem` `{decidedBy, modeName, chose}` |
| Open or closed | `state`: pending, in-progress and blocked are open; done is answered; canceled, expired and handed-off are withdrawn or closed |
| "You" | An answer whose `by` is the person this app answers as. Any other person by their name |

- `answers` lists only answer rows this daemon holds (`answersFrom: "this-daemon"`). An ask closed with none is shown as
  "No answer recorded on this computer", never as "not answered".
- The detail reads (`answers`, transitions) are made when a row unfolds and for the rows on screen, not for all 25 up
  front.
- The open count must equal what Needs you shows for this agent. One source (`/api/attention` for the open ones)
  keeps them from disagreeing.

## Mockups

Made-up data, in dark; each has a light version beside it in [the folder](redesign-2026-12-08/). Rendered from
[`mockups.html`](redesign-2026-12-08/mockups.html) (`python3 render.py m_questions m_questions_empty p_questions p_questions_details p_questions_chat`).

**Mac, the dock on Questions:** the waiting line under the header, one ask waiting, the answered list with one row
unfolded.
[Light](redesign-2026-12-08/m_questions-light.png)

![Mac, Questions tab](redesign-2026-12-08/m_questions-dark.png)

**Mac, empty.** [Light](redesign-2026-12-08/m_questions_empty-light.png)

![Mac, Questions tab, empty](redesign-2026-12-08/m_questions_empty-dark.png)

| Phone, chat with the waiting line and the pill | Phone, panels sheet on Questions | Phone, Agent details with the Questions row |
|---|---|---|
| <img src="redesign-2026-12-08/p_questions_chat-dark.png" width="260" alt="Phone, chat with the questions pill"> | <img src="redesign-2026-12-08/p_questions-dark.png" width="260" alt="Phone, Questions tab"> | <img src="redesign-2026-12-08/p_questions_details-dark.png" width="260" alt="Phone, Agent details"> |

## Not covered

- Not mocked: loading, offline and a failed answer. They reuse the existing components and copy.
- Search or filters over the asks. At 25 per two days, newest first with folding is enough; revisit if an agent
  passes a few hundred.
- Asks to the person from the team as a whole. This tab is per agent, by the asking seat.
