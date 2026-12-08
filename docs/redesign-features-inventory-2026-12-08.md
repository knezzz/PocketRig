# Features today (2026-12-08)

For the redesign: every feature a user can see or use, as the code on main has it. Written from reading the code; nothing was run, so platform labels come from code conditions.

- **Mac** is the macOS app. **Phone** is iOS and Android, tablets included. **Both** means no platform condition.
- Many layouts switch on width, not platform (sidebar at 1000 px, two columns at 760 or 900), so a tablet gets some "wide" features.
- A feature reachable from several screens is listed once or twice, not per entry point. The shortcuts table repeats a few on purpose.

## 1. Shell, home, inbox, tiles, shortcuts

### App shell, window and sidebar

| Feature | What it does | Where / how you reach it | Platforms | Main file |
|---|---|---|---|---|
| Sidebar plus content panel | Tree on the left, chosen screen on the right | Wide window, tablets included | Both | lib/ui/desktop_shell.dart |
| Drawer layout | Sidebar becomes a slide-in drawer, closes on pick | Under 1000 px (phone, narrow Mac window) | Both | lib/ui/desktop_shell.dart |
| Menu button with needs-you badge | Opens the drawer or unfolds the hidden sidebar; badge counts waiting items | Page header when there is no Back | Both | lib/ui/kit.dart |
| Drawer edge lip | Small left-edge tab; tap or drag right opens the drawer | Narrow layout | Both | lib/ui/desktop_shell.dart |
| Edge swipe | Opens the drawer, or goes back when there is history | Narrow layout, left edge | Phone | lib/ui/desktop_shell.dart |
| Screen history and Back | Phone keeps a stack of opened screens; system Back and header arrow pop it. Mac sidebar picks replace the panel and show no Back | Header, system Back | Both | lib/ui/desktop_shell.dart |
| Unsaved edits kept | A screen with unsaved edits is not thrown away by a sidebar pick | Content panel | Mac | lib/ui/desktop_shell.dart |
| Hide / show sidebar | Folds the sidebar away | Double-arrow button, ⌘\, menu button to return; wide only | Both (shortcut needs a keyboard) | lib/ui/desktop_shell.dart |
| Resize sidebar | Drag its border, 200 to 480 px, width is saved | Wide only, resize cursor | Both | lib/ui/desktop_shell.dart |
| Search box | Opens the command palette, shows ⌘K | Top of sidebar | Mac | lib/ui/desktop_shell.dart |
| New… button | Opens the New sheet (agent, shell, rig) | Top of sidebar; Rigs header | Both | lib/ui/desktop_shell.dart |
| Rigs row | Opens the Rigs home (the start screen) | Sidebar | Both | lib/ui/desktop_shell.dart |
| Inbox row with count | Opens the Inbox; count of things waiting on you | Sidebar | Both | lib/ui/desktop_shell.dart |
| Pull to refresh sidebar | Rescans every host | Pull down on the tree | Phone (Mac trackpad not checked) | lib/ui/desktop_shell.dart |
| Highlight of what is shown | Open project, rig or agent is selected; its parents are bolder | Sidebar | Both | lib/ui/desktop_shell.dart |
| Hosts footer | Colour squares and host count; opens Hosts and settings | Bottom of sidebar | Both | lib/ui/desktop_shell.dart |
| Host section header | Name in host colour with needs-you count; offline hosts sort last | Sidebar | Both | lib/ui/desktop_shell.dart |
| Fold host | Tap header (several hosts); folded shows active-agent count. With one host the tap opens settings | Host header | Both | lib/ui/desktop_shell.dart |
| Host actions | Edit host, Rescan, Restore all stopped rigs… (when any) | Header ⋯, long press, right click | Both | lib/ui/host_actions.dart |
| Host offline state | Shows "offline · address:port" with a Retry icon; "Can't load projects."; Add folder disabled "host offline" | Host section | Both | lib/ui/desktop_shell.dart |
| Loading / empty host | "Loading…" or "No projects yet." | Host section | Both | lib/ui/desktop_shell.dart |
| Host usage line | Claude 5h and week bars with pace tick; tooltip gives resets | Under host name | Both | lib/ui/usage_strip.dart |
| Add project folder | Pins a folder and opens it; system picker for This Mac, in-app browser for remote hosts | Dashed row under each host | Both | lib/ui/desktop_shell.dart |
| Project row | Folder icon coloured by state, "working · waiting" tally; tap opens the project page | Sidebar | Both | lib/ui/desktop_shell.dart |
| Project actions | Project action list, including Show all / active only / Fold and unpin | Long press or right click on project row (no ⋯) | Both | lib/ui/desktop_shell.dart |
| Remove empty project | Greyed "nothing running" folder with an x (asks first) | x on hover (mouse) or always (touch) | Both | lib/ui/desktop_shell.dart |
| Three-state fold | Chevron cycles folded, active only, all; "No active agents" line when empty | Project and rig rows | Both | lib/ui/desktop_shell.dart |
| Rig row | State-coloured icon (red if a launch failed), needs count; tap opens tiles (Mac) or rig page (phone). Stopped rigs are not listed | Under project | Both | lib/ui/desktop_shell.dart |
| Rig actions | Rig action list, Open, Open worktree, fold views | Long press or right click on rig row (no ⋯) | Both | lib/ui/desktop_shell.dart |
| Agent (seat) row | Runtime logo in state colour, name, age, context bar and %, worktree; needs-you tint | Under rig | Both | lib/ui/desktop_shell.dart |
| Open agent from sidebar | Mac: enlarges its tile, or opens chat per the "open agents on" setting. Phone: chat or terminal | Tap seat row | Both | lib/ui/desktop_shell.dart |
| Agent actions | The agent's action list, with Agent details | ⋯ on hover, long press, right click | Both | lib/ui/desktop_shell.dart |
| Agent outside a rig | Row beside the rigs (only if busy or active in last 10 min); tap opens it; actions include Chat and Terminal | Under project | Both | lib/ui/desktop_shell.dart |
| Subagent rows | Running subagents nested under their agent; tap opens read-only log (or the parent) | Sidebar | Both | lib/ui/desktop_shell.dart |
| Background shell rows | Shells and monitors an agent runs, with run time, "+N more"; tap opens the Shells page | Sidebar | Both | lib/ui/desktop_shell.dart |
| Project shell rows | Plain shells in the project; tap opens, actions via ⋯ / long press / right click | Sidebar, "all" view only | Both | lib/ui/desktop_shell.dart |
| Stable ordering | Needs you, working, shell, idle, then name; moves are held 5 minutes | Sidebar and Rigs home | Both | lib/ui/desktop_shell.dart |
| Mac window | Opens 1280x800, minimum 380x560; closing the window quits | macOS window | Mac | macos/Runner/MainFlutterWindow.swift |
| Light / dark theme | Follows the appearance setting | App-wide | Both | lib/main.dart |
| System text size | Follows Dynamic Type up to 2x | App-wide | Both | lib/main.dart |
| Debug overlay | Panel with network, SSH, logs, UX, device, rendering pages; switched on in settings | Floating over every screen | Both | lib/main.dart |

### Command palette, menus, sheets and toasts

| Feature | What it does | Where / how you reach it | Platforms | Main file |
|---|---|---|---|---|
| Command palette | Filter box over a list; words match in any order; "Nothing matches."; destructive entries red | ⌘K, ⌘⇧P, Ctrl+Shift+P, Search box | Mac | lib/ui/command_palette.dart |
| Palette: current object actions | Actions of the shown project, rig, seat or loose agent | Top of palette | Mac | lib/ui/command_palette.dart |
| Palette: host actions | Rescan / Restore all per host | Palette "Host" group | Mac | lib/ui/command_palette.dart |
| Palette: Go to | Inbox, Hosts and settings, any project, any running rig | Palette "Go to" group | Mac | lib/ui/command_palette.dart |
| Popup context menu | Compact menu at the button or pointer, separators, red actions last | Any ⋯, right click, long press | Mac | lib/ui/desktop_menu.dart |
| Action bottom sheet | Same actions as a bottom sheet with subtitles, red bar at the bottom | Any ⋯ or long press | Phone | lib/ui/action_rows.dart |
| Confirm sheet | Asks before destructive actions; Return confirms on Mac | Various | Both | lib/ui/kit.dart |
| Text input sheet | One-line or multi-line prompt (reply, rename and so on) | Various | Both | lib/ui/kit.dart |
| Toasts | One at a time at the top: done, info, problem; 3 s or 6 s | After actions | Both | lib/ui/common.dart |
| Toast action and dismiss | Optional button (Open, Retry, Restore…), close x, swipe up; stays with a screen reader on | Toast | Both | lib/ui/common.dart |
| Kept problems | Last 20 problem toasts are listed in the Inbox | Inbox "Problems" | Both | lib/ui/common.dart |
| Error banner | Outlined message with an optional next step (for example Reconnect) | On various screens | Both | lib/ui/common.dart |
| Live refresh | Screens update from daemon events, polling as fallback; ages tick each minute | App-wide | Both | lib/ui/common.dart |
| Tab strip | Underlined, side-scrolling text tabs (used by rig page and agent panels) | Those screens | Both | lib/ui/tab_strip.dart |

### Rigs home

