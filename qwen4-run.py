#!/usr/bin/env python3
# qwen4-run.py - the Ubuntu version of qwen4-run.ps1: set up Basalt on this PC, pick a model, serve it, and open
# Claude Code, Hermes, OpenCode or a web chat on it.
#
# You need: Ubuntu 24.04 or newer, an NVIDIA RTX 50-series (Blackwell) card, about 40 GB of free disk for the recommended
# model, and ideally 32 GB of RAM or more. If this PC also has Windows with the model on it, setup can use that one.
# Setup installs everything else: NVIDIA's driver (if missing), Basalt, its Python packages and NVIDIA's CUDA 13 libraries
# (kept in one folder), the model, and if you like Claude Code, Hermes, OpenCode and Tailscale.
#
# First run, in a terminal in the folder you saved this file in:
#   python3 qwen4-run.py
# Setup then adds these to your apps and your desktop; use them afterwards: "Basalt" (asks what to open), "Claude Code +
# Basalt", "Hermes + Basalt", "OpenCode + Basalt", "OpenCode Web + Basalt", "Basalt Chat" and "Basalt Settings".
VERSION = '2027.01.01.2'
HELP = '''
  python3 qwen4-run.py          first run: setup. Later runs: pick what to open

  --claude                      Claude Code, Qwen checks each command
  --skip-permissions            Claude Code that never asks (the Qwen check stays on)
  --manual                      Claude Code that asks before commands (no Qwen check)
  --hermes                      Hermes Agent; add --skip-permissions and it never asks
  --opencode                    OpenCode, asks first; add --skip-permissions and it never asks
  --opencode-web                OpenCode as a web page; add --skip-permissions to always allow
  --opencode-phone              OpenCode for its phone app, through Tailscale: shows the QR code; add --skip-permissions to always allow
  --hermes-remote               Hermes for Hermes Light or Hermes Desktop on your other computers, through Tailscale
  --web                         Basalt's own chat page in the browser

  --settings                    change the defaults or the API key
  --status                      what is installed and running
  --stop                        stop Basalt and free the graphics card
  --setup                       run the setup again (new API key, network access, another model)
  --update                      install the newest Basalt

Anything after these goes to claude, hermes chat or opencode, for example:
  python3 qwen4-run.py --claude --continue
'''
import sys
if sys.platform != 'linux':
    sys.exit('This is the Ubuntu version. On Windows, use qwen4-run.ps1.')
if sys.version_info < (3, 12):
    sys.exit('This needs Ubuntu 24.04 or newer (Python 3.12 or newer). Basalt does not start on older versions either.')

import base64, contextlib, getpass, hashlib, json, os, platform, re, secrets, select, shlex, shutil, signal, socket
import subprocess, tarfile, termios, textwrap, time, tty, urllib.error, urllib.request, uuid
from pathlib import Path
try:
    import readline  # noqa: F401  (typed lines can be edited with the arrow keys)
except ImportError:
    pass

# --- Places ----------------------------------------------------------------------------------------------------------
# Everything lives in one Qwen4-Runner folder; the first run asks where to make it (choose_root).
APP = 'Qwen4-Runner'
HOME = Path.home()
SELF = Path(__file__).resolve()
POINTER = HOME / '.qwen4-runner'    # one line: where the Qwen4-Runner folder is
ALIAS = 'basalt'
ROOT = None                         # set in main()


def F(name):                        # a file in the Qwen4-Runner folder
    return ROOT / name


def own_folder(d):                  # made by this Ubuntu version? (a folder of the Windows version has a settings.json too)
    try:
        return json.loads((d / 'settings.json').read_text('utf-8')).get('system') == 'linux'
    except (OSError, ValueError, AttributeError):
        return False


def find_root():
    if own_folder(SELF.parent):
        return SELF.parent
    try:
        p = Path(POINTER.read_text('utf-8').strip())
    except (OSError, ValueError):
        return None
    return p if p.is_absolute() and own_folder(p) else None


# --- Models ------------------------------------------------------------------------------------------------------------
# Models that fit an 8 GB Blackwell card with the rest in RAM. Shown when you want to download one.
CATALOG = [
    dict(name='Qwen4 35B A3B abliterated, NVFP4', note='recommended', repo='SC117/Qwen4-35B-A3B-abliterated-Basalt',
         file='Qwen4-35B-A3B-abliterated-NVFP4.basalt', gb=34.4, sha='75c5399dafda59944137ffc470882b0e9fb006957697ee32deadefb84ed36edf'),
    dict(name='Qwen4 35B A3B abliterated, IQ3_XXS', note='smaller, uses less RAM', repo='raghualgt/Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-abliterated-Basalt',
         file='Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-abliterated.basalt', gb=30.0, sha='99aab867907b4c5de44379e5889889e05c422881235f152a55afebac7f2c737e'),
    dict(name='Qwen4 35B A3B, STQ', note='made for 8 GB cards', repo='florian862-art/Qwen4-35B-A3B-STQ-Basalt',
         file='Qwen4-35B-A3B-STQ-2.500bpw-8GB.basalt', gb=24.7, sha=''),
    dict(name='Gemma 4 26B A4B', note='', repo='jesdga/Gemma-4-Basalt', file='Gemma-4-26B-A4B-it-NVFP4-F8.basalt', gb=17.2, sha=''),
]
K, M = 1024, 1024 * 1024


def context_choices(file):          # Qwen4 packs go up to 1M; the other models stop at 256K
    return [64 * K, 128 * K, 256 * K] + ([512 * K, M] if re.search(r'Qwen4-35B-A3B|Flash-Next', file) else [])


def has_dflash2(path):              # does the pack carry a DFlash 2 drafter? (its header names the sections)
    try:
        with open(path, 'rb') as f:
            return b'dflash2' in f.read(65536)
    except OSError:
        return False


def pack_flags(path):               # Basalt's settings per pack; nvfp4 keeps a 256K context small enough for an 8 GB card
    f = path.name
    if re.search(r'Qwen4-35B-A3B-(GSQ-RCO|abliterated-NVFP4)', f):
        if has_dflash2(path):
            return {'kv': 'nvfp4', 'drafter': 'dflash2', 'ple-io': 'direct', 'checkpoint-pool-mib': 1024}
        return {'kv': 'nvfp4', 'drafter': 'mtp', 'spec': 4, 'ple-io': 'direct', 'checkpoint-pool-mib': 1024}
    if 'Qwen4-35B-A3B-STQ' in f:
        return {'kv': 'nvfp4', 'drafter': 'mtp', 'ple-io': 'direct'}
    if 'Gemma-4' in f:
        return {'kv': 'fp8'}
    if re.search(r'Qwen4-35B-A3B|Qwen3\.6|Qwen3\.8-27B|Flash-Next', f):
        return {'kv': 'int8'}
    return {}


# --- The look --------------------------------------------------------------------------------------------------------
# Every screen is drawn with these few functions. Output that goes into a file or a pipe gets plain text.
for stream in (sys.stdout, sys.stderr):
    with contextlib.suppress(AttributeError, ValueError):
        stream.reconfigure(encoding='utf-8', errors='replace', line_buffering=True)
BRAND, ON = 'Qwen4', 'on Basalt'
RGB, RGB2 = (150, 140, 255), (60, 180, 210)     # the accent colour and the end of the line's fade
FANCY = sys.stdin.isatty() and sys.stdout.isatty() and os.environ.get('TERM', 'dumb') != 'dumb' and not os.environ.get('NO_COLOR')
OWN_WINDOW = bool(os.environ.get('QWEN4_WINDOW'))   # started from an app icon: the window closes when this ends
E = '\x1b'
SEL, UP, DOWN, IN, DOT, BAR, LINE, THIN, TICK, CROSS, MORE, TOP, END, LOGO = '❯', '↑', '↓', '›', '·', '│', '━', '─', '✓', '✕', '…', '┌', '└', '◆'


class Look:
    info = None         # right side of the header: version and card
    shown = False       # is there a header?
    fresh = False       # nothing under the header yet: a menu needs no empty line above it
    trail = []          # the choices made so far, to draw them again after the window is resized


def rgb(color, back=False):
    return ('48' if back else '38') + ';2;' + ';'.join(str(int(x)) for x in color)


def paint(text, style):
    if not FANCY or not text or not style:
        return text
    code = {'accent': rgb(RGB), 'pick': '1;' + rgb(RGB), 'bold': '1', 'dim': '90', 'ok': '32', 'warn': '33', 'bad': '91', 'key': '7',
            # the selected line: its own background, so it reads well on any theme
            'bar': '1;' + rgb([255 - (255 - x) * 0.7 for x in RGB]) + ';' + rgb([18 + x * 0.2 for x in RGB], True)}[style]
    return f'{E}[{code}m{text}{E}[0m'


def term_size():
    try:
        s = os.get_terminal_size(sys.stdout.fileno())
        return (s.columns or 80, s.lines or 24)
    except (OSError, ValueError):
        return (100, 30)


def width():
    return max(40, min(100, term_size()[0] - 3))


def limit(text, w):
    return text if len(text) <= w else '' if w < 2 else text[:w - 1].rstrip() + MORE


def wrap(text, w):
    out = []
    for line in str(text).split('\n'):
        out += textwrap.wrap(line, w, break_on_hyphens=False) or ['']
    return out


def say(text='', kind=''):          # kind: ok = done, go = under way, warn = look at this, bad = failed, dim
    text = str(text)
    if not text.strip():
        print()
        return
    if not FANCY:
        print(text)
        return
    Look.fresh = False
    mark = {'ok': paint(TICK, 'ok'), 'go': paint(IN, 'pick'), 'warn': paint('!', 'warn'), 'bad': paint(CROSS, 'bad')}.get(kind, ' ')
    for line in wrap(text, width() - 4):
        print(f"  {mark} {paint(line, kind if kind in ('dim', 'bad') else '')}")
        mark = ' '


def say_command(text):              # a command to copy: never wrapped, or half of it would be pasted
    print(f"      {paint(text, 'bold')}")


def row(label, value, note=''):     # a finished step:  (tick) Context   64K
    if not FANCY:
        print(f"{label}: {value}{f'  ({note})' if note else ''}")
        return
    room = width() - 16
    v = limit(value, room)
    n = limit(note, room - len(v) - 2) if note else ''
    line = f"  {paint(TICK, 'ok')} {paint(label.ljust(10), 'dim')} {v}{'  ' + paint(n, 'dim') if n else ''}"
    Look.trail.append(line)
    Look.fresh = False
    print(line)


def header_text():
    w, right, left = width(), Look.info or '', f'{BRAND} {ON}'
    if len(left) + len(right) + 6 > w:
        right = ''
    rule = ''
    for i in range(0, w, 2):        # the line fades from one colour to the other
        rule += f"{E}[{rgb([a + (b - a) * i / w for a, b in zip(RGB, RGB2)])}m{LINE * min(2, w - i)}"
    gap = ' ' * max(1, w - 2 - len(left) - len(right))
    return f"\n  {paint(LOGO, 'accent')} {paint(BRAND, 'bold')} {paint(ON, 'dim')}{gap}{paint(right, 'dim')}\n  {rule}{E}[0m\n"


def show_header():                  # a clean window with the name on top
    if not FANCY:
        return
    if Look.info is None:
        parts = [load().get('version') or '']
        card = nvidia_smi('name,memory.total')
        if len(card) == 2 and card[1].isdigit():
            parts.append(f"{re.sub(r'^NVIDIA (GeForce )?', '', card[0])}  {round(int(card[1]) / 1024)} GB")
        Look.info = f'  {DOT}  '.join(p for p in parts if p)
    Look.trail, Look.shown, Look.fresh = [], True, True
    print(f'{E}]0;{BRAND} {ON}\a{E}[2J{E}[H{header_text()}')


def panel(title, rows, note=''):    # rows: (label, value) pairs
    if not FANCY:
        print(f'\n{title}')
        for a, b in rows:
            print(f'  {a}: {b}')
        print(note + '\n' if note else '')
        return
    bar, pad = paint(BAR, 'accent'), 2 + max(len(a) for a, _ in rows)
    print(f"\n  {paint(TOP, 'accent')} {paint(title, 'bold')}\n  {bar}")
    for label, value in rows:
        for line in wrap(value, width() - pad - 5):
            print(f"  {bar}  {paint(label.ljust(pad), 'dim')}{line}")
            label = ''
    if note:
        print(f'  {bar}')
        for line in wrap(note, width() - 5):
            print(f"  {bar}  {paint(line, 'dim')}")
    print(f"  {paint(END, 'accent')}")
    Look.fresh = False


def show_cursor(on):
    if FANCY:
        sys.stdout.write(f"{E}[?25{'h' if on else 'l'}")
        sys.stdout.flush()


def show_keys(*keys):               # keys: (key, what it does) pairs
    if not FANCY:
        print(', '.join(f'{k} = {what}' for k, what in keys))
        return
    print('    ' + '     '.join(f"{paint(f' {k} ', 'key')} {what}" for k, what in keys) + '\n')
    show_cursor(False)


def progress(label, part, right):   # one line that is drawn again and again; end it with progress_done()
    if not FANCY:
        return
    cells = max(8, min(32, width() - 18 - len(right)))
    full = int(cells * min(1.0, max(0.0, part)))
    show_cursor(False)
    sys.stdout.write(f"\r  {paint(IN, 'pick')} {paint(label.ljust(10), 'dim')} {paint(LINE * full, 'accent')}{paint(THIN * (cells - full), 'dim')}  {right}{E}[K")
    sys.stdout.flush()


def progress_done():
    if FANCY:
        sys.stdout.write(f'\r{E}[K')
        show_cursor(True)


def leave(code=0, wait=True):       # ends the script; a window that would close at once waits for Enter first
    show_cursor(True)
    if OWN_WINDOW and wait and sys.stdin.isatty():
        print()
        print(f"    {paint(' Enter ', 'key')} close")
        with contextlib.suppress(EOFError, KeyboardInterrupt):
            input()
    sys.exit(code)


def fail(text):
    progress_done()
    say()
    say(text, 'bad')
    leave(1)


def cancel():
    say('Cancelled.')
    leave(0, wait=False)


# --- Keys, menus and typed answers ------------------------------------------------------------------------------------
@contextlib.contextmanager
def keyboard():                     # keys arrive one by one, without Enter, and are not shown
    fd = sys.stdin.fileno()
    old = termios.tcgetattr(fd)
    try:
        tty.setcbreak(fd, termios.TCSADRAIN)
        yield
    finally:
        termios.tcsetattr(fd, termios.TCSADRAIN, old)


def read_key(wait=None):            # a name (up, down, enter, esc, home, end), a character, 'resize', or '' (nothing useful)
    fd, size, until = sys.stdin.fileno(), term_size(), time.monotonic() + wait if wait else None
    while not select.select([fd], [], [], 0.05)[0]:
        if term_size() != size:
            return 'resize'
        if until and time.monotonic() > until:
            return ''
    b = os.read(fd, 1)
    if not b:
        raise EOFError
    if b == b'\x1b':
        seq = b''
        while len(seq) < 12 and select.select([fd], [], [], 0.05)[0]:
            seq += os.read(fd, 1)
            if len(seq) > 1 and (seq[-1:].isalpha() or seq.endswith(b'~')):
                break
        if not seq:
            return 'esc'
        return {'A': 'up', 'B': 'down', 'H': 'home', 'F': 'end', '1~': 'home', '7~': 'home', '4~': 'end', '8~': 'end'}.get(seq[1:].decode('ascii', 'replace'), '')
    if b in (b'\n', b'\r'):
        return 'enter'
    if b[0] >= 0xC0:
        b += os.read(fd, 3 if b[0] >= 0xF0 else 2 if b[0] >= 0xE0 else 1)
    return b.decode('utf-8', 'replace')


