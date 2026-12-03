#!/usr/bin/env python3
"""build.py - build the Snowball image for the VX-4.

    python3 build.py [--base 0x5000] [--route] [--store] [-o build/IMAGE.BIN]

Compiles rules.py and natives.py (a small Python subset, see rules.py) to
bytecode for a 16-bit stack machine, compresses the text (as Level 9 did:
word numbers into a dictionary shared with the vocabulary, plus phrases),
encodes the dictionary and the room/object tables, and lays it all out as
one image at a fixed address. Writes the image and a JSON map of
its layout (build/IMAGE.json: addresses, opcodes, natives) for the VM and tests.

vm.py (a reference model in Python) and VM.S (the calculator) run it; the
opcode numbers below are the contract between them.
"""

import ast
import hashlib
import json
import os
import re
import sys
from collections import Counter

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import pyrt  # noqa: E402  (the data loader and text keys)

# ---------------------------------------------------------------- the instruction set
# name: (opcode, operand bytes). "S" forms take a signed 8-bit offset from the
# next instruction; the others an absolute address. B-forms compare the top
# of the stack with a byte operand. All jumps on a condition pop what they test.

OPCODES = {
    "PUSHB": (0, 1), "PUSHW": (1, 2), "LDG": (2, 1), "STG": (3, 1), "LDL": (4, 1), "STL": (5, 1),
    "LDAB": (6, 2), "LDAW": (7, 2), "STAB": (8, 2), "STAW": (9, 2), "LDRB": (10, 0),
    "ADD": (11, 0), "SUB": (12, 0), "MUL": (13, 0), "DIV": (14, 0), "MOD": (15, 0), "NEG": (16, 0),
    "NOT": (17, 0), "EQ": (18, 0), "NE": (19, 0), "LT": (20, 0), "LE": (21, 0), "GT": (22, 0), "GE": (23, 0),
    "JMP": (24, 2), "JZ": (25, 2), "JNZ": (26, 2), "JMPS": (27, 1), "JZS": (28, 1), "JNZS": (29, 1),
    "JEQ": (30, 2), "JNE": (31, 2), "JLT": (32, 2), "JLE": (33, 2), "JGT": (34, 2), "JGE": (35, 2),
    "JEQS": (36, 1), "JNES": (37, 1), "JLTS": (38, 1), "JLES": (39, 1), "JGTS": (40, 1), "JGES": (41, 1),
    "JEQB": (42, 3), "JNEB": (43, 3), "JEQBS": (44, 2), "JNEBS": (45, 2),
    "DUP": (46, 0), "DROP": (47, 0), "CALL": (48, 1), "CALLV": (49, 1), "RET": (50, 0), "RET0": (51, 0),
    "NAT": (52, 1), "NATV": (53, 1), "INCL": (54, 1), "DECL": (55, 1),
    "SAY": (56, 2), "ADDM": (57, 2), "ARGT": (58, 2), "SAYF": (59, 2),
    "SHR": (60, 1), "ANDB": (61, 1),           # // 2^k and % 2^k (the rules only divide numbers >= 0)
}
SHORT = {"LDL": (64, 16), "STL": (80, 16), "LDG": (96, 64), "STG": (160, 32), "PUSHS": (192, 32)}
JUMPS = {"JMP", "JZ", "JNZ", "JEQ", "JNE", "JLT", "JLE", "JGT", "JGE", "JEQB", "JNEB"}

# Natives done in machine code: name -> number of arguments. NAT pushes a result (0 if none).
HARD = {
    "say": 1, "sayf": 1, "add": 1, "addf": 1, "add_arg": 0, "add_trimdot": 1, "prefixf": 1,
    "endline": 0, "arg_clear": 0, "arg_text": 1, "arg_char": 1,
    "ch": 1, "linelen": 0, "lookup": 2, "random": 0, "pin": 1,
    "save_state": 1, "load_state": 1, "copy_slot": 2, "store_ok": 0, "peek": 1, "clear_state": 0,
    "isword": 1, "nmean": 1, "mkind": 2, "mval": 2,
}
NATIVE_NO = {name: i for i, name in enumerate(HARD)}
MSG_OPS = {"say": "SAY", "add": "ADDM", "arg_text": "ARGT", "sayf": "SAYF"}

# Builtins compiled inline: message number = a base + the argument
INLINE_MSG = {"objname": ("OBJN0", -80), "objexam": ("EXAM0", -80), "roomtext": ("ROOM0", 0),
              "dirname": ("DIR0", 0)}

# vocabulary meaning bytes (natives.py decodes them)
V_PREP0, V_THEN, V_FILLER, V_MENTION, V_SCENERY, V_SCENERY1 = 0xE0, 0xF2, 0xF3, 0xF4, 0xF5, 0xF6


class CompileError(Exception):
    pass


# ---------------------------------------------------------------- messages

def message_keys():
    """Every message, numbered from 1, with the fixed blocks the bytecode does arithmetic on."""
    keys = [None]                                   # 0 = none
    bases = {}

    def block(name, ks):
        bases[name] = len(keys)
        keys.extend(ks)

    block("DIR0", ["_dir_" + d for d in pyrt.DIRKEYS])
    block("COLOUR0", ["_colour_%d" % i for i in range(10)])
    block("DIGIT0", ["_digit_%d" % i for i in range(10)])
    block("OBJN0", ["_obj_%d" % o if o in pyrt.OBJS else None for o in range(80, 140)])
    block("EXAM0", ["_exam_%d" % o if o in pyrt.OBJS else None for o in range(80, 140)])
    block("ROOM0", ["_room_%d" % r if r in pyrt.ROOMS else None for r in range(180)])
    reals = sorted(r for r in pyrt.ROOMS if pyrt.hasreal(r))
    block("REAL0", ["_real_%d" % r for r in reals])
    used = set(keys)
    rest = sorted(k for k in pyrt.TEXT if k not in used and not re.match(r"_(obj|exam|room|real)_\d+$", k))
    block("TEXT0", rest)
    return keys, bases, reals


def encode_text(t):
    """A message as text: printable ASCII, \n, and \x01 for the {placeholder}."""
    return re.sub(r"\{\w+\}", "\x01", t)


