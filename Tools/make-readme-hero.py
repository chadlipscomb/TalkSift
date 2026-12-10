#!/usr/bin/env python3
"""Draws the README hero (a vector mock of the TalkSift window) in two themes."""
import sys
from html import escape

FONT = '-apple-system, BlinkMacSystemFont, "Segoe UI", Helvetica, Arial, sans-serif'

THEMES = {
    "dark": dict(
        win="#1f1f23", bar="#2b2b30", left="#232327", foot="#2b2b30", border="#45454c",
        text="#ededf0", sub="#9b9ba4", faint="#6f6f78", field="#34343b", btn="#3b3b43",
        btnline="#4a4a52", sel="#383840", hl="#22406a", link="#5aa2ff", line="#36363d",
        seg="#55555e", box="#55555e", glow="0.30", shadow="0.55", caption="#a8a8b2",
    ),
    "light": dict(
        win="#ffffff", bar="#ececee", left="#ffffff", foot="#f2f3f5", border="#c9c9cf",
        text="#1d1d1f", sub="#75757c", faint="#a2a2a9", field="#ebecef", btn="#ffffff",
        btnline="#d2d2d8", sel="#e2e2e7", hl="#d7e7fc", link="#0a66d8", line="#e3e3e8",
        seg="#d2d2d8", box="#b9b9c1", glow="0.22", shadow="0.22", caption="#63636b",
    ),
}

ORANGE = "#f47a3a"
BLUE = "#2f7cf6"
GREEN = "#35c26b"
SPEAKER = {"Cora": "#4a90f5", "Sam": "#f08a3c", "Priya": "#ea4c78", "Leo": "#35b062"}
TILE = {"Cora": ("#2f4a73", "#8fb0e0"), "Sam": ("#73502f", "#e0b78f"),
        "Priya": ("#2f6650", "#93d6b8"), "Leo": ("#644670", "#cfa8dc")}


def t(x, y, s, size=11, fill="{text}", weight=None, anchor=None, extra=""):
    a = f' font-weight="{weight}"' if weight else ""
    a += f' text-anchor="{anchor}"' if anchor else ""
    return f'<text x="{x}" y="{y}" font-size="{size}" fill="{fill}"{a}{extra}>{escape(s)}</text>'


def sparkle(x, y, r=5.5):
    k = r * 0.28
    return (f'<path fill="{ORANGE}" d="M{x} {y-r} L{x+k} {y-k} L{x+r} {y} L{x+k} {y+k} '
            f'L{x} {y+r} L{x-k} {y+k} L{x-r} {y} L{x-k} {y-k} Z"/>')


def checkbox(x, y, on):
    if on:
        return (f'<rect x="{x}" y="{y}" width="13" height="13" rx="3.5" fill="{BLUE}"/>'
                f'<path d="M{x+3.2} {y+6.8} l2.4 2.5 l4.4 -5.2" fill="none" stroke="#fff" '
                f'stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"/>')
    return (f'<rect x="{x+.5}" y="{y+.5}" width="12" height="12" rx="3.5" fill="none" '
            f'stroke="{{box}}" stroke-width="1"/>')


def button(x, y, w, label, h=20):
    return (f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="5.5" fill="{{btn}}" '
            f'stroke="{{btnline}}" stroke-width="1"/>'
            + t(x + w / 2, y + h / 2 + 3.8, label, 10.5, anchor="middle"))


def person(cx, top, scale, name, clip):
    """A head-and-shoulders figure on a tinted tile. Returns shapes only."""
    bg, fg = TILE[name]
    r = 22 * scale
    hy = top + 46 * scale
    return (f'<g clip-path="url(#{clip})">'
            f'<ellipse cx="{cx}" cy="{hy + 78 * scale}" rx="{52 * scale}" ry="{48 * scale}" '
            f'fill="{fg}" opacity="0.92"/>'
            f'<circle cx="{cx}" cy="{hy}" r="{r}" fill="{fg}"/>'
            f'</g>')


def tile(x, y, w, h, name, idx):
    bg, _ = TILE[name]
    cx = x + w / 2
    label_w = len(name) * 5.6 + 12
    return (f'<clipPath id="c{idx}"><rect x="{x}" y="{y}" width="{w}" height="{h}" rx="3"/></clipPath>'
            f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="3" fill="{bg}"/>'
            f'<rect x="{cx - 52}" y="{y}" width="104" height="{h}" fill="#000" opacity="0.16"/>'
            + person(cx, y, 1.0, name, f"c{idx}")
            + f'<rect x="{x + 6}" y="{y + h - 20}" width="{label_w}" height="14" rx="3" '
              f'fill="#000" opacity="0.62"/>'
            + t(x + 12, y + h - 9.8, name, 9, fill="#fff", weight=500))