| Feature | What it does | Where / how you reach it | Platforms | Main file |
|---|---|---|---|---|
| Rigs home | All hosts' projects, running rigs, loose agents and shells as cards | Start screen; Rigs row | Both | lib/ui/rigs_home.dart |
| Host filter | "All hosts" or one host | Header picker, with 2+ hosts | Both | lib/ui/rigs_home.dart |
| New… | Opens the New sheet | Header + | Both | lib/ui/rigs_home.dart |
| Inbox column | Inbox beside the cards with "INBOX · N" and Open › | Content width 900 px or more | Both | lib/ui/rigs_home.dart |
| "N agents need you · Answer" | Strip that opens the Inbox | Narrower than 900 px | Both | lib/ui/rigs_home.dart |
| Pull to refresh | Rescans hosts | Pull down on the cards | Phone (Mac trackpad not checked) | lib/ui/rigs_home.dart |
| Host header | Colour, name, usage (bars, or text under 560 px); tap opens the host editor | Shown with 2+ hosts or usage data | Both | lib/ui/rigs_home.dart |
| Host header actions and fold | ⋯ or long press for host actions; chevron folds; folded shows active count | Host header | Both | lib/ui/rigs_home.dart |
| Offline host | "host is offline · address" with Retry | Under host header | Both | lib/ui/rigs_home.dart |
| Nothing running state | Note with New rig and New agent buttons | Empty home | Both | lib/ui/rigs_home.dart |
| Project heading | Name, ~ path, needs count; "No folder" group for unknown; tap opens project page | Per project | Both | lib/ui/rigs_home.dart |
| Project actions | Project action list | ⋯ or long press on heading | Both | lib/ui/rigs_home.dart |
| Remove empty project | x on a "nothing running" folder, with confirm | Heading (hover on mouse) | Both | lib/ui/rigs_home.dart |
| Rig card | Icon, name, worktree chip, state tally or "all idle"; header tap opens tiles (Mac) or rig page (phone) | Under project | Both | lib/ui/rigs_home.dart |
| Rig card agent row | State, last tool call or reply or what it waits on, age, context bar, worktree; tap opens chat or terminal | In card | Both | lib/ui/rigs_home.dart |
| "+N idle" fold | Shows or hides idle and stopped agents (dimmed) | Foot of card | Both | lib/ui/rigs_home.dart |
| Loose agents card | Agents outside a rig with state; tap opens; "+N idle agents" fold | Under project | Both | lib/ui/rigs_home.dart |
| Nested subagents | Listed under their agent (not tappable here) | Loose agents card | Both | lib/ui/rigs_home.dart |
| Nested background shells | Up to three plus "+N more"; tap opens Shells page | Loose agents card | Both | lib/ui/rigs_home.dart |
| Project shells | Row per plain shell; tap opens it | Loose agents card | Both | lib/ui/rigs_home.dart |

### Inbox, needs-you banner and strip, deep links

| Feature | What it does | Where / how you reach it | Platforms | Main file |
|---|---|---|---|---|
| Inbox page | Everything waiting on you across hosts, then problems and handoffs; count in title | Inbox row, strip, banner, palette | Both | lib/ui/recent_screen.dart |
| One column vs list and detail | Under 760 px cards open in place (first open by default); wider shows list left, detail right, "Select an item" | By width | Both | lib/ui/recent_screen.dart |
| Pull to refresh | Reloads | Pull down | Phone (Mac trackpad not checked) | lib/ui/recent_screen.dart |
| Empty and loading states | "Nothing needs you" note; "Loading…" | Inbox | Both | lib/ui/recent_screen.dart |
| Needs-you card header | Agent, rig/pod/project/host, what it wants, age; tap opens or closes | Card | Both | lib/ui/inbox/needs_you_card.dart |
| Card details | Exact command, why, folder, branch, runtime/model/mode, current task, last said | Open card | Both | lib/ui/inbox/needs_you_card.dart |
| Recent output | Last few commands, results and words | Open card | Both | lib/ui/inbox/needs_you_card.dart |
| Context meter | Bar and %, "compacts soon" from 80% | Open card | Both | lib/ui/inbox/needs_you_card.dart |
| Allow once / Deny / Always | Answers a permission; shows what Always covers | Card | Both | lib/ui/answer_bar.dart |
| Deny & tell it instead… | Denies then sends your note (Skip allowed) | Link under buttons | Both | lib/ui/inbox/answering.dart |
| Allow & switch to auto | Allows and puts a Claude seat in Auto mode | Link under buttons | Both | lib/ui/inbox/answering.dart |
| Terminal / Open in chat | Jump to the agent | Card links | Both | lib/ui/inbox/needs_you_card.dart |
| Free-text reply | Reply field and Send for a question with no listed options | Card | Both | lib/ui/inbox/needs_you_card.dart |
| Question carousel | One question at a time, ‹ › and dots, radios or checkboxes, "Other" field, Next / Send answers | Card (also used in chat) | Both | lib/ui/inbox/question_carousel.dart |
| Decline questions | Decline or Decline all | Carousel | Both | lib/ui/inbox/question_carousel.dart |
| Loose agent card | Allow or Deny only; notes when not in tmux or waiting for typed input | Card | Both | lib/ui/inbox/needs_you_card.dart |
| No-session note | "This seat has no session to answer." | Card | Both | lib/ui/inbox/needs_you_card.dart |
| Action item card | Agent asked / needs approval / is blocked, summary, Terminal and Open in chat | Inbox | Both | lib/ui/recent_screen.dart |
| Structured question card | "<agent> asks": option buttons, Reply… text; several questions in turn | Inbox | Both | lib/ui/inbox/core_ask_card.dart |
| Structured answer states | Sending, Not sent, refused reason, Saved answer with Send again, Answered / Already answered, unsupported reason, read-only option list | Same card | Both | lib/ui/inbox/core_ask_card.dart |
| "Needs a person" note | Why questions can't be answered, with the command and Copy | Top of Inbox | Both | lib/ui/inbox/core_ask_card.dart |
| Problems list | Each failed action with age, its retry button, Clear | Inbox | Both | lib/ui/recent_screen.dart |
| Handoffs | Newest 20 messages agents sent each other; tap for details | Inbox | Both | lib/ui/recent_screen.dart |
| Needs-you banner | Floats over any screen when an agent starts waiting; who, where, the ask. Follows the host's notify kinds; not shown for the agent on screen | Top of screen | Phone | lib/ui/needs_you_banner.dart |
| Banner answers | Deny / Always / Allow once, or Reply / Open for a question; hidden over a terminal | Banner | Phone | lib/ui/needs_you_banner.dart |
| Banner open, dismiss, snooze | Top line opens the agent; x dismisses; swipe up snoozes 10 minutes | Banner | Phone | lib/ui/needs_you_banner.dart |
| "+N more waiting · Inbox" | Goes to the Inbox | Banner | Phone | lib/ui/needs_you_banner.dart |
| Notification / link opening | pocketrig://seat/… and pocketrig://agent/… switch host and open the agent; toasts "<host> is off" or "Couldn't reach" | Tapping a notification or link (no URL scheme registered on macOS) | Phone | lib/ui/deep_links.dart |

### Tiles, agent rows, status marks, host colour, usage

| Feature | What it does | Where / how you reach it | Platforms | Main file |
|---|---|---|---|---|
| Terminal tile grid | Every running agent of a rig as a live, typeable terminal under the rig bar | Open a running rig | Mac | lib/ui/tiles_screen.dart |
| Focus a tile | Click to type there; thicker border | Tile | Mac | lib/ui/tiles_screen.dart |
| Enlarge / shrink | Double click (animated); also from sidebar or the tile menu; enlarged one gets an agent header with Chat/Terminal switch, info button, ⋯, and a panels strip below | Tile | Mac | lib/ui/tiles_screen.dart |
| Tile header | State mark and coloured name, connection error, usage-limit text, media counts, context % and bar | Small tile | Mac | lib/ui/tiles_screen.dart |
| Tile menu | Agent actions, Agent details, Reconnect | Tile ⋯ (right click does nothing) | Mac | lib/ui/tiles_screen.dart |
| Scroll history and Back to live | Wheel or trackpad scrolls tmux history; button returns | Tile | Mac | lib/ui/tiles_screen.dart |
| Agent list row | Robot icon with rig badge, state, subagents, model, age, context bar, worktree; tap opens | Project page lists | Both | lib/ui/seat_leaf.dart |
| Read-only agent row | Dashed, "read only" badge for an agent with no session | Project page lists | Both | lib/ui/seat_leaf.dart |
| Agent states | Needs you (orange, pulsing), working (green), waiting on shell (cyan ring), idle (grey), stopped (dashed), failed (red), degraded (half, SSH-only host) | Marks everywhere | Both | lib/ui/status_shape.dart |
| Runtime logos | Claude or OpenAI logo, generic robot otherwise, tinted by state | Agent rows | Both | lib/ui/status_shape.dart |
| Subagent and shell icons | Fork icon with state dot; terminal icon | Nested rows | Both | lib/ui/status_shape.dart |
| State tallies | Mark plus count per state; "no agents running", "Nm ago" | Rig cards, project page | Both | lib/ui/project_tally.dart |
| Folder / rig colour rule | Orange needs you, green working, grey otherwise; rig red on failed launch, cyan on shell | Sidebar, home | Both | lib/ui/project_tally.dart |
| Host colour | Per-host colour (picked or automatic), kept readable, on names and squares and header overlines | App-wide | Both | lib/ui/host_color.dart |
| Usage panel | Per host and provider: 5h and week bars, pace tick, "X% ahead · resets" / "on pace" / "stale" | Hosts and settings, Usage (narrow layout only) | Both | lib/ui/usage_strip.dart |

### First run

| Feature | What it does | Where / how you reach it | Platforms | Main file |
|---|---|---|---|---|
| Four-step setup | Tailscale ("It's on"), computer name, SSH key, notifications; says why Continue is blocked | Settings with no host (a Mac always has "This Mac", so in practice phone) | Phone | lib/ui/first_run.dart |
| Make and copy SSH key | Generates a key, shows the authorized_keys line, copy button | Step 3 | Phone | lib/ui/first_run.dart |
| Notify me switch | Creates an ntfy topic for the new host | Step 4 | Phone | lib/ui/first_run.dart |
| Continue to test and save | Opens the host editor prefilled | End of steps | Phone | lib/ui/first_run.dart |
| Daemon help | Sheet with install and start commands | Link under steps | Phone | lib/ui/first_run.dart |
| Add host by hand | Skips to the empty host editor | Link under steps | Phone | lib/ui/first_run.dart |

### Keyboard shortcuts and Mac menu bar