# ---------------------------------------------------------------- the dictionary and the text
#
# As in Level 9's own games, a message is a list of words from one
# dictionary, the parser's vocabulary plus the words only the text uses,
# with the spaces between them implied.
#
# Symbols (16 bits): below &H100 a character (1 = the placeholder, 2 = no
# space before the next word or placeholder); otherwise bits 0-11 a word's
# number + &H100 and bits 12-13 its case (0 as stored, 1 the first letter
# a capital, 2 all capitals). A space goes before a word or the placeholder
# when the symbol before it in the message was one, or one of . , ; : ! ?
#
# Codes in a message: 0 ends it; 1 to SYM1_LAST a symbol from the table
# (the commonest ones); SYM2 to REF0-1 and the next byte a symbol
# ((code - SYM2) * 256 + byte); REF0 to &HFF a phrase, the (code - REF0 +
# 2) symbols stored at the address in the next two bytes (somewhere in an
# earlier message, never another phrase).

SYM1_LAST, SYM2, REF0 = 0xBF, 0xC0, 0xF0
NOSPACE, PLACEHOLDER = 2, 1
WSTEP = 8                                        # the dictionary's index: every 8th word
WORD_RE = re.compile(r"[A-Za-z][A-Za-z0-9'-]*")
SPACERS = ".,;:!?"


def word_case(w):
    if w == w.lower():
        return 0
    if w == w[0].upper() + w[1:].lower():
        return 1
    if w == w.upper():
        return 2
    return None                                  # mixed: spelt out


def vocab_entries():
    """The vocabulary with the listed abbreviations folded into their full
    words: [(word, minlen, meanings)], sorted (spelling, the dictionary's order).

    A word of length n matches an entry when it is the entry's first n
    letters and n is at least minlen; every string that can match is one of
    the listed keys, with the same meanings (checked here)."""
    raw = json.load(open(os.path.join(pyrt.DATA, "vocab.json")))
    covered = set()
    entries = []
    for w in sorted(raw, key=lambda k: (-len(k), k)):
        if w in covered:
            continue
        m = raw[w]
        minlen = len(w)
        while minlen > 1 and minlen > len(w) - 7 and raw.get(w[:minlen - 1]) == m:
            minlen -= 1
        for n in range(minlen, len(w) + 1):
            covered.add(w[:n])
        entries.append((w, minlen, m))
    entries.sort()
    for k, m in raw.items():
        found = next((mm for w, minlen, mm in entries if w[0] == k[0] and minlen <= len(k) <= len(w)
                      and w.startswith(k)), None)
        assert found == m, ("vocabulary fold", k)
    return entries


def text_words(texts):
    """The words of the text, lower case."""
    return {m.group().lower() for t in texts for m in WORD_RE.finditer(t) if word_case(m.group()) is not None}


def encode_dictionary(entries, extra):
    """The vocabulary (entries) and then the words only the text uses (extra).

    Vocabulary entries are grouped by first letter for the parser (VOCIDX).
    Each holds a header byte: bits 0-2 the number of letters shared with the
    word before (none for the first of a letter, nor for every WSTEP'th
    word, where the text's index starts), bits 3-5 how many letters may be
    left off the end, bits 6-7 the number of meanings less 1; then the rest
    of the word in codes, the last with bit 7 set; then its meanings
    (encode_meanings). The text's own words follow, the same but with only
    the shared count in the header and no meanings.

    The codes (1-127) are the letters' byte pairs: DTAB, two bytes per code,
    holds either a pair of codes or a character and 0.

    Returns (buckets {letter: [offset, end]}, bytes, offsets of every
    WSTEP'th word, DTAB)."""
    words = [(w, minlen, m) for w, minlen, m in entries] + [(w, None, None) for w in extra]
    shares, rests = [], []
    prev = ""
    for i, (w, minlen, m) in enumerate(words):
        assert len(w) < 32, w
        if (m is not None and prev[:1] != w[:1]) or i == len(entries) or i % WSTEP == 0:
            prev = ""
        shared = 0
        while shared < min(len(prev), len(w), 7) and prev[shared] == w[shared]:
            shared += 1
        assert shared < len(w), w
        shares.append(shared)
        rests.append(w[shared:])
        prev = w
    # byte pairs over the rests of the words
    chars = sorted({c for r in rests for c in r})
    code = {c: i + 1 for i, c in enumerate(chars)}
    data = [[code[c] for c in r] for r in rests]
    pairs = []
    while len(chars) + len(pairs) < 127:
        cnt = Counter()
        for d in data:
            for i in range(len(d) - 1):
                cnt[(d[i], d[i + 1])] += 1
        if not cnt:
            break
        (x, y), n = cnt.most_common(1)[0]
        if n < 3:
            break
        nxt = len(chars) + len(pairs) + 1
        pairs.append((x, y))
        for d in data:
            o, i = [], 0
            while i < len(d):
                if i < len(d) - 1 and d[i] == x and d[i + 1] == y:
                    o.append(nxt)
                    i += 2
                else:
                    o.append(d[i])
                    i += 1
            d[:] = o
    dtab = bytearray(256)
    for c, i in code.items():
        dtab[2 * i] = ord(c)
    for i, (x, y) in enumerate(pairs):
        dtab[2 * (len(chars) + 1 + i)] = x
        dtab[2 * (len(chars) + 1 + i) + 1] = y
    out = bytearray()
    starts = []
    buckets = {}
    for i, (w, minlen, m) in enumerate(words):
        if m is not None and w[0] not in buckets:
            buckets[w[0]] = [len(out), None]
        if i % WSTEP == 0:
            starts.append(len(out))
        rest = list(data[i])
        rest[-1] |= 0x80
        if m is None:
            out.extend(bytes([shares[i]] + rest))
        else:
            drop = len(w) - minlen
            assert drop < 8 and 1 <= len(m) <= 4, w
            out.extend(bytes([shares[i] | drop << 3 | (len(m) - 1) << 6] + rest + encode_meanings(m)))
            buckets[w[0]][1] = len(out)
    return buckets, out, starts, bytes(dtab)