def build(theme):
    p = THEMES[theme]
    o = []
    W, H = 1000, 630
    o.append(f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W} {H}" width="{W}" '
             f'height="{H}" font-family=\'{FONT}\' role="img" '
             f'aria-label="The TalkSift window: a ranked shortlist of clips beside a call '
             f'recording, with a vertical clip that follows the person speaking.">')
    o.append('''<defs>
<radialGradient id="glow" cx="50%" cy="50%" r="50%">
<stop offset="0" stop-color="#ff9a3c" stop-opacity="{glow}"/>
<stop offset="0.55" stop-color="#f4573a" stop-opacity="0.10"/>
<stop offset="1" stop-color="#f4573a" stop-opacity="0"/>
</radialGradient>
<filter id="shadow" x="-10%" y="-10%" width="120%" height="125%">
<feDropShadow dx="0" dy="10" stdDeviation="12" flood-color="#000" flood-opacity="{shadow}"/>
</filter>
<clipPath id="win"><rect x="10" y="14" width="790" height="560" rx="12"/></clipPath>
<clipPath id="phone"><rect x="786" y="240" width="188" height="334" rx="15"/></clipPath>
</defs>
<style>
.hl{animation:hl 10s step-end infinite}
.crop{animation:crop 10s step-end infinite}
.a{animation:a 10s step-end infinite}
.b{animation:b 10s step-end infinite}
.head{animation:head 10s linear infinite}
.bar{animation:bar 10s linear infinite;transform-origin:794px 0}
@keyframes hl{0%{transform:translateY(0)}14%{transform:translateY(22px)}27%{transform:translateY(44px)}40%{transform:translateY(66px)}54%{transform:translateY(88px)}70%{transform:translateY(110px)}84%{transform:translateY(132px)}}
@keyframes crop{0%{transform:translateY(0)}40%{transform:translateY(-126px)}70%{transform:translateY(0)}}
@keyframes a{0%{opacity:1}40%{opacity:0}70%{opacity:1}}
@keyframes b{0%{opacity:0}40%{opacity:1}70%{opacity:0}}
@keyframes head{from{transform:translateX(0)}to{transform:translateX(34px)}}
@keyframes bar{from{transform:scaleX(0)}to{transform:scaleX(1)}}
@media (prefers-reduced-motion:reduce){.hl,.crop,.a,.b,.head,.bar{animation:none}}
</style>''')
    o.append('<ellipse cx="510" cy="318" rx="480" ry="300" fill="url(#glow)"/>')

    # ---- window ----------------------------------------------------------------
    o.append('<g filter="url(#shadow)"><rect x="10" y="14" width="790" height="560" rx="12" fill="{win}"/></g>')
    o.append('<g clip-path="url(#win)">')
    o.append('<rect x="10" y="14" width="790" height="30" fill="{bar}"/>')
    for i, c in enumerate(("#ff5f57", "#febc2e", "#28c840")):
        o.append(f'<circle cx="{30 + i * 18}" cy="29" r="5.5" fill="{c}"/>')
    o.append(t(405, 33, "weekly-circle.mp4", 11.5, fill="{sub}", weight=600, anchor="middle"))

    # left pane
    o.append('<rect x="10" y="44" width="300" height="530" fill="{left}"/>')
    o.append('<rect x="20" y="54" width="280" height="28" rx="7" fill="{field}"/>')
    o.append(sparkle(35, 68))
    o.append(t(47, 72, "Ask for moments, like “key realizations”", 11.5, fill="{sub}"))
    o.append(button(20, 90, 70, "Shortlist"))
    o.append(button(95, 90, 60, "Review"))
    o.append(button(240, 90, 60, "People"))
    o.append('<rect x="10" y="118" width="300" height="1" fill="{line}"/>')
    for i in range(3):
        o.append(f'<rect x="22" y="{131 + i * 4}" width="11" height="1.6" rx=".8" fill="{ORANGE}"/>')
    o.append(t(40, 139, "Best standalone clips", 11.5, weight=700))
    o.append(t(252, 139, "Review", 10, fill="{link}", anchor="end"))
    o.append(t(300, 139, "Tick All", 10, fill="{link}", anchor="end"))

    rows = [
        ("Priya working her mother's shift",
         "Opens on ‘I run my own design studio’ and",
         "lands on an old promise to her mother.",
         "3:21 · 1m 36s", ("Priya", "Cora"), True),
        ("Proof instead of presence",
         "A confession that ends on a clear reframe",
         "and a real laugh.",
         "5:24 · 1m 15s", ("Leo", "Cora"), True),
        ("A week became an evening",
         "A relapse story that resolves with recovery",
         "in one evening instead of a week.",
         "0:24 · 57s", ("Sam", "Cora"), False),
        ("Leo's dad never said how he felt",
         "Leo sees he does the same with his own",
         "son, and ends on a usable idea.",
         "9:48 · 1m 6s", ("Leo", "Sam"), False),
    ]
    y = 150
    for i, (title, s1, s2, meta, who, on) in enumerate(rows):
        if i == 0:
            o.append(f'<rect x="16" y="{y}" width="288" height="74" rx="6" fill="{{sel}}"/>')
        elif i > 1:
            o.append(f'<rect x="48" y="{y - 1}" width="252" height="1" fill="{{line}}"/>')
        o.append(checkbox(26, y + 9, on))
        o.append(t(48, y + 20, f"#{i + 1}", 12, fill=ORANGE, weight=700))
        o.append(t(69, y + 20, title, 12, weight=700))
        o.append(t(48, y + 36, s1, 10.5, fill="{sub}"))
        o.append(t(48, y + 50, s2, 10.5, fill="{sub}"))
        dots = "".join(
            f'<tspan dx="7" font-size="7" dy="-0.8" fill="{SPEAKER[n]}">\u25cf</tspan>'
            f'<tspan dx="3" dy="0.8">{n}</tspan>' for n in who)
        o.append(f'<text x="48" y="{y + 65}" font-size="9.5" fill="{{sub}}">{escape(meta)}{dots}</text>')
        y += 78

    o.append('<rect x="10" y="466" width="300" height="108" fill="{foot}"/>')
    o.append('<rect x="10" y="466" width="300" height="1" fill="{line}"/>')
    o.append(t(22, 486, "2 selected · 2m 51s", 10.5, fill="{sub}"))
    o.append(t(300, 486, "Clear", 10.5, fill="{link}", anchor="end"))
    o.append(checkbox(22, 497, True))
    o.append(t(41, 507.5, "Vertical 9:16", 11))
    o.append(checkbox(126, 497, True))
    o.append(t(145, 507.5, "Hide names", 11))
    o.append(button(20, 524, 252, "Export 2 Clips", h=30).replace('font-size="10.5"', 'font-size="12" font-weight="600"'))
    o.append('<path d="M281 532 h6 l2 2.5 h9 v11 h-17 z" fill="none" stroke="{sub}" stroke-width="1.3" stroke-linejoin="round"/>')
    o.append('<rect x="310" y="44" width="1" height="530" fill="{line}"/>')

    # video
    o.append('<rect x="311" y="44" width="489" height="260" fill="#0e0e10"/>')
    tx, ty, tw, th, gap = 338, 52, 213, 118, 8
    names = ["Cora", "Sam", "Priya", "Leo"]
    for i, name in enumerate(names):
        o.append(tile(tx + (i % 2) * (tw + gap), ty + (i // 2) * (th + gap), tw, th, name, i))
    # who is speaking: Priya (bottom left), then Cora (top left)
    for ry, cls in ((ty + th + gap, "a"), (ty, "b")):
        o.append(f'<rect x="{tx}" y="{ry}" width="{tw}" height="{th}" rx="3" fill="none" '
                 f'stroke="{GREEN}" stroke-width="2.5" class="{cls}"/>')
    # the 9:16 window on the speaker
    cw = round(th * 9 / 16, 1)
    cx = tx + tw / 2 - cw / 2
    cy = ty + th + gap
    o.append(f'<g class="crop">'
             f'<rect x="{cx}" y="{cy}" width="{cw}" height="{th}" rx="4" fill="#fff" opacity="0.10"/>'
             f'<rect x="{cx}" y="{cy}" width="{cw}" height="{th}" rx="4" fill="none" stroke="#fff" stroke-width="2"/>'
             f'<rect x="{cx + cw - 2}" y="{cy + 8}" width="31" height="15" rx="4" fill="#fff"/>'
             + t(cx + cw + 13.5, cy + 19, "9:16", 9.5, fill="#111", weight=700, anchor="middle")
             + '</g>')

    # transport and timeline
    o.append('<rect x="311" y="304" width="489" height="36" fill="{win}"/>')
    o.append('<path d="M326 317 v10 M337 317 l-8 5 l8 5 z" stroke="{text}" stroke-width="1.6" fill="{text}" stroke-linejoin="round"/>')
    o.append('<path d="M350 316.5 l9 5.5 l-9 5.5 z" fill="{text}"/>')
    o.append('<path d="M383 317 v10 M372 317 l8 5 l-8 5 z" stroke="{text}" stroke-width="1.6" fill="{text}" stroke-linejoin="round"/>')
    o.append(t(398, 326, "3:21 / 15:00", 10.5, fill="{sub}"))
    segs = [26, 18, 34, 22, 14, 30, 20, 26, 16, 24, 18, 22]
    x = 466
    for i, w in enumerate(segs):
        fill = "{seg}"
        o.append(f'<rect x="{x}" y="320" width="{w - 2}" height="6" rx="1.5" fill="{fill}"/>')
        x += w
    for mx, mw in ((490, 12), (528, 34), (590, 14), (652, 20), (700, 8), (722, 14)):
        o.append(f'<rect x="{mx}" y="312" width="{mw}" height="3" rx="1.5" fill="{ORANGE}" opacity="{1 if mx == 528 else 0.55}"/>')
    o.append('<g class="head"><rect x="527.2" y="309" width="1.6" height="22" fill="{text}"/>'
             '<circle cx="528" cy="309" r="3" fill="{text}"/></g>')
    o.append(t(758, 326, "1×", 10.5, fill="{sub}"))
    o.append('<rect x="311" y="340" width="489" height="1" fill="{line}"/>')

    # clip header
    o.append(sparkle(327, 359))
    o.append(t(339, 363.5, "Priya working her mother's shift", 13, weight=700))
    o.append(t(770, 363, "3:21 – 4:57 · 1m 36s", 10.5, fill="{sub}", anchor="end"))
    o.append(t(322, 381, "Opens on ‘I run my own design studio’ and lands on an old promise to her mother.", 10.5, fill="{sub}"))
    o.append('<rect x="311" y="392" width="489" height="1" fill="{line}"/>')

    # transcript
    lines = [
        ("Priya", "3:21", "I run my own design studio."),
        ("", "3:23", "It's just me and one contractor."),
        ("", "3:28", "If I take a lunch break, I feel guilty."),
        ("Cora", "3:36", "Where do you think that voice learned"),
        ("", "3:38", "to talk like that?"),
        ("Priya", "3:41", "My mother, probably."),
        ("", "3:43", "She worked two jobs when we first came."),
    ]
    o.append('<rect class="hl" x="318" y="401" width="456" height="20" rx="4" fill="{hl}"/>')
    y = 415
    for who, ts, said in lines:
        if who:
            o.append(t(326, y, who, 11.5, fill=SPEAKER[who], weight=700))
        o.append(t(404, y, ts, 9.5, fill="{faint}", anchor="end"))
        o.append(t(414, y, said, 11.5))
        y += 22
    o.append('</g>')
    o.append('<rect x="10.5" y="14.5" width="789" height="559" rx="11.5" fill="none" stroke="{border}" stroke-width="1"/>')

    # ---- the vertical clip -----------------------------------------------------
    o.append(t(880, 224, "9:16 export, names hidden", 10.5, fill="{caption}", weight=600, anchor="middle"))
    o.append('<g filter="url(#shadow)"><rect x="782" y="236" width="196" height="342" rx="19" fill="#0e0e10"/></g>')
    o.append('<g clip-path="url(#phone)">')
    for name, cls in (("Priya", "a"), ("Cora", "b")):
        bg, fg = TILE[name]
        o.append(f'<g class="{cls}">'
                 f'<rect x="786" y="240" width="188" height="334" fill="{bg}"/>'
                 f'<rect x="786" y="240" width="188" height="334" fill="#000" opacity="0.16"/>'
                 f'<ellipse cx="880" cy="590" rx="150" ry="140" fill="{fg}" opacity="0.92"/>'
                 f'<circle cx="880" cy="372" r="62" fill="{fg}"/>'
                 f'</g>')
    o.append('<rect x="798" y="560" width="164" height="3" rx="1.5" fill="#fff" opacity="0.28"/>')
    o.append('<rect class="bar" x="798" y="560" width="164" height="3" rx="1.5" fill="#fff" style="transform-origin:798px 561px"/>')
    o.append('</g>')
    o.append('<rect x="782.5" y="236.5" width="195" height="341" rx="18.5" fill="none" stroke="{border}" stroke-width="1"/>')
    o.append('</svg>')

    svg = "\n".join(o)
    for k, v in p.items():
        svg = svg.replace("{" + k + "}", v)
    assert "{" not in svg.replace("{animation", "").split("</style>")[1], "unfilled colour"
    return svg


def build_flow(theme):
    """What runs on the Mac and what goes to Claude."""
    p = THEMES[theme]
    lane = "#26262b" if theme == "dark" else "#f4f5f7"
    o = [f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 920 236" width="920" height="236" '
         f'font-family=\'{FONT}\' role="img" aria-label="Transcribing, identifying speakers, '
         f'reviewing, following the speaker and exporting run on the Mac. Only the transcript '
         f'text goes to Claude, which returns line numbers and titles.">',
         '<defs><marker id="tip" viewBox="0 0 10 10" refX="8" refY="5" markerWidth="7" '
         'markerHeight="7" orient="auto"><path d="M1 1 L9 5 L1 9 z" fill="{sub}"/></marker>'
         f'<marker id="hot" viewBox="0 0 10 10" refX="8" refY="5" markerWidth="7" markerHeight="7" '
         f'orient="auto"><path d="M1 1 L9 5 L1 9 z" fill="{ORANGE}"/></marker></defs>',
         f'<rect x="8.5" y="8.5" width="903" height="112" rx="14" fill="{lane}" stroke="{{line}}"/>',
         t(26, 31, "ON YOUR MAC", 10, fill="{sub}", weight=700, extra=' letter-spacing="1.2"')]
    steps = [("Transcribe", "Parakeet TDT v3, Core ML"),
             ("Identify speakers", "pyannote + VBx, Core ML"),
             ("Review and pick", "ranked, by keyboard"),
             ("Follow the speaker", "Vision, names painted out"),
             ("Export", "AVFoundation, H.264")]
    w, h, y, gap = 148, 48, 50, 33
    xs = [24 + i * (w + gap) for i in range(5)]
    for i, (title, sub) in enumerate(steps):
        x = xs[i]
        o.append(f'<rect x="{x + .5}" y="{y + .5}" width="{w}" height="{h}" rx="9" fill="{{win}}" stroke="{{border}}"/>')
        o.append(t(x + w / 2, y + 21, title, 12.5, weight=700, anchor="middle"))
        o.append(t(x + w / 2, y + 37, sub, 9.8, fill="{sub}", anchor="middle"))
        if i < 4 and i != 1:
            o.append(f'<path d="M{x + w + 5} {y + h / 2} H{xs[i + 1] - 5}" stroke="{{sub}}" '
                     f'stroke-width="1.5" marker-end="url(#tip)"/>')
    cx0, cx1 = xs[1], xs[2] + w
    down, up = xs[1] + w / 2, xs[2] + w / 2
    o.append(f'<rect x="{cx0 + .5}" y="166.5" width="{cx1 - cx0}" height="56" rx="9" fill="{{win}}" '
             f'stroke="{ORANGE}" stroke-width="1.5"/>')
    o.append(sparkle(cx0 + 22, 187))
    o.append(t(cx0 + 34, 191.5, "Claude, under your own account", 12.5, weight=700))
    o.append(t(cx0 + 16, 209, "finds the conversations, makes the shortlist, answers questions", 9.8, fill="{sub}"))
    o.append(f'<path d="M{down} {y + h + 4} V161" stroke="{ORANGE}" stroke-width="1.5" marker-end="url(#hot)"/>')
    o.append(f'<path d="M{up} 162 V{y + h + 6}" stroke="{ORANGE}" stroke-width="1.5" marker-end="url(#hot)"/>')
    o.append(t(down - 9, 147, "transcript text only", 10.5, fill="{caption}", weight=600, anchor="end"))
    o.append(t(up + 9, 147, "line numbers and titles", 10.5, fill="{caption}", weight=600))
    o.append('</svg>')
    svg = "\n".join(o)
    for k, v in p.items():
        svg = svg.replace("{" + k + "}", v)
    assert "{" not in svg, "unfilled colour"
    return svg


if __name__ == "__main__":
    out = sys.argv[1]
    for theme in THEMES:
        for name, draw in (("hero", build), ("flow", build_flow)):
            with open(f"{out}/{name}-{theme}.svg", "w") as f:
                f.write(draw(theme) + "\n")
            print("wrote", f"{out}/{name}-{theme}.svg")
