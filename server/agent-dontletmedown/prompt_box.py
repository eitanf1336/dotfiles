#!/usr/bin/env python3
"""prompt_box.py [marker]: read `tmux capture-pane -e -p` on stdin, say what is in Claude's input box.
Prints: empty (nothing, or only the grey suggestion), ours (marker is in it), pasted (a collapsed
"[Pasted text ...]"), draft (somebody typed something), none (no input box: a question or dialog is open).
Why: Enter on a box that holds a grey suggestion or a half typed draft would send it as if Eitan had."""
import re, sys

def cells(line):
    """[(char, dim, inverse)] of one line, following the SGR codes."""
    out, dim, inv, i = [], False, False, 0
    while i < len(line):
        m = re.match(r"\x1b\[([0-9;:]*)m", line[i:])
        if m:
            codes, k = (m.group(1) or "0").split(";"), 0
            while k < len(codes):
                c = codes[k]
                if c in ("38", "48", "58"):              # colour: skip its arguments
                    k += 3 if codes[k + 1:k + 2] == ["5"] else 5
                    continue
                if c in ("0", ""): dim = inv = False
                elif c == "2": dim = True
                elif c == "22": dim = False
                elif c == "7": inv = True
                elif c == "27": inv = False
                k += 1
            i += m.end()
            continue
        out.append((line[i], dim, inv))
        i += 1
    return out

def box_state(screen, marker=""):
    rows = [cells(l) for l in screen.split("\n")]
    plain = ["".join(c[0] for c in r) for r in rows]
    top = None
    for i in range(1, len(rows)):
        if plain[i].startswith("❯") and plain[i - 1].startswith("───"):
            top = i
    if top is None:
        return "none"
    end = next((j for j in range(top + 1, len(rows)) if plain[j].startswith("───")), None)
    if end is None:
        return "none"
    typed = ""
    for n, r in enumerate(rows[top:end]):
        r = r[1:] if n == 0 else r
        for k, (ch, dim, inv) in enumerate(r):
            if dim or (inv and k + 1 < len(r) and r[k + 1][1]):   # suggestion, or the cursor on its first letter
                continue
            typed += ch
    typed = re.sub(r"\s+", "", typed)
    if not typed:
        return "empty"
    if marker and re.sub(r"\s+", "", marker) in typed:
        return "ours"
    if "[Pastedtext" in typed:
        return "pasted"
    return "draft"

if __name__ == "__main__":
    print(box_state(sys.stdin.read(), sys.argv[1] if len(sys.argv) > 1 else ""))
