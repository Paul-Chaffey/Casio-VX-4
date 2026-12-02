"""natives.py - the natives that run as bytecode on the VX-4.

pyrt.py implements these in Python for rules.py. On the calculator they are
compiled with the rules, reading the tables build.py generates (OBJDEF,
EXITS, ...) and the vocabulary through peek(); only the text, input,
vocabulary search, random numbers and save slots are machine code.
Same subset as rules.py.
"""

from pyrt import *  # noqa: F401,F403 - names only, for linters; build.py compiles this file


def objdef(o):
    if o < 80 or o > 139:
        return 0
    return OBJDEF[o - 80]


def objstart_kind(o):
    return OBJSK[o - 80]


def objstart_val(o):
    return OBJSV[o - 80]


def roomexists(r):
    if r < 0 or r > 179:
        return 0
    for i in range(len(NOROOM)):
        if NOROOM[i] == r:
            return 0
    return 1


def exidx(r):
    """Where room r's exits start in EXITS."""
    n = EXLO[r]
    for i in range(len(EXHI)):
        if EXHI[i] <= r:
            n = n + 256
    return n + n


def hasreal(r):
    for i in range(len(REALROOMS)):
        if REALROOMS[i] == r:
            return 1
    return 0


def roomreal(r):
    for i in range(len(REALROOMS)):
        if REALROOMS[i] == r:
            return REAL0 + i
    return 0


ex_room = -1      # the room whose exits ex_first .. ex_end are (a cache)
ex_first = 0
ex_end = 0


def exit_at(r, d):
    """The position in EXITS of room r's exit in direction d, or -1."""
    global ex_room, ex_first, ex_end
    if r < 0 or r > 179:
        return -1
    if r != ex_room:
        ex_room = r
        ex_first = exidx(r)
        ex_end = exidx(r + 1)
    p = ex_first
    e = ex_end
    while p < e:
        if EXITS[p] // 4 == d:
            return p
        p = p + 2
    return -1


def exits_begin(r):
    if r < 0 or r > 179:
        return 0
    return exidx(r)


def exits_end(r):
    if r < 0 or r > 179:
        return 0
    return exidx(r + 1)


def ex_dir(p):
    return EXITS[p] // 4


def ex_to(p):
    return EXITS[p + 1]


def ex_door(p):
    return (EXITS[p] // 2) % 2


def ex_hidden(p):
    return EXITS[p] % 2


def exit_to(r, d):
    p = exit_at(r, d)
    if p < 0:
        return 0
    return EXITS[p + 1]


def exit_door(r, d):
    p = exit_at(r, d)
    if p < 0:
        return 0
    return (EXITS[p] // 2) % 2


def exit_hidden(r, d):
    p = exit_at(r, d)
    if p < 0:
        return 0
    return EXITS[p] % 2


def arg_num(n):
    if n >= 10:
        arg_num(n // 10)
    arg_text(DIGIT0 + n % 10)


def arg_colour(n, width):
    place = 1000
    pos = 4
    first = 1
    while pos >= 1:
        digit = (n // place) % 10
        if digit != 0 or pos <= width:
            if not first:
                arg_text("_sp")
            arg_text(COLOUR0 + digit)
            first = 0
        place = place // 10
        pos = pos - 1


def arg_word(start, length):
    for i in range(start, start + length):
        c = ch(i)
        if c >= 65 and c <= 90:
            c = c + 32
        arg_char(c)


# lookup() returns the address of a vocabulary entry (build.py, encode_vocab):
# a header byte (bits 6-7: the number of meanings less 1), the word's letters
# (the last with bit 7 set), then each meaning (encode_meanings): below &H48 a
# verb; V_PREP0 + n a preposition; V_THEN, V_FILLER, V_MENTION; V_SCENERY1 and
# a room; V_SCENERY, the number of rooms and the rooms; anything else a noun.

mp_entry = 0     # the last entry mptr looked at, and where its meanings start
mp_first = 0


def mptr(e, i):
    global mp_entry, mp_first
    if e != mp_entry:
        p = e + 1
        while peek(p) < 128:
            p = p + 1
        mp_entry = e
        mp_first = p + 1
    p = mp_first
    while i > 0:
        b = peek(p)
        if b == V_SCENERY:
            p = p + 2 + peek(p + 1)
        elif b == V_SCENERY1:
            p = p + 2
        else:
            p = p + 1
        i = i - 1
    return p


def nmean(e):
    return peek(e) // 64 + 1


def mkind(e, i):
    b = peek(mptr(e, i))
    if b < 72:
        return 0
    if b > V_PREP0 and b < V_PREP0 + 16:
        return 2
    if b == V_THEN:
        return 3
    if b == V_FILLER:
        return 4
    if b == V_SCENERY or b == V_SCENERY1:
        return 5
    if b == V_MENTION:
        return 6
    return 1


def mval(e, i):
    b = peek(mptr(e, i))
    if b > V_PREP0 and b < V_PREP0 + 16:
        return b - V_PREP0
    if b >= V_THEN and b <= V_SCENERY1:
        return 0
    return b


def mscen(e, i, room):
    p = mptr(e, i)
    if peek(p) == V_SCENERY1:
        return peek(p + 1) == room
    n = peek(p + 1)
    for j in range(n):
        if peek(p + 2 + j) == room:
            return 1
    return 0
