"""Writes placement.md: every row of the features inventory with where it goes, or CUT and why.
Each section has a default place; the dict under it lists the rows that differ. Fails on a name that matches no row."""
import pathlib, sys

here = pathlib.Path(__file__).resolve().parent
rows = []  # (section, feature)
section = None
for line in (here.parent / 'redesign-features-inventory-2026-12-08.md').read_text().splitlines():
    if line.startswith('### '):
        section = line[4:].strip()
    elif line.startswith('|') and not line.startswith(('|---', '| Feature ')):
        rows.append((section, line.split('|')[1].strip()))

SIDE = 'Sidebar (Mac) / Agents tab (phone)'
NEEDS = 'Needs you'
CHAT, TERM, CHG, DET = 'Agent, Chat', 'Agent, Terminal', 'Agent, Changes', 'Agent, Details (More)'
MORE = 'Agent, More menu'
TEAM, TMORE = 'Team page', 'Team page, More'
PROJ = 'Project page'
SET, COMP, ADV = 'Settings', 'Settings, Computer', 'Settings, Advanced'
KEEP = 'Everywhere, unchanged'
NEW = 'New'
FILE = 'Team file screen'

def cut(why):
    return 'CUT: ' + why

PHONE_TABS = 'the phone gets a tab bar, so there is no drawer to open'
TWICE = 'the sidebar (Mac) and Agents tab (phone) already list this'
NOISE = 'colour and fold state repeat what the status icon says'

