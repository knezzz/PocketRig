# Team queue as a board, and Team details first: spec (2026-12-13)

For approval before anything is built. This follows the [redesign design doc](redesign-2026-12-08.md) (its tokens,
status icons and standing rules: items hug the left or right edge; terminal tiles have square corners) and ties in with
the [Questions tab spec](questions-tab-2026-12-13.md).

Two asks from the person, in one spec because both are the team's details page:

1. "I want the queue to look like trello with task statuses and current state."
2. "When I click on rig on the right. Open rig details, with tile view to switch to terminals."

## Part 1: Team details opens first, with a switch to the tiles

### Today

On the Mac, clicking a running team in the sidebar opens its tiles (every agent's terminal in a grid). A stopped team
opens its page. The bar's **Rig details** button toggles between the two (`RigHost`, `RigMode.tiles` and `.rig`). On
the phone a team always opens its page; the phone has no tiles.

### Decisions

| # | Decision | Why |
|---|---|---|
| 1 | Clicking a team on the Mac **always opens its details page**, running or stopped | The person's words. The page explains the team; a wall of terminals doesn't (design doc, decision 6) |
| 2 | The bar's **Rig details** button becomes a two-part switch, **Details \| Tiles**, at the right of the bar, before + New and ⋯ | It is the same control as the agent's Chat \| Terminal, so it reads as "two views of the same thing". It replaces a toggle button whose label didn't say which view you'd get |
| 3 | The choice is **not remembered between opens**: a click on the team opens Details every time. While you stay on the team, Back and forth keeps whichever you picked | The person asked for Details on a click. One rule is easier to predict than "it depends on what you did last time" |
| 4 | Opening an agent's terminal from the sidebar or a chat still goes **straight to the tiles**, with that agent enlarged | That is a request for the terminal, not for the team. The switch then shows Tiles selected |
| 5 | A stopped team shows the switch with **Tiles** disabled; its tooltip and spoken label say "Start the team to see its terminals" | It says the view exists and why it is unavailable, without moving the bar's buttons |
| 6 | The phone doesn't change: a team opens its page, and there are no tiles | The phone never had tiles; a grid of terminals doesn't fit |

### The bar

```
Mac, on the team:   ⌂ Checkout team                     [ Details | Tiles ]  [+ New]  [⋯]
                      shop-web on studio-mac, 4 agents
Mac, over an agent's chat (unchanged):  ⌂ Checkout team      [+ New]  [Rig details]  [⋯]
Phone (unchanged):  ‹ Checkout team                                             ⋯
```

- This changes the person's earlier bar ("New, Rig details, ⋯", decided 2026-12-01) on the team's own screen only:
  Rig details becomes the Details | Tiles switch, still beside New and ⋯. **This needs the person's OK** as its own
  item.
- The switch is the same segmented control as Chat | Terminal: 28 px tall on the Mac, with the selected segment on
  `control`. It takes keyboard focus like Chat | Terminal: arrow keys move between the two.
- Over an agent's chat the rig bar keeps its **Rig details** button: neither of the switch's views is on show there,
  and a switch with nothing selected would read as broken.
- In a narrow window (the bar's icon-only width) the switch shows the two icons (a page and a grid) with the words as
  tooltips.

The change in code is small: `rigHome` on desktop opens `RigHost(initial: RigMode.rig)`; `enlarge` keeps
`RigMode.tiles`. `RigDetailsButton` on the team's own screen becomes the switch, driving `RigHostState.mode`. Tiles
built once stay mounted while the page is up, as now, so switching back doesn't reconnect.

## Part 2: the queue as a board

### Today

Team details → Work → Queue is a flat list (`WorkScreen`, `QueueRow`): a state shape, the summary, and "from → to ·
state · urgent · 40m", with an Open / Closed / All filter. A tap opens its text and history (`HandoffDetail`, sheet or
side pane) with Reassign… and Mark done….

### Decisions

| # | Decision | Why |
|---|---|---|
| 7 | Work's **Queue \| Handoffs** becomes **Board \| Handoffs**. Board is four columns: **To do**, **In progress**, **Waiting**, **Done today** | Four columns fit a 1000 px pane side by side. They are the states people act on |
| 8 | Columns from the daemon's state: To do = pending. In progress = in-progress. Waiting = blocked, plus any open row addressed to you. Done today = closed (done, failed, canceled, denied, handed off, …) in the last 24 hours | A row for you is waiting on you whatever its state. "Handed off" closes this row, and the successor appears in its own column |
| 9 | A card is the summary, who sent it to whom, and **one line of current state** (below). Tags and priority are small chips under it | "Current state at a glance" means one line that says what it is waiting for, not five fields |
| 10 | **Amber only for "waiting for you"**: a card for you has the amber border, the triangle and **Answer** | Amber means one thing in the app. A card blocked on your answer to another row says "On your answer: …" in text2: the amber is on the ask itself, once |
| 11 | Failed cards are in Done today with the red Failed icon and the reason in red | A failure is closed work. Red already means failed |
| 12 | Cards move between columns when their state changes, with a short move (below) | The person wants to see work flow |
| 13 | A card opens as a **dialog** over the board on the Mac (Esc closes it) and as the existing sheet on the phone | The board keeps its width; a side pane would squeeze four columns to 150 px |
| 14 | Phone: **one column at a time**, with the four columns as a tab strip (names and counts) and a swipe between them. It opens on Waiting when anything waits for you, otherwise In progress | Four columns don't fit 390 px. A strip shows where you are and how much is in each |
| 15 | Filters: **Everyone ▾** (or one agent: rows it sent or owns) and **All missions ▾** (missions and slices from the tags). No free-text search | The two questions people ask of a queue: "what is X doing?" and "where is this mission?" |
| 16 | Done today shows the last 24 hours, newest first, up to 20; then **Show 212 older**, which opens today's list (Closed) | A team keeps hundreds of closed rows; a board column of them is unreadable |

### A card

```
┌──────────────────────────────────────┐
│ Review the retry change              │   summary, 600, up to 2 lines        (status icon: only Waiting for you,
│ lead to reviewer                     │   sender to owner, text2              Done, Failed, Canceled)
│ On Refund endpoint, wakes in 20 min  │   current state, small        1 h   ← age, right
│ [Urgent] [OPR.5.3]                   │   chips: priority if not routine, the slice (else the mission)
└──────────────────────────────────────┘
```

The current-state line, by state:

| State | Line |
|---|---|
| Pending, not claimed | Not picked up (age at the right) |
| In progress | <owner>, for 41 min (time since it was claimed) |
| Blocked on another row | On <that row's summary>, and "wakes in 20 min" when a wake is due |
| Blocked on your answer | On your answer: <the ask's summary> |
| Blocked on a gate | On <the gate, in words>: "On a review", "On an outside event" |
| Open, addressed to you | Waiting for you, 12 min, with **Answer** at the right (amber card) |
| Done | Done; Answered: You chose <label>; Handed to tester; Canceled by lead; Denied by lead |
| Failed | Failed: <reason>, in red |

- **Answer** opens the ask where it can be answered: the asking agent's Questions tab at that ask (Mac dock or phone
  sheet; see the Questions spec). An ask with options can also be answered from the card's dialog.