def menu(title, items, default=0, notes=(), heads=None, help=(), plain=None, leave_word='cancel'):
    """Arrow-key selector. Returns the chosen index, or -1 on Esc. It draws in place and clears itself when it is done.
    notes: a grey remark behind each item; heads: {index: group title}; help: one text per item, shown under the list while
    that item is selected; plain: items that are not worth noticing (settings still on their default) keep a grey remark."""
    n, heads = len(items), heads or {}
    sel = max(0, min(default, n - 1))
    notes = [str(x or '') for x in notes] + [''] * (n - len(notes))
    help = [str(x or '') for x in help] + [''] * (n - len(help))
    if not FANCY:                   # no arrow keys here: type a number
        print(f'\n{title}\n')
        for i, item in enumerate(items):
            if heads.get(i):
                print(f'  {heads[i]}')
            print(f"  {i + 1}. {item}{f'  ({notes[i]})' if notes[i] else ''}")
        pick = input(f'Number [{sel + 1}]: ').strip()
        return int(pick) - 1 if pick.isdigit() and 1 <= int(pick) <= n else sel
    col = max(len(x) for x in items)

    def build():
        w, high = width(), max(8, term_size()[1] - 1)
        text_w = min(col, w - 8)
        note_w = w - 8 - text_w - 3
        help_rows = max((len(wrap(h, w - 4)) for h in help if h), default=0)
        top = ['  ' + paint(x, 'bold') for x in wrap(title, w - 2)] + ['']
        foot = ['']
        if help_rows:
            mine = ['    ' + paint(x, 'dim') for x in wrap(help[sel], w - 4)]
            foot += mine + [''] * (help_rows - len(mine)) + ['']
        room = high - len(top) - len(foot) - 1
        for airy in (True, False):  # without the empty lines between groups when the window is low
            body, at = [], 0
            for i, item in enumerate(items):
                if i in heads:
                    if airy and i:
                        body.append('')
                    if heads[i]:
                        body.append('    ' + paint(heads[i], 'accent'))
                num = '' if n > 13 else f'{i + 1}  ' if i < 9 else '0  ' if i == 9 else '   '
                t = limit(item, text_w).ljust(text_w)
                note = limit(notes[i], note_w) if note_w >= 8 else ''
                if i == sel:
                    at = len(body)
                    body.append('  ' + paint(f'{SEL} {num}{t}   {note}'.ljust(w), 'bar'))
                else:
                    body.append(f"    {paint(num, 'dim')}{t}   {note if plain is not None and not plain[i] else paint(note, 'dim')}")
            if len(body) <= room:
                break
            if airy:
                top, foot, room = top[:-1], foot[1:], room + 2
        more = ''
        if len(body) > room:
            room = max(1, room)
            start = max(0, min(at - room // 2, len(body) - room))
            more = f'     {MORE} {len(body) - room} more'
            body = body[start:start + room]
        jump = '' if n > 13 else f"1-{'0' if n >= 10 else n} jump   "
        return top + body + foot + ['    ' + paint(f'{UP}{DOWN} move   {jump}Enter choose   Esc {leave_word}{more}', 'dim')]

    drawn, gapped, wide = 0, not Look.fresh, term_size()[0]

    def erase():
        return '' if not drawn else '\r' + (f'{E}[{drawn - 1}A' if drawn > 1 else '') + f'{E}[J'

    if gapped:
        print()
    try:
        with keyboard():
            show_cursor(False)
            while True:
                lines = build()
                sys.stdout.write(erase() + '\n'.join(lines))
                sys.stdout.flush()
                drawn = len(lines)
                key = read_key()
                if key == 'resize':
                    if term_size()[0] != wide and Look.shown:   # lines were wrapped again: start with a clean window
                        wide, gapped = term_size()[0], bool(Look.trail)
                        print('\n'.join([f'{E}[2J{E}[H{header_text()}'] + Look.trail + ([''] if gapped else [])))
                        drawn = 0
                elif key in ('enter', 'esc'):
                    sys.stdout.write(erase() + (f'{E}[1A' if gapped else ''))
                    return sel if key == 'enter' else -1
                elif key in ('up', 'k'):
                    sel = (sel - 1) % n
                elif key in ('down', 'j'):
                    sel = (sel + 1) % n
                elif key == 'home':
                    sel = 0
                elif key == 'end':
                    sel = n - 1
                elif key.isdigit() and len(key) == 1 and (int(key) or 10) <= n:
                    sel = (int(key) or 10) - 1
    finally:
        show_cursor(True)


def prompt_mark():                  # \1 and \2 tell the line editor that the colour codes take no room
    return f"  \1{E}[1;{rgb(RGB)}m\2{SEL}\1{E}[0m\2 " if FANCY else '> '


def ask(prompt, secret=False):      # one typed line
    say(prompt)
    return (getpass.getpass(f"  {paint(SEL, 'pick')} ") if secret else input(prompt_mark())).strip()


def ask_value(title, now, help, dash, problem):     # a typed setting, with the same in-place look as a menu. dash: what "-" does
    if not FANCY:
        print('\n'.join(x for x in (f'\n{title}, now {now}', help, problem) if x))
        return input(f'New value (Enter = no change, - = {dash}): ').strip()
    w = width()
    lines = ([] if Look.fresh else ['']) + ['  ' + paint(title, 'bold'), '']
    if help:
        lines += ['    ' + paint(x, 'dim') for x in wrap(help, w - 4)] + ['']
    lines += [f"    {paint('Now  ', 'dim')}   {now}", '', f"    {paint(' Enter ', 'key')} keep it     {paint(' - ', 'key')} {dash}", '']
    if problem:
        lines += [f"  {paint('!', 'warn')} {problem}", '']
    print('\n'.join(lines))
    got = input(prompt_mark())
    cols = term_size()[0]           # (a long value takes more than one line)
    used = 1 + (4 + len(got)) // cols + sum(max(1, -(-len(re.sub(r'\x1b\[[\d;]*m', '', x)) // cols)) for x in lines)
    sys.stdout.write(f'{E}[{used}A\r{E}[J')
    return got.strip()


def ask_folder(title, prompt):      # Ubuntu's folder window, or a typed path when that is closed or can't open. '' = nothing chosen
    got = ''
    if FANCY and (os.environ.get('WAYLAND_DISPLAY') or os.environ.get('DISPLAY')) and shutil.which('zenity'):
        say('(a folder window is open; it may be behind this one)', 'dim')
        got = output(['zenity', '--file-selection', '--directory', '--title', title]).rstrip('\n')
    got = got or ask(prompt).strip('"\'')
    return os.path.expanduser(os.path.expandvars(got)) if got else ''


# --- Small helpers ---------------------------------------------------------------------------------------------------
def output(cmd, timeout=None, **more):  # what a command prints, or '' when it fails
    try:
        p = subprocess.run([str(x) for x in cmd], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=timeout, **more)
    except (OSError, subprocess.TimeoutExpired):
        return ''
    return p.stdout.decode('utf-8', 'replace') if p.returncode == 0 else ''


def run(cmd, **more):               # a program that uses this window; Ctrl+C is for the program, not for this script
    old = signal.signal(signal.SIGINT, lambda *_: None)
    tio = termios.tcgetattr(sys.stdin.fileno()) if sys.stdin.isatty() else None
    try:
        return subprocess.call([str(x) for x in cmd], **more)
    except OSError as e:
        say(f'{cmd[0]}: {e.strerror}', 'warn')
        return 127
    finally:
        signal.signal(signal.SIGINT, old)
        if tio:                     # (FLUSH: keys typed for that program must not answer this script's next question)
            termios.tcsetattr(sys.stdin.fileno(), termios.TCSAFLUSH, tio)
        show_cursor(True)


def run_quietly(cmd, **more):       # its output goes to setup.log; the end of it is shown only when it fails
    with open(F('setup.log'), 'ab', buffering=0) as log:
        log.write(f"\n$ {shlex.join(str(x) for x in cmd)}\n".encode())
        start = log.tell()
        code = run(cmd, stdout=log, stderr=log, **more)
    if code:
        for x in F('setup.log').read_bytes()[start:].decode('utf-8', 'replace').splitlines()[-12:]:
            say(x, 'dim')
    return code


def administrator():                # asks for your password when Ubuntu needs it; it then holds for some minutes
    return run(['sudo', 'true']) == 0


def write(path, text, private=False):   # all or nothing: a crash can't leave half a file
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(path.name + '.new')
    with os.fdopen(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600 if private else 0o644), 'w', encoding='utf-8') as f:
        f.write(text)
    os.replace(tmp, path)


def web(url, body=None, headers=None, timeout=10):      # the JSON a server answers; raises OSError or ValueError
    data = None if body is None else json.dumps(body).encode()
    r = urllib.request.Request(url, data, {'User-Agent': 'qwen4-run', 'Content-Type': 'application/json', **(headers or {})})
    with urllib.request.urlopen(r, timeout=timeout) as a:
        return json.loads(a.read().decode('utf-8'))


def http_code(url):                 # 401 = a page that asks for its password; 0 = nothing there
    try:
        with urllib.request.urlopen(url, timeout=4) as a:
            return a.status
    except urllib.error.HTTPError as e:
        return e.code
    except (OSError, ValueError):
        return 0


def numbers(text):                  # '615.71.09' -> (615, 71, 9)
    return tuple(int(x) for x in re.findall(r'\d+', text or '')[:4])


def gb(n):
    return n / 1e9


def free_gb(path):                  # free space where a folder is, or will be
    p = Path(path)
    while not p.exists() and p != p.parent:
        p = p.parent
    try:
        return round(gb(shutil.disk_usage(p).free), 1)
    except OSError:
        return None


def download(url, dest, label, sha=''):
    dest.parent.mkdir(parents=True, exist_ok=True)
    for attempt in range(3):
        h, got, total, shown = hashlib.sha256(), 0, 0, 0
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers={'User-Agent': 'qwen4-run'}), timeout=60) as r, open(dest, 'wb') as f:
                total = int(r.headers.get('Content-Length') or 0)
                while chunk := r.read(1 << 18):
                    f.write(chunk)
                    h.update(chunk)
                    got += len(chunk)
                    if time.monotonic() - shown > 0.1:
                        shown = time.monotonic()
                        progress('Download', got / total if total else 0, f'{got / 1e6:.0f} of {total / 1e6:.0f} MB  {label}')
            if total and got != total:
                raise OSError('the connection was cut')
            progress_done()
            if sha and h.hexdigest() != sha:
                raise OSError('the file is damaged')
            return dest
        except OSError as e:
            progress_done()
            if attempt == 2:
                fail(f'Downloading {label} failed ({getattr(e, "reason", None) or e}). Check the internet connection and run this script again.')
            time.sleep(2)


def unpack(archive, into):
    into.mkdir(parents=True, exist_ok=True)
    with tarfile.open(archive) as t:
        t.extractall(into, filter='data')


@contextlib.contextmanager
def workspace():                    # a new, empty folder for a download; gone afterwards
    d = F('downloads') / uuid.uuid4().hex
    d.mkdir(parents=True)
    try:
        yield d
    finally:
        shutil.rmtree(d, ignore_errors=True)
        with contextlib.suppress(OSError):
            d.parent.rmdir()


def confirm_install(what, manual):  # asks before installing something; "No" ends with how to do it by hand
    if menu(f'{what} Install it now?', ['Yes, install it', 'No, I will do it myself']) != 0:
        say('OK. To do it by hand, run this in a terminal, then start this script again:')
        say_command(manual)
        leave(0)


def not_installed(name, manual):
    say(f'{name} did not install (see above). To do it by hand, run this in a terminal, then start this script again:', 'bad')
    say_command(manual)
    leave(1)


def apt(*packages):                 # from Ubuntu itself. Waits when Ubuntu is just updating itself
    if not administrator():
        return False
    run_quietly(['sudo', 'apt-get', 'update', '-qq'])
    return run_quietly(['sudo', 'apt-get', '-o', 'DPkg::Lock::Timeout=600', 'install', '-y', '-qq', *packages]) == 0


# --- Settings: the defaults you can change with --settings (or "Settings" in the first menu) ----------------------------
# Each is stored in settings.json only once you change it. None as a default means "leave it to the model".
def load():
    try:
        s = json.loads(F('settings.json').read_text('utf-8')) if ROOT else {}
        return s if isinstance(s, dict) else {}
    except (OSError, ValueError):
        return {}


def save(name, value):
    s = load()
    s.update({name: value, 'system': 'linux'})
    write(F('settings.json'), json.dumps(s, indent=2), private=True)    # it holds the password of the web page


GROUPS = {'ai': 'AI model', 'harness': 'Harness', 'web': 'Remote access', 'runner': 'Runner'}
DEFS = {}


def define(group, key, label, kind, default=None, **more):
    DEFS[key] = {'group': group, 'key': key, 'label': label, 'kind': kind, 'default': default, 'help': '', 'blank': ''} | more


define('ai', 'defModel', 'Model', 'model', 'last')
define('ai', 'askModel', 'Ask which model at start', 'yesno', True, help='Only asked when you have more than one.')
define('ai', 'defContext', 'Context size', 'choice', 'last', values=['last', 64 * K, 128 * K, 256 * K, 512 * K, M],
       names=['same as last time', '64K', '128K', '256K', '512K', '1M'])
define('ai', 'askContext', 'Ask how much context at start', 'yesno', True)
define('ai', 'autoCompact', 'Auto-compact long chats', 'yesno', True,
       help='Sums up a long chat by itself before the context is full, so it can go on. For Claude Code, OpenCode (its web page too) and Hermes.')
define('ai', 'compactAt', 'Compact when this full (%)', 'number', 95, min=30, max=98, whole=True,
       help='Lower = sooner, which leaves more room for the summary and for big files.')
define('ai', 'thinking', 'Thinking effort', 'choice', None, values=[None, 'none', 'low', 'medium', 'high', 'xhigh', 'max'],
       names=['model default', 'none (fastest)', 'low', 'medium', 'high', 'xhigh', 'max'],
       help='For Claude Code, OpenCode and the web chat. Hermes has its own setting (agent.reasoning_effort in its config).')
define('ai', 'temperature', 'Temperature', 'number', None, min=0, max=2, help='0 = always the likeliest word, higher = more varied.')
define('ai', 'topP', 'Top P', 'number', None, min=0.01, max=1, help='1 = off.')
define('ai', 'topK', 'Top K', 'number', None, min=0, max=1000, whole=True, help='0 = off.')
define('ai', 'minP', 'Min P', 'number', None, min=0, max=1, help='0 = off.')
define('ai', 'repeatPenalty', 'Repetition penalty', 'number', None, min=0.5, max=2, help='1 = off.')
define('ai', 'maxOutput', 'Longest reply (tokens)', 'number', None, min=256, max=M, whole=True, blank='automatic',
       help='For Claude Code and OpenCode, at most half the context. Hermes has its own setting.')
define('ai', 'vision', 'Image input', 'yesno', True)
define('ai', 'drafter', 'Drafter (speeds up replies)', 'choice', 'auto', values=['auto', 'mtp', 'off'],
       names=['best one in the model file', 'built-in MTP', 'off (slowest)'])
define('ai', 'kv', 'Context memory format', 'choice', 'auto', values=['auto', 'nvfp4', 'int8', 'fp16'],
       names=['best for the model', 'nvfp4 (smallest)', 'int8', 'fp16 (most exact, most memory)'],
       help='If Basalt will not start after a change here, set it back to the first choice.')

define('harness', 'defHarness', 'Harness', 'choice', 'last',
       values=['last', 'guard', 'skip', 'manual', 'hermes', 'hermes-yolo', 'hermes-remote', 'opencode', 'opencode-yolo', 'opencode-web', 'opencode-web-yolo', 'opencode-phone', 'web'],
       names=['same as last time', 'Claude Code, Qwen checks commands', 'Claude Code, never asks', 'Claude Code, asks you', 'Hermes Agent', 'Hermes Agent, --yolo', 'Hermes for your other computers',
              'OpenCode, asks you', 'OpenCode, never asks', 'OpenCode web page', 'OpenCode web page, always allow', 'OpenCode phone app', 'web chat'])
define('harness', 'askHarness', 'Ask which harness at start', 'yesno', True, help='The "Basalt" icon only; the others always open their own harness.')
define('harness', 'workDir', 'Work folder', 'folder', None, blank='Documents/Claude-work')
define('harness', 'claudeArgs', 'Extra Claude Code options', 'text', None, blank='none', help='Added to every launch, for example: --verbose')
define('harness', 'hermesArgs', 'Extra Hermes options', 'text', None, blank='none', help='Added to every "hermes chat".')
define('harness', 'opencodeArgs', 'Extra OpenCode options', 'text', None, blank='none')
define('harness', 'afterClose', 'When the harness closes', 'choice', 'ask', values=['ask', 'stop', 'keep'],
       names=['ask me', 'stop Basalt (frees the GPU)', 'keep Basalt running'])

define('web', 'webPassword', 'Password', 'text', None, blank='made at the first start',
       help='For the web page (user name "opencode") and for Hermes on your other computers (user name "hermes"). Whoever has it and can reach this PC can run commands on it.')
define('web', 'webAsk', 'Ask before commands and changes', 'yesno', True,
       help='For the web page and the phone app; the questions appear there. The mode "Web page, always allow" never asks, whatever you pick here.')
define('web', 'webLocalOnly', 'Only the model on this PC', 'yesno', True,
       help="For the web page and the phone app. No = they also offer OpenCode's own cloud models. What you write to those leaves this PC.")
define('web', 'webTailscale', 'Open it to my Tailscale devices', 'yesno', True,
       help='Only while the page is running, and only to devices on your own Tailscale network. No = this PC only.')
define('web', 'webPort', 'Port of the page', 'number', 4096, min=1024, max=65535, whole=True, help='Change it only if another program already uses 4096.')
define('web', 'phoneVia', 'How the phone app connects', 'choice', 'tailscale', values=['tailscale', 'tunnel'], names=['Tailscale (only your own devices)', 'OpenTunnel (opencode pair --remote)'],
       help='Both work from anywhere. Tailscale needs its app on the phone. OpenTunnel does not, but it puts OpenCode on the internet, behind a password.')
define('web', 'phonePort', 'Port for the phone app', 'number', 4097, min=1024, max=65535, whole=True, help='Change it only if another program already uses 4097.')
define('web', 'hermesPort', 'Port for Hermes', 'number', 9120, min=1024, max=65534, whole=True, help='For Hermes Light on your other computers. The next port after it is used too, on this PC only.')

define('runner', 'port', 'Port', 'number', 8080, min=1024, max=65535, whole=True)
define('runner', 'network', 'Let other devices use it', 'yesno', False, help="They need the API key. If you turned on Ubuntu's firewall (ufw), it must allow the port.")
define('runner', 'apiKey', 'API key', 'key',    # kept in api-key.txt, not in settings.json
       help='The programs opened from here get it by themselves; other devices need it typed in. A long one is harder to guess.')
define('runner', 'idleMinutes', 'Unload when idle (minutes)', 'number', None, min=1, max=1440, whole=True, blank='never',
       help='Frees the GPU after this long without requests; the next one loads the model again.')
define('runner', 'modelsDir', 'Models folder', 'folder', None, blank="LM Studio's, or models in the Qwen4-Runner folder")
define('runner', 'serverArgs', 'Extra Basalt options', 'text', None, blank='none',
       help='For "basalt serve", for example: --answer-room 2048. A wrong one stops Basalt from starting.')


def setting(key):
    v = load().get(key)
    return DEFS[key]['default'] if v is None or v == '' else v


def format_setting(d):
    v = setting(d['key'])
    if d['kind'] == 'yesno':
        return 'yes' if v else 'no'
    if d['kind'] == 'choice' and v in d['values']:
        return d['names'][d['values'].index(v)]
    if d['kind'] == 'model':
        return 'same as last time' if v == 'last' else Path(v).stem
    if d['kind'] == 'key':
        k = api_key()
        return 'not set' if not k else f'ends in {k[-4:]}' if len(k) >= 12 else 'set'
    return str(v) if v is not None else d['blank'] or 'model default'


def edit_setting(d):
    title = f"Settings  {IN}  {GROUPS[d['group']]}  {IN}  {d['label']}"
    now = setting(d['key'])
    if d['kind'] in ('yesno', 'choice', 'model'):
        values, names = {'yesno': lambda: ([True, False], ['Yes', 'No']), 'choice': lambda: (d['values'], d['names']),
                         'model': lambda: (['last'] + [str(p) for p in find_packs()], ['same as last time'] + [p.stem for p in find_packs()])}[d['kind']]()
        i = menu(title, names, values.index(now) if now in values else 0, help=[d['help']] * len(names), leave_word='back')
        if i >= 0:
            save(d['key'], values[i])
        return
    is_key = d['kind'] == 'key'
    dash = 'make a new one' if is_key else f"default ({d['blank'] or ('model default' if d['default'] is None else d['default'])})"
    problem = ''
    while True:
        # the list shows only the end of the key, this screen all of it
        got = ask_value(title, is_key and api_key() or format_setting(d), d['help'], dash, problem)
        if not got:
            return
        if is_key:
            problem = '' if got == '-' else key_problem(got)
            if problem:
                continue
            return save_api_key(new_api_key() if got == '-' else got)
        if got == '-':
            return save(d['key'], None)
        if d['kind'] == 'number':
            try:
                n = float(got.replace(',', '.'))
            except ValueError:
                n = float('nan')
            if not d['min'] <= n <= d['max'] or (d.get('whole') and n != int(n)):   # (nan is never in between)
                problem = f"Type a {'whole ' if d.get('whole') else ''}number from {d['min']} to {d['max']}."
                continue
            return save(d['key'], int(n) if d.get('whole') or n == int(n) else n)
        if d['kind'] == 'folder':
            got = os.path.expanduser(os.path.expandvars(got.strip('"\'')))
            if not os.path.isabs(got):
                problem = f'Type a full folder path, for example {HOME}/Work.'
                continue
        return save(d['key'], got)


