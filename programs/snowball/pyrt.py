"""pyrt.py - the Python runtime for rules.py.

rules.py is written in a small subset of Python (integers, fixed arrays,
functions, if/while/for over range) so the same source can be compiled to
bytecode for the VX-4 later. Everything that touches text is a native call
provided here: on the calculator the virtual machine provides the same calls.

Text is referred to by key: the keys of the remake's text.json, plus
synthesised keys for the data (rooms, objects, directions, colours, robot
phrases) and for the few literal pieces the rules need (", ", " and ", ...).
A key that doesn't exist is an error, so a typo can't print silently.

    python3 pyrt.py [--route] [--store] < commands.txt

prints the same transcript as the remake's snowball_text.
"""

import copy
import json
import os
import sys

DATA = os.environ.get("SNOWBALL_DATA", os.path.expanduser("~/Projects/snowball/remake/data"))
DIRKEYS = ["n", "ne", "e", "s", "se", "sw", "w", "nw", "u", "d", "in", "out"]

# ---------------------------------------------------------------- data


def _load(name):
    with open(os.path.join(DATA, name)) as f:
        return json.load(f)


TEXT = {}
ROOMS = {}
OBJS = {}
VOCAB = {}          # word -> entry number (1-based)
ENTRIES = [None]    # entry -> [(kind, value, rooms)]
MEANING_KINDS = ["verb", "noun", "prep", "then", "filler", "scenery"]   # else mention = 6

# Text this port changes from the remake's (the remake's own wording describes
# its vector-graphics version). SNOWBALL_TEXT=remake keeps the remake's, for
# comparing transcripts with snowball_text.
CASIO_TEXT = {
    "welcome": "Welcome to Snowball, the first of the Silicon Dreams adventures. These text adventure "
               "games were initially created by Level 9 Computing. This version has been rewritten "
               "for the Casio VX-4 pocket computer.",
}

LITERALS = {"_comma": ", ", "_and": " and ", "_it": "it", "_nothing": "nothing", "_dot": ".",
            "_dotsp": ". ", "_sp": " ", "_colon": ": "}


def load():
    raw = _load("text.json")
    for k, v in raw.items():
        if k == "_directions":
            for d, name in v.items():
                TEXT["_dir_" + d] = name
        elif k == "_colours":
            for i, name in enumerate(v):
                TEXT["_colour_%d" % i] = name
        elif k == "_robot":
            for kk, name in v.items():
                TEXT["_robot_" + kk] = name
        else:
            TEXT[k] = v
    TEXT.update(LITERALS)
    if os.environ.get("SNOWBALL_TEXT") != "remake":
        TEXT.update(CASIO_TEXT)
    for r in _load("rooms.json"):
        ROOMS[r["id"]] = r
        TEXT["_room_%d" % r["id"]] = r["text"]
        if r.get("real_text"):
            TEXT["_real_%d" % r["id"]] = r["real_text"]
    for o in _load("objects.json"):
        OBJS[o["id"]] = o
        TEXT["_obj_%d" % o["id"]] = o["name"]
        TEXT["_exam_%d" % o["id"]] = o["examine"]
    for word, meanings in _load("vocab.json").items():
        entry = []
        for m in meanings:
            kind = 6
            for i, name in enumerate(MEANING_KINDS):
                if name in m:
                    kind = i
                    break
            value = m.get("verb", m.get("noun", m.get("prep", 0)))
            entry.append((kind, value, m.get("scenery", [])))
        ENTRIES.append(entry)
        VOCAB[word] = len(ENTRIES) - 1


def text(key):
    if key not in TEXT:
        raise KeyError("no text for key %r" % (key,))
    return TEXT[key]


# ---------------------------------------------------------------- arrays

class Array:
    """A fixed array of integers, indexed from `base`. A byte array checks its values fit."""

    def __init__(self, size, base=0, values=None, byte=False):
        self.base = base
        self.byte = byte
        self.v = list(values) if values is not None else [0] * size

    def __getitem__(self, i):
        j = i - self.base
        if j < 0 or j >= len(self.v):
            raise IndexError("index %d outside %d..%d" % (i, self.base, self.base + len(self.v) - 1))
        return self.v[j]

    def __setitem__(self, i, x):
        j = i - self.base
        if j < 0 or j >= len(self.v):
            raise IndexError("index %d outside %d..%d" % (i, self.base, self.base + len(self.v) - 1))
        if self.byte and not 0 <= x <= 255:
            raise ValueError("byte array value %d" % x)
        self.v[j] = x

    def __len__(self):
        return len(self.v)


