"""Renders mockups.html to PNGs with headless Chrome, then samples each text run's contrast from the pixels.
Run: python3 render.py   (exits 1 if any text is under 4.5:1 or any status dot under 3:1)
`python3 render.py mono` renders only the dark monospaced-font samples, into samples-mono/."""
import collections, json, pathlib, re, subprocess, sys, tempfile
from PIL import Image

here = pathlib.Path(__file__).resolve().parent
chrome = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
screens = ['m_needs', 'm_agent', 'm_team', 'm_new', 'p_needs', 'p_agents', 'p_agent', 'p_term', 'p_changes', 'p_team', 'p_new',
           'm_project', 'm_settings', 'p_project', 'p_settings']


def lum(c):
    f = lambda v: v / 12.92 if v <= .03928 else ((v + .055) / 1.055) ** 2.4
    r, g, b = (f(x / 255) for x in c[:3])
    return .2126 * r + .7152 * g + .0722 * b


def ratio(a, b):
    hi, lo = sorted((lum(a), lum(b)), reverse=True)
    return (hi + .05) / (lo + .05)


mono = sys.argv[1:] == ['mono']
themes, suffix, folder = ('dark', 'light'), '', here
if mono:
    screens, themes, suffix, folder = ['m_needs', 'm_new', 'p_agents'], ('dark',), '-mono', here / 'samples-mono'
    folder.mkdir(exist_ok=True)
low, worst = [], {}
with tempfile.TemporaryDirectory() as profile:
    for name in screens:
        for theme in themes:
            w, h = (390, 844) if name[0] == 'p' else (1280, 800)
            out = folder / f'{name}-{theme}{suffix}.png'
            args = [chrome, '--headless=new', '--disable-gpu', '--hide-scrollbars', f'--user-data-dir={profile}',
                    '--allow-file-access-from-files', '--force-device-scale-factor=2', '--virtual-time-budget=3000',
                    f'--window-size={max(w, 500)},{h + 100}']
            url = f'{(here / "mockups.html").as_uri()}#{name}-{theme}{suffix}'
            subprocess.run(args + [f'--screenshot={out}', url], check=True, capture_output=True, timeout=60)
            dom = subprocess.run(args + ['--dump-dom', url], check=True, capture_output=True, text=True, timeout=60).stdout
            im = Image.open(out).convert('RGB').crop((0, 0, w * 2, h * 2))
            for text, x, y, bw, bh in json.loads(re.search(r'id="rects">(.*?)</script>', dom, re.S).group(1)):
                if text.startswith('(cut off)'):
                    print(name, theme, text)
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
                dot = text.startswith('(status dot)')
                key = 'status dot' if dot else 'text'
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