P = {
 'App shell, window and sidebar': (SIDE, {
  'Drawer layout': cut(PHONE_TABS), 'Menu button with needs-you badge': cut(PHONE_TABS),
  'Drawer edge lip': cut(PHONE_TABS), 'Edge swipe': 'Back swipe only; ' + 'no drawer',
  'Screen history and Back': KEEP, 'Unsaved edits kept': KEEP, 'Mac window': KEEP, 'Light / dark theme': SET,
  'System text size': KEEP, 'Debug overlay': ADV,
  'Rigs row': cut('the Rigs home is gone; ' + TWICE), 'Inbox row with count': 'Sidebar and tab bar, renamed Needs you',
  'Hosts footer': 'Computer headings carry name and state; computers are edited in Settings',
  'Host section header': 'Computer heading with name and state, with 2+ computers; fixed order, offline stays put',
  'Host offline state': 'Computer heading: Offline, last seen, Retry; its agents read Unreachable',
  'Fold host': 'Computer heading, click to fold; folded shows its Needs you count',
  'Host actions': 'Computer heading, right-click or long-press; also Settings, Computer',
  'Host usage line': 'Under each computer heading, with its account; full bars in Settings, Usage',
  'Add project folder': 'New, Project folder', 'Project row': 'Project heading; click opens the project page',
  'Three-state fold': cut('three states behind one chevron is hard to learn; a project is open or folded'),
  'Rig row': 'Team heading; opens the team page', 'Rig actions': TMORE, 'Project actions': 'Project page, More',
  'Agent actions': MORE, 'Subagent rows': DET, 'Background shell rows': DET,
  'Stable ordering': 'Order by name, never re-sorted by state; Needs you collects the urgent ones',
 }),
 'Command palette, menus, sheets and toasts': (KEEP, {
  'Palette: Go to': 'Search: Needs you, Settings, projects, teams, agents', 'Kept problems': 'Needs you, Problems',
  'Tab strip': cut('no screen has more than three views; one segmented control does it'),
 }),
 'Rigs home': (SIDE, {
  'Rigs home': cut('a second copy of the sidebar plus a second copy of the Inbox'),
  'Host filter': cut('every computer has its own heading and can be folded'),
  'New…': NEW, 'Inbox column': cut('Needs you is one click away and counted in the sidebar'),
  '"N agents need you · Answer"': cut('the Needs you count is always on screen'),
  'Host header': COMP, 'Host header actions and fold': COMP, 'Project actions': 'Project page, More',
  'Rig card': TEAM, 'Rig card agent row': SIDE + ': status icon; last activity in Details',
  '"+N idle" fold': cut('idle agents stay listed, quietly'),
 }),
 'Inbox, needs-you banner and strip, deep links': (NEEDS, {
  'One column vs list and detail': cut('one centred column of cards at every width'),
  'Card details': 'Needs you card: command, reason, folder; the rest in the agent',
  'Recent output': cut('Open agent shows the real conversation'), 'Context meter': DET,
  'Terminal / Open in chat': 'Needs you card, Open agent',
  'Handoffs': TEAM + ', Team messages',
  'Needs-you banner': 'Phone banner, unchanged', 'Banner answers': 'Phone banner', 'Banner open, dismiss, snooze': 'Phone banner',
  '"+N more waiting · Inbox"': 'Phone banner', 'Notification / link opening': KEEP,
 }),
 'Tiles, agent rows, status marks, host colour, usage': (SIDE, {
  'Terminal tile grid': TEAM + ', Open terminals side by side', 'Focus a tile': 'Side-by-side terminals',
  'Enlarge / shrink': 'Side-by-side terminals; enlarging opens the agent screen',
  'Tile header': 'Side-by-side terminals: status icon and name', 'Tile menu': MORE,
  'Scroll history and Back to live': 'Side-by-side terminals', 'Agent list row': SIDE,
  'Read-only agent row': SIDE + ', marked Read only',
  'Agent states': 'Needs you, Working, Idle, Stopped, Failed, and Unreachable while its computer is offline. Shell wait shows as Working; SSH-only is the computer\'s state',
  'Runtime logos': 'Left of every agent row and header: neutral CC or CX glyph, since neither logo is allowed without approval',
  'Subagent and shell icons': DET, 'State tallies': cut('counts per state are noise beside the Needs you count'),
  'Folder / rig colour rule': cut(NOISE), 'Host colour': cut('the computer name is clearer than a colour you have to learn'),
  'Usage panel': 'Settings, Usage',
 }),
 'First run': ('First run, unchanged', {}),
 'Keyboard shortcuts and Mac menu bar': (KEEP, {}),
 'Agent screen: header, switching, menus': (MORE, {
  'Terminal / Chat switch': 'Agent header (phone adds Changes)', 'Header identity': 'Agent header',
  'Branch chip with worktree': CHG, 'Usage limit line': 'Agent header', 'Context bar and %': DET + ' and the team page',
  'Rig agent tabs': cut(TWICE), 'Swipe between rig agents': CHAT, 'Rig bar over the chat': cut('the header names the team'),
  'Info button': 'Agent, More, Details', 'Double-click to tiles': TEAM + ', Open terminals side by side',
  'Worktree chip': 'Branch name in Changes and New',
 }),
 'Chat: reading the conversation': (CHAT, {}),
 'Chat: git, session chips, processes': (CHG, {
  'Git line': 'Agent header, a row of git chips; a chip opens Changes', 'Folder status sheet': CHG, 'Subagents chip': DET, 'Shells chip': DET,
  'Running processes sheet': DET, 'Stop a shell or monitor': DET,
 }),
 'Chat: writing and sending': (CHAT + ', composer', {}),
 'Answering permissions and questions': ('Request card (Needs you and Chat)', {
  'Permission mode sheet': 'Composer, permission mode', 'Apply mode': 'Composer, permission mode',
  'Relaunch in mode': 'Composer, permission mode',
 }),
 'Terminal': (TERM, {'State frame': cut('the answer bar under the terminal already says it is waiting')}),
 'Side panels (files, images, artifacts, running)': (CHG, {
  'Panel chips': cut('Changes is a visible tab; no second way in'), 'Panels sheet': CHG,
  'Side dock': 'Mac side panel, Changes or Details, closed until asked for', 'Dock Info tab': DET, 'Subagents list': DET,
  'Tile media counts': cut('counts on a small tile are not actionable'),
 }),
 'Viewers': ('Viewers, unchanged', {}),
 'Agent details': (DET, {}),
 'Agents outside a rig': (DET, {
  'Not-in-a-rig list': SIDE + ', listed under the project', 'Agent screen': 'The same agent screen as every agent',
  'Answer permission': 'Request card', 'Rename': MORE, 'Kill agent / Remove from list': MORE,
  'Adopt into a rig': 'Agent, More, Add to a team',
 }),
 'Rig page: header, rig actions, navigation': (TMORE, {
  'Rig page with tabs': 'One scrolling team page: Agents, Tasks, Code, Team messages',
  'Tiles / details toggle': TEAM + ', Open terminals side by side', 'Rig title': TEAM, 'Rig subline': TEAM,
  'Branch summary': TEAM + ', Code', 'PR link': TEAM + ', Code',
  'Header action buttons': TEAM + ': side-by-side, Stop, More', 'Phone rig sheet': TMORE,
  'Open rig / Open worktree': 'Open on the team heading (a click on the heading collapses it)', 'Show all / Show active only / Fold': cut('no three-state fold'),
  'Restore rig': TEAM + ', Start again (stopped team)', 'Stop rig + confirm': TEAM + ', Stop team',
  'Danger zone': cut('Stop and Delete live once, in the header and More'),
  'Restore all stopped rigs': COMP, 'Busy bar and error banner': KEEP, 'Pull to refresh and live updates': KEEP,
 }),
 'Rig page: Agents and Graph tabs, agent menu and seat sheet': (DET, {
  'Stopped panel': TEAM, 'Starting card': TEAM, 'Agent list by pod': TEAM + ', Agents (lead first, no pod bands)',
  'Open agent': TEAM, 'Failed seat Retry': TEAM, 'Nested subagents': DET, 'Nested shells/monitors': DET,
  'Work preview': TEAM + ', Tasks', 'Activity': cut('an event log of OpenRig internals; Tasks and Team messages show what happened'),
  'Usage': 'Team page, More, Usage', 'Seat graph': TMORE + ', Show graph',
  'Graph legend': 'With the graph', 'Add to queue': 'Team page, Add task', 'Edit this seat in the spec': MORE,
  'Answer from seat sheet: permission': 'Request card', 'Answer from seat sheet: question': 'Request card',
 }),
 'Work, Code, Progress, Room, Reminders, Shells': (TEAM, {
  'Work tab (narrow)': TEAM + ', Tasks', 'Work screen: Queue': TEAM + ', Tasks, See all',
  'Work screen: Handoffs': TEAM + ', Team messages', 'Handoff detail': 'Task detail', 'Open destination agent': 'Task detail',
  'Reassign': 'Task detail (now on phone too)', 'Mark done': 'Task detail (now on phone too)',
  'Snapshot line': TMORE, 'Code card': TEAM + ', Code', 'Changed files with inline diff': TEAM + ', Code, See changes',
  'Made by the rig': TEAM + ', Code, See changes', 'Mission checklists': TEAM + ', Progress (only when the files exist)',
  'Slices': TEAM + ', Progress (only when the files exist)', 'Rig messages': TEAM + ', Team messages',
  'Message all': TEAM + ', Send to everyone', 'Room': TEAM + ', Team messages', 'Reminders list': TMORE,
  'New reminder': TMORE, 'Agent shells page': DET,
 }),
 'Project page, project actions, files, project shells': (PROJ, {
  'Project page': 'One scrolling page: Teams and agents, Branches, Team files, Files',
  'Needs you': cut('Needs you is its own screen'), 'Running counts': cut('the list below it is the count'),
  'Agents list': PROJ + ', Teams and agents', 'By-worktree cards': PROJ + ', Branches',
  'Project menu: open and view': cut('no three-state fold; click the heading to open'),
  'Shell menu': 'Terminal row menu',
 }),
 'Worktree page': (PROJ + ', branch row (expands)', {
  'Worktree page': cut('a branch row that expands holds the same content'),
 }),
 'New, launch, folders': (NEW, {
  'Location picker': NEW + ": Computer field, then that computer's project folders",
  'New agent sheet': NEW + ' (one form on Mac and phone; model and mode under Options)',
  'One-click new agent': cut('one New form everywhere, prefilled, so it is still two clicks'),
 }),
 'Spec viewer and editor': (FILE, {
  'Spec graph': FILE + ', More, Show graph', 'Spec summary': FILE,
  'Rig fields': cut('edit the YAML; a form for every OpenRig option is the largest source of internals'),
  'Culture file': FILE + ', edit as text', 'Rig options': cut('edit the YAML'), 'Departments': cut('edit the YAML'),
  'Roles: basics': cut('edit the YAML'), 'Roles: permissions': cut('edit the YAML'),
  'Roles: More options': cut('edit the YAML'), 'Relationships': cut('edit the YAML'),
 }),
 'Settings screen ("Hosts and settings")': (SET, {
  'Host row': SET + ', Computers', 'Pinned folders count': cut('a read-only number nobody acts on'),
  'Appearance': SET + ' (default stays Dark; System and Light remain)', 'Open agents on': SET + ' (default becomes Chat)',
  'Debug overlay switch': ADV,
 }),
 'Host editor': (COMP, {
  'Colour swatches': cut('no computer colours'), 'Custom colour picker': cut('no computer colours'),
  'Machines this daemon can reach': COMP + ', Advanced', 'SSH log': COMP + ', Advanced',
 }),
 'Machine registry, SSH log, host actions': (COMP + ', Advanced', {}),
 'Debug overlay': (ADV, {}),
 'Links and notifications': ('Notifications, unchanged', {}),
 'Live Activity, home-screen widgets, system integration': ('Lock screen and widgets, unchanged', {}),
}

errors = []
for name, (_, special) in P.items():
    have = {f for s, f in rows if s == name}
    errors += [f'no row "{k}" in "{name}"' for k in special if k not in have]
errors += [f'no mapping for section "{s}"' for s in {s for s, _ in rows} - set(P)]
if errors:
    sys.exit('\n'.join(errors))

out = ['# Where every feature goes', '',
       'Generated by `placement.py` from `../redesign-features-inventory-2026-12-08.md`. "CUT" rows say why.', '']
cuts, last = [], None
for s, f in rows:
    default, special = P[s]
    place = special.get(f, default)
    if s != last:
        out += ['', f'## {s}', '', '| Feature | Goes to |', '|---|---|']
        last = s
    out.append(f'| {f} | {place} |')
    if place.startswith('CUT: '):
        cuts.append((f, place[5:]))
(here / 'placement.md').write_text('\n'.join(out) + '\n')
print(len(rows), 'rows,', len(cuts), 'cut')
for c in cuts:
    print(f'| {c[0]} | {c[1]} |')
