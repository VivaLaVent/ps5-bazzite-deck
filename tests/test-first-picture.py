"""Plays gamescope and Steam against first-picture and writes down what the TV would show, and how often it is set up.

As on the console: gamescope shows no window before GAMESCOPECTRL_BASELAYER_APPID says whose, which Steam sets together
with its own window. Without a window it keeps the last one's picture. Steam's update window is plain white and there
for a moment at every start.
"""
import ctypes as C
import importlib.machinery
import importlib.util
import os
import subprocess
import sys
import time

HELPER = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                      '../image/features/session/files/usr/libexec/ps5/first-picture')
LOAD = f'''import importlib.machinery as m, importlib.util as u, sys
l = m.SourceFileLoader("first_picture", {HELPER!r})
fp = u.module_from_spec(u.spec_from_loader("first_picture", l))
l.exec_module(fp)
'''
LIVE = os.path.join(sys.argv[1], 'live')
with open(LIVE, 'w') as f:
    f.write('Y\n')
space = {}
exec(LOAD, space)
fp = space['fp']
X = fp.X
X.XQueryTree.argtypes = (C.c_void_p, C.c_ulong) + (C.c_void_p,) * 4
X.XDeleteProperty.argtypes = (C.c_void_p, C.c_ulong, C.c_ulong)
X.XSync.argtypes = (C.c_void_p, C.c_int)
UI, UPDATE = b'steamwebhelper\0steam\0', b'steam\0steam\0'
ATOMS = (b'GAMESCOPE_FOCUSED_WINDOW', b'GAMESCOPE_FOCUSABLE_WINDOWS', b'GAMESCOPECTRL_BASELAYER_APPID',
         b'GAMESCOPE_DISPLAY_HDR_ENABLED')
failed = 0


def windows(dpy, root):
    a, b, kids, n = C.c_ulong(), C.c_ulong(), C.POINTER(C.c_ulong)(), C.c_uint()
    X.XQueryTree(dpy, root, C.byref(a), C.byref(b), C.byref(kids), C.byref(n))
    return kids[:n.value]


def put(dpy, root, name, values):
    data = (C.c_ulong * max(1, len(values)))(*values)
    X.XChangeProperty(dpy, root, X.XInternAtom(dpy, name, 0), fp.CARDINAL, 32, fp.REPLACE, data, len(values))