def array(size, base=0):
    """A word (16-bit) array."""
    return Array(size, base)


def barray(size, base=0):
    """A byte array (the VM stores it in bytes; values 0-255)."""
    return Array(size, base, byte=True)


def table(*values):
    """A constant table: numbers or text keys."""
    return Array(len(values), 0, values)


# ---------------------------------------------------------------- output (the remake's Output class)

_lines = []
_line = ""
_prefix = ""
_arg = ""


def _fill(key, filled):
    t = text(key)
    if not filled:
        return t
    out = ""
    i = 0
    while i < len(t):
        if t[i] == "{":
            close = t.find("}", i)
            if close >= 0:
                out += _arg
                i = close + 1
                continue
        out += t[i]
        i += 1
    return out


def endline():
    global _line
    if not _line:
        return
    for part in _line.split("\n"):
        part = part.rstrip(" ")
        if part:
            _lines.append(part)
    _line = ""


def _addtext(t):
    global _line, _prefix
    if not _line:
        _line = _prefix
        _prefix = ""
    _line += t


def _say(t):
    global _line, _prefix
    endline()
    _line = _prefix + t
    _prefix = ""
    endline()


def say(key):
    """Print a message on its own line (placeholders left as they are)."""
    _say(_fill(key, False))


def sayf(key):
    """Print a message on its own line, its placeholder filled from the argument."""
    _say(_fill(key, True))


def add(key):
    _addtext(_fill(key, False))


def addf(key):
    _addtext(_fill(key, True))


def add_arg():
    _addtext(_arg)


def add_trimdot(key):
    """Append a text without its final full stop."""
    t = text(key)
    _addtext(t[:-1] if t.endswith(".") else t)


def prefixf(key):
    """The text put in front of the next message ("A lamp: ")."""
    global _prefix
    _prefix = _fill(key, True)


def take():
    """The finished response, capitalised (spec 3); clears the buffer."""
    endline()
    out = ""
    for l in _lines:
        cap = True
        s = ""
        for c in l:
            if cap and c.isalpha():
                s += c.upper()
                cap = False
            else:
                s += c
                if c in ".!?":
                    cap = True
                elif c.isalnum():
                    cap = False
        out += s + "\n"
    _lines.clear()
    return out


# the argument buffer that fills a message's placeholder

def arg_clear():
    global _arg
    _arg = ""


def arg_text(key):
    global _arg
    _arg += text(key)


def arg_num(n):
    global _arg
    _arg += str(n)