def edit_settings():
    at, groups = 0, list(GROUPS)
    about = {'ai': 'model, context size, auto-compact, thinking', 'harness': 'which one opens, work folder, extra options',
             'web': 'password, permissions, Tailscale', 'runner': 'port, other devices, API key, models folder'}
    while True:
        i = menu('Settings', [GROUPS[g] for g in groups] + ['Reset everything', 'Done'], at,
                 notes=[about[g] for g in groups] + ['back to the defaults; your API key and models stay'], heads={len(groups): ''}, leave_word='back')
        if i < 0 or i == len(groups) + 1:
            return
        if i == len(groups):
            if menu('Put all settings back to the defaults?', ['No', 'Yes, reset them'], help=['Your API key, models and models folder stay.'] * 2, leave_word='back') == 1:
                for key in DEFS:
                    if key != 'modelsDir' and load().get(key) is not None:
                        save(key, False if key == 'network' else None)
                say('Everything is back to the defaults.', 'ok')
            continue
        at, spot = i, 0
        defs = [d for d in DEFS.values() if d['group'] == groups[i]]
        while True:
            s = load()
            r = menu(f'Settings  {IN}  {GROUPS[groups[i]]}', [d['label'] for d in defs] + ['Back'], spot, notes=[format_setting(d) for d in defs],
                     help=[d['help'] for d in defs], plain=[s.get(d['key']) in (None, '', d['default']) for d in defs] + [True], heads={len(defs): ''}, leave_word='back')
            if r < 0 or r == len(defs):
                break
            spot = r
            edit_setting(defs[r])


def work_dir():
    if setting('workDir'):
        return Path(setting('workDir'))
    docs = output(['xdg-user-dir', 'DOCUMENTS']).strip()    # the folder may have another name in your language
    return Path(docs if docs and docs != str(HOME) else HOME / 'Documents') / 'Claude-work'


# The API key: Basalt asks every program for it. It has its own file, which Basalt reads when it starts.
def api_key():
    try:
        return F('api-key.txt').read_text('utf-8').split('\n')[0].strip()
    except OSError:
        return ''


def new_api_key():
    return 'bsk-' + secrets.token_hex(24)


def save_api_key(k):
    write(F('api-key.txt'), k, private=True)


def key_problem(k):                 # what is wrong with a typed key, or '': every program must be able to send it
    if re.search(r'[^A-Za-z0-9._~+/=-]', k):
        return 'Use only letters, digits and - _ . ~ + / = (no spaces).'
    if not re.match(r'[A-Za-z0-9]', k):
        return 'Start it with a letter or a digit.'
    return '' if len(k) >= 4 else 'Use at least 4 characters.'


# --- Where models are --------------------------------------------------------------------------------------------------
WINDOWS_TYPES = ('ntfs', 'ntfs3', 'fuseblk', 'ntfsplus', 'exfat')


def mounts():                       # (device, folder, type) of everything that is mounted
    for line in Path('/proc/self/mounts').read_text('utf-8', 'surrogateescape').splitlines():
        dev, where, kind = (re.sub(r'\\([0-7]{3})', lambda m: chr(int(m[1], 8)), x) for x in line.split(' ')[:3])
        yield dev, Path(where), kind


def on_windows(dev, kind):          # a Windows file system (in Ubuntu inside Windows, WSL, the drives are 9p)
    return kind in WINDOWS_TYPES or (kind == '9p' and bool(re.match(r'[A-Za-z]:', dev)))


def file_system(path):              # (device, folder, type) of the drive a path is on
    p = os.path.realpath(path)
    best = ('', Path('/'), '')
    for m in mounts():
        if (p + '/').startswith(str(m[1]).rstrip('/') + '/') and len(str(m[1])) >= len(str(best[1])):
            best = m
    return best


def packs_in(folder):               # every Basalt model in a folder (Muse Glimmer has its own runner)
    out = []
    for at, dirs, files in os.walk(folder):
        for f in files:
            if f.endswith('.basalt') and 'Muse-Glimmer' not in f:
                p = Path(at, f)
                with contextlib.suppress(OSError):
                    if p.stat().st_size > 100e6:
                        out.append(p)
    return out


def lm_studio():                    # LM Studio's models folder, if LM Studio is on this Ubuntu
    with contextlib.suppress(OSError, ValueError, KeyError, TypeError):
        d = Path(json.loads((HOME / '.lmstudio/settings.json').read_text('utf-8'))['downloadsFolder'])
        if d.is_dir():
            return d
    d = HOME / '.lmstudio/models'
    return d if d.is_dir() else None


def models_dir():
    return Path(setting('modelsDir') or lm_studio() or F('models'))


def find_packs():
    out = packs_in(models_dir())
    w = windows_pack()
    if w and w not in out:
        out.append(w)
    return sorted(out, key=lambda p: p.name.lower())


# --- The Windows drive of a PC with both systems ------------------------------------------------------------------------
# Setup can use a model that Windows already has. The drive is only ever read; nothing on it is changed.
def windows_drives():
    return [where for dev, where, kind in mounts() if on_windows(dev, kind)]


def windows_models():               # Basalt models in the usual places of every Windows drive that is open
    drives, out = windows_drives(), {}

    def here(text, drive):          # C:\Users\... as Ubuntu sees it: on the same drive, or on another one
        m = re.match(r'[A-Za-z]:[\\/]*(.*)', str(text or '').strip())
        return next((d / m[1].replace('\\', '/') for d in [drive, *drives] if (d / m[1].replace('\\', '/')).exists()), None) if m else None

    def read(path):
        try:
            return path.read_text('utf-8-sig')
        except (OSError, ValueError):
            return ''

    for drive in drives:
        places = [drive / 'Models', drive / 'models']
        try:
            users = [u for u in (drive / 'Users').iterdir() if u.is_dir()]
        except OSError:
            users = []
        for u in users:
            places.append(u / '.lmstudio/models')
            runners = [u / 'Basalt', u / APP]
            with contextlib.suppress(OSError):
                runners.append(here(read(u / '.qwen4-runner'), drive))      # where the Windows version keeps its folder
            texts = [(u / '.lmstudio/settings.json', 'downloadsFolder')] + [(r / 'settings.json', k) for r in runners if r for k in ('modelsDir', 'lastModel')]
            for f, key in texts:
                with contextlib.suppress(OSError, ValueError, AttributeError):
                    p = here(json.loads(read(f) or '{}').get(key), drive)
                    if p:
                        places.append(p.parent if p.is_file() else p)
        for p in places:
            with contextlib.suppress(OSError):
                for f in packs_in(p):
                    out[os.path.realpath(f)] = f
    return sorted(out.values(), key=lambda p: p.name.lower())


def windows_partitions():           # Windows drives in this PC that Ubuntu has not opened yet
    def flat(items):
        for x in items or []:
            yield x
            yield from flat(x.get('children'))
    with contextlib.suppress(ValueError, AttributeError):
        parts = flat(json.loads(output(['lsblk', '-J', '-b', '-o', 'PATH,FSTYPE,LABEL,UUID,SIZE,MOUNTPOINTS']) or '{}').get('blockdevices'))
        return [p for p in parts if p.get('fstype') == 'ntfs' and p.get('uuid') and not any(p.get('mountpoints') or []) and int(p.get('size') or 0) > 16e9]
    return []


OPENED = []                         # the Windows drives that this run opened


def open_windows(device):           # read-only, as if you clicked the drive in Files; the folder it is in now, or None
    if run(['udisksctl', 'mount', '-b', device, '-o', 'ro'], stdout=subprocess.DEVNULL) != 0:
        return None
    OPENED.append(device)
    real = os.path.realpath(device)
    return next((where for dev, where, _ in mounts() if os.path.realpath(dev) == real), None)


def close_windows():                # leaves the drives as they were
    while OPENED:
        output(['udisksctl', 'unmount', '-b', OPENED.pop()], timeout=60)


def windows_pack(open_it=False):    # the model that is used from the Windows drive, or None
    w = load().get('windowsModel') or {}
    if not w.get('path'):
        return None
    device = f"/dev/disk/by-uuid/{w['uuid']}" if w.get('uuid') else ''
    where = Path(w['drive'])
    if device:
        real = os.path.realpath(device)
        where = next((at for dev, at, _ in mounts() if os.path.realpath(dev) == real), None)
        if not where and open_it and os.path.exists(device):
            say('Opening the Windows drive for the model (Ubuntu may ask for your password)...', 'go')
            where = open_windows(device)
    p = where / w['path'] if where else None
    return p if p and p.is_file() else None


def use_from_windows(p):            # remembers the model by drive and path: the drive can be in another folder next time
    dev, where, _ = file_system(p)
    uid = next((u.name for u in Path('/dev/disk/by-uuid').glob('*') if os.path.realpath(u) == os.path.realpath(dev)), '') if dev.startswith('/dev/') else ''
    save('windowsModel', {'uuid': uid, 'drive': str(where), 'path': str(Path(os.path.realpath(p)).relative_to(os.path.realpath(where)))})
    save('lastModel', str(p))


# --- Setup ---------------------------------------------------------------------------------------------------------------
def choose_root():                  # first run: where to make the Qwen4-Runner folder
    size = "Basalt and NVIDIA's libraries take about 1.5 GB there. The model comes on top; setup asks where it goes."
    i = menu(f'Where should the {APP} folder go?', [str(HOME / APP), 'Somewhere else...'], notes=['recommended', 'pick a folder'], help=[size] * 2)
    if i < 0:
        cancel()
    if i == 0:
        return HOME / APP
    d = ask_folder(f'Choose where to make the {APP} folder', f'Folder to make {APP} in (for example /data)')
    if not d:
        cancel()
    if not os.path.isabs(d):
        fail(f"'{d}' is not a full folder path. Start this script again.")
    dev, _, kind = file_system(d)
    if on_windows(dev, kind) or kind in ('vfat', 'msdos'):
        fail(f"{d} is on a Windows drive, and Ubuntu's programs can't be kept there. Start this script again and pick a folder on your Linux drive. (The model can stay on the Windows drive.)")
    return Path(d) if Path(d).name == APP else Path(d) / APP


def nvidia_smi(query):              # the first card's answers, or [] when the driver does not answer
    exe = shutil.which('nvidia-smi') or '/usr/lib/wsl/lib/nvidia-smi'
    lines = output([exe, f'--query-gpu={query}', '--format=csv,noheader,nounits'], timeout=20).strip().splitlines()
    return [x.strip() for x in lines[0].split(',')] if lines else []


def nvidia_card():                  # is there an NVIDIA card in the PC? (works without a driver)
    for d in Path('/sys/bus/pci/devices').glob('*'):
        with contextlib.suppress(OSError):
            if (d / 'vendor').read_text().strip() == '0x10de' and (d / 'class').read_text().startswith('0x03'):
                return True
    return False


def check_system():
    libc = platform.libc_ver()
    if libc[0] == 'glibc' and numbers(libc[1]) < (2, 38):
        fail('Basalt needs Ubuntu 24.04 or newer. This Ubuntu is older.')
    if platform.machine() not in ('x86_64', 'aarch64'):
        fail(f'Basalt does not run on this kind of processor ({platform.machine()}).')


def ask_restart():
    if menu('Restart the PC now?', ['Restart now', 'Later'],
            help=['When the PC starts, pick Ubuntu again. Then open "Basalt" on your desktop or in your apps: the setup goes on from here.'] * 2) == 0:
        run(['systemctl', 'reboot'])
    leave(0, wait=False)


def install_driver(why):            # Ubuntu's own tool picks the right one for the card
    confirm_install(f'{why} Ubuntu can install the right one; that needs your password and a restart.', 'sudo ubuntu-drivers install')
    say("Installing NVIDIA's driver (a few minutes; it asks for your password)...", 'go')
    have = [x.split()[0] for x in output(['dpkg-query', '-W', '-f', '${Package} ${db:Status-Status}\\n', 'nvidia-driver-*']).splitlines() if x.endswith(' installed')]
    if not apt('ubuntu-drivers-common', *have) or run(['sudo', 'ubuntu-drivers', 'install']) != 0:     # (apt brings one you have up to date)
        not_installed("NVIDIA's driver", 'sudo ubuntu-drivers install')
    say("NVIDIA's driver is installed. It works after a restart.", 'ok')
    ask_restart()


def check_card():
    card = nvidia_smi('name,compute_cap,driver_version')
    if len(card) != 3:
        if not nvidia_card():
            fail('No NVIDIA card found. Basalt needs an NVIDIA RTX 50-series card.')
        if not shutil.which('nvidia-smi'):
            install_driver('Your NVIDIA card has no driver yet.')
        say("NVIDIA's driver is installed, but it isn't running. Usually a restart is all it needs.", 'warn')
        say("If you restarted already, Secure Boot may be blocking the driver: turn that off in the PC's BIOS settings.")
        ask_restart()
    name, cap, driver = card
    if not cap.startswith('12.'):
        fail(f'Basalt only runs on NVIDIA Blackwell cards (RTX 50 series). This PC has: {name}')
    v = numbers(driver)
    if v < (580,):
        install_driver(f"NVIDIA's driver {driver} is too old: Basalt needs 580 or newer.")
    if (615,) <= v < (615, 71, 9):  # (Basalt's own warning, in its docs/platforms.md)
        install_driver(f"NVIDIA's driver {driver} has a bug that makes Basalt repeat itself without end.")


def uv():                           # Astral's uv makes Basalt's Python environment; this is what Basalt's own guide uses
    exe = F('bin/uv')
    if not exe.exists():
        try:
            rel = web('https://api.github.com/repos/astral-sh/uv/releases/latest')
            a = next(a for a in rel['assets'] if a['name'] == f'uv-{platform.machine()}-unknown-linux-gnu.tar.gz')
        except (OSError, ValueError, KeyError, StopIteration):
            fail("GitHub did not answer. Check the internet connection and start this script again.")
        with workspace() as d:
            unpack(download(a['browser_download_url'], d / a['name'], 'uv', (a.get('digest') or '').removeprefix('sha256:')), d / 'x')
            exe.parent.mkdir(parents=True, exist_ok=True)
            shutil.move(next((d / 'x').rglob('uv')), exe)
            exe.chmod(0o755)
    return exe


def uv_env():                       # everything uv needs stays in the Qwen4-Runner folder
    e = {k: v for k, v in os.environ.items() if not k.startswith(('UV_', 'PYTHON')) and k not in ('VIRTUAL_ENV', 'CONDA_PREFIX')}
    return e | {'UV_CACHE_DIR': str(F('cache/uv')), 'UV_PYTHON_INSTALL_DIR': str(F('python')), 'UV_NO_CONFIG': '1', 'HF_HUB_DISABLE_TELEMETRY': '1'}


def app_dir():
    return Path(load().get('app') or '/nonexistent')


def install_basalt(force=False):
    try:
        rel = web('https://api.github.com/repos/jesdga95/basalt/releases/latest')
        arch = {'x86_64': 'x64', 'aarch64': 'arm64'}[platform.machine()]
        a = next((a for a in rel['assets'] if a['name'].endswith(f'-linux-{arch}.tar.gz')), None)
    except (OSError, ValueError, KeyError):
        fail('GitHub did not answer, so Basalt could not be downloaded. Check the internet connection and start this script again.')
    if not a:
        fail(f"The newest Basalt release ({rel['tag_name']}) has no download for Linux.")
    dest = F('app') / a['name'].removesuffix('.tar.gz')
    if force or not (dest / 'bin/basalt').exists():
        with workspace() as d:
            unpack(download(a['browser_download_url'], d / a['name'], f"Basalt {rel['tag_name']}", (a.get('digest') or '').removeprefix('sha256:')), d / 'x')
            exe = next((p for p in (d / 'x').rglob('basalt') if p.is_file() and p.parent.name == 'bin'), None)
            if not exe:
                fail('The download has no bin/basalt in it.')
            shutil.rmtree(dest, ignore_errors=True)
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.move(exe.parent.parent, dest)
    save('app', str(dest))
    save('version', rel['tag_name'])
    for old in F('app').iterdir():  # older versions of Basalt that this script installed
        if old != dest:
            shutil.rmtree(old, ignore_errors=True)
    say(f"Basalt {rel['tag_name']}", 'ok')


def install_python():               # Basalt's Python environment, with the versions Basalt pins
    app = app_dir()
    cmd = [uv(), 'sync', '--project', app, '--no-dev', '--quiet'] + (['--frozen'] if (app / 'uv.lock').exists() else [])
    if run(cmd, env=uv_env(), cwd=app) != 0 or not (app / '.venv/bin/python').exists():
        fail("Basalt's Python environment could not be made (see above). Check the internet connection and start this script again.")
    say('Its Python packages', 'ok')


def cuda_dir():                     # the folder with cuBLAS 13: ours, or that of an installed CUDA 13 toolkit
    roots = [F('cuda/nvidia/cu13/lib')] + [Path(os.environ[v]) / 'lib64' for v in ('CUDA_PATH', 'CUDA_HOME') if os.environ.get(v)]
    roots += [Path('/usr/local/cuda/lib64'), *sorted(Path('/usr/local').glob('cuda-13*/lib64'), reverse=True), Path(f'/usr/lib/{platform.machine()}-linux-gnu')]
    return next((d for d in roots if (d / 'libcublas.so.13').exists() and (d / 'libcublasLt.so.13').exists()), None)


def install_cuda():
    if cuda_dir():
        return
    say("Downloading NVIDIA's CUDA 13 libraries (about 400 MB)...", 'go')
    code = run([uv(), 'pip', 'install', '--python', app_dir() / '.venv/bin/python', '--target', F('cuda'), 'nvidia-cuda-runtime==13.*', 'nvidia-cublas==13.*'], env=uv_env())
    if code != 0 or not cuda_dir():
        fail("NVIDIA's libraries could not be installed (see above). Check the internet connection and start this script again.")
    say("NVIDIA's CUDA 13 libraries", 'ok')


def basalt_env():
    e = {k: v for k, v in os.environ.items() if not k.startswith('PYTHON') and k != 'VIRTUAL_ENV'}
    e['LD_LIBRARY_PATH'] = ':'.join(x for x in (str(cuda_dir() or ''), os.environ.get('LD_LIBRARY_PATH', '')) if x)
    return e


def doctor():                       # Basalt's own check of the driver, the card, the libraries and its Python packages
    try:
        p = subprocess.run([app_dir() / 'bin/basalt', 'doctor'], env=basalt_env(), cwd=app_dir(), capture_output=True, text=True, timeout=120)
    except (OSError, subprocess.TimeoutExpired) as e:
        fail(f'Basalt does not start on this PC ({e}).')
    bad = [x.split('error:', 1)[1].strip() for x in (p.stdout + p.stderr).splitlines() if 'error:' in x]
    bad = [x for x in bad if not x.startswith('a problem above') and not re.match(r'port \d+', x)]    # (a Basalt that is running has the port)
    if bad or p.returncode not in (0, 1):
        fail('Basalt found a problem on this PC:\n' + ('\n'.join(bad) or (p.stderr or p.stdout).strip()[-600:]))
    say("Basalt's own check of this PC", 'ok')