| Feature | What it does | Where / how you reach it | Platforms | Main file |
|---|---|---|---|---|
| ⌘K, ⌘⇧P, Ctrl+Shift+P | Command palette | Anywhere in the shell | Mac | lib/ui/desktop_shell.dart |
| ⌘\ | Hide / show sidebar | Shell, wide | Both (hardware keyboard) | lib/ui/desktop_shell.dart |
| ↑ ↓ Return Esc in palette | Move, run, close | Command palette | Mac | lib/ui/command_palette.dart |
| ↑ ↓ Return Esc in menus | Move, run, close | Popup menu | Mac | lib/ui/desktop_menu.dart |
| Return on a confirm sheet | Confirms (ignored for the first 0.4 s) | Sheets | Mac | lib/ui/kit.dart |
| Return / Shift+Return in chat | Send / new line | Chat composer | Mac | lib/ui/chat/composer.dart |
| ⌘Return or Ctrl+Return | Allow the pending permission | Chat permission dock | Mac | lib/ui/chat/permission_dock.dart |
| Esc on permission dock | Deny | Chat permission dock | Mac | lib/ui/chat/permission_dock.dart |
| Shift+Return in terminal | New line instead of submit | Terminal and tiles | Both (hardware keyboard) | lib/ui/terminal_screen.dart |
| ← → in media viewer | Previous / next item | Media viewer | Both (hardware keyboard) | lib/ui/chat/media_view.dart |
| Esc in agent panel | Back from a panel sub-page | Agent panels | Both (hardware keyboard) | lib/ui/agent_panels.dart |
| Esc in New sheet path field | Stop typing a path | New sheet | Both (hardware keyboard) | lib/ui/new_sheet.dart |
| ⌘S in spec editor | Save when changed and valid | Spec editor | Both (hardware keyboard) | lib/ui/spec_editor_screen.dart |
| App menu | About, Services, Hide, Hide Others, Show All, Quit (⌘Q). "Preferences… ⌘," has no action wired | Menu bar | Mac | macos/Runner/Base.lproj/MainMenu.xib |
| Edit menu | Standard undo, redo, cut, copy, paste, select all, find, spelling and similar items | Menu bar | Mac | macos/Runner/Base.lproj/MainMenu.xib |
| View, Window, Help menus | Full screen (⌃⌘F), Minimize (⌘M), Zoom, Bring All to Front, empty Help | Menu bar | Mac | macos/Runner/Base.lproj/MainMenu.xib |

## 2. Agent: chat, terminal, panels, viewers

### Agent screen: header, switching, menus

| Feature | What it does | Where / how you reach it | Platforms | Main file |
|---|---|---|---|---|
| Terminal / Chat switch | Swaps view in place with a cross-fade; Back leaves the agent. A missing view is dimmed with the reason (tooltip) | Agent header | Both | lib/ui/agent_view_switch.dart |
| Header identity | Back, runtime logo in state colour, name, project > rig line, worktree name, "starting" / connection state | Top of chat and terminal | Both | lib/ui/agent_header.dart |
| Branch chip with worktree | Current branch, worktree under it; only when the header is 640 or wider | Chat header | Mac (wide) | lib/ui/agent_header.dart |
| Usage limit line | "at usage limit · resets 2h" under the name | Header | Both | lib/ui/agent_header.dart |
| Context bar and % | How full the agent's context is | Under header | Phone | lib/ui/agent_header.dart |
| Rig agent tabs | One tab per rig agent with status shape; tap to switch. A non-Claude tab goes to its terminal (on Mac, its enlarged tile) | Under chat header | Both | lib/ui/chat/seat_switcher.dart |
| Swipe between rig agents | Slides between the rig's Claude chats; each keeps its unsent text | Swipe chat body sideways | Both | lib/ui/chat/rig_chat_pager.dart |
| Rig bar over the chat | The rig's own row with Back above the agent header | Chat of a rig agent | Mac | lib/ui/chat/rig_chat_pager.dart |
| Info button | Opens the side dock on Info; click again to close | Header | Mac | lib/ui/agent_panels.dart |
| Agent menu (rig agent) | Open as chat/terminal, Open in Claude, Agent details, Add to queue, Edit this seat in the spec | ⋯ in header | Both | lib/ui/rig/seat_actions.dart |
| Compact | After a confirm, runs OpenRig's guided compaction | ⋯ menu or details sheet (live Claude seat) | Both | lib/ui/rig/seat_actions.dart |
| Clear context | After a confirm, types /clear into the agent | ⋯ menu or details sheet | Both | lib/ui/rig/seat_actions.dart |
| Rig actions | Opens the rig's own action sheet | ⋯ menu of a rig agent | Phone | lib/ui/rig/seat_actions.dart |
| Kill session | Confirm, then ends the agent's tmux session; seat stays in rig | ⋯ menu or details sheet | Both | lib/ui/agent_details.dart |
| Remove from rig | Confirm, then removes the seat | ⋯ menu or details sheet | Both | lib/ui/agent_details.dart |
| Open in Claude | Opens the session in the Claude app / claude.ai via Remote Control; says to run /remote-control if off | ⋯ menu, details | Both | lib/ui/agent_details.dart |
| Double-click to tiles | Double-click a rig agent's terminal to go to the rig's tiles | Terminal | Mac | lib/ui/terminal_screen.dart |
| Worktree chip | Small chip naming the worktree ("main" or other) | Rig cards, sidebar, agent rows, New sheet | Both | lib/ui/worktree_chip.dart |

### Chat: reading the conversation

| Feature | What it does | Where / how you reach it | Platforms | Main file |
|---|---|---|---|---|
| Live chat of a Claude session | Messages read live from the session log; newest at bottom; keeps your place when scrolled up | Chat view | Both | lib/ui/chat_screen.dart |
| Markdown replies | Selectable text; web links open in the browser | Assistant messages | Both | lib/ui/chat/message_views.dart |
| Code blocks | Syntax colour, sideways scroll, Copy button | Inside replies | Both | lib/ui/chat/code_view.dart |
| Mermaid diagrams | Drawn inline, with a Full screen view; needs internet; shows an error if it can't load | Inside replies | Both | lib/ui/chat/mermaid_view.dart |
| Your messages | Right-side bubble, selectable; faded while pending | Chat | Both | lib/ui/chat/message_views.dart |
| Uploaded media in your message | Shown as thumbnails; tap to view | Your bubble | Both | lib/ui/chat/message_views.dart |
| Note lines | Compacted, Interrupted, slash commands and output, background task, CI update, system notices | Centred in chat | Both | lib/chat/transcript.dart |
| Tool call groups | Running calls listed, "Show/Hide N finished", folds to a count; failures counted | Chat | Both | lib/ui/chat/message_views.dart |
| Tool call detail | Tap a call for input and output (also `!cmd` you ran); tap again folds; long-press selects; cut-off output loads from host | Tool row | Both | lib/ui/chat/message_views.dart |
| Written-file tiles | Tile per file written/edited with +/- lines; opens diff if uncommitted, else file | Under tool group | Both | lib/ui/chat/message_views.dart |
| Inline images and videos | Thumbnails of media the agent made or named | Under messages | Both | lib/ui/chat/media_view.dart |
| Working line | Animated dots plus "Reading x / Running y / Thinking" | Bottom of chat | Both | lib/ui/thinking_dots.dart |
| Writing preview | Reply still being written, copied from the terminal, in a dashed "writing…" box | Bottom of chat | Both | lib/ui/chat/message_views.dart |
| "Waiting for you" marker | Shows the agent is blocked on you | Bottom of chat | Both | lib/ui/chat_screen.dart |
| Saved chats / offline | Chats open from a local copy (synced in background); "offline, showing saved chat" and retries by itself; "reconnecting…" in header | Automatic | Both | lib/data/chat_sync.dart |
| "Earlier messages not loaded" | Marks that history is cut | Top of chat | Both | lib/ui/chat_screen.dart |
| Load error | "No session log" / SSH error with Try again and Open terminal | Chat body | Both | lib/ui/chat_screen.dart |
| Starting state | "Starting <agent>…" with advice and Open terminal; you can already send | Just-started session | Both | lib/ui/chat/restart.dart |
| Read-only subagent chat | A subagent's own log as a chat, no sending | Subagent lists, sidebar | Both | lib/ui/subagent_open.dart |
| Swipe down hides keyboard | Dragging the chat dismisses the keyboard | Chat list | Phone | lib/ui/chat_screen.dart |

### Chat: git, session chips, processes

| Feature | What it does | Where / how you reach it | Platforms | Main file |
|---|---|---|---|---|
| Git line | Ahead/behind, +/- lines, PR number, check status | Under chat header (repos only) | Both | lib/ui/chat/git_cards.dart |
| Folder status sheet | Uncommitted files (tap for diff) and the branch's PR card | Tap git line | Both | lib/ui/chat/git_cards.dart |
| PR card | State, checks, review, branches, Open pull request | Folder status sheet | Both | lib/ui/chat/git_cards.dart |
| Diff viewer | One file's uncommitted diff with counts and View file; says if cut off | File tiles, changes list | Both | lib/ui/chat/diff_view.dart |
| Subagents chip | "N subagents · M running" or "done"; opens list, running ones open their chat | Chips above composer | Both | lib/ui/chat/chat_media.dart |
| Shells chip | Running shells/monitors count; opens processes sheet | Chips above composer | Both | lib/ui/chat/chat_media.dart |
| Files chip | Files changed this session with +/-; one opens it, more open a list | Chips above composer | Both | lib/ui/chat/chat_sheets.dart |
| Pull requests chip | PRs this session opened (title, state, size); opens in browser or list | Chips above composer | Both | lib/ui/chat/chat_sheets.dart |
| Images & videos chip | All session media; one opens, more show a grid | Chips above composer | Both | lib/ui/chat/chat_sheets.dart |
| Published artifacts chip | claude.ai artifacts the session published; open in browser | Chips above composer | Both | lib/ui/chat/chat_sheets.dart |
| Running processes sheet | Each shell/monitor: command, state, age, CPU, pid, selectable output tail; refreshes every 3 s; MCP servers listed as helpers | Shells chip, details | Both | lib/ui/chat/jobs_view.dart |
| Stop a shell or monitor | Confirm, then kills it and its children; shows the result | Processes sheet / Shells list | Both | lib/ui/chat/jobs_view.dart |