def message_symbols(t, wordno):
    """One message as symbols (see above)."""
    out = []
    sp = implied = False
    i = 0

    def spacey(j):
        if j >= len(t):
            return False
        if t[j] == "\x01":
            return True
        m = WORD_RE.match(t, j)
        return bool(m) and word_case(m.group()) is not None

    while i < len(t):
        c = t[i]
        assert c != "\x02"
        if c == " " and sp and spacey(i + 1):
            implied = True
            i += 1
            continue
        m = WORD_RE.match(t, i)
        if c == "\x01" or (m and word_case(m.group()) is not None):
            if sp and not implied:
                out.append(NOSPACE)
            if c == "\x01":
                out.append(PLACEHOLDER)
                i += 1
            else:
                w = m.group()
                out.append(word_case(w) << 12 | (wordno[w.lower()] + 0x100))
                i = m.end()
            sp, implied = True, False
        elif m:                                  # mixed case: letter by letter
            out.extend(ord(ch) for ch in m.group())
            sp = implied = False
            i = m.end()
        else:
            out.append(ord(c))
            sp, implied = c in SPACERS, False
            i += 1
    return out


def encode_messages(syms, at):
    """The messages' symbols as codes, with phrases (see above). at = where
    the first message will be. Returns (table of the one-byte symbols,
    [bytes of each message], the number of phrases)."""
    freq = Counter(x for s in syms for x in s)
    table = [x for x, _ in freq.most_common(SYM1_LAST)]
    one = {x: i + 1 for i, x in enumerate(table)}
    assert max(freq) < (REF0 - SYM2) * 256

    def code(x):
        return bytes([one[x]]) if x in one else bytes([SYM2 + (x >> 8), x & 0xFF])

    nref = 0
    runs = []                                    # stored runs of symbols: [address, [symbols], [their sizes]]
    where = {}                                   # (symbol, symbol) -> [(run, index)]
    out = []
    p = at
    for s in syms:
        m = bytearray()
        run = None
        i = 0
        while i < len(s):
            best, bestgain = 0, 0
            for r, j in where.get(tuple(s[i:i + 2]), ()):
                addr, rs, sizes = runs[r]
                n = 0
                while n < REF0_MAX and i + n < len(s) and j + n < len(rs) and rs[j + n] == s[i + n]:
                    n += 1
                gain = sum(sizes[j:j + n]) - 3
                if n >= 2 and gain > bestgain:
                    best, bestgain, target = n, gain, addr + sum(sizes[:j])
            if best:
                m.extend([REF0 + best - 2, target & 0xFF, target >> 8])
                nref += 1
                run = None
                i += best
                continue
            c = code(s[i])
            if run is None:
                runs.append([p + len(m), [], []])
                run = len(runs) - 1
            rs = runs[run]
            if rs[1]:
                where.setdefault((rs[1][-1], s[i]), []).append((run, len(rs[1]) - 1))
            rs[1].append(s[i])
            rs[2].append(len(c))
            m.extend(c)
            i += 1
        m.append(0)
        out.append(bytes(m))
        p += len(m)
    return table, out, nref


REF0_MAX = 0x100 - REF0 + 1                      # the longest phrase


# ---------------------------------------------------------------- vocabulary

def encode_meanings(ms):
    out = []
    for x in ms:
        if "verb" in x:
            assert x["verb"] < 0x48
            out.append(x["verb"])
        elif "noun" in x:
            v = x["noun"]
            assert 0x48 <= v < V_PREP0 or 0xF7 <= v <= 0xFF, v
            out.append(v)
        elif "prep" in x:
            assert 1 <= x["prep"] < 16
            out.append(V_PREP0 + x["prep"])
        elif "then" in x:
            out.append(V_THEN)
        elif "filler" in x:
            out.append(V_FILLER)
        elif "scenery" in x:
            rooms = sorted({abs(r) for r in x["scenery"]})
            if len(rooms) == 1:
                out += [V_SCENERY1, rooms[0]]
            else:
                out += [V_SCENERY, len(rooms)] + rooms
        else:
            out.append(V_MENTION)
    return out


# ---------------------------------------------------------------- the compiler

class Program:
    """The module-level picture of rules.py + natives.py."""

    def __init__(self, msgnum, extra_consts, extra_tables):
        self.consts = dict(extra_consts)        # NAME -> int
        self.tables = dict(extra_tables)        # NAME -> (values, elem size, base, const)
        self.scalars = {}                       # NAME -> initial value
        self.funcs = {}                         # NAME -> ast.FunctionDef
        self.order = []
        self.msgnum = msgnum

    def value(self, node):
        """A module-level constant expression."""
        if isinstance(node, ast.Constant):
            if isinstance(node.value, bool):
                return int(node.value)
            if isinstance(node.value, int):
                return node.value
            if isinstance(node.value, str):
                return self.msg(node.value)
        if isinstance(node, ast.UnaryOp) and isinstance(node.op, ast.USub):
            return -self.value(node.operand)
        if isinstance(node, ast.Name) and node.id in self.consts:
            return self.consts[node.id]
        raise CompileError("not a constant: " + ast.dump(node))

    def msg(self, key):
        if key not in self.msgnum:
            raise CompileError("no text key %r" % key)
        return self.msgnum[key]

    def add_module(self, tree):
        for st in tree.body:
            if isinstance(st, (ast.ImportFrom, ast.Import)):
                continue
            if isinstance(st, ast.Expr) and isinstance(st.value, ast.Constant):
                continue
            if isinstance(st, ast.FunctionDef):
                self.funcs[st.name] = st
                self.order.append(st.name)
                continue
            if isinstance(st, ast.Assign) and len(st.targets) == 1 and isinstance(st.targets[0], ast.Name):
                name = st.targets[0].id
                v = st.value
                if isinstance(v, ast.Call) and isinstance(v.func, ast.Name) and v.func.id in ("table", "array", "barray"):
                    if v.func.id == "table":
                        vals = [self.value(a) for a in v.args]
                        size = 1 if all(0 <= x <= 255 for x in vals) else 2
                        self.tables[name] = (vals, size, 0, True)
                    else:
                        n = self.value(v.args[0])
                        base = self.value(v.args[1]) if len(v.args) > 1 else 0
                        self.tables[name] = ([0] * n, 1 if v.func.id == "barray" else 2, base, False)
                    continue
                if name.isupper():
                    self.consts[name] = self.value(v)
                else:
                    self.scalars[name] = self.value(v)
                continue
            raise CompileError("module statement not allowed: line %d" % st.lineno)