def play(name, steam, want, hdr=(), rate=120, live=True, limits='', seconds=2.4):
    """steam: its windows, each (from, has something to show from, until, what it shows, class)

    The first picture sets the TV up. Without live, or at 60 Hz, HDR on and off do too. That is once at most.
    """
    global failed
    dpy = X.XOpenDisplay(None)
    X.XSetErrorHandler(fp.IGNORE)
    root = X.XDefaultRootWindow(dpy)
    for atom in ATOMS:
        X.XDeleteProperty(dpy, root, X.XInternAtom(dpy, atom, 0))
    put(dpy, root, b'GAMESCOPE_DISPLAY_SUPPORTS_HDR', [1])
    put(dpy, root, b'GAMESCOPE_DISPLAY_REFRESH_RATE_FEEDBACK', [rate])
    X.XSync(dpy, 0)
    code = LOAD + f'fp.LIVE_HDR = {LIVE if live else "/none"!r}\n{limits}\nsys.exit(fp.main())'
    helper = subprocess.Popen([sys.executable, '-c', code], stdout=subprocess.PIPE, text=True)
    begin, hdr, mine, seen, last, shown, setups = time.monotonic(), list(hdr), {}, {}, {}, [], 0
    while (t := time.monotonic() - begin) < seconds:
        while hdr and t >= hdr[0][0]:
            put(dpy, root, b'GAMESCOPE_DISPLAY_HDR_ENABLED', [hdr.pop(0)[1]])
            setups += bool(shown and (not live or rate <= 60))
        for i, (start, _, stop, _, kind) in enumerate(steam):
            if t >= start and i not in mine:
                mine[i] = X.XCreateSimpleWindow(dpy, root, 0, 0, 100, 100, 0, 0, 0)
                fp.set_cardinal(dpy, mine[i], b'STEAM_GAME', fp.STEAM)
                X.XChangeProperty(dpy, mine[i], X.XInternAtom(dpy, b'WM_CLASS', 0), 31, 8, 0, kind, len(kind))
                X.XMapWindow(dpy, mine[i])
                if kind != UPDATE:
                    put(dpy, root, b'GAMESCOPECTRL_BASELAYER_APPID', [fp.STEAM])
            if stop and t >= stop and mine.get(i):
                X.XDestroyWindow(dpy, mine[i])
                mine[i] = 0
        X.XSync(dpy, 0)
        # gamescope: the newest of Steam's windows that has something to show, once it knows that it is about Steam
        app = X.XInternAtom(dpy, b'STEAM_GAME', 0)
        there = [w for w in windows(dpy, root) if fp.cardinals(dpy, w, app) == [fp.STEAM]]
        for w in there:
            seen.setdefault(w, (len(seen), t))
        there.sort(key=lambda w: seen[w], reverse=True)
        look = {w: steam[i][3] if t >= steam[i][1] else None for i, w in mine.items()}
        told = fp.STEAM in fp.cardinals(dpy, root, X.XInternAtom(dpy, b'GAMESCOPECTRL_BASELAYER_APPID', 0))
        ready = [w for w in there if told and t - seen[w][1] > 0.01 and look.get(w, 'black')]
        for atom, value in ((ATOMS[0], ready[:1]), (ATOMS[1], [v for w in there for v in (w, fp.STEAM, 1)])):
            if last.get(atom) != value:
                last[atom] = value
                put(dpy, root, atom, value)
        if ready and look.get(ready[0], 'black') != (shown[-1][1] if shown else None):
            setups += not shown
            shown.append((t, look.get(ready[0], 'black')))
        X.XSync(dpy, 0)
        time.sleep(0.004)
    left = 'left running' if helper.poll() is None else f'ended with {helper.returncode}'
    helper.kill()
    helper.communicate()
    X.XCloseDisplay(dpy)
    white = sum(b[0] - a[0] for a, b in zip(shown, shown[1:] + [(seconds, '')]) if a[1] == 'white')
    if [what for _, what in shown] == want and white < 0.15 and setups == 1 and left == 'ended with 0':
        print(f'ok   {name}')
    else:
        failed = 1
        print(f'FAIL {name}: {shown}, white for {white:.2f} s, {setups} setups, helper {left}, want {want}')


blink = (0.5, 0.51, 0.54, 'white', UPDATE)
ui = (1.6, 2.0, None, 'Steam', UI)
hdr_blink = ((0.7, 1), (0.9, 0))
play('every start: black, not white, until Steam has a picture', [blink, ui], ['black', 'white', 'black', 'Steam'],
     hdr_blink)
play("the update window isn't seen", [ui], ['black', 'Steam'])
play('Steam updates itself first: that is shown', [(0.4, 0.45, 1.3, 'progress', UPDATE), (1.6, 2.0, None, 'Steam', UI)],
     ['black', 'progress', 'black', 'Steam'])
play('HDR would set the TV up again: after its on and off', [ui], ['black', 'Steam'], hdr_blink, live=False)
play('the same at 60 Hz', [ui], ['black', 'Steam'], hdr_blink, rate=60)
play('the same, and the update window comes first', [blink, ui], ['black', 'Steam'], hdr_blink, live=False)
play('the same, and Steam updates itself first', [(0.4, 0.45, 1.3, 'progress', UPDATE), (2.4, 2.8, None, 'Steam', UI)],
     ['black', 'Steam'], ((1.7, 1), (1.9, 0)), live=False, limits='fp.NO_WORD = 0.6', seconds=3.2)
play('the same, and Steam says nothing about HDR', [ui], ['black', 'Steam'], live=False, limits='fp.NO_WORD = 0.6')
play('Steam is there already', [(0, 0, None, 'Steam', UI)], ['Steam'], seconds=1)
play("a window of Steam's that it doesn't know", [(1.0, 1.5, None, 'Steam', b'x\0y\0')], ['black', 'Steam'],
     limits='fp.GIVE_UP = 2')
play('Steam never comes', [], ['black'], limits='fp.GIVE_UP = 1', seconds=1.5)
sys.exit(failed)