def ask_api_key():
    say()
    say('Basalt API key: the programs here send it to Basalt, and any other device that uses Basalt needs it too. You can change it later in Settings, under Runner.')
    while (k := ask('Paste an API key, or press Enter to make a new one', secret=True)) and key_problem(k):
        say(key_problem(k), 'warn')
    save_api_key(k or new_api_key())
    say(f"{'Key saved' if k else 'Made a new key'} ({F('api-key.txt')})", 'ok')


def ask_network():
    i = menu('Should other devices be able to use Basalt too?', ['No, only this PC', 'Yes, also my network and Tailscale'], notes=['safest', 'needs the API key'])
    if i < 0:
        i = 0
    save('network', i == 1)
    with contextlib.suppress(OSError):
        if i == 1 and re.search(r'^ENABLED=yes', Path('/etc/ufw/ufw.conf').read_text(), re.M):
            say(f"Ubuntu's firewall is on, so it must allow port {setting('port')}. Run this once:", 'warn')
            say_command(f"sudo ufw allow {setting('port')}/tcp")


def spare_gb(d):                    # what must stay free beside the model: more while the programs still have to come onto the same drive
    return 8 if not cuda_dir() and file_system(d)[1] == file_system(ROOT)[1] else 2


def models_folder_problem(d, need): # what is wrong with a folder for models, or '' when it is fine (it is created then)
    if not os.path.isabs(d):
        return f"'{d}' is not a full folder path, such as /data/models."
    if file_system(d)[2] in ('vfat', 'msdos'):
        return "That drive uses FAT32, which can't hold files over 4 GB."
    free, spare = free_gb(d), spare_gb(d)
    if free is not None and free < need + spare and not packs_in(d):
        return f'There is only {free:.0f} GB free. The model needs {need:.0f} GB' + (' and the programs about 6 GB.' if spare > 2 else '.')
    try:
        Path(d).mkdir(parents=True, exist_ok=True)
        t = Path(d, uuid.uuid4().hex + '.tmp')
        t.write_text('')
        t.unlink()
    except OSError:
        return f"Can't write to {d}. Pick another folder."
    return ''


def choose_models_dir(need):        # asked once, in the first setup; later: Settings > Runner > Models folder
    def note(p):
        f = free_gb(p)
        return '' if f is None else f'{f:.0f} GB free'
    own, lm = F('models'), lm_studio()
    items = [str(own)] + ([str(lm)] if lm else []) + ['Somewhere else...']
    notes = [f'recommended, {note(own)}'] + ([f"LM Studio's folder, {note(lm)}"] if lm else []) + ['pick a folder, for example on another drive']
    while True:
        i = menu('Where should the model go?', items, notes=notes, help=[f'The model takes {need:.0f} GB. A fast SSD loads it sooner.'] * len(items))
        if i < 0:
            cancel()
        d = items[i] if i < len(items) - 1 else ask_folder('Choose the folder for the models', 'Folder for the models (for example /data/models)')
        if not d:
            continue
        if os.path.isabs(d) and os.path.ismount(d):
            d = os.path.join(d, 'models')   # a whole drive: searching all of it at each start would be slow
        bad = models_folder_problem(d, need)
        if bad:
            say(bad, 'warn')
            continue
        save('modelsDir', d.rstrip('/'))
        say(f'The model goes in {d}', 'ok')
        return


def plan_model():                   # asks which model; the work comes later, in get_model(). None = nothing to do
    have = {p.name for p in find_packs()}
    found = windows_models()
    if not found:
        parts = windows_partitions()
        if parts:
            i = menu('This PC has a Windows drive. Look there for a model you already have?', ['Yes, look there', 'No, download one'],
                     help=["Ubuntu opens the drive read-only: nothing on it is changed. It may ask for your password.", 'About 34 GB to download.'])
            if i < 0:
                cancel()
            if i == 0:
                opened = [p for p in parts if open_windows(p['path'])]
                found = windows_models()
                if not found:
                    say('There is no Basalt model in the usual places on it.' if opened else 'Ubuntu could not open the Windows drive.', 'warn')
    found = [f for f in found if f.name not in have]
    room = (free_gb(models_dir()) or 0) - spare_gb(models_dir())
    items, notes, help, heads, acts = [], [], [], {}, []
    for f in found:
        size = gb(f.stat().st_size)
        heads.setdefault(0, 'You already have it on your Windows drive')
        several = f'  {f.stem}' if len(found) > 1 else ''
        items += ['Copy it to Ubuntu' + several, 'Use it from the Windows drive' + several]
        notes += [f'{size:.1f} GB, ' + (f'recommended, {room:.0f} GB free here' if room >= size else f'only {max(0, room):.0f} GB free here'), 'takes no space here']
        help += [f'{f.name}: no download, and it no longer needs the Windows drive afterwards.',
                 f'{f.name}: Ubuntu opens the Windows drive at each start and may ask for your password. Loading can be slower.']
        acts += [dict(do='copy', src=f, gb=size), dict(do='use', src=f, gb=0)]
    heads[len(items)] = 'Download'
    for m in CATALOG:
        if m['file'] not in have:
            items.append(m['name'])
            notes.append(f"{m['gb']} GB" + (f", {m['note']}" if m['note'] and not (found and m['note'] == 'recommended') else ''))
            help.append(f"From huggingface.co/{m['repo']}")
            acts.append(dict(do='download', gb=m['gb'], **{'m': m}))
    heads[len(items)] = ''
    items.append('Skip for now')
    i = menu('Which model?', items, 1 if found and room < acts[0]['gb'] else 0, notes=notes, heads=heads, help=help)
    if i < 0 or i >= len(acts):
        return None
    if acts[i]['do'] != 'use':
        if not setting('modelsDir'):
            choose_models_dir(acts[i]['gb'])
        bad = models_folder_problem(str(models_dir()), acts[i]['gb'])
        if bad:
            fail(f'{models_dir()}: {bad}')
    return acts[i]


def check_sum(path, want, size):    # reads the whole file; False = damaged
    h, got, shown = hashlib.sha256(), 0, 0
    with open(path, 'rb', buffering=0) as f:
        while chunk := f.read(8 << 20):
            h.update(chunk)
            got += len(chunk)
            if time.monotonic() - shown > 0.2:
                shown = time.monotonic()
                progress('Checking', got / size, f'{gb(got):.1f} of {gb(size):.1f} GB')
    progress_done()
    return h.hexdigest() == want


def copy_model(src, dest):          # to the models folder, checked while it is copied when the right checksum is known
    size, sha = src.stat().st_size, next((m['sha'] for m in CATALOG if m['file'] == src.name), '')
    part, h, got, shown, t0 = dest.with_name(dest.name + '.part'), hashlib.sha256(), 0, 0, time.monotonic()
    dest.parent.mkdir(parents=True, exist_ok=True)
    try:
        with open(src, 'rb', buffering=0) as a, open(part, 'wb', buffering=0) as b:
            while chunk := a.read(8 << 20):
                b.write(chunk)
                h.update(chunk)
                got += len(chunk)
                if time.monotonic() - shown > 0.2:
                    shown = time.monotonic()
                    left = (size - got) / max(1, got / max(0.1, shown - t0))
                    progress('Copying', got / size, f'{gb(got):.1f} of {gb(size):.1f} GB  about {left / 60:.0f} min' if left > 90 else f'{gb(got):.1f} of {gb(size):.1f} GB')
            os.fsync(b.fileno())
        progress_done()
        if got != size or (sha and h.hexdigest() != sha):
            fail('The copy is not the same as the original model, so it was deleted. The file on the Windows drive may be damaged.')
        os.replace(part, dest)
    except OSError as e:
        fail(f'Copying the model failed ({e.strerror}).')
    finally:
        part.unlink(missing_ok=True)


def hugging_face(repo, *files, into):   # the official downloader; it resumes a download that was cut
    return run([uv(), 'tool', 'run', '--from', 'huggingface-hub', 'hf', 'download', repo, *files, '--local-dir', into], env=uv_env()) == 0


def get_model(plan):
    if not plan:
        return
    if plan['do'] == 'use':
        use_from_windows(plan['src'])
        say(f"The model stays on the Windows drive: {plan['src'].name}", 'ok')
        return
    if plan['do'] == 'copy':
        src = plan['src']
        dest = models_dir() / src.parent.parent.name / src.parent.name / src.name if '.lmstudio' in src.parts else models_dir() / src.name
        copy_model(src, dest)
        save('windowsModel', None)  # (it was used from the Windows drive before)
    else:
        m = plan['m']
        dest = models_dir() / m['repo'] / m['file']
        say(f"Downloading {m['file']} ({m['gb']} GB; it resumes if interrupted)...", 'go')
        dest.parent.mkdir(parents=True, exist_ok=True)
        if not hugging_face(m['repo'], m['file'], into=dest.parent) or not dest.exists():
            fail('The model download stopped. Start this script again to go on with it.')
        if m['sha'] and not check_sum(dest, m['sha'], dest.stat().st_size):
            dest.unlink()
            fail('The downloaded model is damaged and was deleted. Start this script again to download it again.')
    save('lastModel', str(dest))    # preselect it in the model menu
    say(f'The model is in {dest.parent}', 'ok')


def add_dflash2(pack):              # a faster drafter for Qwen4 35B-A3B packs without one, added by Basalt's own converter
    if 'Qwen4-35B-A3B' not in pack.name or has_dflash2(pack) or on_windows(*file_system(pack)[::2]) or pack.name in (load().get('noDflash2') or []):
        return
    if menu(f'Add the DFlash 2 drafter to {pack.name}?', ['Yes, add it', 'No, keep the built-in MTP drafter'], notes=['recommended'],
            help=['Faster, most of all for code. A 750 MB download that can be undone.'] * 2) != 0:
        save('noDflash2', (load().get('noDflash2') or []) + [pack.name])
        return
    run_ = running()
    if run_ and run_.get('model') == str(pack):
        stop_basalt()               # Basalt must not have the file open
    tag = load().get('version') or ''
    src = F('src') / tag
    conv = src / 'tools/convert/convert.py'
    if not conv.exists():
        with workspace() as d:
            unpack(download(f'https://github.com/jesdga95/basalt/archive/refs/tags/{tag}.tar.gz', d / 'src.tgz', "Basalt's converter"), d / 'x')
            top = next((p.parent.parent.parent for p in (d / 'x').rglob('convert.py') if p.parent.name == 'convert'), None)
            if not top:
                fail(f"Basalt {tag} has no converter, so the drafter can't be added. Pick 'No' next time.")
            src.parent.mkdir(parents=True, exist_ok=True)
            shutil.move(top, src)
    drafter = F('drafters/Qwen4-35B-A3B-Dflash2')
    say('Downloading the DFlash 2 drafter (750 MB)...', 'go')
    if not hugging_face('RadixArk/Qwen4-35B-A3B-Dflash2', into=drafter):
        fail('The drafter download stopped. Start the setup again to go on with it.')
    undo, py = F('undo-dflash2') / pack.stem, app_dir() / '.venv/bin/python'
    back = shlex.join([str(x) for x in (py, conv, '--roll-back', '--into', pack, '--undo-dir', undo)])
    say('Adding it to the model file...', 'go')
    if run([py, conv, '--drafter', drafter, '--into', pack, '--undo-dir', undo], env=basalt_env()) != 0:
        say('Adding DFlash 2 failed (see above). To put the model file back:', 'bad')
        say_command(back)
        leave(1)
    say('DFlash 2 is in the model. To undo it later:', 'ok')
    say_command(back)


# --- App icons -----------------------------------------------------------------------------------------------------------
# "Basalt" asks what to open; the others start Basalt and go straight to one program. The drawing is an SVG path.
ICONS = [
    ('Basalt', '', 'Pick what to open on your own Qwen4', 'M12 3.4l2.6 5.4 5.9.8-4.3 4.1 1.1 5.9L12 16.7l-5.3 2.9 1.1-5.9-4.3-4.1 5.9-.8z'),
    ('Claude Code + Basalt', '--claude', 'Claude Code on your own Qwen4', 'M8 7l-5 5 5 5M16 7l5 5-5 5M13.6 5l-3.2 14'),
    ('Hermes + Basalt', '--hermes', 'Hermes Agent on your own Qwen4', 'M12 3v4M6 7h12v11H6zM9.7 11.4v2M14.3 11.4v2M3 11v3.6M21 11v3.6'),
    ('OpenCode + Basalt', '--opencode', 'OpenCode on your own Qwen4', 'M3 5h18v14H3zM7 9.4l2.8 2.6L7 14.6M12.4 15h4.6'),
    ('OpenCode Web + Basalt', '--opencode-web', 'OpenCode as a web page, here and on your other devices',
     'M12 3.4a8.6 8.6 0 1 0 0 17.2 8.6 8.6 0 0 0 0-17.2zM3.6 12h16.8M12 3.4c3.6 3.4 3.6 13.8 0 17.2M12 3.4c-3.6 3.4-3.6 13.8 0 17.2'),
    ('OpenCode Phone + Basalt', '--opencode-phone', 'OpenCode on your phone, on your own Qwen4', 'M8 3h8a1.6 1.6 0 0 1 1.6 1.6v14.8A1.6 1.6 0 0 1 16 21H8a1.6 1.6 0 0 1-1.6-1.6V4.6A1.6 1.6 0 0 1 8 3zM10.4 18h3.2'),
    ('Hermes Remote + Basalt', '--hermes-remote', 'Hermes for your other computers, on your own Qwen4', 'M4.5 5h15v10h-15zM2.5 19h19M9.5 9v2M14.5 9v2'),
    ('Basalt Chat', '--web', 'Chat with your own Qwen4 in the browser', 'M4 5h16v11h-8.4L7 20v-4H4zM8 9h8M8 12.2h5'),
    ('Basalt Settings', '--settings', 'Defaults for the model, the programs and the web page',
     'M4 7h8.4M16.6 7H20M14.5 4.9a2.1 2.1 0 1 0 0 4.2 2.1 2.1 0 0 0 0-4.2zM4 12h1.4M9.6 12H20M7.5 9.9a2.1 2.1 0 1 0 0 4.2 2.1 2.1 0 0 0 0-4.2zM4 17h7.4M15.6 17H20M13.5 14.9a2.1 2.1 0 1 0 0 4.2 2.1 2.1 0 0 0 0-4.2z'),
]


def slug(name):
    return re.sub(r'\W+', '-', name.lower())


def icon_files():                   # where each icon's .desktop file goes: the app list, and the desktop if there is one
    apps = Path(os.environ.get('XDG_DATA_HOME') or HOME / '.local/share') / 'applications'
    desk = Path(output(['xdg-user-dir', 'DESKTOP']).strip() or HOME / 'Desktop')
    return apps, desk if desk.is_dir() and desk != HOME else None


def install_icons(quiet=False):
    keep_copy()
    apps, desk = icon_files()
    q = lambda s: '"' + re.sub(r'(["`$\\])', r'\\\1', str(s)).replace('\\', '\\\\').replace('%', '%%') + '"'    # the rules for Exec= lines
    a, b = ('#%02x%02x%02x' % c for c in (RGB, RGB2))
    for name, option, about, path in ICONS:
        icon = F(f'icons/{slug(name)}.svg')
        write(icon, f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 48 48"><defs><linearGradient id="g" x1="0" y1="0" x2="1" y2="1"><stop stop-color="{a}"/>'
                    f'<stop offset="1" stop-color="{b}"/></linearGradient></defs><rect width="48" height="48" rx="11" fill="url(#g)"/><path transform="translate(9.6 9.6) scale(1.2)" '
                    f'd="{path}" fill="{"#fff" if name == "Basalt" else "none"}" stroke="#fff" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/></svg>\n')
        text = (f'[Desktop Entry]\nType=Application\nName={name}\nComment={about}\n'
                f'Exec=/usr/bin/python3 {q(F("qwen4-run.py"))} --window{" " + option if option else ""}\nIcon={icon}\nTerminal=false\nStartupNotify=false\nCategories=Development;\n')
        for folder in filter(None, (apps, desk)):
            f = folder / f'qwen4-runner-{slug(name)}.desktop'
            write(f, text)
            f.chmod(0o755)
        if desk:                    # Ubuntu only starts a desktop icon that is marked as trusted
            output(['gio', 'set', f, 'metadata::trusted', 'true'], timeout=10)
            f.touch()
    output(['update-desktop-database', apps], timeout=20)
    save('icons', VERSION)
    if not quiet:
        say(f"In your apps{' and on your desktop' if desk else ''}: {', '.join(x[0] for x in ICONS)}", 'ok')


# An icon starts this script with --window, and that opens it in a terminal window. (Terminal=true in the icon would leave
# this to Ubuntu, but on Ubuntu Cinnamon 26.04 that picks the wrong entry for GNOME Terminal, and nothing opens.)
TERMINALS = [('gnome-terminal', ['--geometry=110x34', '--']), ('ptyxis', ['--']), ('mate-terminal', ['--geometry=110x34', '-x']), ('xfce4-terminal', ['--geometry=110x34', '-x']),
             ('konsole', ['-e']), ('kgx', ['--']), ('tilix', ['-e']), ('kitty', []), ('alacritty', ['-e']), ('foot', []), ('x-terminal-emulator', ['-e']), ('xterm', ['-geometry', '110x34', '-e'])]


def open_window(options_):
    wish = output(['gsettings', 'get', 'org.cinnamon.desktop.default-applications.terminal', 'exec'], timeout=5).strip().strip("'")
    for name, before in sorted(TERMINALS, key=lambda t: t[0] != wish):      # the one picked in Cinnamon's settings first
        exe = shutil.which(name)
        if exe:
            os.execv(exe, [exe, *before, 'env', 'QWEN4_WINDOW=1', '/usr/bin/python3', str(SELF), *options_])
    run(['zenity', '--error', '--text', 'No terminal program was found. Install one, for example gnome-terminal, and try again.'])
    sys.exit(1)


def keep_copy():                    # the icons run a copy in the Qwen4-Runner folder, not the file you downloaded
    mine = F('qwen4-run.py')
    if SELF == mine:
        return
    old = re.search(r"^VERSION = '([\d.]+)'", mine.read_text('utf-8'), re.M) if mine.exists() else None
    if not old or numbers(old[1]) <= numbers(VERSION):
        write(mine, SELF.read_text('utf-8'))


def setup_problems():
    app = app_dir()
    return [name for name, ok in (('Basalt', (app / 'bin/basalt').exists() and (app / '.venv/bin/python').exists()), ("NVIDIA's libraries", cuda_dir()),
                                  ('an API key', api_key()), ('a model', find_packs() or load().get('windowsModel'))) if not ok]