class FuncCompiler:
    """One function to a list of symbolic instructions: [op, arg], ["LABEL", name]."""

    def __init__(self, prog, fdef):
        self.p = prog
        self.f = fdef
        self.ins = []
        self.nlabel = 0
        self.loops = []
        self.globals = set()
        self.slots = {a.arg: i for i, a in enumerate(fdef.args.args)}
        self.nparams = len(self.slots)
        for node in ast.walk(fdef):
            if isinstance(node, ast.Global):
                self.globals.update(node.names)
        for node in ast.walk(fdef):
            if isinstance(node, (ast.Assign, ast.For)):
                targets = node.targets if isinstance(node, ast.Assign) else [node.target]
                for t in targets:
                    if isinstance(t, ast.Name) and t.id not in self.globals and t.id not in self.slots:
                        if t.id in prog.consts or t.id in prog.tables:
                            raise CompileError("%s: assigns to constant %s" % (fdef.name, t.id))
                        self.slots[t.id] = len(self.slots)

    def emit(self, op, arg=None):
        self.ins.append([op, arg])

    def label(self):
        self.nlabel += 1
        return "L%d" % self.nlabel

    def place(self, lab):
        self.ins.append(["LABEL", lab])

    def hidden(self):
        n = "@%d" % len(self.slots)
        self.slots[n] = len(self.slots)
        return self.slots[n]

    def err(self, node, msg):
        raise CompileError("%s line %d: %s" % (self.f.name, getattr(node, "lineno", 0), msg))

    def local(self, name):
        return name in self.slots and name not in self.globals

    def compile(self):
        body = self.f.body
        if body and isinstance(body[0], ast.Expr) and isinstance(body[0].value, ast.Constant):
            body = body[1:]
        for st in body:
            self.stmt(st)
        self.emit("PUSH", 0)
        self.emit("RET")
        return self

    # -- statements
    def stmt(self, st):
        if isinstance(st, ast.Assign):
            if len(st.targets) != 1:
                self.err(st, "one target only")
            t = st.targets[0]
            if isinstance(t, ast.Name):
                self.expr(st.value)
                if self.local(t.id):
                    self.emit("STL", self.slots[t.id])
                elif t.id in self.p.scalars:
                    self.emit("STG", t.id)
                else:
                    self.err(st, "can't assign to %s" % t.id)
            elif isinstance(t, ast.Subscript) and isinstance(t.value, ast.Name):
                name = t.value.id
                if name not in self.p.tables or self.p.tables[name][3]:
                    self.err(st, "can't assign into %s" % name)
                self.expr(t.slice)
                self.expr(st.value)
                self.emit("STAB" if self.p.tables[name][1] == 1 else "STAW", name)
            else:
                self.err(st, "assignment target")
        elif isinstance(st, ast.Expr):
            if isinstance(st.value, ast.Constant):
                return
            self.expr(st.value)
            self.emit("DROP")
        elif isinstance(st, ast.If):
            l_else, l_end = self.label(), self.label()
            self.cond(st.test, l_else)
            for s in st.body:
                self.stmt(s)
            if st.orelse:
                self.emit("JMP", l_end)
                self.place(l_else)
                for s in st.orelse:
                    self.stmt(s)
                self.place(l_end)
            else:
                self.place(l_else)
        elif isinstance(st, ast.While):
            l_top, l_end = self.label(), self.label()
            self.place(l_top)
            self.cond(st.test, l_end)
            self.loops.append((l_top, l_end))
            for s in st.body:
                self.stmt(s)
            self.loops.pop()
            self.emit("JMP", l_top)
            self.place(l_end)
        elif isinstance(st, ast.For):
            self.for_range(st)
        elif isinstance(st, ast.Return):
            if st.value is None:
                self.emit("PUSH", 0)
            else:
                self.expr(st.value)
            self.emit("RET")
        elif isinstance(st, ast.Break):
            self.emit("JMP", self.loops[-1][1])
        elif isinstance(st, ast.Continue):
            self.emit("JMP", self.loops[-1][0])
        elif isinstance(st, (ast.Global, ast.Pass)):
            pass
        else:
            self.err(st, "statement not allowed: " + type(st).__name__)

    def for_range(self, st):
        it = st.iter
        if not (isinstance(it, ast.Call) and isinstance(it.func, ast.Name) and it.func.id == "range"):
            self.err(st, "for only over range()")
        if not isinstance(st.target, ast.Name) or not self.local(st.target.id):
            self.err(st, "the loop variable must be local")
        args = it.args
        if len(args) == 1:
            start, stop, step = ast.Constant(0), args[0], 1
        else:
            start, stop = args[0], args[1]
            step = self.p.value(args[2]) if len(args) > 2 else 1
        if step not in (1, -1):
            self.err(st, "range step must be 1 or -1")
        var = self.slots[st.target.id]
        self.expr(start)
        self.emit("STL", var)
        stopc = self.folded(stop)
        if stopc is None:
            end = self.hidden()
            self.expr(stop)
            self.emit("STL", end)
        l_top, l_cont, l_end = self.label(), self.label(), self.label()
        self.place(l_top)
        self.emit("LDL", var)
        if stopc is None:
            self.emit("LDL", end)
        else:
            self.emit("PUSH", stopc)
        self.emit("LT" if step == 1 else "GT")
        self.emit("JZ", l_end)
        self.loops.append((l_cont, l_end))
        for s in st.body:
            self.stmt(s)
        self.loops.pop()
        self.place(l_cont)
        self.emit("INCL" if step == 1 else "DECL", var)
        self.emit("JMP", l_top)
        self.place(l_end)

    def cond(self, test, l_false):
        """Jump to l_false when test is false."""
        if isinstance(test, ast.UnaryOp) and isinstance(test.op, ast.Not):
            self.cond_true(test.operand, l_false)
        elif isinstance(test, ast.BoolOp) and isinstance(test.op, ast.And):
            for v in test.values:
                self.cond(v, l_false)
        elif isinstance(test, ast.BoolOp) and isinstance(test.op, ast.Or):
            l_true = self.label()
            for v in test.values[:-1]:
                self.cond_true(v, l_true)
            self.cond(test.values[-1], l_false)
            self.place(l_true)
        else:
            self.expr(test)
            self.emit("JZ", l_false)

    def cond_true(self, test, l_true):
        """Jump to l_true when test is true."""
        if isinstance(test, ast.UnaryOp) and isinstance(test.op, ast.Not):
            self.cond(test.operand, l_true)
        elif isinstance(test, ast.BoolOp) and isinstance(test.op, ast.Or):
            for v in test.values:
                self.cond_true(v, l_true)
        elif isinstance(test, ast.BoolOp) and isinstance(test.op, ast.And):
            l_false = self.label()
            for v in test.values[:-1]:
                self.cond(v, l_false)
            self.cond_true(test.values[-1], l_true)
            self.place(l_false)
        else:
            self.expr(test)
            self.emit("JNZ", l_true)

    # -- expressions
    def folded(self, node):
        if isinstance(node, ast.BinOp):
            a, b = self.folded(node.left), self.folded(node.right)
            if a is None or b is None:
                return None
            ops = {ast.Add: lambda: a + b, ast.Sub: lambda: a - b, ast.Mult: lambda: a * b,
                   ast.FloorDiv: lambda: a // b, ast.Mod: lambda: a % b}
            return ops[type(node.op)]() if type(node.op) in ops else None
        if isinstance(node, ast.Name) and self.local(node.id):
            return None
        try:
            return self.p.value(node)
        except CompileError:
            return None

    def expr(self, e):
        c = self.folded(e)
        if c is not None:
            self.emit("PUSH", c)
            return
        if isinstance(e, ast.Name):
            n = e.id
            if self.local(n):
                self.emit("LDL", self.slots[n])
            elif n in self.p.scalars:
                self.emit("LDG", n)
            elif n in self.p.tables:
                vals, size, base, isconst = self.p.tables[n]
                if size != 1 or base != 0 or not isconst:
                    self.err(e, "only a constant byte table can be passed as a value: %s" % n)
                self.emit("PUSHA", n)                   # its address (its length is the byte before)
            else:
                self.err(e, "unknown name %s" % n)
        elif isinstance(e, ast.BinOp):
            ops = {ast.Add: "ADD", ast.Sub: "SUB", ast.Mult: "MUL", ast.FloorDiv: "DIV", ast.Mod: "MOD"}
            if type(e.op) not in ops:
                self.err(e, "operator")
            self.expr(e.left)
            self.expr(e.right)
            self.emit(ops[type(e.op)])
        elif isinstance(e, ast.UnaryOp):
            self.expr(e.operand)
            if isinstance(e.op, ast.Not):
                self.emit("NOT")
            elif isinstance(e.op, ast.USub):
                self.emit("NEG")
            else:
                self.err(e, "unary operator")
        elif isinstance(e, ast.BoolOp):
            # Python's value semantics: a and b -> a if a is false, else b
            l_end = self.label()
            jump = "JZ" if isinstance(e.op, ast.And) else "JNZ"
            for v in e.values[:-1]:
                self.expr(v)
                self.emit("DUP")
                self.emit(jump, l_end)
                self.emit("DROP")
            self.expr(e.values[-1])
            self.place(l_end)
        elif isinstance(e, ast.Compare):
            ops = {ast.Eq: "EQ", ast.NotEq: "NE", ast.Lt: "LT", ast.LtE: "LE", ast.Gt: "GT", ast.GtE: "GE"}
            if len(e.ops) != 1 or type(e.ops[0]) not in ops:
                self.err(e, "comparison")
            self.expr(e.left)
            self.expr(e.comparators[0])
            self.emit(ops[type(e.ops[0])])
        elif isinstance(e, ast.Subscript):
            if not isinstance(e.value, ast.Name):
                self.err(e, "subscript")
            n = e.value.id
            if self.local(n):
                self.emit("LDL", self.slots[n])         # a byte table passed as a value
                self.expr(e.slice)
                self.emit("LDRB")
                return
            if n not in self.p.tables:
                self.err(e, "unknown table %s" % n)
            self.expr(e.slice)
            self.emit("LDAB" if self.p.tables[n][1] == 1 else "LDAW", n)
        elif isinstance(e, ast.Call):
            self.call(e)
        else:
            self.err(e, "expression not allowed: " + type(e).__name__)

    def call(self, e):
        if not isinstance(e.func, ast.Name):
            self.err(e, "call")
        n = e.func.id
        if n == "len":
            a = e.args[0]
            if isinstance(a, ast.Name) and a.id in self.p.tables:
                self.emit("PUSH", len(self.p.tables[a.id][0]))
            elif isinstance(a, ast.Name) and self.local(a.id):
                self.emit("LDL", self.slots[a.id])
                self.emit("PUSH", -1)
                self.emit("LDRB")
            else:
                self.err(e, "len")
            return
        if n in INLINE_MSG:
            base, off = INLINE_MSG[n]
            self.expr(e.args[0])
            self.emit("PUSH", self.p.consts[base] + off)
            self.emit("ADD")
            return
        for a in e.args:
            self.expr(a)
        if n in self.p.funcs and n not in HARD:
            if len(e.args) != len(self.p.funcs[n].args.args):
                self.err(e, "%s takes %d arguments" % (n, len(self.p.funcs[n].args.args)))
            self.emit("CALL", n)
        elif n in HARD:
            if len(e.args) != HARD[n]:
                self.err(e, "%s takes %d arguments" % (n, HARD[n]))
            self.emit("NAT", n)
        else:
            self.err(e, "unknown function %s" % n)


# ---------------------------------------------------------------- peephole and encoding

INVERT = {"EQ": "JNE", "NE": "JEQ", "LT": "JGE", "LE": "JGT", "GT": "JLE", "GE": "JLT"}
DIRECT = {"EQ": "JEQ", "NE": "JNE", "LT": "JLT", "LE": "JLE", "GT": "JGT", "GE": "JGE"}


def peephole(ins):
    changed = True
    while changed:
        changed = False
        out = []
        i = 0
        while i < len(ins):
            a = ins[i]
            b = ins[i + 1] if i + 1 < len(ins) else [None, None]
            c = ins[i + 2] if i + 2 < len(ins) else [None, None]
            # a result nobody uses
            if a[0] == "NAT" and b[0] == "DROP":
                out.append(["NATV", a[1]]); i += 2; changed = True; continue
            if a[0] == "CALL" and b[0] == "DROP":
                out.append(["CALLV", a[1]]); i += 2; changed = True; continue
            # say("key") and friends
            if a[0] == "PUSH" and b[0] == "NATV" and b[1] in MSG_OPS:
                out.append([MSG_OPS[b[1]], a[1]]); i += 2; changed = True; continue
            if a[0] == "PUSH" and a[1] == 0 and b[0] == "RET":
                out.append(["RET0", None]); i += 2; changed = True; continue
            # compare and branch
            if a[0] in INVERT and b[0] == "JZ":
                out.append([INVERT[a[0]], b[1]]); i += 2; changed = True; continue
            if a[0] in DIRECT and b[0] == "JNZ":
                out.append([DIRECT[a[0]], b[1]]); i += 2; changed = True; continue
            if a[0] == "NOT" and b[0] == "JZ":
                out.append(["JNZ", b[1]]); i += 2; changed = True; continue
            if a[0] == "NOT" and b[0] == "JNZ":
                out.append(["JZ", b[1]]); i += 2; changed = True; continue
            if a[0] == "PUSH" and 0 <= a[1] <= 255 and b[0] in ("JEQ", "JNE"):
                out.append([b[0] + "B", (a[1], b[1])]); i += 2; changed = True; continue
            # dividing by a power of two
            if a[0] == "PUSH" and a[1] in (2, 4, 8, 16, 32, 64, 128) and b[0] in ("DIV", "MOD"):
                if b[0] == "DIV":
                    out.append(["SHR", a[1].bit_length() - 1])
                else:
                    out.append(["ANDB", a[1] - 1])
                i += 2; changed = True; continue
            # a jump to the very next instruction
            if a[0] == "JMP" and b[0] == "LABEL" and b[1] == a[1]:
                i += 1; changed = True; continue
            # code after a return or jump, up to the next label, can't run
            if a[0] in ("RET", "RET0", "JMP"):
                out.append(a)
                j = i + 1
                while j < len(ins) and ins[j][0] != "LABEL":
                    j += 1
                if j > i + 1:
                    changed = True
                i = j
                continue
            out.append(a)
            i += 1
        ins = out
    return ins


def encode(ins, resolve, start):
    """Assemble at address start. resolve(op, arg) -> number for names. Jumps
    start short and grow to the long form while a target is out of reach."""
    long = set()
    while True:
        addr = {}
        pos = start
        sizes = []
        for k, (op, arg) in enumerate(ins):
            if op == "LABEL":
                addr[arg] = pos
                sizes.append(0)
                continue
            sizes.append(size_of(op, arg, k in long, resolve))
            pos += sizes[-1]
        grew = False
        pos = start
        for k, (op, arg) in enumerate(ins):
            pos += sizes[k]
            if op in JUMPS and k not in long:
                target = addr[arg[1] if op in ("JEQB", "JNEB") else arg]
                if not -128 <= target - pos <= 127:
                    long.add(k)
                    grew = True
        if not grew:
            break
    out = bytearray()
    pos = start
    for k, (op, arg) in enumerate(ins):
        if op == "LABEL":
            continue
        pos += sizes[k]
        out += emit_bytes(op, arg, k in long, addr, pos, resolve)
    return bytes(out)


def size_of(op, arg, long, resolve):
    return len(emit_bytes(op, arg, long, None, 0, resolve))


def emit_bytes(op, arg, long, addr, after, resolve):
    def w(v):
        v &= 0xFFFF
        return [v & 0xFF, v >> 8]

    def target(lab):
        if addr is None:
            return 0
        return addr[lab]

    if op == "PUSH":
        v = arg & 0xFFFF
        if v < SHORT["PUSHS"][1]:
            return bytes([SHORT["PUSHS"][0] + v])
        if v <= 255:
            return bytes([OPCODES["PUSHB"][0], v])
        return bytes([OPCODES["PUSHW"][0]] + w(v))
    if op == "PUSHA":
        return bytes([OPCODES["PUSHW"][0]] + w(resolve("A", arg)))
    if op in ("LDL", "STL", "LDG", "STG"):
        n = resolve("G", arg) if op in ("LDG", "STG") else arg
        base, count = SHORT[op]
        if n < count:
            return bytes([base + n])
        return bytes([OPCODES[op][0], n])
    if op in ("LDAB", "LDAW", "STAB", "STAW"):
        return bytes([OPCODES[op][0]] + w(resolve("T", arg)))
    if op in ("CALL", "CALLV"):
        return bytes([OPCODES[op][0], resolve("F", arg)])
    if op in ("NAT", "NATV"):
        return bytes([OPCODES[op][0], NATIVE_NO[arg]])
    if op in ("SAY", "ADDM", "ARGT", "SAYF"):
        return bytes([OPCODES[op][0]] + w(arg))
    if op in ("INCL", "DECL", "SHR", "ANDB"):
        return bytes([OPCODES[op][0], arg])
    if op in ("JEQB", "JNEB"):
        v, lab = arg
        if long:
            return bytes([OPCODES[op][0], v] + w(target(lab)))
        rel = (target(lab) - after) if addr else 0
        return bytes([OPCODES[op + "S"][0], v, rel & 0xFF])
    if op in JUMPS:
        if long:
            return bytes([OPCODES[op][0]] + w(target(arg)))
        rel = (target(arg) - after) if addr else 0
        return bytes([OPCODES[op + "S"][0], rel & 0xFF])
    code, n = OPCODES[op]
    assert n == 0, op
    return bytes([code])


# ---------------------------------------------------------------- building the image

def build(base, route=False, store=False, bss=None):
    pyrt.load()
    for i in range(10):
        pyrt.TEXT["_digit_%d" % i] = str(i)
    keys, bases, reals = message_keys()
    msgnum = {k: i for i, k in enumerate(keys) if k}

    # data tables for natives.py
    objdef = [1 if o in pyrt.OBJS else 0 for o in range(80, 140)]
    objsk = [pyrt.objstart_kind(o) if o in pyrt.OBJS else 0 for o in range(80, 140)]
    objsv = [pyrt.objstart_val(o) if o in pyrt.OBJS else 0 for o in range(80, 140)]
    exits, exidx = [], []
    for r in range(180):
        exidx.append(len(exits))
        if r in pyrt.ROOMS:
            for d in range(12):
                e = pyrt._exit(r, d)
                if e:
                    exits += [d * 4 + (2 if e.get("door") else 0) + (1 if e.get("hidden") else 0), e["to"]]
    exidx.append(len(exits))
    # room r's exits start at EXITS[2 * (EXLO[r] + 256 * (rooms in EXHI that are <= r))]
    exlo = [(i // 2) & 0xFF for i in exidx]
    exhi = [r for r in range(1, 181) if exidx[r] // 512 > exidx[r - 1] // 512]
    missing = [r for r in range(180) if r not in pyrt.ROOMS]
    tables = {
        "OBJDEF": (objdef, 1, 0, True), "OBJSK": (objsk, 1, 0, True), "OBJSV": (objsv, 1, 0, True),
        "EXITS": (exits, 1, 0, True), "EXLO": (exlo, 1, 0, True), "EXHI": (exhi, 1, 0, True),
        "NOROOM": (missing, 1, 0, True), "REALROOMS": (reals, 1, 0, True),
    }
    consts = dict(bases)
    consts.update({"V_PREP0": V_PREP0, "V_THEN": V_THEN, "V_FILLER": V_FILLER, "V_MENTION": V_MENTION,
                   "V_SCENERY": V_SCENERY, "V_SCENERY1": V_SCENERY1})
    prog = Program(msgnum, consts, tables)
    for name in ("rules.py", "natives.py"):
        with open(os.path.join(HERE, name)) as f:
            prog.add_module(ast.parse(f.read(), name))

    # only the functions the entry points reach (natives.py has some the VM does in machine code)
    entries = ["restart", "input_line", "prompt", "resume"]
    reach = set()
    todo = list(entries)
    while todo:
        f = todo.pop()
        if f in reach or f in HARD:
            continue
        reach.add(f)
        for node in ast.walk(prog.funcs[f]):
            if isinstance(node, ast.Call) and isinstance(node.func, ast.Name) and node.func.id in prog.funcs:
                todo.append(node.func.id)
    names = [n for n in prog.order if n in reach and n not in HARD]
    if len(names) > 255:
        raise CompileError("too many functions")
    funcno = {n: i for i, n in enumerate(names)}
    compiled = {}
    for n in names:
        fc = FuncCompiler(prog, prog.funcs[n]).compile()
        fc.ins = peephole(fc.ins)
        compiled[n] = fc

    # globals, most used first within each group (the short LDG/STG forms reach the first ones):
    # the non-state scalars, then the state block (random generator, s_ scalars, s_ arrays)
    use = Counter(arg for fc in compiled.values() for op, arg in fc.ins if op in ("LDG", "STG"))
    nonstate = sorted((n for n in prog.scalars if not n.startswith("s_")), key=lambda n: -use[n])
    state = sorted((n for n in prog.scalars if n.startswith("s_")), key=lambda n: -use[n])
    globalno = {n: i for i, n in enumerate(nonstate)}
    rng_slot = len(nonstate)
    for i, n in enumerate(state):
        globalno[n] = rng_slot + 2 + i
    if len(globalno) + 2 > 256:
        raise CompileError("too many globals")

    # ---------------- layout
    img = bytearray()
    sym = {}

    def at():
        return base + len(img)

    def word(v):
        img.extend([v & 0xFF, (v >> 8) & 0xFF])

    HEADER = 48
    img.extend(b"SB")
    img.extend(bytes(HEADER - 2))

    sym["GLOBALS"] = at()
    for n in nonstate:
        word(prog.scalars[n] & 0xFFFF)
    sym["STATE"] = at()
    word(1)
    word(0)                                     # the random generator starts at 1, as the remake's
    for n in state:
        word(prog.scalars[n] & 0xFFFF)
    addr = {}
    for n, (vals, size, b0, isconst) in prog.tables.items():
        if n.startswith("s_"):
            addr[n] = at()
            for v in vals:
                img.extend([v & 0xFF] if size == 1 else [v & 0xFF, (v >> 8) & 0xFF])
    sym["STATE_END"] = at()
    # what a saved game depends on: the state's variables, their order and sizes
    key = ["rng:4"] + ["%s:2" % n for n in state] + \
          ["%s:%d" % (n, len(v) * sz) for n, (v, sz, _, _) in prog.tables.items() if n.startswith("s_")]
    sym["STATE_KEY"] = hashlib.sha256(",".join(key).encode()).hexdigest()[:16]
    for n, (vals, size, b0, isconst) in prog.tables.items():
        if isconst:
            if size == 1:
                img.append(len(vals) & 0xFF)    # a byte table's length, for len() of a passed table
            addr[n] = at()
            for v in vals:
                v &= 0xFFFF
                img.extend([v & 0xFF] if size == 1 else [v & 0xFF, v >> 8])

    def resolve(kind, name):
        if kind == "G":
            return globalno[name]
        if kind == "F":
            return funcno[name]
        if kind == "A":
            return addr[name]
        vals, size, b0, _ = prog.tables[name]
        return (addr[name] - b0 * size) & 0xFFFF

    # the working arrays (not saved, all zero at the start) live after the image: their
    # addresses must be known before the code is assembled, so lay out the code twice
    work = [n for n, t in prog.tables.items() if not n.startswith("s_") and not t[3]]

    def layout_code(work_base):
        p = work_base
        for n in work:
            vals, size, b0, _ = prog.tables[n]
            addr[n] = p
            p += len(vals) * size
        code = bytearray()
        starts = {}
        pos = functab + 4 * len(names)
        for n in names:
            starts[n] = pos
            b = encode(compiled[n].ins, resolve, pos)
            code += b
            pos += len(b)
        return code, starts, p - work_base

    functab = at()
    code, starts, worksize = layout_code(0)
    code, starts, worksize = layout_code(0)      # sizes don't depend on the work addresses
    tail_estimate = None
    # the rest of the image follows the code; place it, then the work area, then redo the code
    sym["FUNCS"] = functab
    head = bytes(img)

    def rest(code_len):
        r = bytearray()
        s = {}
        p = functab + 4 * len(names) + code_len

        def here_():
            return p + len(r)

        texts = [encode_text(pyrt.TEXT[k]) if k else "" for k in keys]
        entries = vocab_entries()
        vwords = {w for w, _, _ in entries}
        extra = sorted(text_words(texts) - vwords)
        wordno = {w: i for i, (w, _, _) in enumerate(entries)}
        wordno.update({w: len(entries) + i for i, w in enumerate(extra)})
        syms = [message_symbols(t, wordno) for t in texts]
        buckets, dictbytes, wstarts, dtab = encode_dictionary(entries, extra)
        s["DTAB"] = here_()
        r.extend(dtab)
        nsym1 = SYM1_LAST
        s["SYM1"] = here_()
        r.extend(bytes(2 * nsym1))
        s["WIDX"] = here_()
        widx = len(r)
        r.extend(bytes(2 * len(wstarts)))
        s["MSGIDX"] = here_()
        idx = len(r)
        r.extend(bytes(2 * ((len(texts) + 7) // 8)))     # where every 8th message starts
        s["MSGS"] = here_()
        table, enc, s["NPHRASES"] = encode_messages(syms, here_())
        for i, x in enumerate(table):
            r[s["SYM1"] - p + 2 * i] = x & 0xFF
            r[s["SYM1"] - p + 2 * i + 1] = x >> 8
        for i, d in enumerate(enc):
            if i % 8 == 0:
                v = here_()
                r[idx + 2 * (i // 8)] = v & 0xFF
                r[idx + 2 * (i // 8) + 1] = v >> 8
            r.extend(d)
        s["TEXT_SIZE"] = here_() - s["DTAB"]
        s["NVOC"] = len(entries)
        s["NWORDS"] = len(entries) + len(extra)
        firsts = sorted(buckets)
        s["VOCIDX"] = here_()
        r.append(len(firsts))
        vi = len(r)
        r.extend(bytes(3 * len(firsts) + 3))  # and a last entry (letter 0) holding the end
        dstart = here_()
        for i, ch in enumerate(firsts):
            v = dstart + buckets[ch][0]
            r[vi + 3 * i] = ord(ch)
            r[vi + 3 * i + 1] = v & 0xFF
            r[vi + 3 * i + 2] = v >> 8
        v = dstart + buckets[firsts[-1]][1]
        r[vi + 3 * len(firsts) + 1] = v & 0xFF
        r[vi + 3 * len(firsts) + 2] = v >> 8
        for i, o in enumerate(wstarts):
            r[widx + 2 * i] = (dstart + o) & 0xFF
            r[widx + 2 * i + 1] = (dstart + o) >> 8
        r.extend(dictbytes)
        s["VOCAB_SIZE"] = here_() - s["VOCIDX"]
        s["VOCAB_ENTRIES"] = len(entries)
        pins = [77, 4, 59, 179, 210, 128] if route else [-1] * 6
        s["PINS"] = here_()
        for v in pins:
            r.extend([v & 0xFF, (v >> 8) & 0xFF])
        s["END"] = here_()
        return r, s

    tail, tsym = rest(len(code))
    work_base = tsym["END"] if bss is None else bss
    code2, starts, worksize = layout_code(work_base)
    assert len(code2) == len(code)
    code = code2
    img = bytearray(head)
    img.extend(bytes(4 * len(names)))
    for n in names:
        p = functab - base + 4 * funcno[n]
        img[p] = starts[n] & 0xFF
        img[p + 1] = starts[n] >> 8
        img[p + 2] = compiled[n].nparams
        img[p + 3] = len(compiled[n].slots)
    img.extend(code)
    img.extend(tail)
    sym.update(tsym)
    sym["CODE_SIZE"] = len(code)
    sym["WORK"] = work_base
    sym["WORK_SIZE"] = worksize

    hdr = [sym["GLOBALS"], sym["STATE"], sym["STATE_END"], functab, len(names),
           funcno["restart"], funcno["input_line"], funcno["prompt"],
           sym["SYM1"] - 2, sym["WIDX"], sym["NVOC"], sym["MSGIDX"], sym["DTAB"], sym["VOCIDX"],
           sym["PINS"], 1 if store else 0, rng_slot, len(keys), work_base, worksize, funcno["resume"]]
    for i, v in enumerate(hdr):
        img[2 + 2 * i] = v & 0xFF
        img[3 + 2 * i] = (v >> 8) & 0xFF
    assert len(img) == sym["END"] - base, (len(img), sym["END"] - base)

    sym.update({"BASE": base, "SIZE": len(img), "NFUNCS": len(names), "NMSGS": len(keys),
                "FUNCNO": funcno, "GLOBALNO": globalno, "MSGNUM": msgnum, "BASES": bases,
                "ARRAYS": addr, "OPCODES": {k: v[0] for k, v in OPCODES.items()}, "SHORT": SHORT,
                "NATIVES": NATIVE_NO, "RNG_SLOT": rng_slot, "STORE": store})
    return bytes(img), sym, compiled


if __name__ == "__main__":
    import argparse
    ap = argparse.ArgumentParser()
    ap.add_argument("--base", default="0x5000")
    ap.add_argument("--route", action="store_true", help="pin the random values to the winning route's")
    ap.add_argument("--store", action="store_true", help="SAVE / RESTORE use a slot (else 'facility missing')")
    ap.add_argument("--work", help="address of the working arrays (default: just after the image)")
    ap.add_argument("-o", default=os.path.join(HERE, "build", "IMAGE.BIN"))
    a = ap.parse_args()
    img, sym, _ = build(int(a.base, 0), a.route, a.store, int(a.work, 0) if a.work else None)
    with open(a.o, "wb") as f:
        f.write(img)
    with open(os.path.splitext(a.o)[0] + ".json", "w") as f:
        json.dump(sym, f, indent=1)
    h = lambda x: "&H%04X" % x
    print("image %d bytes at %s-%s, work area %d bytes after it" % (len(img), h(sym["BASE"]), h(sym["END"] - 1),
                                                                   sym["WORK_SIZE"]))
    print("  state %d, tables %d, bytecode %d (%d functions), text %d (%d messages, %d phrases),"
          " dictionary %d (%d vocabulary entries, %d words in all)" % (
              sym["STATE_END"] - sym["STATE"], sym["FUNCS"] - sym["STATE_END"], sym["CODE_SIZE"], sym["NFUNCS"],
              sym["TEXT_SIZE"], sym["NMSGS"], sym["NPHRASES"], sym["VOCAB_SIZE"], sym["VOCAB_ENTRIES"],
              sym["NWORDS"]))