def arg_colour(n, width):
    """Colour words for n (spec 3): digits from thousands down; zeros only within width."""
    global _arg
    words = []
    place = 1000
    for pos in range(4, 0, -1):
        digit = (n // place) % 10
        if digit != 0 or pos <= width:
            words.append(text("_colour_%d" % digit))
        place //= 10
    _arg += " ".join(words)


def arg_word(start, length):
    global _arg
    _arg += _input[start:start + length].lower()


# ---------------------------------------------------------------- data access

def objdef(o):
    return 1 if o in OBJS else 0


def objname(o):
    return "_obj_%d" % o


def objexam(o):
    return "_exam_%d" % o


_STARTS = {"room": 0, "inside": 3, "worn": 2, "carried": 1}


def objstart_kind(o):
    s = OBJS[o]["start"]
    for k, v in _STARTS.items():
        if k in s:
            return v
    return 4      # hidden


def objstart_val(o):
    s = OBJS[o]["start"]
    return s.get("room", s.get("inside", 0))


def roomexists(r):
    return 1 if r in ROOMS else 0


def roomtext(r):
    return "_room_%d" % r


def hasreal(r):
    return 1 if r in ROOMS and ROOMS[r].get("real_text") else 0


def roomreal(r):
    return "_real_%d" % r


def _exit(r, d):
    if r not in ROOMS:
        return None
    return ROOMS[r]["exits"].get(DIRKEYS[d])


def exit_to(r, d):
    e = _exit(r, d)
    return e["to"] if e else 0


def exit_door(r, d):
    e = _exit(r, d)
    return 1 if e and e.get("door") else 0


def exit_hidden(r, d):
    e = _exit(r, d)
    return 1 if e and e.get("hidden") else 0


def dirname(d):
    return "_dir_" + DIRKEYS[d]


# a room's exits in direction order, as pairs in one list (build.py's EXITS)
_EXITS = []
_EXIDX = {}


def _exits_list():
    if not _EXITS:
        for r in range(181):
            _EXIDX[r] = len(_EXITS)
            if r in ROOMS:
                for d in range(12):
                    e = _exit(r, d)
                    if e:
                        _EXITS.extend([d * 4 + (2 if e.get("door") else 0) + (1 if e.get("hidden") else 0), e["to"]])


def exits_begin(r):
    _exits_list()
    return _EXIDX[r]


def exits_end(r):
    _exits_list()
    return _EXIDX[r + 1]


def ex_dir(p):
    return _EXITS[p] // 4


def ex_to(p):
    return _EXITS[p + 1]


def ex_door(p):
    return (_EXITS[p] // 2) % 2


def ex_hidden(p):
    return _EXITS[p] % 2


def isword(c):
    """Letters, digits, ' and -."""
    return 1 if (97 <= c <= 122 or 65 <= c <= 90 or 48 <= c <= 57 or c == 39 or c == 45) else 0


# ---------------------------------------------------------------- input and vocabulary

_input = ""


def set_input(line):
    global _input
    _input = line


def linelen():
    return len(_input)


def ch(i):
    return ord(_input[i]) if 0 <= i < len(_input) else 0


def lookup(start, length):
    """The vocabulary entry for the word at start (lower-cased), or 0."""
    return VOCAB.get(_input[start:start + length].lower(), 0)


def nmean(e):
    return len(ENTRIES[e])


def mkind(e, i):
    return ENTRIES[e][i][0]


def mval(e, i):
    return ENTRIES[e][i][1]


def mscen(e, i, room):
    rooms = ENTRIES[e][i][2]
    return 1 if room in rooms or -room in rooms else 0


# ---------------------------------------------------------------- random values

_rng = 1
PINS = [-1] * 6     # player coffin, crew disk, crew pos/level, crew number, code, part


def random():
    """The remake's generator: an LCG, top byte."""
    global _rng
    _rng = (_rng * 1664525 + 1013904223) & 0xFFFFFFFF
    return (_rng >> 24) & 0xFF


def pin(i):
    return PINS[i]


# ---------------------------------------------------------------- saving: slots of the s_ variables

RULES = None
_slots = {}
STORE = False       # snowball_text has no save store: SAVE says the facility is missing


def _snapshot():
    st = {k: copy.deepcopy(v) for k, v in vars(RULES).items() if k.startswith("s_")}
    st["@rng"] = _rng
    return st


def save_state(slot):
    _slots[slot] = _snapshot()


def copy_slot(src, dst):
    if src in _slots:
        _slots[dst] = copy.deepcopy(_slots[src])


def load_state(slot):
    global _rng
    if slot not in _slots:
        return 0
    st = copy.deepcopy(_slots[slot])
    _rng = st.pop("@rng")
    for k, v in st.items():
        setattr(RULES, k, v)
    return 1


def store_ok():
    return 1 if STORE else 0


def clear_state():
    """Every s_ variable to 0 (not the random generator, which isn't one)."""
    for k, v in vars(RULES).items():
        if k.startswith("s_"):
            if isinstance(v, Array):
                for i in range(len(v.v)):
                    v.v[i] = 0
            else:
                setattr(RULES, k, 0)


# ---------------------------------------------------------------- the text front end (snowball_text)

def main():
    global RULES, STORE
    args = sys.argv[1:]
    if "--route" in args:
        PINS[:] = [77, 4, 59, 179, 210, 128]
    STORE = "--store" in args
    load()
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    sys.modules["pyrt"] = sys.modules[__name__]     # rules.py's "from pyrt import *" gets this copy
    import rules
    RULES = rules
    out = sys.stdout
    rules.restart()          # the constructor's restart, output discarded
    take()
    rules.restart()          # start()
    out.write(take())
    for line in sys.stdin:
        line = line.rstrip("\n")
        out.write(text(rules.prompt()) if rules.prompt() else "")
        if line.startswith("#"):
            out.write(line + "\n")
            continue
        set_input(line)
        rules.input_line()
        out.write(line + "\n\n" + take())
    out.write(text(rules.prompt()) if rules.prompt() else "")
    out.write("\n")


if __name__ == "__main__":
    main()