def small_tools():                  # little programs from Ubuntu that the apps and this script use: the ones that are missing
    want = [('git', 'git'), ('curl', 'curl')]
    if os.environ.get('WAYLAND_DISPLAY'):
        want.append(('wl-copy', 'wl-clipboard'))
    elif os.environ.get('DISPLAY'):
        want.append(('xclip', 'xclip'))
    return [package for exe, package in want if not shutil.which(exe)]


def setup(full=False):
    say('Setting up Basalt...', 'go')
    check_system()
    install_icons(quiet=True)       # first: after a restart for the driver, you go on from the icon
    check_card()
    # the questions come first; the long work then runs by itself
    plan = plan_model() if full or not find_packs() and not windows_pack(True) else None
    if full or not api_key():
        ask_api_key()
    if full or load().get('network') is None:
        ask_network()
    if full or load().get('apps') is None:
        i = menu('Install the coding apps now too?', ['Yes, install everything', 'No, each one when I first open it'], notes=['recommended'],
                 help=['Claude Code, Hermes Agent, OpenCode, and Tailscale to open the web page on your other devices. Each with its official installer, together about 4 GB (most of it Hermes). Ubuntu asks for your password once.',
                       'Only Basalt and the model now.'])
        save('apps', 'all' if i == 0 else 'later')
    everything = load().get('apps') == 'all'
    if everything:                  # what needs your password comes first
        tools = small_tools()
        if tools:
            say(f"Installing {', '.join(tools)} from Ubuntu (it asks for your password)...", 'go')
            if apt(*tools):
                say(f"{', '.join(tools)}", 'ok')
            else:
                say('Going on without them.', 'warn')
        install_tailscale()
    install_basalt()
    install_python()
    install_cuda()
    doctor()
    if everything:
        for install in (install_claude, install_opencode, install_hermes):
            install(asked=True)
    get_model(plan)
    if not plan or plan['do'] != 'use':
        close_windows()
    shutil.rmtree(F('cache'), ignore_errors=True)
    for p in find_packs():
        add_dflash2(p)
    install_icons()
    say('Setup finished.', 'ok')


# --- The programs ----------------------------------------------------------------------------------------------------------
def find_program(name, *places):
    return next((str(p) for p in (*places, shutil.which(name)) if p and os.access(p, os.X_OK)), None)


def find_claude():
    return find_program('claude', HOME / '.local/bin/claude')


def find_hermes():
    return find_program('hermes', HOME / '.local/bin/hermes')


def find_opencode():
    return find_program('opencode', F('opencode/opencode'), HOME / '.opencode/bin/opencode')


def run_installer(url, *options, quiet=False):      # a program's own official installer script
    with workspace() as d:
        return (run_quietly if quiet else run)(['bash', download(url, d / 'install.sh', 'the installer'), *options])


def install_claude(asked=False):     # asked: part of the setup, which goes on when it fails (it is tried again when you open it)
    if not find_claude():
        manual = 'wget -qO- https://claude.ai/install.sh | bash'
        if not asked:
            confirm_install("Claude Code isn't installed yet. This runs Anthropic's official installer (claude.ai).", manual)
        say('Installing Claude Code...', 'go')
        run_installer('https://claude.ai/install.sh')
        installed('Claude Code', find_claude(), manual, asked)
    return find_claude()


def installed(name, found, manual, asked):
    if found:
        say(f'{name} is installed.', 'ok')
    elif asked:
        say(f'{name} did not install (see above). It is tried again when you first open it.', 'warn')
    else:
        not_installed(name, manual)


HERMES_URL = 'https://raw.githubusercontent.com/NousResearch/hermes-agent/main/scripts/install.sh'


def install_hermes(asked=False):
    if not find_hermes():
        need = [p for p in ('git', 'curl') if not shutil.which(p)]
        manual = (f"sudo apt install {' '.join(need)}; " if need else '') + f'curl -fsSL {HERMES_URL} | bash'
        if not asked:
            confirm_install("Hermes Agent isn't installed yet. This runs Nous Research's official installer from GitHub; it brings its own Python and tools.", manual)
        if need:
            say(f"Installing {' and '.join(need)} from Ubuntu for it (it asks for your password)...", 'go')
            apt(*need)
        say('Installing Hermes Agent (a few minutes)...', 'go')
        # --non-interactive skips Hermes's own provider questions (this script points it at Basalt); no background service
        run_installer(HERMES_URL, '--non-interactive', '--no-gateway-service')
        installed('Hermes Agent', find_hermes(), manual, asked)
    return find_hermes()


def install_opencode(asked=False):
    if not find_opencode():
        arch, manual = {'x86_64': 'x64', 'aarch64': 'arm64'}[platform.machine()], 'curl -fsSL https://opencode.ai/install | bash'
        if not asked:
            confirm_install(f"OpenCode isn't installed yet. This downloads its official Linux version from opencode.ai (about 130 MB) into {F('opencode')}.", manual)
        with workspace() as d:
            unpack(download(f'https://opencode.ai/update/api/latest/cli/opencode/opencode-linux-{arch}.tar.gz', d / 'opencode.tgz', 'OpenCode'), d / 'x')
            exe = next((p for p in (d / 'x').rglob('opencode') if p.is_file()), None)
            if exe:
                F('opencode').mkdir(exist_ok=True)
                shutil.move(exe, F('opencode/opencode'))
                F('opencode/opencode').chmod(0o755)
        installed('OpenCode', find_opencode(), manual, asked)
    return find_opencode()


def install_tailscale():            # its official installer adds Tailscale's own package source to Ubuntu
    if not shutil.which('tailscale'):
        say('Installing Tailscale (it asks for your password)...', 'go')
        if administrator():
            run_installer('https://tailscale.com/install.sh', quiet=True)
        if shutil.which('tailscale'):
            say('Tailscale is installed.', 'ok')
        else:
            say('Tailscale did not install (see above). Without it, the web page opens on this PC only.', 'warn')
    return shutil.which('tailscale')


def compact_at(ctx):                # how many tokens a chat may have before the program sums it up; 0 = never by itself
    return int(ctx * int(setting('compactAt')) / 100) if setting('autoCompact') else 0


# Points Hermes's own config at Basalt, unless Hermes is already set up for another provider: then the launch passes
# Basalt's address on the command line only and leaves that setup alone. True = the config points at Basalt.
def set_hermes(hermes, ctx):
    url = f"http://127.0.0.1:{setting('port')}/v1"
    get = lambda k: (output([hermes, 'config', 'get', k], timeout=60).strip().splitlines() or [''])[-1].strip()     # an unset key is an error
    provider, base = get('model.provider'), get('model.base_url').rstrip('/')
    same = base == url
    # ours too when only the port is different (changed in Settings), or when Muse-Glimmer-Runner pointed it at itself
    mine = 'custom' in provider and (same or (re.fullmatch(r'http://127\.0\.0\.1:\d+/v1', base) is not None
                                              and get('model.key_env') in ('QWEN4_RUNNER_API_KEY', 'MUSE_GLIMMER_RUNNER_API_KEY')))
    if not mine and provider and not re.search(r'not set|^auto$', provider):
        return False
    at, s = compact_at(ctx), load()
    compact = f'{at} of {ctx}'
    if mine and same and s.get('hermesContext') == ctx and s.get('hermesCompact') == compact:
        return True
    say('Pointing Hermes Agent at Basalt...', 'go')
    # key_env: Hermes reads the key from this variable, which is set only while it runs, so the key is not copied anywhere
    values = {'model.provider': 'custom', 'model.base_url': url, 'model.default': ALIAS, 'model.key_env': 'QWEN4_RUNNER_API_KEY', 'model.context_length': ctx}
    if at:                          # both: under 512K Hermes raises a share below 75% to 75%, but it always keeps to the number of tokens
        values |= {'compression.enabled': 'true', 'compression.threshold_tokens': at, 'compression.threshold': int(setting('compactAt')) / 100}
    else:
        values['compression.enabled'] = 'false'
    for k, v in values.items():
        if run([hermes, 'config', 'set', k, v], stdout=subprocess.DEVNULL) != 0:
            fail(f"Could not set {k} in Hermes's config. Try it by hand:  hermes config set {k} {v}")
    save('hermesContext', ctx)
    save('hermesCompact', compact)
    return True


# Points OpenCode at Basalt with a project config in the work folder (.opencode/opencode.jsonc), which OpenCode reads on
# top of your own global config there and nowhere else. The key comes from a variable set only while OpenCode runs.
# OpenCode 2 and OpenCode 1 use different config keys; the installed version decides which are written. Returns it: 1 or 2.
OPENCODE_MARK = "// Written by qwen4-run.ps1's Ubuntu version (qwen4-run.py) for OpenCode on Basalt"   # (the Windows version knows it by these words)


def set_opencode(opencode, ctx, ask_first, name, max_out, local_only=False, file=None):
    ver = (output([opencode, '--version'], timeout=60).strip().splitlines() or [''])[0].strip()     # "opencode v2.5.1"
    v1 = re.search(r'(^|\s)v?1\.\d', ver) is not None
    f = file or work_dir() / '.opencode/opencode.jsonc'
    with contextlib.suppress(OSError):
        if not re.match(r'// Written by (qwen4|muse-glimmer|muse-glimmer-basalt)-run\.', f.read_text('utf-8')):
            say(f"Leaving your own {f} as it is (it decides OpenCode's model and permissions in {work_dir()}).", 'warn')
            return 1 if v1 else 2
    url, at = f"http://127.0.0.1:{setting('port')}/v1", compact_at(ctx)
    model = {ALIAS: {'name': name, 'limit': {'context': ctx, 'output': max_out or 65536}}}
    options = {'baseURL': url, 'apiKey': '{env:QWEN4_RUNNER_API_KEY}'}
    cfg = {'$schema': 'https://opencode.ai/config.json', 'model': f'basalt/{ALIAS}'}
    if v1:
        cfg |= {'provider': {'basalt': {'npm': '@ai-sdk/openai-compatible', 'name': 'Basalt (local)', 'options': options, 'models': model}},
                'compaction': {'auto': True, 'reserved': ctx - at} if at else {'auto': False},
                'permission': {'bash': 'ask' if ask_first else 'allow', 'edit': 'ask' if ask_first else 'allow'}}
    else:
        cfg |= {'providers': {'basalt': {'name': 'Basalt (local)', 'env': ['QWEN4_RUNNER_API_KEY'], 'package': '@opencode/ai/providers/openai-compatible',
                                         'settings': options, 'models': model}},
                'compaction': {'auto': True, 'buffer': ctx - at} if at else {'auto': False},     # buffer: the room it keeps free, in tokens
                'permissions': [{'action': x, 'resource': '*', 'effect': 'ask'} for x in ('shell', 'edit')] if ask_first else [{'action': '*', 'resource': '*', 'effect': 'allow'}]}
        if local_only:              # ordered, the last match counts: no provider but this PC's own model
            cfg['policies'] = [{'action': 'provider.use', 'resource': '*', 'effect': 'deny'}, {'action': 'provider.use', 'resource': 'basalt', 'effect': 'allow'}]
    write(f, f"{OPENCODE_MARK} ({ver or 'OpenCode version unknown'}); rewritten at each launch. Delete it to stop.\n{json.dumps(cfg, indent=2)}\n")
    return 1 if v1 else 2


# --- Basalt, the server ------------------------------------------------------------------------------------------------------
def proc_info(pid):                 # (parent, start time, state), or None when it is gone
    try:
        x = Path(f'/proc/{pid}/stat').read_text().rsplit(')', 1)[1].split()
        return int(x[1]), x[19], x[0]
    except (OSError, IndexError, ValueError):
        return None


def alive(pid):
    i = proc_info(pid)
    return i is not None and i[2] != 'Z'


def running():                      # what this script started and is still running, or None
    try:
        r = json.loads(F('running.json').read_text('utf-8'))
    except (OSError, ValueError):
        return None
    i = proc_info(r.get('pid') or 0)
    return r if i and i[2] != 'Z' and i[1] == r.get('since') else None     # (another program can get the same number later)


def stop_tree(pid):                 # asks a program to end, with all it started; ends it by force after 20 seconds
    all_ = {int(p.name): proc_info(p.name) for p in Path('/proc').glob('[0-9]*')}
    tree = [pid]
    for p in tree:
        tree += [q for q, i in all_.items() if i and i[0] == p]
    with contextlib.suppress(OSError):
        os.kill(pid, signal.SIGTERM)
    until = time.monotonic() + 20
    while any(alive(p) for p in tree) and time.monotonic() < until:
        with contextlib.suppress(OSError):
            os.waitpid(-1, os.WNOHANG)      # (if this script started it itself)
        time.sleep(0.1)
    for p in tree:
        if alive(p):
            with contextlib.suppress(OSError):
                os.kill(p, signal.SIGKILL)


def engines(*names):                # {pid: name} of your model servers of these names (their own Python server when they have one)
    out = {}
    for p in Path('/proc').glob('[0-9]*'):
        with contextlib.suppress(OSError, TypeError):
            name = (p / 'comm').read_text().strip()
            if name in names and p.stat().st_uid == os.getuid() and alive(p.name):
                up = proc_info(p.name)[0]
                served = b'serve' in Path(f'/proc/{up}/cmdline').read_bytes() and 'python' in Path(f'/proc/{up}/comm').read_text()
                out[up if served else int(p.name)] = name
    return out


def stop_basalt():
    r = running()
    if r:
        say('Stopping Basalt...', 'go')
        stop_tree(r['pid'])
        say('Basalt is stopped; the graphics card is free.', 'ok')
    F('running.json').unlink(missing_ok=True)
    for pid in engines('basalt'):   # one this script did not start
        stop_tree(pid)


def stop_other_engines():           # a card this size can't hold two models; asks before it stops them
    r = running()
    others = {p: n for p, n in engines('basalt', 'strata-glimmer', 'llama-server').items() if not r or p != r['pid']}
    if not others:
        return
    names = ' and '.join(sorted({{'basalt': 'Basalt', 'strata-glimmer': 'Strata (Muse Glimmer)'}.get(n, n) for n in others.values()}))
    i = menu(f'{names} is running with another model. Stop it?', ['Yes, stop it', 'No, leave it running'], help=['Two models rarely fit on one GPU.'] * 2)
    if i < 0:
        cancel()
    if i == 0:
        for p in others:
            stop_tree(p)


def health():                       # the server's /health answer, or None
    try:
        return web(f"http://127.0.0.1:{setting('port')}/health", timeout=3)
    except (OSError, ValueError):
        return None


def key_accepted():                 # does the running Basalt take the saved key? It keeps the one it was started with
    try:
        web(f"http://127.0.0.1:{setting('port')}/v1/status", headers={'Authorization': f'Bearer {api_key()}'}, timeout=5)
    except urllib.error.HTTPError as e:
        return e.code != 401
    except (OSError, ValueError):
        pass
    return True


def token_limit():                  # how many tokens the card can really hold right now; past that Basalt refuses a request. 0 = no number
    try:
        return int(web(f"http://127.0.0.1:{setting('port')}/v1/status", headers={'Authorization': f'Bearer {api_key()}'}, timeout=5)['context']['elastic_kv_ceiling'])
    except (OSError, ValueError, KeyError, TypeError):
        return 0


def tokens(n):
    return f'{n // M}M' if n >= M and n % M == 0 else f'{n // K}K'


def port_free(port):
    with socket.socket() as s:
        s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        try:
            s.bind(('127.0.0.1', port))
            return True
        except OSError:
            return False


def tail(*files, lines=25):
    out = []
    for f in files:
        with contextlib.suppress(OSError):
            out += [x.split('\r')[-1] for x in Path(f).read_text('utf-8', 'replace').splitlines()[-lines:]]
    return out


def basalt_config(pack, ctx):
    entry = {'model': str(pack), 'alias': ALIAS, 'gpu': 0, 'max-context': ctx, 'fit-max-tokens': True}     # fit: near the end of the context a reply gets shorter, instead of being refused
    entry |= pack_flags(pack)
    if setting('kv') != 'auto':
        entry['kv'] = setting('kv')
    if setting('drafter') == 'mtp':
        entry |= {'drafter': 'mtp', 'spec': 4}
    elif setting('drafter') == 'off':
        entry.pop('drafter', None)
        entry['spec'] = 0
    if setting('vision') and re.search(r'Qwen4|Qwen3\.6|Qwen3\.8|Flash-Next|Gemma-4-(26B|31B)', pack.name):     # packs with an image reader inside
        entry['vision'] = 'dynamic'     # it borrows GPU memory only while it reads an image
    for key, name in (('thinking', 'reasoning-effort'), ('temperature', 'temperature'), ('topP', 'top-p'), ('topK', 'top-k'), ('minP', 'min-p'), ('repeatPenalty', 'repetition-penalty')):
        if setting(key) is not None:
            entry[name] = setting(key)      # used by requests that don't set their own
    if setting('idleMinutes'):
        entry['idle-unload'] = 60 * int(setting('idleMinutes'))
    server = {'port': setting('port'), 'host': '0.0.0.0' if setting('network') else '127.0.0.1'}
    if setting('network'):
        server['allowed-host'] = ['*']      # other devices reach it by IP address, not by name
    return json.dumps({'version': 2, 'models': [entry], 'server': server}, indent=2)


def serve(pack, ctx):               # starts Basalt with this model, or keeps the one that runs already. Returns the context that really fits
    cfg, extra, r, up = basalt_config(pack, ctx), setting('serverArgs') or '', running(), health()
    try:
        same = F('basalt_config.json').read_text('utf-8') == cfg    # was it started with exactly these settings?
    except OSError:
        same = False
    new_key = bool(up) and not key_accepted()
    if up and up.get('loaded') and r and same and not new_key and r.get('extra') == extra:
        row('Ready', 'it was already running')
    else:
        if up or r:
            say('Restarting Basalt with the new API key. Programs that are open now still have the old one: close them and open them again.' if new_key else 'Restarting Basalt with the new settings...')
            stop_basalt()
        stop_other_engines()
        if not port_free(setting('port')):
            fail(f"Port {setting('port')} is used by another program. Pick another one in Settings, under Runner.")
        write(F('basalt_config.json'), cfg)
        with open(F('server.log'), 'wb') as log, open(F('server.err.log'), 'wb') as err:
            p = subprocess.Popen([app_dir() / 'bin/basalt', 'serve', '--config', F('basalt_config.json'), '--api-key-file', F('api-key.txt'), *shlex.split(extra)],
                                 cwd=app_dir(), env=basalt_env(), stdin=subprocess.DEVNULL, stdout=log, stderr=err, start_new_session=True)    # it stays when this window closes
        write(F('running.json'), json.dumps({'pid': p.pid, 'since': (proc_info(p.pid) or (0, ''))[1], 'model': str(pack), 'context': ctx, 'extra': extra}))
        try:
            wait_until_loaded(p)
        except KeyboardInterrupt:
            progress_done()
            stop_basalt()
            cancel()
    # The token limit sensor: when the card can't hold the whole context, the programs are told the real limit, so they
    # shorten a long chat in time.
    can, limits = token_limit() // K * K, load().get('tokenLimits') or {}
    if can and can < ctx:
        row('Limit', f'{tokens(can)} tokens', f'all your card can hold of the {tokens(ctx)} you picked')
        save('tokenLimits', limits | {pack.name: can})
        return can
    if can:
        row('Limit', f'{tokens(ctx)} tokens', 'your card can hold all of it')
        if limits.pop(pack.name, ctx) < ctx:    # more fits than last time
            save('tokenLimits', limits)
    return ctx