### Chat: writing and sending

| Feature | What it does | Where / how you reach it | Platforms | Main file |
|---|---|---|---|---|
| Composer | Up to 8 lines; hint says queued if agent is working, or read only (subagent, not in tmux) | Bottom of chat | Both | lib/ui/chat/composer.dart |
| Enter sends, Shift+Enter newline | Keyboard sending | Composer | Mac | lib/ui/chat/composer.dart |
| Stop button | Replaces Send while working with empty box; presses Esc in the agent | Composer | Both | lib/ui/chat/composer.dart |
| Attach photos or files | Pick Photos or Files (many, 50 MB each); uploaded to host and their paths added to the message | + pill | Both | lib/ui/chat/chat_send.dart |
| Drag and drop files | Drop any file on chat to upload and add its path; highlight, "Uploading…", "Attached" | Chat body | Mac | lib/ui/file_drop.dart |
| Model picker | Default, Opus, Sonnet, Haiku, Opus Plan (sends /model) | Model pill | Both | lib/ui/chat/chat_send.dart |
| Effort picker | Auto, Low, Medium, High, Max (sends /effort) | Effort pill | Both | lib/ui/chat/chat_send.dart |
| Permission mode pill | Shows mode; opens permission sheet (read-only for non-rig agents and subagents) | Composer pill | Both | lib/ui/chat/composer.dart |
| Drafts kept | Unsent text comes back after leaving or restarting the app | Automatic | Both | lib/data/drafts.dart |
| Send retries (outbox) | "Sending… (try 1 of 3)", "Not sent: why" with Retry / Delete; survives app restart; warns "may have arrived" | Under pending bubble | Both | lib/data/outbox.dart |
| Send guard | If a question is open on the agent, asks first: Cancel or Send anyway ("Answer in Chat" from elsewhere); Enter picks the safe one | Before send, drawing, /model, /clear | Both | lib/ui/send_guard.dart |
| Restart in tmux | For a Claude agent in a plain terminal tab (read only): confirm, step progress, Cancel while checking; Host settings link if unreachable | Replaces composer; agent screen and menu | Both | lib/ui/chat/restart.dart |

### Answering permissions and questions

| Feature | What it does | Where / how you reach it | Platforms | Main file |
|---|---|---|---|---|
| Permission card | "<agent> wants to run", description, full command, current mode | Replaces composer | Both | lib/ui/permission_card.dart |
| Allow once / Always / Deny | Answers the prompt; "Always allows …" scope shown when known; result line left in chat | Card buttons (no Always for non-rig agents) | Both | lib/ui/answer_bar.dart |
| Deny & tell it instead | Denies, then asks for a note to send (Skip allowed) | Link under buttons | Both | lib/ui/chat/chat_send.dart |
| Allow & switch to auto | Allows and moves the session to Auto mode | Link under buttons (rig Claude seat) | Both | lib/ui/chat/chat_send.dart |
| Permission keys | ⌘↵ (or Ctrl+↵) allows, Esc denies; hint shown | Permission card | Mac | lib/ui/chat/permission_dock.dart |
| Unconfirmed / failed answer | "May have arrived: check the terminal", or card returns with an error to retry | Chat | Both | lib/ui/chat/chat_send.dart |
| Question card | One question at a time, ‹ › and dots, single or multi pick, option descriptions, Next / Send answers | In chat | Both | lib/ui/chat/question_card.dart |
| Other (type your own) | Free-text answer on single-choice questions | Question card | Both | lib/ui/inbox/question_carousel.dart |
| Decline questions | Decline / Decline all | Question card | Both | lib/ui/inbox/question_carousel.dart |
| Permission mode sheet | Auto, Ask, Accept edits, Plan only, Bypass (Codex: Ask, Bypass), current marked | Mode pill, details sheet | Both | lib/ui/permission_sheet.dart |
| Apply mode | Switch now (Auto, live) or Save for next start (toast offers Relaunch now) | Permission mode sheet | Both | lib/ui/permission_sheet.dart |
| Relaunch in mode | Confirm, restart seat with a new conversation | Permission mode sheet | Both | lib/ui/permission_sheet.dart |

### Terminal

| Feature | What it does | Where / how you reach it | Platforms | Main file |
|---|---|---|---|---|
| Live terminal | Attaches to the agent's tmux pane (SSH, or local on this Mac); types straight into it | Terminal view | Both | lib/ui/terminal_screen.dart |
| Project shell terminal | Same screen for a plain shell in a project folder | Project / sidebar shells | Both | lib/ui/terminal_screen.dart |
| Connection state | "connecting…" / "not connected", error banner with Reconnect ("Session closed") | Header and banner | Both | lib/ui/terminal_screen.dart |
| Reconnect | Reopens the connection | ⋯ menu | Both | lib/ui/terminal_screen.dart |
| Shell menu: Reflow | Refits the pane to this window | ⋯ on project shell | Both | lib/ui/terminal_screen.dart |
| Shell menu: Copy path, Rename, Close shell | Manage the shell (name is app only) | ⋯ on project shell | Both | lib/ui/terminal_screen.dart |
| State frame | Coloured border for needs you / working | Around terminal | Both | lib/ui/terminal_screen.dart |
| Scroll history | Swipe, wheel or trackpad scrolls tmux history | Terminal | Both | lib/terminal/tmux_scroll.dart |
| Back to live | Button when scrolled back (typing also returns) | Bottom right | Both | lib/ui/terminal_screen.dart |
| Open links | ⌘+click (Ctrl+click) a URL, including wrapped ones | Terminal | Mac | lib/terminal/links.dart |
| Select, copy, paste, select all | Mouse drag; ⌘C, ⌘V, ⌘A. Right click does nothing | Terminal | Mac | lib/ui/terminal_screen.dart |
| Long-press selection menu | Long-press selects a word; Copy, Select all, Paste | Terminal | Phone | lib/ui/terminal_screen.dart |
| Shift+Enter newline | Newline without submitting | Hardware keyboard | Both | lib/ui/terminal_screen.dart |
| Key row | esc, tab, ctrl, ↑, ↓, Enter, Keyboard/Hide (tapping the terminal also opens keyboard) | Always under terminal | Phone | lib/ui/terminal_screen.dart |
| Extra key bar | ←, →, alt, shift, paste, ⇧tab, ^C, ^D, ^R, pgup, pgdn, ^Z, ^L, home, end | Row shown with keyboard, scrolls sideways | Phone | lib/ui/terminal_screen.dart |
| Sticky / locked modifiers | Tap ctrl/alt/shift for next key; double tap locks | Key rows | Phone | lib/terminal/keys.dart |
| Drag and drop files | Uploads and pastes the path into the terminal (no Enter) | Terminal | Mac | lib/ui/file_drop.dart |
| Symbols and spinners | Bundled glyph fonts so agent spinners and icons draw correctly | Terminal text (fixed size 12) | Both | lib/ui/terminal_style.dart |

### Side panels (files, images, artifacts, running)

| Feature | What it does | Where / how you reach it | Platforms | Main file |
|---|---|---|---|---|
| Panel chips | "N files / images / artifacts / subagents / shells"; in chat only when the session chips are absent | Above composer (chat) or keys/bottom (terminal) | Both | lib/ui/agent_panels_sheet.dart |
| Panels sheet | Tabs Files, Images, Artifacts, Subagents, Shells | Tap a chip or drag chips up | Phone | lib/ui/agent_panels_sheet.dart |
| Side dock | Tabs Info, Files, Images, Artifacts beside chat or terminal | Info button or chip | Mac | lib/ui/agent_panels.dart |
| Dock Info tab | Context bar, model, tokens, running subagents and shells (with Stop) | Dock | Mac | lib/ui/agent_panels.dart |
| Resize dock | Drag left edge; width and open state remembered | Dock | Mac | lib/ui/agent_panels.dart |
| Narrow window dock | Dock hides itself; opens as an overlay on demand | Small window | Mac | lib/ui/agent_panels.dart |
| In-place preview | Dock items open over the chat/terminal area; Back or Esc closes | Click in dock | Mac | lib/ui/agent_panels.dart |
| Files list | Changed code files; tap to view | Dock / sheet | Both | lib/ui/agent_panels.dart |
| Images grid | Newest 30 thumbnails (dock shows newest large) | Dock / sheet | Both | lib/ui/agent_panels.dart |
| Artifact cards | Documents and pages written, with "N new" markers | Dock / sheet | Both | lib/ui/agent_panels.dart |
| Subagents list | Running subagents with type and start time; tap opens its chat | Dock Info / sheet | Both | lib/ui/agent_panels_live.dart |
| Tile media counts | Artifact, image and changed-file counts on a tile | Agent tiles | Mac | lib/ui/agent_panels.dart |

### Viewers

