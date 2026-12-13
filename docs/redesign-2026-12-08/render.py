"""Renders mockups.html to PNGs with headless Chrome, then samples each text run's contrast from the pixels.
Run: python3 render.py   (exits 1 if any text is under 4.5:1, any status or git icon under 3:1, or text is under 8 px from the side of its box)"""
import collections, json, pathlib, re, subprocess, sys, tempfile
from PIL import Image

here = pathlib.Path(__file__).resolve().parent
chrome = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
screens = ['m_needs', 'm_agent', 'm_team', 'm_new', 'p_needs', 'p_agents', 'p_agent', 'p_term', 'p_changes', 'p_team', 'p_new',
           'm_project', 'm_settings', 'p_project', 'p_settings',
           'm_changes', 'm_collapsed', 'm_accounts', 'p_collapsed', 'p_accounts', 's_status', 'm_hover', 's_git',
           'm_questions', 'm_questions_empty', 'p_questions', 'p_questions_details', 'p_questions_chat',
           'm_board', 'm_board_card', 'p_board', 'p_board_empty']
screens = sys.argv[1:] or screens  # python3 render.py m_questions p_questions: only those


def lum(c):
    f = lambda v: v / 12.92 if v <= .03928 else ((v + .055) / 1.055) ** 2.4
    r, g, b = (f(x / 255) for x in c[:3])
    return .2126 * r + .7152 * g + .0722 * b


def ratio(a, b):
    hi, lo = sorted((lum(a), lum(b)), reverse=True)
    return (hi + .05) / (lo + .05)


low, worst = [], {}
with tempfile.TemporaryDirectory() as profile:
    for name in screens:
        for theme in ('dark', 'light'):
            w, h = {'p': (390, 844), 'm': (1280, 800), 's': (640, 100)}[name[0]]
            out = here / f'{name}-{theme}.png'
            args = [chrome, '--headless=new', '--disable-gpu', '--hide-scrollbars', f'--user-data-dir={profile}',
                    '--allow-file-access-from-files', '--force-device-scale-factor=2', '--virtual-time-budget=3000',
                    f'--window-size={max(w, 500)},{h + 100}']
            url = f'{(here / "mockups.html").as_uri()}#{name}-{theme}'
            subprocess.run(args + [f'--screenshot={out}', url], check=True, capture_output=True, timeout=60)
            dom = subprocess.run(args + ['--dump-dom', url], check=True, capture_output=True, text=True, timeout=60).stdout
            im = Image.open(out).convert('RGB').crop((0, 0, w * 2, h * 2))
            for text, x, y, bw, bh in json.loads(re.search(r'id="rects">(.*?)</script>', dom, re.S).group(1)):
                if text.startswith(('(cut off)', '(below fold)', '(inset')):
                    print(name, theme, text)
                    if text.startswith('(inset'):
                        low.append((name, theme, text, 'too close to an edge'))
                    continue
                box = (int(x * 2), int(y * 2), int((x + bw) * 2), int((y + bh) * 2))
                if box[3] > h * 2 or box[2] > w * 2:
                    low.append((name, theme, text, 'clipped'))
                    continue
                if box[2] <= box[0] or box[3] <= box[1]:
                    continue
                px = collections.Counter(im.crop(box).getdata())
                bg = px.most_common(1)[0][0]
                # the ink is the colour furthest from the background that covers more than a stray pixel
                best = max((ratio(c, bg) for c, n in px.items() if n >= 3), default=1)
                dot = text.startswith('(icon)')
                key = 'icon' if dot else 'text'
                worst[key, theme] = min(best, worst.get((key, theme), 99))
                if best < (3 if dot else 4.5):
                    low.append((name, theme, text, round(best, 2)))
            im.save(out, optimize=True)
            print(out.name)
for row in low:
    print('LOW', *row)
for key, value in sorted(worst.items()):
    print('lowest', *key, round(value, 2))
print(len(low), 'problems')
sys.exit(1 if low else 0)