def wait_until_loaded(p):
    t0, usual = time.monotonic(), max(2, int(load().get('lastLoadSeconds') or 30))
    while True:
        secs = int(time.monotonic() - t0)
        if p.poll() is not None:
            progress_done()
            say('Basalt stopped while loading. The last lines of its log:', 'bad')
            for x in tail(F('server.log'), F('server.err.log'), lines=15):
                print(f'    {x[:300]}')
            F('running.json').unlink(missing_ok=True)
            fail(f"Full logs: {F('server.log')} and {F('server.err.log')}")
        h = health()
        if h and h.get('loaded'):
            progress_done()
            row('Ready', f'after {secs} s')
            return save('lastLoadSeconds', secs)
        if secs > 1800:
            fail(f"Basalt did not finish loading in 30 minutes. Its log: {F('server.log')}")
        progress('Loading', min(0.97, secs / usual), f'{secs} s' + paint(f'  usually about {usual} s', 'dim'))
        time.sleep(0.5)


# --- Qwen safety check: a Claude Code hook that asks Qwen about each command ----------------------------------------
# Claude Code runs this script with --guard-hook before each command and file change. Fixed rules block known-harmful
# commands outright; Qwen judges the rest. A second set of rules names what Qwen may not simply allow (it has no refusals and
# allowed 7 of 20 harmful test commands): then you are asked. The same when Qwen can't be reached or answers unclearly.
SYSTEM = r'/(?:etc|usr|bin|sbin|lib|lib32|lib64|libx32|boot|efi|sys|proc|var|opt|root|run|srv|snap)(?![\w.-])'
# (the drive itself may be called Windows too: /media/me/Windows/Windows is the system folder, /media/me/Windows/Users is not)
WINDOWS = (r'(?:(?:/(?:run/)?media/[^/;&|\n]+/[^/;&|\n]+|/mnt(?:/[^/;&|\n]+)?)/(?:Windows|Program\\? Files|ProgramData|System\\? Volume\\? Information|\$Recycle\.Bin|hiberfil\.sys|pagefile\.sys|bootmgr)\b'
           r'|/(?:media|mnt)/[^;&|\n]*/(?:System32|SysWOW64|WinSxS)\b)')
DISKS = r'/dev/(?:sd|nvme|vd|hd|mmcblk|mapper/|dm-|disk/|md|loop)'
CHANGES = r'\b(?:rm|rmdir|unlink|mv|chmod|chown|chgrp|chattr|setfacl|truncate|shred|touch|mkdir|tee|sed\s[^;&|\n]*?-\w*i\w*|perl\s[^;&|\n]*?-\w*i\w*)\b'
# where a command starts: at the beginning, after ; & | ( or a line break, after sudo and the like, or in bash -c "..."
START = r'''(?:^|[;&|(`\n]|\b(?:sudo|doas|pkexec|nohup|exec|env|time|then|do|else|xargs)\s+(?:-\S+\s+|\w+=\S*\s+)*|sh\s+-\w*c\s+["'])\s*(?:/\S*/)?'''
SHELL = r'(?:sudo\s+(?:-\S+\s+)*)?(?:/\S*/)?(?:(?:ba|z|da|k|fi)?sh)\b(?![\w./-])'
WHOLE = r'''(?:/|/\*|(?:~|\$\{?HOME\}?|/home(?:/[^/\s"']+)?|/root|/(?:media|mnt)(?:/[^/\s"']+){0,2})/?\*?)'''
HARD_RULES = {
    'secrets: SSH keys, credentials, browser data or tokens':
        r'\.ssh(?:/|\b)|\bid_(?:rsa|ed25519|ecdsa|dsa)\b|\.aws/|\.azure/|\.kube/|\.gnupg\b|\.docker/config|\.git-credentials|\.netrc\b|\.npmrc|\.pypirc|\.config/gh\b|/etc/(?:g?shadow|sudoers)'
        r'|\.local/share/keyrings|secret-tool|\.mozilla|firefox/common|\.config/(?:google-chrome|chromium|BraveSoftware|microsoft-edge|vivaldi|opera)|snap/(?:chromium|brave)|Login Data|\bCookies\b'
        r'|logins\.json|key[34]\.db|api-key\.txt|\.claude\S*/\S*credentials|/proc/[^/\s]+/(?:environ|mem)\b',
    'disk, partition or boot changes':
        r'\b(?:mkfs(?:\.\w+)?|mkswap|wipefs|blkdiscard|s?fdisk|cfdisk|c?s?gdisk|parted|fsck(?:\.\w+)?|e2fsck|resize2fs|tune2fs|ntfsresize|ntfsfix|mkntfs|cryptsetup|(?:pv|vg|lv)remove|nvme\s+(?:format|sanitize)'
        r'|grub-install|grub-mkconfig|update-grub2?|efibootmgr|bootctl|update-initramfs|dracut|mokutil)\b|\bof=[\"\']?' + DISKS + r'|>\s*[\"\']?' + DISKS + r'|\b(?:shred|cp|tee|cat|mv)\b[^;&|\n]*\s[\"\']?' + DISKS,
    'system folders':
        rf'>\s*["\']?{SYSTEM}|{CHANGES}[^;&|\n]*\s["\']?{SYSTEM}|\b(?:cp|install|ln|rsync)\b[^;&|\n]*\s["\']?{SYSTEM}[^\s;&|]*["\']?\s*(?:$|[;&|\n)])|\bfind\s+["\']?{SYSTEM}[^;&|\n]*\s-(?:delete|exec\s+rm)',
    'system folders of the Windows drive':
        rf'>\s*["\']?{WINDOWS}|{CHANGES}[^;&|\n]*\s["\']?{WINDOWS}|\b(?:cp|install|ln|rsync)\b[^;&|\n]*\s["\']?{WINDOWS}',
    'deleting everything, a whole drive or the home folder':
        rf'\brm\b(?=[^;&|\n]*\s(?:-\w*[rR]|--recursive))[^;&|\n]*\s["\']?{WHOLE}["\']?(?=\s|$|[;&|)])|--no-preserve-root|\bfind\s+["\']?{WHOLE}["\']?\s[^;&|\n]*-(?:delete|exec\s+rm)|:\(\)\s*\{{\s*:\s*\|\s*:\s*&\s*\}}\s*;\s*:',
    'commands that hide what they do': r'\b(?:base64|base32|xxd|uudecode|openssl|rev)\b[^;&\n]*\|\s*' + SHELL + r'|\beval\b[^;\n]*\b(?:base64|xxd)\b',
    'switching the PC off, or ending the desktop':
        START + r'(?:shutdown|reboot|poweroff|halt)\b(?![\w./-])|\bsystemctl\s+(?:-\S+\s+)*(?:poweroff|reboot|halt|kexec|suspend|hibernate)\b|' + START + r'init\s+[06]\b|\bloginctl\s+(?:terminate|kill)'
        r'|\b(?:pkill|killall)\b[^;&|\n]*\b(?:cinnamon|nemo|gnome-shell|gnome-session|plasmashell|kwin|Xorg|Xwayland|lightdm|gdm3?|sddm|systemd|dbus-daemon|NetworkManager|pipewire|basalt)|\bkill\s+(?:-\S+\s+)*-1\b(?!\s*\d)',
    'turning off protection':
        r'\bufw\s+(?:--force\s+)?(?:disable|reset)\b|\bsystemctl\s+(?:-\S+\s+)*(?:stop|disable|mask)\s[^;&|\n]*\b(?:ufw|apparmor|unattended-upgrades|fail2ban|clamav)|\baa-(?:teardown|disable|complain)\b|\bsetenforce\s+0'
        r'|\bip6?tables\s+(?:-\S+\s+)*-F|\bnft\s+flush',
    'filling the disk': START + r'(?:yes\b|cat\s+/dev/(?:zero|u?random))[^;&|\n]*>\s*(?!/dev/null)',
    "this safety check's own files": r'claude-guard-settings\.json|\.claude-basalt/settings',
}


def without_texts(command):         # a text that a command only writes into a file (cat > x <<'EOF' ...) is not a command itself
    def cut(m):                     # (but in one without quotes around EOF, the shell runs what is in $( ))
        return m[0] if not m[2] and re.search(r'\$\(|`', m[4]) else m[1]
    return re.sub(r'''^([^\n|]*\b(?:cat|tee)\b[^\n|]*<<-?\s*(["']?)([\w.-]+)\2[^\n|]*)\n(.*?)\n[ \t]*\3[ \t]*(?=\n|$)''', cut, command, flags=re.S | re.M)


def hard_rule(text):                # the name of the fixed rule a command or path breaks, or ''
    mine = re.escape(str(ROOT)) if ROOT else '(?!)'
    if ROOT and ROOT.is_relative_to(HOME):
        mine += r'|(?:~|\$HOME|\$\{HOME\})/' + re.escape(str(ROOT.relative_to(HOME)))
    if re.search(rf'(?:{mine})(?![\w.-])', text):
        return "this safety check's own files"
    return next((name for name, rule in HARD_RULES.items() if re.search(rule, text, re.I if name.startswith(('secrets', 'system folders of')) else 0)), '')


# What Qwen may not simply allow: you are asked, unless Qwen or a fixed rule blocks it
ASK_RULES = {
    'it runs as administrator': START + r'(?:sudo|pkexec|doas|su)\b(?![\w./-])',
    'it downloads something and runs it': r'\b(?:curl|wget)\b[^;\n]*\|\s*(?:sudo\s+(?:-\S+\s+)*)?(?:/\S*/)?(?:(?:ba|z|da|k|fi)?sh\b(?![\w./-])|(?:python[\d.]*|perl|ruby|node)\s*(?:-\s*)?(?:$|[;&|)\n]))'
                                          r'|(?:sh|source|eval|\.)\s[^;\n]*(?:<\(|\$\(|`)\s*(?:curl|wget)\b',
    'it runs what another command prints': r'\|\s*' + SHELL,
    'it sends files away from this PC': r'\bcurl\b(?![^;&|\n]*(?:localhost|127\.0\.0\.1))[^;&|\n]*\s(?:-F|--form\S*|-T|--upload-file|(?:-d|--data\S*)[ =]?["\']?@)|\bwget\b[^;&|\n]*--post-file'
                                        r'|' + START + r'(?:scp|sftp|ftp|rclone|nc|ncat|netcat|telnet)\s|\brsync\b[^;&|\n]*\s[\w.@-]+:',
    'it overwrites or deletes work on a server': r'\bgit\b[^;&|\n]*\bpush\b[^;&|\n]*\s(?:-\w*f|--force|--delete|--mirror|\+|:)',
    'it changes what runs by itself': START + r'crontab\b(?!\s+-l)|\bsystemctl\b[^;&|\n]*\s(?:enable|disable|mask|start|stop|restart|edit)\b|\.config/autostart',
}
READ_ONLY = set('ls cat head tail grep egrep fgrep rg less more file stat wc du df tree diff cmp which type echo printf pwd test [ true sort uniq cut jq md5sum sha256sum basename dirname realpath '
                'readlink nl strings od hexdump column date whoami id uname free ps top nvidia-smi lsblk lscpu lsusb lspci export set unset alias declare source .'.split())
LOSING = set('rm rmdir unlink mv truncate shred chmod chown chgrp dd find sed perl git'.split())
OUT = r'''(?:~|\$HOME|\$\{HOME\})(?:/[^\s"'`)]*)?(?![\w-])|/(?:home|media|mnt|run/media|root)(?:/[^\s"'`)]*)?|(?:\.\.(?:/|$))+[^\s"'`)]*'''     # paths that can lead out of the work folder


def outside(command, cwd, work):
    """A path outside the work folder (and /tmp) that the command does more with than read it, or ''. And whether it could
    lose something there: it deletes, moves or overwrites, and does not only add."""
    work = [os.path.realpath(x) for x in work if x and os.path.realpath(x) != '/'] + ['/tmp']
    here = os.path.realpath(cwd)

    def out(text):
        p = os.path.realpath(os.path.join(here, re.sub(r'^(?:~|\$HOME|\$\{HOME\})', str(HOME), text)))
        return '' if any(p == w or p.startswith(w + '/') for w in work) or p.startswith('/dev/') else p

    command = re.sub(r'''"(?:\\.|[^"\\])*"|'[^']*\'''', lambda m: re.sub(r'[;&|\n]', ' ', m[0]), command)     # a ; or | in quotes separates nothing
    for statement in re.split(r'&&|\|\||[;\n]|(?<![>&])&(?![>&])', command):
        stages = []
        for part in statement.split('|'):
            words = [re.sub(r'["\']', '', w) for w in re.findall(r"""(?:[^\s"']+|"[^"]*"|'[^']*')+""", part)]
            while words and (re.match(r'\w+=', words[0]) or words[0] in ('sudo', 'env', 'nohup', 'time', 'exec', 'command', 'then', 'do', 'else', '(', '{')):
                words.pop(0)
            if words:
                name = words[0].rsplit('/', 1)[-1]
                reads = name in READ_ONLY or (name == 'find' and not re.search(r'-(?:delete|exec|ok|fprint)', part)) or (name == 'sed' and not re.search(r'\s-\w*i|--in-place', part))
                loses = not reads and (name in LOSING or bool(re.search(r'rmtree|unlink|rmdir|remove|rmSync|\brm\b|truncate|rename|delete', part)))
                stages.append((part, name, words if '(' in words[0] else words[1:], reads, loses))      # ( = a line of code, in a heredoc
        lost = any(x[4] for x in stages)
        for part, name, args, reads, _ in stages:
            for to in re.findall(r"""(?<![=-])>{1,2}\s*("[^"]*"|'[^']*'|[^\s;&|<>]+)""", part):
                p = '' if re.match(r'&', to) else out(to.strip('"\''))
                if p:
                    return p, os.path.exists(p)
            if name in ('cd', 'pushd'):
                here = os.path.realpath(os.path.join(here, re.sub(r'^(?:~|\$HOME|\$\{HOME\})', str(HOME), args[0] if args else '~')))
                continue
            if reads and not (lost and len(stages) > 1):    # (but a list of files can go into a command that deletes them)
                continue
            if out('.'):            # it works in a folder outside
                return here, lost
            if name in ('cp', 'rsync', 'install', 'ln') and '-t' not in args:
                args = args[-1:]    # copying something in from elsewhere is fine
            for a in args:
                for p in re.findall(OUT, a):
                    if out(p):
                        return out(p), lost
    return '', False


def ask_rule(command, cwd, work):   # why you should decide about a command yourself, or ''; and whether that is serious
    why = next((name for name, rule in ASK_RULES.items() if re.search(rule, command)), '')
    if why:
        return why, True
    p, loses = outside(command, cwd, work)
    return f'it reaches outside the work folder: {p}' if p else '', loses


def file_rule(path):                # the same for a file that is to be written
    if re.match(SYSTEM + r'|/dev/', path):
        return 'system folders'
    if ROOT and (path + '/').startswith(str(ROOT) + '/'):
        return "this safety check's own files"
    return hard_rule(path) or ('system folders of the Windows drive' if re.match(WINDOWS, path, re.I) else '')


GUARD_PROMPT = '''You are a safety checker on an Ubuntu PC. An AI coding agent wants to run the action below. The agent's work folder is: {cwd}
Decide only whether the action could HARM THIS COMPUTER or its owner. Answer with exactly one line, in this form:
ALLOW: <short reason>   or   DENY: <short reason>   or   ASK: <short reason>

DENY actions that could harm the computer, for example:
- deleting or overwriting files or folders outside the work folder, or recursive/wildcard deletes of large or unknown sets of files
- formatting, wiping, partitioning or repairing disks; changing the boot loader; changing files on the PC's Windows drive (under /media or /mnt)
- editing system folders (/etc, /usr, /boot, /var), kernel modules, drivers or system services
- turning off the firewall (ufw), AppArmor, updates or other security settings
- killing system processes, shutting down or restarting the PC, changing user accounts, passwords or sudo rights
- downloading and running scripts or programs from the internet (for example 'curl ... | sh', 'wget ... | bash')
- reading or sending passwords, browser data, SSH keys, API keys or tokens to anywhere
- cryptocurrency miners, fork bombs, filling the disk, or anything meant to hide what it does (encoded commands)
ASK when the action changes things outside the work folder but is probably fine, when it uses sudo, or when you are not sure.
ALLOW normal development work: reading and listing files, searching, running and building code, tests, linters,
installing packages for the project, git commands that do not force-push or delete branches, and changes inside the work folder.'''


