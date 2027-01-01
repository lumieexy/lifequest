"""Makes every LifeQuesting sound effect from scratch. Needs numpy and ffmpeg. Run: python sfx/make_sounds.py"""
import pathlib, subprocess
import numpy as np

SR = 44100
OUT = pathlib.Path(__file__).parent
rng = np.random.default_rng(7)


def t(sec): return np.arange(int(SR * sec)) / SR


def sweep(f0, f1, sec): return 2 * np.pi * np.cumsum(f0 * (f1 / f0) ** (t(sec) / sec)) / SR


def pulse(ph): return sum(np.sin(k * ph) / k for k in (1, 3, 5, 7))  # soft 8-bit square


def bell(f, sec): return sum(a * np.sin(2 * np.pi * f * r * t(sec)) * np.exp(-t(sec) * d) for r, a, d in ((1, 1, 5), (2, .5, 7), (3, .22, 10), (4.2, .1, 16)))


def chip(f, sec, d=7): return pulse(2 * np.pi * f * t(sec)) * np.exp(-t(sec) * d)


def noise(sec, smooth): return np.convolve(rng.standard_normal(int(SR * sec)), np.ones(smooth) / smooth, 'same') * smooth ** .5


def mix(total, *parts):
    out = np.zeros(int(SR * total))
    for at, vol, s in parts:
        i = int(SR * at); s = s[:len(out) - i]; out[i:i + len(s)] += vol * s
    return out


SOUNDS = {
    # two rising bells: done!
    'quest': mix(1.1, (0, .8, bell(880, 1)), (.1, 1, bell(1318.5, 1))),
    # climbing chip tune that lands on a held chord
    'levelup': mix(1.45, *[(i * .09, .8, chip(f, .3, 9)) for i, f in enumerate((523.25, 659.26, 783.99, 1046.5))], *[(.4, .5, chip(f, 1, 3.5)) for f in (783.99, 1046.5, 1318.5)]),
    # wooden knock, lid creaking up, sparkle
    'chest': mix(1.3, (0, 1.2, np.sin(sweep(190, 70, .14)) * np.exp(-t(.14) * 25)), (.12, .35, pulse(sweep(160, 520, .32)) * np.sin(np.pi * t(.32) / .32)), *[(.44 + i * .07, .55, bell(f, .7)) for i, f in enumerate((1174.7, 1480, 1760, 2349.3))]),
    # slow shimmering bells for rare loot
    'rare': mix(1.4, *[(i * .11, .6, bell(f, 1.1)) for i, f in enumerate((987.77, 1244.5, 1480, 1975.5))]),
    # quick slash and thump
    'hit': mix(.28, (0, .7, noise(.16, 5) * np.sin(np.pi * t(.16) / .16) ** 2), (.07, 1.1, np.sin(sweep(220, 60, .2)) * np.exp(-t(.2) * 18))),
    # falling laser with a crackle
    'zap': mix(.7, (0, .7, pulse(sweep(1900, 140, .45)) * np.exp(-t(.45) * 4)), (.05, .25, noise(.5, 3) * np.exp(-t(.5) * 9))),
    # four notes sinking down
    'fail': mix(1.5, *[(i * .2, .8, chip(f, .35, 6)) for i, f in enumerate((392, 349.23, 311.13))], (.6, .9, pulse(sweep(261.63, 180, .8)) * np.exp(-t(.8) * 3))),
}

for name, s in SOUNDS.items():
    fade = int(SR * .02)
    s[-fade:] *= np.linspace(1, 0, fade)
    s[:60] *= np.linspace(0, 1, 60)
    loud = -29 if name == 'quest' else -23  # average dB; quest plays most often, so it is gentler
    s = s * min(10 ** (loud / 20) / np.sqrt(np.mean(s ** 2)), .8 / np.abs(s).max())
    subprocess.run(['ffmpeg', '-v', 'error', '-y', '-f', 's16le', '-ar', str(SR), '-ac', '1', '-i', '-', '-map_metadata', '-1', '-b:a', '64k', str(OUT / f'{name}.mp3')],
                   input=(s * 32767).astype('<i2').tobytes(), check=True)