| Feature | What it does | Where / how you reach it | Platforms | Main file |
|---|---|---|---|---|
| File viewer | Read-only: rendered Markdown/HTML, highlighted selectable code; path and age; error banner | Tap a file or artifact | Both | lib/ui/artifact_viewer.dart |
| Rendered / Source / Changes | Switch view; Changes opens the diff | File viewer | Both | lib/ui/artifact_viewer.dart |
| Copy path, Reload from host | Header buttons | File viewer | Both | lib/ui/artifact_viewer.dart |
| Media viewer | Full screen; swipe or thumbnail strip between items; name, path, "2 of 5" | Tap any thumbnail | Both | lib/ui/chat/media_view.dart |
| Arrow keys in viewer | ← → move between items | Media viewer | Mac | lib/ui/chat/media_view.dart |
| Zoom and video | Pinch zoom images (8x); video autoplays, loops, tap play/pause, scrub; Try again on failure | Media viewer | Both | lib/ui/chat/media_view.dart |
| Share or save | System share sheet; copies path if it can't | Media viewer | Both | lib/ui/chat/media_view.dart |
| Draw on image and send | 5 pen colours, undo, optional note; sends the marked-up image to the agent | Pencil button (not videos, not from your own bubble's thumbnails) | Both | lib/ui/chat/draw_screen.dart |

### Agent details

| Feature | What it does | Where / how you reach it | Platforms | Main file |
|---|---|---|---|---|
| Details sections (non-rig agent) | Live activity, Model & context, Usage & cost, Work & code | Agent screen opened from its chat | Both | lib/ui/agent_details.dart |

### Agents outside a rig

| Feature | What it does | Where / how you reach it | Platforms | Main file |
|---|---|---|---|---|
| Not-in-a-rig list | Rows with status, worktree, needs-you badge, read-only icon, last activity | Dashed card on worktree screen | Both | lib/ui/loose_agent_screen.dart |
| Agent screen | Status, runtime, folder, running command, Chat / Terminal / Open in Claude / Restart in tmux | Details, or opening a non-Claude one | Both | lib/ui/loose_agent_screen.dart |
| Answer permission | Allow once / Deny; otherwise says where to answer | Agent screen | Both | lib/ui/loose_agent_screen.dart |
| Rename | App-only name | ⋯ menu | Both | lib/ui/loose_agent_screen.dart |
| Kill agent / Remove from list | Confirm; "Remove" when its session is already gone | ⋯ menu and bottom bar | Both | lib/ui/loose_agent_screen.dart |
| Adopt into a rig | Pick rig, pod and role; then Open rig link | Expandable section on agent screen | Both | lib/ui/loose_agent_screen.dart |
| Technical details | Runtime, tmux session/pane, started, how detected | Expandable section | Both | lib/ui/loose_agent_screen.dart |

## 3. Rig, project, worktree, new and launch, spec

### Rig page: header, rig actions, navigation

| Feature | What it does | Where / how you reach it | Platforms | Main file |
|---|---|---|---|---|
| Rig page with tabs | Agents, Graph (not when stopped), Work (with open count), Code, Progress | Tap a rig (phone, or any stopped rig); on Mac via Rig details or Open rig | Both | lib/ui/rig_screen.dart |
| Tiles / details toggle | Running rig opens as tiles on Mac; "Rig details" switches page and tiles, tiles stay live | Rig header button | Mac | lib/ui/rig/rig_host.dart |
| Rig title | Rig label, host name if several hosts, icon coloured by worst state | Rig header (page, tiles, Mac chat) | Both | lib/ui/rig/rig_bar.dart |
| Rig subline | Project, real name if relabelled, host, agents up, status and uptime when not running | Under the title | Both | lib/ui/rig/rig_subline.dart |
| Branch summary | Branch chip, ahead/behind or "not pushed", changed count; falls back to worktree chip; tap opens Folder status | Rig subline | Both | lib/ui/rig/rig_subline.dart |
| PR link | PR number, state/draft, check count; opens browser | Rig subline | Both | lib/ui/rig/rig_subline.dart |
| Header action buttons | New, Message all (greyed if stopped), Room, Reminders, Rig details, ⋯ | Rig header when width is 760+ | Mac | lib/ui/rig/rig_header.dart |
| Phone rig sheet | New, Message all, Room, Reminders, Rig details, then all rig options | Rig header ⋯ when narrow; agent ⋯ "Rig actions…" | Phone | lib/ui/rig/rig_bar.dart |
| New agent in rig folder | Starts a loose agent (not a rig seat) in the rig's folder | Header "New" | Both | lib/ui/rig/rig_bar.dart |
| Open rig / Open worktree | Jump to the rig, or to its worktree page | Rig ⋯ from sidebar / project row | Both (Open worktree: sidebar only) | lib/ui/rig/rig_actions.dart |
| Show all / Show active only / Fold | Changes how a rig's agents are listed | Rig ⋯ in sidebar | Both | lib/ui/action_rows.dart |
| Rename rig label | App-only name; empty clears it | Rig ⋯ | Both | lib/ui/rig/rig_actions.dart |
| Edit spec | Finds the spec the rig was launched from and opens the editor; toast says why if not found | Rig ⋯ | Both | lib/ui/rig_screen.dart |
| Snapshot | Saves rig state (running rigs) | Rig ⋯ | Both | lib/ui/rig/rig_actions.dart |
| Restore rig | Starts a stopped rig from its last snapshot | Green bar on stopped rig; rig ⋯; project Stopped row | Both | lib/ui/stop_rig.dart |
| Shell here (rig) | Terminal in the rig folder | Rig ⋯ | Both | lib/ui/rig/rig_actions.dart |
| Start in another worktree | Pick a worktree, then launch a second copy; opens New worktree if there is none | Rig ⋯ on project page | Both | lib/ui/project_screen.dart |
| Stop rig + confirm | Lists what each agent is doing; "Take a snapshot first" checkbox (on); Snapshot & stop / Stop rig / Cancel; Enter confirms on Mac | Rig ⋯; Danger zone | Both | lib/ui/stop_rig.dart |
| Delete rig + double confirm | Stopped rigs only; Continue, then Delete rig | Rig ⋯; Danger zone | Both | lib/ui/stop_rig.dart |
| Danger zone | Explained Stop or Delete button | Bottom of Agents tab | Both | lib/ui/rig/progress_tab.dart |
| Restore all stopped rigs | Confirm with names, then 3 at a time with per-rig progress and errors; Done | Host ⋯ and command palette | Both | lib/ui/restore_all.dart |
| Busy bar and error banner | Progress line while an action runs; load errors shown | Rig page | Both | lib/ui/rig_screen.dart |
| Pull to refresh and live updates | Reloads seats, graph, git | Rig tabs | Both | lib/ui/rig/overview_tab.dart |

### Rig page: Agents and Graph tabs, agent menu and seat sheet

| Feature | What it does | Where / how you reach it | Platforms | Main file |
|---|---|---|---|---|
| Stopped panel | Says the rig is stopped and which snapshot Restore uses | Agents tab | Both | lib/ui/rig/overview_tab.dart |
| Starting card | "STARTING…", seats up count, moving bar | Agents tab while seats start | Both | lib/ui/rig/overview_tab.dart |
| Agent list by pod | Name, state, NEEDS YOU, task or question, usage limit, age, context, worktree/runtime; terminal seats listed apart | Agents tab | Both | lib/ui/rig/seats_tab.dart |
| Open agent | Chat or terminal (Mac may enlarge its tile) | Tap row or graph card | Both | lib/ui/rig_screen.dart |
| Failed seat Retry | Shows launch error and relaunches | Agent row | Both | lib/ui/rig/seats_tab.dart |
| Nested subagents | Running subagents under their agent; tap opens its log | Agents tab | Both | lib/ui/rig/seats_tab.dart |
| Nested shells/monitors | Up to 3 plus "+N more"; opens Shells page | Agents tab | Both | lib/ui/rig/seats_tab.dart |
| Work preview | First 5 open queue items and "Queue & handoffs" link | Agents tab (side column at 760+) | Both | lib/ui/rig/overview_tab.dart |
| Activity | Last 3 rig events, Show all / Show less | Agents tab | Both | lib/ui/rig/overview_tab.dart |
| Usage | Total tokens in/out and cost estimate | Agents tab | Both | lib/ui/rig/overview_tab.dart |
| Seat graph | Pods, cards with state, task, model, mode, effort, last active, context; pods side by side when 640+ | Graph tab | Both | lib/ui/rig/seat_graph.dart |
| Graph legend | States, context bar, link kinds | Graph tab and spec Graph | Both | lib/ui/rig/seat_graph.dart |
| Add to queue | Pick/fixed agent, message, priority routine/urgent/critical; keeps text on error | Agent menu; seat sheet; Work "+ Add to queue" | Both | lib/ui/rig/add_to_queue_sheet.dart |
| Edit this seat in the spec | Spec editor opened on that role | Agent menu; seat sheet | Both | lib/ui/rig/seat_actions.dart |
| Seat sheet header and buttons | Name, rig, pod, runtime, worktree; Chat, Terminal, Open in Claude | Agent details (drag sheet) | Both | lib/ui/rig/seat_sheet.dart |
| Answer from seat sheet: permission | Allow once, Always, Deny, Deny with note, Allow and switch to Auto (Claude) | Seat sheet when asking | Both | lib/ui/rig/seat_sheet.dart |
| Answer from seat sheet: question | "Reply…" types an answer | Seat sheet when asking | Both | lib/ui/rig/seat_sheet.dart |
| Now section | Status, running tool, current task (tap for handoff), last active | Seat sheet | Both | lib/ui/rig/seat_sheet.dart |
| Shells row | Count; opens shells sheet | Seat sheet | Both | lib/ui/rig/seat_sheet.dart |
| Subagents row and list | Count; list sheet; tap opens a subagent's log | Seat sheet | Both | lib/ui/rig/seat_sheet.dart |
| Model, permissions, context, usage | Model/effort; permissions row opens mode picker; context bar with "compacts soon"; tokens and cost | Seat sheet | Both | lib/ui/rig/seat_sheet.dart |
| Code section | Worktree, branch (tap for Folder status), files changed this session (from chat), PR and other opened PRs (browser), folder | Seat sheet | Both | lib/ui/rig/seat_sheet.dart |

### Work, Code, Progress, Room, Reminders, Shells

| Feature | What it does | Where / how you reach it | Platforms | Main file |
|---|---|---|---|---|
| Work tab (narrow) | All open items and link to full Work screen | Work tab below 1000 wide | Both | lib/ui/rig/overview_tab.dart |
| Work screen: Queue | Open / Closed / All filters with counts; state, from → to, priority, age | "Queue & handoffs"; embedded in Work tab when 1000+ | Both | lib/ui/rig/work_queue_screen.dart |
| Work screen: Handoffs | Same items as chat messages with state and closure reason | Queue / Handoffs switch; "Handoffs between seats" on Progress | Both | lib/ui/rig/work_queue_screen.dart |
| Handoff detail | Full selectable text and history | Tap an item (sheet), or right pane when 1000+ | Both | lib/ui/rig/rig_chat.dart |
| Open destination agent | "Open <seat>" button | Detail pane, 1000+ | Mac | lib/ui/rig/work_queue_screen.dart |
| Reassign | Pick another seat, confirm; refuses if item changed | Detail pane of an open item, 1000+ only | Mac | lib/ui/rig/queue_actions.dart |
| Mark done | Close as Done / Canceled / Denied, then confirm | Detail pane of an open item, 1000+ only | Mac | lib/ui/rig/queue_actions.dart |
| Snapshot line | Last snapshot age and auto interval | Code tab | Both | lib/ui/rig/overview_tab.dart |
| Code card | Branch, push state, changes, +/−; tap for Folder status; PR row opens browser; "Not a git checkout"/SSH states | Code tab | Both | lib/ui/rig/overview_tab.dart |
| Changed files with inline diff | File list left, chosen diff right | Code tab, 1000+ | Mac | lib/ui/rig/overview_tab.dart |
| Made by the rig | Files, images, videos, artifacts from cached chats; Show more; artifact opens browser, others open viewers | Code tab | Both | lib/ui/rig/overview_tab.dart |
| Mission checklists | PROGRESS.md items with done / blocked / nested | Progress tab | Both | lib/ui/rig/progress_tab.dart |
| Slices | Status, mission, queue count, checks bar; tap to expand acceptance checks and latest events | Progress tab | Both | lib/ui/rig/progress_tab.dart |
| Rig messages | `rig send` messages between seats (Claude only); tap for full text; Show more | Progress tab (side column at 1000+) | Both | lib/ui/rig/rig_messages_section.dart |
| Message all | One message typed into every seat; skips seats showing a question and names them; asks if seats can't be checked | Header / rig sheet | Both | lib/ui/rig/rig_room.dart |
| Room | Rig chat room history and post box (wakes nobody) | Header / rig sheet | Both | lib/ui/rig/rig_room.dart |
| Reminders list | Active repeating reminders and OpenRig checks; Stop with confirm | Header / rig sheet | Both | lib/ui/rig/rig_room.dart |
| New reminder | Seat, message, every 30m/1h/2h/4h/1d | Reminders screen | Both | lib/ui/rig/rig_room.dart |
| Agent shells page | Tapped shell's command and uptime, live list with output | Shell rows on rig, sidebar, home | Both | lib/ui/shells_screen.dart |

### Project page, project actions, files, project shells

| Feature | What it does | Where / how you reach it | Platforms | Main file |
|---|---|---|---|---|
| Project page | Header with host, path, worktree count; tabs Overview, Agents, Worktrees, Specs, Shells (only if any); pull to refresh | Tap project (home, sidebar) | Both | lib/ui/project_screen.dart |
| Needs you | Permission: Deny / Allow in the row; question or OpenRig item: tap or Answer | Overview | Both | lib/ui/project_screen.dart |
| Running counts | Rigs, agents, need you, working; tap or "All agents" goes to Agents | Overview | Both | lib/ui/project_screen.dart |
| Code list | Each worktree with branch and push state; "Worktrees" link | Overview | Both | lib/ui/project_screen.dart |
| Latest pull requests | Checks icon, title; opens browser | Overview | Both | lib/ui/project_screen.dart |
| Files entry | Opens Files | Overview | Both | lib/ui/project_screen.dart |
| Agents list | All agents, needs-you first, with worktree tag; loose ones marked "no rig" / "read only" | Agents tab | Both | lib/ui/project_screen.dart |
| Loose agent actions | Tap opens; long-press/right-click for its menu | Agents and Worktrees tabs | Both | lib/ui/project_screen.dart |
| Running rig row | Tap opens; ⋯ / long-press / right-click for rig actions; spinner while busy | Agents and Worktrees tabs | Both | lib/ui/project_screen.dart |
| Fold rig agents | Show working seats or all under a rig | Worktrees tab rig row | Both | lib/ui/project_screen.dart |
| Stopped rigs | Snapshot age, Restore button, ⋯, tap to open | Agents tab | Both | lib/ui/project_screen.dart |
| By-worktree cards | Main checkout, each worktree, "Elsewhere"; branch, push state, PR and failing checks | Worktrees tab; tap header to open | Both | lib/ui/project/worktree_rows.dart |
| Worktree menu | Start a rig here, New agent here, Shell here, Open worktree, Delete worktree (not main) | Header ⋯ / long-press / right-click | Both | lib/ui/project_screen.dart |
| Missing worktree | Greyed; "Remove from list" prunes it (no confirm) | Worktrees tab | Both | lib/ui/project/worktree_rows.dart |
| New worktree row | Opens New worktree sheet | End of Worktrees tab | Both | lib/ui/project_screen.dart |
| Spec list | Name, summary, seat mix, path, copies in worktrees, "running as"; invalid in red | Specs tab | Both | lib/ui/project_screen.dart |
| Project shells tab | Open, long-press/right-click menu, × to close | Shells tab | Both | lib/ui/project_screen.dart |
| Shell menu | Open terminal, Rename (app only), Close shell with confirm | Shell long-press (project, sidebar); rename/close also in terminal menu | Both | lib/ui/project_actions.dart |
| Project menu: open and view | Open, Show all / active only / Fold | Sidebar / home project ⋯ (only where offered) | Both | lib/ui/project_actions.dart |
| New agent / Shell here | Starts an agent or opens a shell in the folder | Project ⋯ (page, sidebar, home, palette) | Both | lib/ui/project_actions.dart |
| Start rig… | Reads specs, pick one if several, opens launch; toast if none | Project ⋯ | Both | lib/ui/project/specs.dart |
| New worktree… | Branch name sheet | Project ⋯ | Both | lib/ui/project_actions.dart |
| Open on GitHub | Opens repo; toast if gh doesn't know it | Project ⋯ | Both | lib/ui/project_actions.dart |
| Connect / change spec folder | Extra folder to search for rig.yaml; empty disconnects | Project ⋯ | Both | lib/ui/project_actions.dart |
| Unpin | Drops pinned folder from Projects | Project ⋯ | Both | lib/ui/project_actions.dart |
| Remove empty project | × with confirm; folder untouched | Greyed project row (home, sidebar) | Both | lib/ui/project_actions.dart |
| Files: uncommitted changes | Changed files; tap for diff | Files screen | Both | lib/ui/project_files.dart |
| Files: tree browser | Folders open in place, "..", status letters, open file or diff; Retry on SSH failure; pull to refresh | Files screen | Both | lib/ui/project_files.dart |

### Worktree page

| Feature | What it does | Where / how you reach it | Platforms | Main file |
|---|---|---|---|---|
| Worktree page | Title, project and path; loading, timeout and not-listed errors | Worktree header/row, after New worktree, sidebar rig "Open worktree" | Both | lib/ui/project/worktree_screen.dart |
| Branch and PR | Branch, upstream, push state; PR with checks, base, state; opens browser | Worktree page | Both | lib/ui/project/worktree_screen.dart |
| Changes | Uncommitted files; tap for diff | Worktree page | Both | lib/ui/project/worktree_screen.dart |
| Rigs here and "+ Start rig" | Open running rigs; start one from a spec | Worktree page | Both | lib/ui/project/worktree_screen.dart |
| Agents outside a rig | Loose agents in this worktree | Worktree page | Both | lib/ui/project/worktree_screen.dart |
| Shell here / New agent bar | Bottom buttons | Worktree page | Both | lib/ui/project/worktree_screen.dart |
| Delete worktree + confirm | Says branch is kept, lists lost files and running agents/shells; Delete or "Delete anyway"; re-asks if files changed | ⋯ on worktree page or card (not main) | Both | lib/ui/project/worktree_delete.dart |

### New, launch, folders

| Feature | What it does | Where / how you reach it | Platforms | Main file |
|---|---|---|---|---|
| New sheet/dialog | Start Agent, Shell or Rig; Cancel / Close | "New…" on home and sidebar | Both | lib/ui/new_sheet.dart |
| Location picker | Known projects across hosts with agent counts | New sheet | Both | lib/ui/new_sheet.dart |
| Type a path | Checked on host: ok / no folder / is a file / unreachable with Retry; Esc leaves | Location menu | Both | lib/ui/new_sheet.dart |
| Choose another folder | Opens folder picker | Location menu | Both | lib/ui/new_sheet.dart |
| Add as a project switch | Pins a new folder when starting | New sheet | Both | lib/ui/new_sheet.dart |
| Worktree picker | Main, existing (with agent counts), or New worktree from main; note if not git | New sheet | Both | lib/ui/new_sheet.dart |
| Runtime choice | Claude or Codex | New sheet, Agent | Both | lib/ui/new_sheet.dart |
| New worktree sheet | Branch name with live branch/folder preview and name errors; Create | Project ⋯, Worktrees tab | Both | lib/ui/worktree_name_field.dart |
| New agent sheet | Runtime, model (default/opus/sonnet/haiku/other), permission mode with bypass warning, first message, tmux name | "New agent" / "New" (not the New sheet) | Phone | lib/ui/new_session_sheet.dart |
| One-click new agent | No sheet: Claude with defaults, opens terminal | "New agent" buttons | Mac | lib/ui/new_session_sheet.dart |
| Starting progress / failure | "Starting…" sheet; "Couldn't start it" with error and Close | After starting an agent | Both | lib/ui/new_session_sheet.dart |
| Folder browser | Path paste field, Up, breadcrumbs, git badge, select then "Choose this folder"; open by chevron, long-press or double-click; Retry / no-permission states | Add project folder, New sheet | Both (Mac: remote hosts) | lib/ui/folder_browser.dart |
| System folder picker | Native Mac picker for this Mac | Same entries, local host | Mac | lib/ui/folder_browser.dart |
| Spec picker | Choose which spec to start | Start rig with several specs | Both | lib/ui/project/specs.dart |
| Launch sheet: where and name | Pick worktree (or shows folder), edit rig name | Start rig (dialog on Mac) | Both | lib/ui/launch_sheet.dart |
| Launch check | Pre-flight stages with errors; "Check again"; Start disabled until pass | Launch sheet | Both | lib/ui/launch_sheet.dart |
| Launch progress | Timer, bar, per-seat waiting/starting/ready/needs you/failed | Launch sheet after Start | Both | lib/ui/launch_sheet.dart |
| Retry failed seat | Relaunches one seat | Launch progress | Both | lib/ui/launch_sheet.dart |
| Close / Open rig now | Leave while it starts, or jump to the rig | Launch sheet footer | Both | lib/ui/launch_sheet.dart |
| Finished toast with Open | Result if the sheet was closed | After launch | Both | lib/ui/launch_sheet.dart |

### Spec viewer and editor

| Feature | What it does | Where / how you reach it | Platforms | Main file |
|---|---|---|---|---|
| Spec screen | Summary / Graph / YAML (selectable); invalid warning | Specs tab; start-rig flows | Both | lib/ui/spec_screen.dart |
| Spec summary | Seats by pod, tap for agent reference; relationships; file path | Summary view | Both | lib/ui/spec_screen.dart |
| Spec graph | Pre-launch graph; tap a line to name the link | Graph view | Both | lib/ui/spec_screen.dart |
| Spec actions | Start rig button; ⋯ Edit spec / Start rig | Spec screen | Both | lib/ui/spec_screen.dart |
| Editor save | Save over SSH, valid/invalid and change count, error banner | Editor | Both | lib/ui/spec_editor_screen.dart |
| Save shortcut | Cmd+S | Editor | Mac | lib/ui/spec_editor_screen.dart |
| Discard confirm | Discard / Keep editing | Back with unsaved changes | Both | lib/ui/spec_editor_screen.dart |
| YAML editing | Side pane at 760+, "YAML" full screen when narrower; parse errors block Save | Editor | Both | lib/ui/spec_editor_screen.dart |
| Rig fields | Name, summary, permission policy (locked, standard, open, yolo, auto, none, custom file) | Editor, Rig | Both | lib/ui/spec_editor_sheets.dart |
| Culture file | Edit or create CULTURE.md; saves at once | Editor, Rig | Both | lib/ui/spec_editor_screen.dart |
| Rig options | Non-interruptive, environment variables, Claude instruction file, Startup/Services/Workspace/Docs YAML blocks | Editor, Rig options | Both | lib/ui/spec_editor_fields.dart |
| Departments | Add, edit (label, id, summary, continuity and startup blocks), delete with its roles (no confirm) | Editor | Both | lib/ui/spec_editor_sheets.dart |
| Roles: basics | Add, edit, remove; id, role, runtime, model with suggestions, effort, agent definition, working folder | Editor, department | Both | lib/ui/spec_editor_member.dart |
| Roles: permissions | Policy; Claude Allow / Ask / Deny tool rules | Role sheet | Both | lib/ui/spec_editor_member.dart |
| Roles: More options | Restore policy, compaction and mechanic, starter, advisor model, no MCP, agent/system-prompt files, plugin folders, Codex profile, env, startup/session/token/Codex YAML blocks | Role sheet | Both | lib/ui/spec_editor_member.dart |
| Relationships | Add, edit, remove: from, kind, to | Editor | Both | lib/ui/spec_editor_sheets.dart |

### Unreachable or demo-only

- `PrChip` (lib/ui/rig/overview_tab.dart): never constructed, although its comment says it is in the chat's git bar.
- "Open chat / Open terminal" button in the seat sheet's question panel: `SeatAskPanel.onOpen` is never passed.
- `RigScreen.tiles` (a List | Tiles switch in its comment): no such control exists.
- `NewSheet.typed`, `NewWorktreeSheet.initialName`, `ProjectScreen.tab`, `SpecScreen.initialView`: preset states not set by any app screen found in lib/.

## 4. Hosts, settings, notifications, widgets

### Settings screen ("Hosts and settings")

| Feature | What it does | Where / how you reach it | Platforms | Main file |
|---|---|---|---|---|
| Open Settings | Shows hosts and app settings on one screen | Sidebar footer row (host colour squares + "N hosts"); with one host, its sidebar header | Both | lib/ui/desktop_shell.dart |
| Opens by itself with no host | Settings is shown until a host exists | App start | Both | lib/ui/desktop_shell.dart |
| Two-pane layout | Host list left, selected host's editor right (pane 900 wide or more); narrower, a tap pushes the editor | Settings | Both | lib/ui/hosts_screen.dart |
| Add host | "+ Add host" opens an empty editor | Settings list header (page header when wide) | Both | lib/ui/hosts_screen.dart |
| Enabled / Disabled groups | Hosts grouped, with a note that disabled hosts are not polled and are hidden | Settings list | Both | lib/ui/hosts_screen.dart |
| Host row | State shape, colour square, name; tap to edit; active/selected marked | Settings list | Both | lib/ui/hosts/host_state_tile.dart |
| Host status line | checking / online, live, rig count, OpenRig version / via SSH or local network / offline, last seen / off | Host row | Both | lib/ui/hosts/host_state_tile.dart |
| Retry offline host | Probes again, direct route first | "Retry" on an offline row | Both | lib/ui/hosts/host_state_tile.dart |
| How to fix (via SSH) | Explains why; offers Restart daemon (only Close if reached over the local network) | Button under a via-SSH row | Both | lib/ui/hosts/host_state_tile.dart |
| Retry direct | Tries the direct (tailnet) route again | Button under a via-SSH row | Both | lib/ui/hosts/host_state_tile.dart |
| Host on/off switch in list | Turns a host off app-wide and mutes its notifications (not for This Mac) | Host row, two-pane layout only | Both | lib/ui/hosts/host_state_tile.dart |
| This Mac host | Always heads the list; can't be turned off or removed | Settings list | Mac | lib/data/host_store.dart |
| Saved chats | Shows MB used of the limit and chat count | Settings, App | Both | lib/ui/hosts_screen.dart |
| Clear saved chats | Confirms, then deletes the local copies | "Clear…" on Saved chats | Both | lib/ui/hosts_screen.dart |
| Pinned folders count | Shows how many folders are pinned (read only) | Settings, App | Both | lib/ui/hosts_screen.dart |
| Appearance | System, Light or Dark (default Dark) | Settings, App, option sheet | Both | lib/ui/appearance.dart |
| Open agents on | Terminal (default) or Chat when opening an agent | Settings, App, option sheet | Both | lib/ui/open_agents_on.dart |
| Debug overlay switch | Turns the floating debug button on or off (default off in release) | Settings, App | Both | lib/ui/debug_overlay_setting.dart |

### Host editor

| Feature | What it does | Where / how you reach it | Platforms | Main file |
|---|---|---|---|---|
| Ways in | Settings row; sidebar host menu "Edit host"; Rigs home host header; "Host settings" in a failed-restart dialog | Various | Both | lib/ui/hosts/host_editor.dart |
| Header status | Not checked / Checking / Offline / via SSH / Online, tailnet, live events, version | Editor header | Both | lib/ui/hosts/host_editor.dart |
| Save | Validates address, user, key, topic; saves, makes the host active, updates the watcher config (toast if that fails) | Editor header | Both | lib/ui/hosts/host_editor.dart |
| Enabled switch | Applies at once; off hides the host and stops its notifications | Top of editor (saved hosts, not This Mac) | Both | lib/ui/hosts/host_editor.dart |
| Test / Test again | Runs all health checks; also runs on opening the editor | Health header | Both | lib/ui/hosts/host_editor.dart |
| Health: Daemon | Direct, via SSH, or not reachable | Health | Both | lib/ui/hosts/host_editor.dart |
| Health: SSH | user@address result, what is missing, or the error | Health | Both | lib/ui/hosts/host_editor.dart |
| Health: Host key | Pinned / matches / will be pinned / changed | Health | Both | lib/ui/hosts/host_editor.dart |
| Health: Watcher & hooks | Summary; tap to expand details | Health | Both | lib/ui/hosts/host_editor.dart |
| Watcher details | Checks (Installed, Running, Answering, Up to date, hooks, tmux, Reaching ntfy, Topic) with fixes, and the log's last lines | Tap the Watcher row | Both | lib/data/host_setup.dart |
| Changed host key card | Shows pinned and new fingerprints, warning; "Trust the new key" | Under Health when the key changed | Both | lib/ui/hosts/host_editor.dart |
| Field: Name | Host display name (defaults to first part of address) | Connection | Both | lib/ui/hosts/host_editor.dart |
| Colour swatches | Automatic or one of the preset colours for the host | Connection | Both | lib/ui/hosts/host_editor.dart |
| Custom colour picker | Saturation/brightness square, hue slider, hex field, name preview with readability note, Cancel / Use colour | Last "+" swatch (sheet on phone, dialog on Mac) | Both | lib/ui/hosts/colour_picker.dart |
| Field: Tailscale name or IP | Main address | Connection | Both | lib/ui/hosts/host_editor.dart |
| Field: Local network IP | Fallback when Tailscale stalls | Connection | Both | lib/ui/hosts/host_editor.dart |
| Field: SSH user | Login user | Connection | Both | lib/ui/hosts/host_editor.dart |
| Field: SSH port | Default 22 | Connection | Both | lib/ui/hosts/host_editor.dart |
| Field: Daemon port | Default 7433 | Connection | Both | lib/ui/hosts/host_editor.dart |
| Key summary | Key type/fingerprint summary, "stored in keychain", or "No key yet" / unreadable error | SSH key | Both | lib/ui/hosts/host_editor.dart |
| Copy public key | Copies the authorized_keys line | SSH key button | Both | lib/ui/hosts/host_editor.dart |
| Generate new… | Confirms, then makes an ed25519 key (replaces any saved one) | SSH key | Both | lib/ui/hosts/host_editor.dart |
| Paste private key | Fills the key from the clipboard | SSH key | Both | lib/ui/hosts/host_editor.dart |
| Edit key / Hide key | Shows the private key text box | SSH key | Both | lib/ui/hosts/host_editor.dart |
| Field: Key passphrase | Masked passphrase | SSH key, with Edit key open | Both | lib/ui/hosts/host_editor.dart |
| Public key block | Selectable public key line with copy icon | SSH key | Both | lib/ui/hosts/host_editor_rows.dart |
| Pinned host key line | Shows the pinned fingerprint | SSH key | Both | lib/ui/hosts/host_editor.dart |
| Toggle: Permission requests | Notify on tool approvals (default on); also filters the in-app needs-you alerts | Notify me about | Both | lib/ui/hosts/host_editor.dart |
| Toggle: Questions | Notify on questions (default on) | Notify me about | Both | lib/models.dart |
| Toggle: Blocked work | Notify on work blocked on you (default on) | Notify me about | Both | lib/models.dart |
| Toggle: Rig stopped or failed | Notify when a rig goes down (default off) | Notify me about | Both | lib/models.dart |
| Notifications off / Turn on | Creates a random ntfy topic | Notify me about, bottom row | Both | lib/ui/hosts/host_editor_rows.dart |
| Subscribe in ntfy | Opens the ntfy app, or the topic's web page | ntfy topic row | Both | lib/ui/hosts/host_editor_rows.dart |
| Edit topic or server | Topic field, generate (dice) button, optional server field, privacy note | ntfy topic row | Both | lib/ui/hosts/host_editor_rows.dart |
| Turn notifications off | Clears the topic | Inside topic editing | Both | lib/ui/hosts/host_editor_rows.dart |
| Notification notes | "Allow once or deny; always-allow stays in app"; reminder to reinstall after a topic change | Under Notify me about | Both | lib/ui/hosts/host_editor.dart |
| Update OpenRig | Shows installed/latest, confirms (Update or Reinstall anyway), updates and restarts the daemon, shows result | Host tools | Both | lib/ui/hosts/host_editor.dart |
| Restart daemon… | Confirms, restarts, shows result and rechecks | Host tools | Both | lib/ui/hosts/host_editor.dart |
| Set up on this host / Reinstall watcher & hooks | Installs watcher and Claude hooks over SSH; success or specific failure message (macOS hosts only; may install tmux) | Host tools | Both | lib/data/host_setup.dart |
| Tool row states | Spinner while running; says what is missing ("Needs the address…") when it can't run | Host tools rows | Both | lib/ui/hosts/host_editor_rows.dart |
| Machines this daemon can reach | Opens the daemon's host registry | Host tools | Both | lib/ui/registry_hosts_screen.dart |
| SSH log | Opens this host's SSH calls | Host tools | Both | lib/ui/ssh_log_screen.dart |
| Remove host from this device… | Confirms, deletes the saved host and key (no effect for This Mac) | Bottom of editor | Both | lib/ui/hosts/host_editor.dart |

### Machine registry, SSH log, host actions

| Feature | What it does | Where / how you reach it | Platforms | Main file |
|---|---|---|---|---|
| Registry list | Id, "current" pill, transport, target, notes; explanation panel; empty, loading, error with Retry; pull to refresh | Host tools, Machines | Both | lib/ui/registry_hosts_screen.dart |
| Doctor status line | Runs automatically; shows ok with age, or the first problem | Registry row | Both | lib/ui/registry_hosts_screen.dart |
| Make current | Selects that entry | Row ⋯ | Both | lib/ui/registry_hosts_screen.dart |
| Run doctor | Runs it and shows the full output in a dialog | Row ⋯ | Both | lib/ui/registry_hosts_screen.dart |
| Edit entry | Target and user, or daemon URL, plus notes | Row tap or ⋯ | Both | lib/ui/registry_hosts_screen.dart |
| Remove entry… | Confirms and deletes the entry | Row ⋯ | Both | lib/ui/registry_hosts_screen.dart |
| + Add entry | SSH/HTTP choice, id, target, user, or URL, bearer env var name, bearer file path, notes | Registry button | Both | lib/ui/registry_hosts_screen.dart |
| Pair a machine… | Address and optional id; waits up to 10 minutes in the background, pending rows, toast on result | Registry button | Both | lib/ui/registry_hosts_screen.dart |
| SSH log list | Calls newest first: command, running/ok/failed, age, duration; expand for output or error; this session only | Host tools, SSH log | Both | lib/ui/ssh_log_screen.dart |

### Debug overlay

| Feature | What it does | Where / how you reach it | Platforms | Main file |
|---|---|---|---|---|
| Floating bug button | Draggable red button that snaps to a side; opens the debug panel | Debug overlay on | Both | lib/main.dart |
| Debug tab: Network | Daemon requests and responses | Debug panel | Both | lib/api/wiretap_client.dart |
| Debug tab: SSH | All SSH calls, all hosts, with output; count badge and clear | Debug panel | Both | lib/ssh/ssh_log.dart |
| Debug tab: Logs | App log lines | Debug panel | Both | lib/main.dart |
| Debug tab: UX | Friction flags, event count, top 20 screen stats, clear (usage is recorded on device always; no off switch) | Debug panel | Both | lib/data/ux_log.dart |
| Copy report for an agent | Copies a markdown UX report | UX tab | Both | lib/data/ux_log.dart |
| Debug tab: Device info | Device details (from the debug package) | Debug panel | Both | lib/main.dart |
| Debug tab: Rendering | Rendering debug flags (from the debug package) | Debug panel | Both | lib/main.dart |

### Links and notifications

| Feature | What it does | Where / how you reach it | Platforms | Main file |
|---|---|---|---|---|
| Notification permission prompt | Asks for alerts, sound, badge at launch | First launch | iOS | ios/Runner/AppDelegate.swift |
| ntfy delivery | All notifications below arrive in the ntfy app | After subscribing to the topic | Phone | host/watcher/pocketrig-watcher.mjs |
| Native push delivery | Same notifications from PocketRig itself; needs an APNs key placed on the host by hand | Lock screen | iOS | host/watcher/push.mjs |
| Notification text shape | Title says who and what; body is role › rig › project › device, then the ask | Every ask | Phone | host/watcher/pocketrig-watcher.mjs |
| Permission request | "<role> needs approval" + tool and command; Allow once, Deny, Open | Rig agent waiting on approval | Phone | host/watcher/pocketrig-watcher.mjs |
| Permission, agent outside a rig | Same, "no rig"; not in tmux: only "Open chat" and "answer it at the Mac" | Hand-started Claude Code | Phone | host/watcher/pocketrig-watcher.mjs |
| Question | "<role> asked a question"; Reply…, Open | Agent waiting for input or a choice | Phone | host/watcher/pocketrig-watcher.mjs |
| Question from attention item | Reply…, Snooze 1 h, Open (native iOS shows only Open and Snooze) | Queue item needing an answer | Phone | host/watcher/pocketrig-watcher.mjs |
| Blocked work | "<role> is blocked on you" + summary; Open, Snooze 1 h | Attention item | Phone | host/watcher/pocketrig-watcher.mjs |
| Rig stopped | "<rig> stopped · snapshot X"; no buttons or link (native iOS shows an Open button) | Kind turned on | Phone | host/watcher/pocketrig-watcher.mjs |
| Result: Allowed once | "✓ Allowed once · <name>" replaces the ask | After Allow | Phone | host/watcher/pocketrig-watcher.mjs |
| Result: Denied | "✕ Denied · <name>", waiting for instructions | After Deny | Phone | host/watcher/pocketrig-watcher.mjs |
| Result: Couldn't answer | Says why (already answered, asking something else, not in tmux, unreachable) with Open | Failed button | Phone | host/watcher/pocketrig-watcher.mjs |
| Result: Snoozed | "Snoozed for 1 h"; comes back if still open | After Snooze | Phone | host/watcher/pocketrig-watcher.mjs |
| Answer from lock screen | Allow/Deny/Snooze work without opening the app (Tailscale needed) | Notification buttons | Phone | ios/Runner/AppDelegate.swift |
| Grouping and urgency | Grouped by rig; asks are time-sensitive, results passive | Native notifications | iOS | host/watcher/push.mjs |
| Auto-dismiss answered asks | Notification disappears when answered at the computer (best effort) | Native notifications | iOS | ios/Runner/AppDelegate.swift |
| No banner while app is open | Native notifications are suppressed in the foreground | App open | iOS | ios/Runner/AppDelegate.swift |

### Live Activity, home-screen widgets, system integration

| Feature | What it does | Where / how you reach it | Platforms | Main file |
|---|---|---|---|---|
| Live Activity start/end | Appears when agents work or need you (start alert "Pocket Rig"); shows "idle", ends after 10 min | Lock screen, started by the watcher (iOS 17.2+, APNs set up) | iOS | host/watcher/push.mjs |
| Lock screen card | "N need you · N working", host, up to 3 rigs with counts, "+N more", up to 2 providers' 5h and week % | Lock screen; tap opens app | iOS | ios/PocketRigWidget/PocketRigLiveActivity.swift |
| Dynamic Island compact / minimal | Need-you count left, working count right; or one coloured dot | Dynamic Island | iOS | ios/PocketRigWidget/PocketRigLiveActivity.swift |
| Dynamic Island expanded | Same card with up to 2 rigs | Long press the island | iOS | ios/PocketRigWidget/PocketRigLiveActivity.swift |
| Usage widget, small | Account furthest ahead: big %, ahead/on pace and reset time, 5h and week bars | Home screen (iOS small; Android default 2x2) | Phone | ios/PocketRigWidget/PocketRigWidget.swift |
| Usage widget, medium | Two accounts with status and both bars; "+N more in the app" or pace-tick legend | Home screen (iOS medium; Android resized wide) | Phone | android/app/src/main/kotlin/dev/pocketrig/pocket_rig/widget/UsageRingsGlanceWidget.kt |
| Widget empty and stale states | "Open Pocket Rig to connect a host"; grey with "Updated Xh ago" | Widget | Phone | ios/PocketRigWidget/PocketRigWidget.swift |
| Widget refresh and tap | Updates from the app and about every 15 min with the app closed; tap opens the app; follows system light/dark | Widget | Phone | lib/data/usage_rings.dart |
| Orientation | Portrait and landscape | Device rotation | iOS | ios/Runner/Info.plist |

Not present in the code: menu bar (status) item, dock badge, Mac notifications, Mac URL scheme, share target, app quick actions, app-icon picker (`lib/ui/app_icon.dart` is only in-app glyphs), Android native notifications (the watcher can send FCM, but the Android app has no receiver).