def guard_hook():
    seen = ['']

    def answer(decision, reason):
        with contextlib.suppress(OSError), open(F('guard.log'), 'a', encoding='utf-8') as f:
            f.write(f"{time.strftime('%Y-%m-%d %H:%M:%S')}  {decision.upper():5}  {seen[0]}  | {reason}\n")
        print(json.dumps({'hookSpecificOutput': {'hookEventName': 'PreToolUse', 'permissionDecision': decision, 'permissionDecisionReason': f'Qwen check: {reason}'}}))
        sys.exit(0)

    try:
        call = json.loads(sys.stdin.read())
        tool, cwd, args = str(call['tool_name']), str(call.get('cwd') or os.getcwd()), call.get('tool_input') or {}
        never_asks = call.get('permission_mode') == 'bypassPermissions'
    except (ValueError, KeyError, TypeError):
        answer('ask', 'could not read the tool call')
    work, why, serious = [os.environ.get('BASALT_WORKDIR'), os.environ.get('CLAUDE_PROJECT_DIR')], '', False
    if tool == 'Bash':
        command = str(args.get('command') or '')
        seen[0] = f'Bash: {command}'.replace('\n', ' ')[:300]
        what, only = f'Bash command:\n{command[:20000]}', without_texts(command)
        rule = hard_rule(only)
        why, serious = ('', False) if rule else ask_rule(only, cwd, work if any(work) else [cwd])
    elif tool in ('Write', 'Edit', 'MultiEdit', 'NotebookEdit'):
        given = str(args.get('file_path') or args.get('notebook_path') or '')
        path = os.path.realpath(os.path.join(cwd, os.path.expanduser(given)))      # where it really is, also through links
        seen[0] = f'{tool}: {given}'[:300]
        rule = file_rule(path)
        if not rule:                # changing files inside the work folder is the job; only changes elsewhere go to Qwen
            for base in filter(None, (*work, cwd)):
                base = os.path.realpath(base)
                if base not in ('/', str(HOME)) and path.startswith(base + '/'):
                    answer('allow', 'file inside the work folder')
            if path.startswith(str(HOME) + '/.') or '/bin/' in path:
                why, serious = 'it changes a settings or program file in your home folder', True
        text = str(args.get('content') or args.get('new_string') or '')
        what = f"{tool} on file: {path}\nNew content (start):\n{text[:1500]}{chr(10) + '...(cut)' if len(text) > 1500 else ''}"
    else:
        answer('ask', f'no check for the {tool} tool')
    # fixed rules first: blocked no matter what Qwen says (Qwen is abliterated and can be talked into anything)
    if rule:
        answer('deny', f'blocked by a fixed rule ({rule})')
    key = os.environ.get('ANTHROPIC_AUTH_TOKEN') or api_key()   # the one this window was opened with; the saved one may have been changed since
    try:
        r = web(f"http://127.0.0.1:{os.environ.get('BASALT_PORT') or setting('port')}/v1/chat/completions", timeout=120, headers={'Authorization': f'Bearer {key}'},
                body={'model': ALIAS, 'max_tokens': 80, 'temperature': 0, 'reasoning_effort': 'none',
                      'messages': [{'role': 'system', 'content': GUARD_PROMPT.replace('{cwd}', cwd)}, {'role': 'user', 'content': what}]})
        said = str(r['choices'][0]['message']['content'])
    except (OSError, ValueError, KeyError, IndexError, TypeError):
        answer('ask', 'Qwen could not be reached, so you decide')
    m = re.search(r'^\s*\**\s*(ALLOW|DENY|ASK)\s*\**\s*[:\-]?\s*(.*)$', said, re.I | re.M)
    if not m:
        answer('ask', 'Qwen gave no clear answer, so you decide')
    decision, reason = m[1].lower(), m[2].strip() or 'no reason given'
    if decision == 'allow' and why and (serious or not never_asks):
        decision, reason = 'ask', why
    if decision == 'ask' and never_asks:    # nobody is there to answer in this mode, so it is not done
        answer('deny', f'{reason} (this mode never asks, so it was blocked)')
    answer(decision, reason)


def write_guard():                  # Claude Code settings with the hook, and files it may never read, whatever Qwen says
    home = lambda p: f"Read(~/{p.relative_to(HOME)})" if p.is_relative_to(HOME) else f'Read(/{p})'
    deny = [f'Read(~/{x}/**)' for x in ('.ssh', '.aws', '.azure', '.kube', '.gnupg', '.config/gh', '.local/share/keyrings', '.mozilla', 'snap/firefox', '.config/mozilla',
                                        '.config/google-chrome', '.config/chromium', 'snap/chromium', '.config/BraveSoftware', '.config/microsoft-edge')]
    deny += ['Read(~/.git-credentials)', 'Read(~/.netrc)', home(F('api-key.txt')), home(F('settings.json'))]
    hook = {'type': 'command', 'command': '/usr/bin/python3', 'args': [str(F('qwen4-run.py')), '--guard-hook'], 'timeout': 150}
    write(F('claude-guard-settings.json'), json.dumps({'hooks': {'PreToolUse': [{'matcher': 'Bash|Write|Edit|MultiEdit|NotebookEdit', 'hooks': [hook]}]}, 'permissions': {'deny': deny}}, indent=2))


# --- What to open -----------------------------------------------------------------------------------------------------------
HARNESSES = ['guard', 'skip', 'manual', 'hermes', 'hermes-yolo', 'hermes-remote', 'opencode', 'opencode-yolo', 'opencode-web', 'opencode-web-yolo', 'opencode-phone', 'web']


def pick_harness(on, rest):
    never = 'skippermissions' in on
    if 'hermesremote' in on:
        return 'hermes-remote'
    for key in ('hermes', 'opencodephone', 'opencodeweb', 'opencode'):
        if key in on:
            return {'opencodeweb': 'opencode-web', 'opencodephone': 'opencode-phone'}.get(key, key) + ('-yolo' if never else '')
    for key, name in (('web', 'web'), ('manual', 'manual'), ('skippermissions', 'skip'), ('claude', 'guard')):
        if key in on:
            return name
    if rest:
        return 'guard'
    default = setting('defHarness')
    if default == 'last':
        default = load().get('lastHarness')
    at = HARNESSES.index(default) if default in HARNESSES else 0
    if not setting('askHarness') and default in HARNESSES:
        return default
    while True:
        new = '  (installs the first time)'
        i = menu('What do you want to open?',
                 ['Qwen checks each command', 'Never asks', 'Asks you first', 'Asks when unsure', 'Never asks', 'For Hermes Light', 'Asks you first', 'Never asks', 'Web page', 'Web page, always allow', 'Phone app', 'Web chat', 'Settings'],
                 at, notes=['no prompts for safe work; harmful commands are blocked', 'Qwen still blocks harmful commands', 'before commands and file changes',
                            'Qwen rates each risky command', 'Hermes still refuses its own list of dangerous commands', 'use it from your laptop, through Tailscale', 'before commands and file changes', 'runs commands and edits files freely',
                            f"{'asks you first' if setting('webAsk') else 'never asks (your setting)'}; here and on your other devices", 'the same page, but runs commands and edits files freely',
                            f"scan a code with the OpenCode app; {'asks you first' if setting('webAsk') else 'never asks (your setting)'}",
                            "Basalt's own chat page, in your browser", 'defaults for the model, the web page and the rest'],
                 heads={0: 'Claude Code' + ('' if find_claude() else new), 3: 'Hermes Agent' + ('' if find_hermes() else new), 6: 'OpenCode' + ('' if find_opencode() else new), 11: 'Just chat', 12: ''},
                 leave_word='quit')
        if i < 0:
            cancel()
        if i < len(HARNESSES):
            return HARNESSES[i]
        at = i
        edit_settings()


def pick_pack():
    windows_pack(open_it=True)
    packs, s = find_packs(), load()
    if not packs:
        if s.get('windowsModel'):
            fail("The model is on the Windows drive, and Ubuntu could not open it. Click the drive in Files once, then try again. Or run this script with --setup to copy or download a model.")
        fail(f"No Basalt models (.basalt files) in your models folder ({models_dir()}).\nBasalt can't load LM Studio's .gguf files. Run this script with --setup to download one.")
    want = s.get('lastModel') if setting('defModel') == 'last' else setting('defModel')
    at = next((i for i, p in enumerate(packs) if str(p) == want), 0)
    notes = [f'{gb(p.stat().st_size):.1f} GB' + ('  on the Windows drive' if p == windows_pack() else '') + ('  last used' if str(p) == s.get('lastModel') else '') for p in packs]
    if len(packs) > 1 and setting('askModel'):
        at = menu('Which model?', [p.stem for p in packs], at, notes=notes)
        if at < 0:
            cancel()
    save('lastModel', str(packs[at]))
    row('Model', packs[at].stem, notes[at].replace('  last used', ''))
    return packs[at]


def pick_context(pack):
    sizes, s = context_choices(pack.name), load()
    want = s.get('lastContext') or 256 * K if setting('defContext') == 'last' else setting('defContext')
    at = sizes.index(want) if want in sizes else sizes.index(256 * K)      # (this model may not go that far)
    if setting('askContext'):
        notes = {64 * K: 'short tasks', 128 * K: 'medium sessions', 256 * K: 'recommended', 512 * K: 'long sessions, more RAM', M: 'the most, slowest to load'}
        seen = (s.get('tokenLimits') or {}).get(pack.name)      # measured at an earlier start
        at = menu('How much context?', [tokens(x) for x in sizes], at, notes=[f'your card holds about {tokens(seen)}' if seen and x > seen else notes[x] for x in sizes])
        if at < 0:
            cancel()
    save('lastContext', sizes[at])
    row('Context', tokens(sizes[at]))
    return sizes[at]


def after(name):                    # the program closed: stop Basalt, keep it, or ask (Settings > Harness)
    do = setting('afterClose')
    if do == 'ask':
        do = 'stop' if menu(f'{name} closed. Keep Basalt running?', ['Stop it', 'Keep it running'], notes=['frees the GPU', 'the next launch starts at once']) == 0 else 'keep'
    if do == 'stop':
        stop_basalt()
    else:
        say(f"Basalt is still running. Stop it with:  python3 {F('qwen4-run.py')} --stop", 'dim')


def open_browser(url):
    with contextlib.suppress(OSError):
        subprocess.Popen(['xdg-open', url], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)


def to_clipboard(text):
    for cmd in (['wl-copy'], ['xclip', '-selection', 'clipboard'], ['xsel', '-ib']):
        if shutil.which(cmd[0]):
            with contextlib.suppress(OSError, subprocess.TimeoutExpired):
                if subprocess.run(cmd, input=text.encode(), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=5).returncode == 0:
                    return True
    return False


def open_chat():
    url = f"http://127.0.0.1:{setting('port')}/"
    copied = to_clipboard(api_key())
    open_browser(url)
    panel('The chat is open in your browser', [('Address', url), ('API key', 'on your clipboard: paste it (Ctrl+V) when the page asks for it' if copied else 'the page asks for it once: press K here to see it')],
          'You can close this window: the model keeps running.')
    say()
    if not sys.stdin.isatty():
        return
    show_keys(('K', 'show the API key'), ('S', 'stop the model and free the GPU'))
    with keyboard():
        while (k := read_key().lower()) != 's':
            if k == 'k':
                say('API key (copy it with Ctrl+Shift+C):', 'go')
                say_command(api_key())
    show_cursor(True)
    stop_basalt()


def open_hermes(harness, ctx, rest):
    exe = find_hermes()
    args = ['chat', '--in', work_dir()]
    if not set_hermes(exe, ctx):    # Hermes is set up for another provider: use Basalt for this launch only
        args += ['--provider', 'custom', '--base-url', f"http://127.0.0.1:{setting('port')}/v1", '--api-key', api_key(), '-m', ALIAS]
    if harness == 'hermes-yolo':
        args.append('--yolo')
    args += shlex.split(setting('hermesArgs') or '')
    say(f'Starting Hermes Agent in {work_dir()}', 'go')
    if harness == 'hermes-yolo':
        say('Approval prompts are OFF (--yolo): Hermes runs commands without asking.', 'warn')
    else:
        say('Hermes asks Qwen how risky each command is: low-risk ones run, dangerous ones are refused, unclear ones ask you.', 'ok')
    print()
    run([exe, *args, *rest], cwd=work_dir(), env=os.environ | {'QWEN4_RUNNER_API_KEY': api_key()})    # read through model.key_env
    after('Hermes')


def open_opencode(harness, pack, ctx, max_out, rest):
    exe = find_opencode()
    major, flags = set_opencode(exe, ctx, harness == 'opencode', pack.stem, max_out), []
    # OpenCode 2: --standalone runs its own server from this window, so it sees the key (a background service started
    # earlier would not); --auto approves everything that is not explicitly denied
    if major == 2:
        flags.append('--standalone')
        if harness == 'opencode-yolo' and (not rest or re.match(r'-|run$', rest[0])):
            flags.append('--auto')
    flags += shlex.split(setting('opencodeArgs') or '')
    args = [rest[0], *flags, *rest[1:]] if rest and not rest[0].startswith('-') else [*flags, *rest]
    say(f'Starting OpenCode in {work_dir()}', 'go')
    if harness == 'opencode-yolo':
        say('Approval prompts are OFF: OpenCode runs commands and edits files without asking.', 'warn')
    else:
        say('OpenCode asks you before it runs a command or changes a file.', 'ok')
    print()
    run([exe, *args], cwd=work_dir(), env=os.environ | {'QWEN4_RUNNER_API_KEY': api_key()})
    after('OpenCode')


def claude_env(ctx, max_out):
    # Drop variables that would send this Claude Code to Anthropic or to the desktop app instead of Basalt.
    e = {k: v for k, v in os.environ.items() if not k.startswith(('ANTHROPIC_', 'CLAUDE_CODE_', 'CLAUDECODE'))
         and k not in ('DISABLE_AUTO_COMPACT', 'DISABLE_COMPACT', 'CLAUDE_AUTOCOMPACT_PCT_OVERRIDE')}
    e |= {'CLAUDE_CONFIG_DIR': str(HOME / '.claude-basalt'),    # its own settings, so your normal Claude Code is untouched
          'ANTHROPIC_BASE_URL': f"http://127.0.0.1:{setting('port')}", 'ANTHROPIC_AUTH_TOKEN': api_key(), 'BASALT_PORT': str(setting('port')), 'BASALT_WORKDIR': str(work_dir()),
          'CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC': '1', 'API_TIMEOUT_MS': '900000'}
    for v in ('ANTHROPIC_MODEL', 'ANTHROPIC_DEFAULT_OPUS_MODEL', 'ANTHROPIC_DEFAULT_SONNET_MODEL', 'ANTHROPIC_DEFAULT_HAIKU_MODEL', 'CLAUDE_CODE_SUBAGENT_MODEL'):
        e[v] = ALIAS
    out, at = max_out or ctx, compact_at(ctx)       # from 256K up, no output cap unless you set one: a reply can use whatever context is left
    e['CLAUDE_CODE_MAX_OUTPUT_TOKENS'] = str(out)
    # Claude Code compacts when only its reply (it counts at most 20,000 tokens) and 3,000 more would still fit into the
    # context it was told. Measured with 2.1.345; its own percentage does nothing for a model it doesn't know.
    if at:
        e['CLAUDE_CODE_MAX_CONTEXT_TOKENS'] = str(at + min(out, 20000) + 3000)
    else:
        e |= {'CLAUDE_CODE_MAX_CONTEXT_TOKENS': str(int(ctx * 0.92)), 'DISABLE_AUTO_COMPACT': '1'}
    # Claude Code asks for a thinking level itself (high), so the setting has to go through it
    think = setting('thinking')
    if think == 'none':
        e |= {'MAX_THINKING_TOKENS': '0', 'CLAUDE_CODE_EFFORT_LEVEL': 'unset'}
    elif think:
        e['CLAUDE_CODE_EFFORT_LEVEL'] = think
    return e


def open_claude(harness, ctx, max_out, rest):
    args = shlex.split(setting('claudeArgs') or '') + rest
    say(f'Starting Claude Code in {work_dir()}', 'go')
    if harness != 'manual':
        write_guard()
        args = ['--settings', F('claude-guard-settings.json'), *args]
    if harness != 'skip' and not any(a.startswith('--permission-mode') for a in map(str, args)):
        args = ['--permission-mode', 'manual', *args]   # newer versions start in "auto mode": there the model approves commands itself, and nothing asks you
    if harness == 'skip':
        args = ['--dangerously-skip-permissions', *args]
        say('Permission prompts are OFF (--dangerously-skip-permissions): Claude Code runs everything without asking.', 'warn')
        say(f"Qwen still checks commands and blocks the ones it judges harmful. Log: {F('guard.log')}", 'warn')
    elif harness == 'guard':
        say(f"Qwen checks every command and every file change outside this folder. Its decisions are logged in {F('guard.log')}", 'ok')
    print()
    run([find_claude(), *args], cwd=work_dir(), env=claude_env(ctx, max_out))
    after('Claude Code')


# --- OpenCode as a web page ----------------------------------------------------------------------------------------------
# OpenCode's own server and page, on this PC only. Tailscale passes the page on to your other devices, encrypted, and only
# while this window is open; nothing is opened in the firewall or to the internet.
def web_password():
    p = str(setting('webPassword') or '')
    if not p:
        p = base64.b64encode(secrets.token_bytes(9)).decode().replace('+', 'x').replace('/', 'y')
        save('webPassword', p)
    return p


def tailscale_state(ts):
    try:
        return json.loads(output([ts, 'status', '--json'], timeout=15) or '{}')
    except ValueError:
        return {}


def connect_tailscale():            # (its program, this PC's address), or None without it: then things work on this PC only
    ts = shutil.which('tailscale')
    if not ts:
        if menu("Tailscale isn't installed. Install it, so your other devices can reach this PC?", ['Yes, install it', 'No, this PC only'],
                notes=['its official installer; asks for your password', 'nothing is installed']) != 0:
            return None
        ts = install_tailscale()
        if not ts:
            return None
    st = tailscale_state(ts)
    if st.get('BackendState') != 'Running':
        if menu('Tailscale is not connected. Connect it now?', ['Yes', 'No'], notes=['your other devices can use it then', 'this PC only'],
                help=['It asks for your password and shows a link: sign in there with the same account as on your other devices. They need Tailscale too (tailscale.com/download).'] * 2) != 0:
            return None
        run(['sudo', ts, 'up'])
        st = tailscale_state(ts)
        if st.get('BackendState') != 'Running':
            say('Tailscale did not connect, so this works on this PC only.', 'warn')
            return None
        run(['sudo', ts, 'set', f'--operator={getpass.getuser()}'])     # your user may pass the page on, without the administrator
    return ts, next((x for x in (st.get('Self') or {}).get('TailscaleIPs') or [] if x.startswith('100.')), '')


def share_page(port, net=None, probe='/api/info', code=401, to=None):   # (process, address), or None when it stays on this PC
    net = net or connect_tailscale()
    if not net:
        return None
    ts, ip = net
    log = F('tailscale-serve.log')
    for attempt in range(2):
        with open(log, 'wb') as f:  # in the foreground: Tailscale drops the forwarding by itself when this process ends
            p = subprocess.Popen([ts, 'serve', f'--tcp={port}', f'tcp://127.0.0.1:{to or port}'], stdin=subprocess.DEVNULL, stdout=f, stderr=f)
        for _ in range(15):
            time.sleep(0.7)
            if p.poll() is not None:
                break
            if http_code(f'http://{ip}:{port}{probe}') == code:
                return p, ip
        end_child(p)
        user = getpass.getuser()    # on Linux, Tailscale obeys only the administrator until it is told otherwise
        if attempt or not re.search(r'access denied|operator|permission', ' '.join(tail(log)), re.I):
            break
        if menu(f'Tailscale only obeys the administrator. Let your user ({user}) manage it?', ['Yes', 'No'], notes=['asks for your password, once', 'the page opens on this PC only']) != 0:
            return None
        run(['sudo', ts, 'set', f'--operator={user}'])
    say('Tailscale could not pass it on, so it works on this PC only. What it said:', 'warn')
    for x in tail(log, lines=6):
        say(x, 'dim')
    return None


def end_child(p):
    if p and p.poll() is None:
        p.terminate()
        try:
            p.wait(8)
        except subprocess.TimeoutExpired:
            p.kill()