- Chips: **Urgent** or **Critical** (Critical in `bad`), never Routine; one mission chip: the slice id when there is
  one, else the mission id, shortened to its last three parts (OPR.5.3), with the full id as its tooltip. Other tags
  only in the dialog.
- A card for a person other than you (another human address) says "Waiting for <name>", not amber.
- Spoken label: "<summary>, <column>, <state line>, <age>".

### Order and movement

- In each column, newest change first, except that Waiting puts cards for you on top.
- When a card's state changes, it leaves its old column and appears at the top of its new one, with a 200 ms
  fade-and-slide and its background on `selected` for one second. Several changes in one refresh move together. With
  Reduce Motion, it just appears there. Changes come from the existing `queue.*` events, with the 30 s poll behind them.
- A card you have open in the dialog stays open while it moves, and the dialog's state chip changes.

### The dialog (Mac) and the sheet (phone)

Its content is today's `HandoffDetail` regrouped:

1. Title (the summary), then chips: column, mission and slice, priority.
2. Rows: **Owner** (and "not picked up yet" or "since 22:10"), **From**, **Waiting on** (with **Show**, which opens
   that row's dialog), **Wakes** (who and when), **Asked you** (when it has an open question to you, with Answer).
3. **Message**: the full body, at most 80 characters a line.
4. **History**: the transitions, newest first, each "what, who, when".
5. Actions, kept from `queue_actions.dart`: **Reassign…** and **Mark done…** (outlined, open rows only), and **Open
   <owner>** at the right (the one filled button).

### Empty and large

| Case | What shows |
|---|---|
| A column with nothing | Its header and count stay; one text2 line in it: To do "Nothing waiting to start"; In progress "No one is working on a task"; Waiting "Nothing is blocked"; Done today "Nothing finished today" |
| Phone, an empty column | The same line, plus where the work is: "Tasks move here when an agent picks one up. 2 are in To do." |
| The whole queue empty | "No tasks in Checkout team yet." and **Add to queue** |
| Hundreds of rows | Open rows all show (columns scroll on their own). Done today stops at 20, then Show N older |
| Loading, offline, a failed write | As today: "Loading tasks…", the offline line with Retry, and the daemon's own message in a toast |

### Data (for the build)

`queueHistory(rig, limit: 500)` is the source now. The board needs these fields on `QueueItem` as well, all on the
list rows the daemon returns: `tags`, `claimedAt`, `blockedOn`, `waiting.nextBackstop` (`dueAt`, `owner`), `humanIntent`,
and `closingTransition` (who closed it, why, when) or `closureReason`. "Waiting on <summary>" needs the blocker row's
summary: look it up in the same list, and fall back to its id. Time in a state: claimedAt for in progress, tsCreated
for pending, and the latest transition for blocked and closed (read when the dialog opens).

## Mockups

Made-up data, in dark; each has a light version in [the folder](redesign-2026-12-08/). Rendered from
[`mockups.html`](redesign-2026-12-08/mockups.html) (`python3 render.py m_board m_board_card p_board p_board_empty`).

**Mac, Team details on Work, Board:** the Details | Tiles switch in the bar, the four columns, one card waiting for you.
[Light](redesign-2026-12-08/m_board-light.png)

![Mac, board](redesign-2026-12-08/m_board-dark.png)

**Mac, a card opened.** [Light](redesign-2026-12-08/m_board_card-light.png)

![Mac, a card's dialog](redesign-2026-12-08/m_board_card-dark.png)

The phone mockups leave out the team page's own header and tabs (Agents, Work, …) above the board; on the phone the
board is the Work tab's body, as on the Mac.

| Phone, Waiting | Phone, an empty column |
|---|---|
| <img src="redesign-2026-12-08/p_board-dark.png" width="260" alt="Phone, board on Waiting"> | <img src="redesign-2026-12-08/p_board_empty-dark.png" width="260" alt="Phone, empty column"> |

## For the person to decide

1. Part 1's switch replaces **Rig details** on the team's own bar (your 2026-12-01 bar was New, Rig details, ⋯).
   Recommended: yes, as above.
2. Whether a click should remember Tiles when you last left the team on Tiles. Recommended: no, always Details, as you
   asked.

## Not covered

- Dragging cards between columns. Moving a card means a queue write (claim, close, hand off), and those already have
  their own confirmations (Reassign…, Mark done…). Drag can come later on top of the same calls.
- A board across all teams. This is one team's queue.
- The Handoffs view is unchanged.