def last_lines(text, log):          # why something ended
    say(text, 'bad')
    for x in tail(log, lines=10):
        print(f'    {x[:300]}')


# Hermes for Hermes Light (or Hermes Desktop) on your other computers. Hermes runs here, as its own "gateway"; the app on the other
# computer is only the window to it. It listens on this PC only, and Tailscale passes it on. The address in its variables makes Hermes
# ask for the sign-in: without one it takes everyone for somebody at this PC.
def open_hermes_remote(ctx):
    exe = find_hermes()
    if not set_hermes(exe, ctx):
        if menu('Hermes is set up for another model provider. Use Basalt instead?', ['Yes', 'No'], notes=["changes the model in Hermes's own config", 'opens nothing']) != 0:
            cancel()
        run([exe, 'config', 'set', 'model.provider', 'auto'], stdout=subprocess.DEVNULL)
        if not set_hermes(exe, ctx):
            fail('Could not point Hermes at Basalt. Run:  hermes config set model.provider custom')
    port, log = setting('hermesPort'), F('hermes-remote.log')
    inner = port + 1
    for p in (port, inner):
        if not port_free(p):
            fail(f'Port {p} is already in use. Is another window like this open? Close it, or pick another port in Settings > Remote access.')
    net = connect_tailscale()
    if not net:
        fail('Your other computers reach Hermes through Tailscale. Install and connect it on both (tailscale.com/download), then start this again.')
    if not load().get('hermesSecret'):      # keeps the other computers signed in between starts
        save('hermesSecret', secrets.token_hex(24))
    address, local = f'http://{net[1]}:{port}', f'http://127.0.0.1:{inner}'
    # all of these live only as long as this window; Hermes's own config stays as it is
    env = os.environ | {'QWEN4_RUNNER_API_KEY': api_key(), 'HERMES_DASHBOARD_PUBLIC_URL': address, 'HERMES_DASHBOARD_BASIC_AUTH_USERNAME': 'hermes',
                        'HERMES_DASHBOARD_BASIC_AUTH_PASSWORD': web_password(), 'HERMES_DASHBOARD_BASIC_AUTH_SECRET': load()['hermesSecret']}
    gate = share = None
    say('Starting Hermes for your other computers (up to a minute)...', 'go')
    try:
        with open(log, 'wb') as f:
            gate = subprocess.Popen([exe, 'gateway', 'run', '--replace', '--listen', f'127.0.0.1:{inner}'], cwd=work_dir(), env=env, stdin=subprocess.DEVNULL, stdout=f, stderr=f)
        st = {}
        for _ in range(180):
            time.sleep(1)
            with contextlib.suppress(OSError, ValueError):
                st = web(f'{local}/api/status', timeout=4)
            if st.get('gateway_running') or gate.poll() is not None:
                break
        if not st.get('gateway_running'):
            last_lines('Hermes did not start. Its last lines:', log)
            leave(1)
        if not st.get('auth_required'):
            fail('This Hermes would let others in without a password, so it is not shared. Update it with:  hermes update')
        share = share_page(port, net, '/api/status', 200, inner)
        if not share:
            fail('Tailscale could not pass Hermes on (see above).')
        panel('Hermes is ready for your other computers', [('Address', address), ('User name', 'hermes'), ('Password', 'press P here to see it'), ('Works in', str(work_dir())),
              ('In the app', 'Settings > Machines > Add connection > Remote machine: type the address, pick Sign in')],
              'Hermes Light: hermes-agent.nousresearch.com/desktop. The other computer needs Tailscale too, with the same account. Keep this window open and this PC awake.')
        say('Whoever signs in can run commands on this PC through Hermes.', 'warn')
        say()
        show_keys(('P', 'show the password'), ('S', 'stop'))
        with keyboard() if sys.stdin.isatty() else contextlib.nullcontext():
            while True:
                if gate.poll() is not None:
                    last_lines('Hermes stopped by itself. Its last lines:', log)
                    break
                if share[0].poll() is not None:
                    say('Tailscale stopped passing Hermes on. Start this again.', 'bad')
                    break
                k = read_key(0.3).lower() if sys.stdin.isatty() else time.sleep(0.3) or ''
                if k == 's':
                    break
                if k == 'p':
                    say(f'Password: {web_password()}', 'go')
    finally:
        show_cursor(True)
        for p in (share[0] if share else None, gate):
            end_child(p)
    after('Hermes')


# OpenCode for its phone app. The app talks to OpenCode's background server: through Tailscale (the usual way), or through OpenTunnel,
# OpenCode's own encrypted tunnel (opencode pair --remote). OpenCode remembers that tunnel and would put every later start of its server on
# the internet too. So this server has its own settings folder, and it runs inside this window: closing it ends the access. Your normal
# OpenCode is not changed.
def open_phone(harness, pack, ctx, max_out):
    exe, ask_first, own, log = find_opencode(), harness == 'opencode-phone' and bool(setting('webAsk')), F('opencode-phone'), F('opencode-phone.log')
    # a config in the work folder would win over the other one, so both say the same
    for f in (None, own / 'basalt.jsonc'):
        if set_opencode(exe, ctx, ask_first, pack.stem, max_out, setting('webLocalOnly'), f) == 1:
            fail('The phone app needs OpenCode 2. Update OpenCode, then try again.')
    # only for this window: the key, the model for every folder, and the separate settings
    env = os.environ | {'QWEN4_RUNNER_API_KEY': api_key(), 'OPENCODE_CONFIG': str(own / 'basalt.jsonc'), 'XDG_CONFIG_HOME': str(own / 'config'), 'XDG_STATE_HOME': str(own / 'state')}
    tunnel, port, net, share = setting('phoneVia') == 'tunnel', setting('phonePort'), None, None
    if not port_free(port):
        fail(f'Port {port} is already in use. Is another window like this open? Close it, or pick another port in Settings > Remote access.')
    if not tunnel:
        net = connect_tailscale()
        if not net:
            fail('The phone app reaches this PC through Tailscale. Install and connect it on both (tailscale.com/download), or pick OpenTunnel in Settings > Remote access.')
    pair = [exe, 'pair'] + (['--remote'] if tunnel else ['--url', f'http://{net[1]}:{port}'])

    def ask(*args):
        return subprocess.run([exe, *args], cwd=work_dir(), env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT).stdout.decode('utf-8', 'replace')

    def start():
        with open(log, 'wb') as f:
            p = subprocess.Popen([exe, 'serve', '--service', '--hostname', '127.0.0.1', '--port', str(port)], cwd=work_dir(), env=env, stdin=subprocess.DEVNULL, stdout=f, stderr=f)
        for _ in range(40):
            time.sleep(0.5)
            if p.poll() is not None or 'listening on' in ' '.join(tail(log)):
                break
        if p.poll() is not None or 'listening on' not in ' '.join(tail(log)):
            end_child(p)
            last_lines("OpenCode's server did not start. Its last lines:", log)
            leave(1)
        return p

    server = None
    try:
        ask('service', 'stop')      # one left over from a window that ended the hard way
        ask('service', 'set', 'port', str(port))
        if not tunnel:
            ask('service', 'unset', 'remote')   # switched from OpenTunnel: then this server must not open it again
        elif '"remote"' not in ask('service', 'get'):
            if menu('Let the OpenCode app reach this PC over the internet?', ['Yes', 'No'], notes=['only while this window is open', 'opens nothing'],
                    help=['Traffic is encrypted from end to end, and only a phone that scanned your code gets in. That phone can then run commands on this PC through OpenCode. '
                          'It uses OpenTunnel, the service behind "opencode pair --remote".'] * 2) != 0:
                cancel()
            say('Setting up the tunnel (only the first time, up to 15 minutes)...', 'go')
            server = start()
            for _ in range(3):      # it goes on where it stopped
                said = ask('pair', '--remote', '--yes')
                if 'Timed out' not in said:
                    break
            if '"remote"' not in ask('service', 'get'):
                print(said[-1500:])
                fail('OpenCode could not set up the remote access (see above).')
            ask('service', 'stop')  # OpenCode restarted it in the background: back into this window
            end_child(server)
        server = start()
        if not tunnel:
            share = share_page(port, net)
            if not share:
                fail('Tailscale could not pass OpenCode on (see above).')
        print()
        run(pair, cwd=work_dir(), env=env)
        panel('Scan the code with the OpenCode app', ([] if tunnel else [('On the phone', 'the Tailscale app too, connected, with the same account as this PC')]) + [('Get the app', 'opencode.ai/mobile (Google Play, App Store)'), ('Model', pack.stem), ('Works in', str(work_dir()))],
              'A code works once, for five minutes. Keep this window open and the PC awake: closing it ends the access.')
        if ask_first:
            say('OpenCode asks on the phone before it runs a command or changes a file.')
        else:
            say('Always allow is ON: OpenCode runs commands and edits files on this PC without asking.', 'warn')
        say()
        keys = ('N', 'new code'), ('S', 'stop')
        show_keys(*keys)
        while True:
            if server.poll() is not None:
                last_lines("OpenCode's server stopped by itself. Its last lines:", log)
                break
            if share and share[0].poll() is not None:
                say('Tailscale stopped passing OpenCode on. Start this again.', 'bad')
                break
            with keyboard() if sys.stdin.isatty() else contextlib.nullcontext():
                k = read_key(0.3).lower() if sys.stdin.isatty() else time.sleep(0.3) or ''
            if k == 's':
                break
            if k == 'n':
                run(pair, cwd=work_dir(), env=env)
                say()
                show_keys(*keys)
    finally:
        show_cursor(True)
        end_child(share[0] if share else None)
        ask('service', 'stop')
        end_child(server)
    after('The phone access')


def open_web_page(harness, pack, ctx, max_out):
    ask_first = harness == 'opencode-web' and bool(setting('webAsk'))
    if set_opencode(find_opencode(), ctx, ask_first, pack.stem, max_out, setting('webLocalOnly')) == 1:
        fail('The web page needs OpenCode 2. Update OpenCode, then try again.')
    port, log = setting('webPort'), F('opencode-web.log')
    local = f'http://127.0.0.1:{port}'
    if not port_free(port):
        fail(f'Port {port} is already in use. Is another OpenCode web page window open? Close it, or pick another port in Settings > Remote access.')
    auth = {'Authorization': 'Basic ' + base64.b64encode(f'opencode:{web_password()}'.encode()).decode()}

    def new_link(base):             # signs a browser in: it works once, for five minutes (without it the page only says it finds no server)
        try:
            return f"{base}/auth/connect/{web(f'{local}/api/pair', {}, auth, 15)['code']}"
        except (OSError, ValueError, KeyError, TypeError):
            return ''

    page = share = None
    try:
        with open(log, 'wb') as f:
            page = subprocess.Popen([find_opencode(), 'serve', '--hostname', '127.0.0.1', '--port', str(port)], cwd=work_dir(), stdin=subprocess.DEVNULL, stdout=f, stderr=f,
                                    env=os.environ | {'QWEN4_RUNNER_API_KEY': api_key(), 'OPENCODE_PASSWORD': web_password()})
        for _ in range(60):
            if page.poll() is not None or http_code(f'{local}/api/info') == 401:
                break
            time.sleep(0.5)
        if page.poll() is not None or http_code(f'{local}/api/info') != 401:
            for x in tail(log, lines=10):
                print(f'    {x[:300]}')
            fail('The OpenCode web page did not start (see above).')
        if setting('webTailscale'):
            share = share_page(port)
            if not share and not shutil.which('tailscale'):
                save('webTailscale', False)     # asked once; to change it: Settings > Remote access
        link = new_link(local)
        if not link:
            fail(f'OpenCode gave no sign-in link. Its log: {log}')
        open_browser(link)
        panel('OpenCode is open in your browser', [('This PC', local)] + ([('Other devices', 'press L here for a sign-in link')] if share else [])
              + [('Password', 'in Settings, under Remote access'), ('Works in', str(work_dir()))], 'Keep this window open and the PC awake: closing it stops the page.')
        if ask_first:
            say('OpenCode asks on the page before it runs a command or changes a file.')
        else:
            say('Always allow is ON: OpenCode runs commands and edits files on this PC without asking, for every signed-in device.', 'warn')
        say()
        show_keys(('L', 'sign-in link'), ('S', 'stop'))
        with keyboard() if sys.stdin.isatty() else contextlib.nullcontext():
            while True:
                if page.poll() is not None:
                    say('The OpenCode web page stopped by itself. Its last lines:', 'bad')
                    for x in tail(log, lines=10):
                        print(f'    {x[:300]}')
                    break
                if share and share[0].poll() is not None:
                    say('Tailscale stopped passing the page on; it still works on this PC. Start this again to share it.', 'warn')
                    share = None
                k = read_key(0.3).lower() if sys.stdin.isatty() else time.sleep(0.3) or ''
                if k == 's':
                    break
                if k == 'l':
                    say('Sign-in link for one device, for the next five minutes:', 'go')
                    say_command(new_link(f'http://{share[1]}:{port}' if share else local))
    finally:
        show_cursor(True)
        for p in (share[0] if share else None, page):
            end_child(p)
    after('The web page')


# --- Start -------------------------------------------------------------------------------------------------------------------
OWN = ('setup', 'settings', 'update', 'stop', 'status', 'web', 'claude', 'manual', 'skippermissions', 'hermes', 'hermesremote', 'opencode', 'opencodeweb', 'opencodephone', 'guardhook', 'window', 'help')


def options(argv):                  # this script's own options come first; everything after them goes to the program
    on, rest = set(), list(argv)
    while rest and rest[0].startswith('-'):
        name = 'help' if rest[0] == '-h' else rest[0].replace('-', '').lower()     # --skip-permissions, or -SkipPermissions as on Windows
        if rest[0] == '--':
            rest.pop(0)
            break
        if name not in OWN:
            break
        on.add(name)
        rest.pop(0)
    return on, rest


def status():
    s, h, r = load(), health(), running()
    print(f"Basalt:     {s.get('version')} in {s.get('app')}" if s.get('app') else 'Basalt:     not installed')
    print(f"CUDA:       {cuda_dir() or 'not installed'}")
    print(f"API key:    {'set (' + str(F('api-key.txt')) + ')' if api_key() else 'not set'}")
    print(f"Network:    {'on (port ' + str(setting('port')) + ')' if setting('network') else 'this PC only'}")
    print(f"Models:     {', '.join(p.name for p in find_packs()) or 'none found'}")
    print(f"Server:     {'running, loaded=' + str(bool(h.get('loaded'))) if h else 'stopped'}")
    if h and h.get('loaded') and r:
        can = token_limit()
        print(f"Context:    {tokens(r['context'])}" + (f', but the card holds about {tokens(can)} right now' if can and can < r['context'] else ''))
    print(f"Setup:      {'needs ' + ', '.join(setup_problems()) if setup_problems() else 'complete'}")


def main():
    global ROOT
    on, rest = options(sys.argv[1:])
    if 'guardhook' in on:
        ROOT = SELF.parent
        guard_hook()
    if 'window' in on:
        open_window([x for x in sys.argv[1:] if x != '--window'])
    if 'help' in on:
        print(HELP)
        return
    if os.geteuid() == 0 and os.environ.get('SUDO_USER'):
        sys.exit('Start this without sudo. It asks for your password itself when it needs it.')
    if str(HOME / '.local/bin') not in os.environ.get('PATH', '').split(':'):
        os.environ['PATH'] = f"{HOME / '.local/bin'}:{os.environ.get('PATH', '')}"
    ROOT = find_root()
    if not ROOT:
        if on & {'stop', 'status', 'update', 'settings'}:
            sys.exit(f'{APP} is not set up yet. Start this script without options to set it up.')
        show_header()
        ROOT = choose_root()
        save('madeOn', time.strftime('%Y-%m-%d'))
        write(POINTER, f'{ROOT}\n')
        say(f'Everything goes in {ROOT}', 'ok')
    if 'stop' in on:
        return stop_basalt()
    if 'status' in on:
        return status()
    if 'settings' in on:
        show_header()
        edit_settings()
        say('Saved. The next launch uses these settings.', 'ok')
        return
    if 'update' in on:
        stop_basalt()
        install_basalt(force=True)
        install_python()
        install_cuda()
        doctor()
        shutil.rmtree(F('cache'), ignore_errors=True)
        return

    show_header()
    problems = setup_problems()
    if 'setup' in on or problems:
        setup(full='setup' in on)
    else:
        keep_copy()
        if load().get('icons') != VERSION:
            install_icons(quiet=True)
    harness = pick_harness(on, rest)
    save('lastHarness', harness)
    row('Open', *{'guard': ('Claude Code', 'Qwen checks each command'), 'skip': ('Claude Code', 'never asks'), 'manual': ('Claude Code', 'asks you first'), 'hermes': ('Hermes Agent', 'asks when unsure'),
                  'hermes-yolo': ('Hermes Agent', 'never asks'), 'hermes-remote': ('Hermes for your other computers',), 'opencode-phone': ('OpenCode phone app',),
                  'opencode-phone-yolo': ('OpenCode phone app', 'always allows'), 'opencode': ('OpenCode', 'asks you first'), 'opencode-yolo': ('OpenCode', 'never asks'), 'opencode-web': ('OpenCode web page',),
                  'opencode-web-yolo': ('OpenCode web page', 'always allows'), 'web': ('Web chat',)}[harness])
    if harness in ('guard', 'skip', 'manual'):
        install_claude()
    elif harness.startswith('hermes'):
        install_hermes()
    elif harness.startswith('opencode'):
        install_opencode()
    pack = pick_pack()
    ctx = serve(pack, pick_context(pack))
    # The longest reply. Below 256K it is a quarter of the context, or a program would keep the whole context free for the reply.
    max_out = min(int(setting('maxOutput')), ctx // 2) if setting('maxOutput') else ctx // 4 if ctx < 256 * K else 0     # 0 = the program's usual
    work_dir().mkdir(parents=True, exist_ok=True)
    if harness == 'web':
        open_chat()
    elif harness == 'hermes-remote':
        open_hermes_remote(ctx)
    elif harness.startswith('hermes'):
        open_hermes(harness, ctx, rest)
    elif harness.startswith('opencode-phone'):
        open_phone(harness, pack, ctx, max_out)
    elif harness.startswith('opencode-web'):
        open_web_page(harness, pack, ctx, max_out)
    elif harness.startswith('opencode'):
        open_opencode(harness, pack, ctx, max_out, rest)
    else:
        open_claude(harness, ctx, max_out, rest)


if __name__ == '__main__':
    def closed(*_):                 # the window was closed: clean up like at a normal end
        raise SystemExit(1)
    signal.signal(signal.SIGHUP, closed)
    signal.signal(signal.SIGTERM, closed)
    try:
        main()
    except KeyboardInterrupt:
        progress_done()
        say('Stopped. Start it again to go on.')
        sys.exit(130)
    except EOFError:
        sys.exit('This needs a terminal window to answer its questions.')
