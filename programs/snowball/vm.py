#!/usr/bin/env python3
"""vm.py - the reference model of the Snowball virtual machine.

Runs the image build.py makes (build/IMAGE.BIN + IMAGE.json) exactly as
VM.S will on the calculator: 64 KB of memory, the bytecode, and the machine
code natives (text decoding and output, the vocabulary search, random
numbers, save slots) done the same way. It plays the text front end, so its
transcript can be compared with the remake's and with pyrt.py's.

    python3 vm.py [--image build/IMAGE.BIN] < commands.txt
    python3 vm.py --build [--route] [--store] < commands.txt    (build first)
"""

import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))


def s16(v):
    v &= 0xFFFF
    return v - 0x10000 if v & 0x8000 else v


class VM:
    def __init__(self, image, sym):
        self.m = bytearray(0x10000)
        b = sym["BASE"]
        self.m[b:b + len(image)] = image
        self.sym = sym
        self.base = b
        h = lambda i: self.m[b + 2 + 2 * i] | self.m[b + 3 + 2 * i] << 8
        (self.globals, self.state, self.state_end, self.functab, self.nfuncs, self.f_restart, self.f_input,
         self.f_prompt, self.charmap, self.pairs, self.firstpair, self.msgidx, self.msgs, self.vocidx,
         self.pins, self.store, self.rng_slot, self.nmsgs, self.work, self.worksize) = [h(i) for i in range(20)]
        ops = sym["OPCODES"]
        self.op = {v: k for k, v in ops.items()}
        self.short = sym["SHORT"]
        self.natives = {v: k for k, v in sym["NATIVES"].items()}
        sys.path.insert(0, HERE)
        import build
        self.nargs = build.HARD
        self.slots = {}
        # output (the remake's Output class)
        self.lines = []
        self.line = ""
        self.prefix = ""
        self.arg = ""
        self.input = b""
        self.steps = 0

    # -- memory
    def rb(self, a):
        return self.m[a & 0xFFFF]

    def rw(self, a):
        return self.m[a & 0xFFFF] | self.m[(a + 1) & 0xFFFF] << 8

    def ww(self, a, v):
        self.m[a & 0xFFFF] = v & 0xFF
        self.m[(a + 1) & 0xFFFF] = (v >> 8) & 0xFF

    # -- text
    def text(self, n, filled):
        """Decode message n: the pairs expand from a stack, 1 is the placeholder."""
        p = self.rw(self.msgidx + 2 * (n // 8))
        for _ in range(n % 8):
            while self.m[p]:
                p += 1
            p += 1
        out = []
        while True:
            c = self.m[p]
            p += 1
            if c == 0:
                break
            stack = [c]
            while stack:
                c = stack.pop()
                if c >= self.firstpair:
                    q = self.pairs + 2 * (c - self.firstpair)
                    stack.append(self.m[q + 1])
                    stack.append(self.m[q])
                elif c == 1:
                    if not filled:
                        raise RuntimeError("message %d has a placeholder but no argument" % n)
                    out.append(self.arg)
                else:
                    out.append(chr(self.m[self.charmap + c - 2]))
        return "".join(out)

    def endline(self):
        if not self.line:
            return
        for part in self.line.split("\n"):
            part = part.rstrip(" ")
            if part:
                self.lines.append(part)
        self.line = ""

    def addtext(self, t):
        if not self.line:
            self.line = self.prefix
            self.prefix = ""
        self.line += t

    def say_text(self, t):
        self.endline()
        self.line = self.prefix + t
        self.prefix = ""
        self.endline()

    def take(self):
        self.endline()
        out = ""
        for l in self.lines:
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
        self.lines = []
        return out

    # -- the vocabulary search (as VM.S does it)
    def lookup(self, start, length):
        w = bytes(c + 32 if 65 <= c <= 90 else c for c in self.input[start:start + length])
        if not w:
            return 0
        n = self.rb(self.vocidx)
        p = self.vocidx + 1
        for i in range(n):
            if self.rb(p + 3 * i) == w[0]:
                a = self.rw(p + 3 * i + 1)
                end = self.rw(p + 3 * i + 4)
                break
        else:
            return 0
        word = bytearray()
        while a < end:
            entry = a
            hdr = self.m[a]
            a += 1
            shared, drop, count = hdr & 7, (hdr >> 3) & 7, (hdr >> 6) + 1
            del word[shared:]
            while True:
                c = self.m[a]
                a += 1
                word.append(c & 0x7F)
                if c & 0x80:
                    break
            if len(word) - drop <= len(w) <= len(word) and bytes(word[:len(w)]) == w:
                return entry
            for _ in range(count):              # skip the meanings
                if self.m[a] == 0xF5:
                    a += 2 + self.m[a + 1]
                elif self.m[a] == 0xF6:
                    a += 2
                else:
                    a += 1
        return 0

    # -- natives
    def native(self, name, args):
        if name == "say":
            self.say_text(self.text(args[0], False))
        elif name == "sayf":
            self.say_text(self.text(args[0], True))
        elif name == "add":
            self.addtext(self.text(args[0], False))
        elif name == "addf":
            self.addtext(self.text(args[0], True))
        elif name == "add_arg":
            self.addtext(self.arg)
        elif name == "add_trimdot":
            t = self.text(args[0], False)
            self.addtext(t[:-1] if t.endswith(".") else t)
        elif name == "prefixf":
            self.prefix = self.text(args[0], True)
        elif name == "endline":
            self.endline()
        elif name == "arg_clear":
            self.arg = ""
        elif name == "arg_text":
            self.arg += self.text(args[0], False)
        elif name == "arg_char":
            self.arg += chr(args[0])
        elif name == "ch":
            i = args[0]
            return self.input[i] if 0 <= i < len(self.input) else 0
        elif name == "linelen":
            return len(self.input)
        elif name == "lookup":
            return self.lookup(args[0], args[1])
        elif name == "random":
            st = self.globals + 2 * self.rng_slot
            r = self.rw(st) | self.rw(st + 2) << 16
            r = (r * 1664525 + 1013904223) & 0xFFFFFFFF
            self.ww(st, r & 0xFFFF)
            self.ww(st + 2, r >> 16)
            return (r >> 24) & 0xFF
        elif name == "pin":
            return s16(self.rw(self.pins + 2 * args[0]))
        elif name == "save_state":
            self.slots[args[0]] = bytes(self.m[self.state:self.state_end])
        elif name == "load_state":
            if args[0] not in self.slots:
                return 0
            self.m[self.state:self.state_end] = self.slots[args[0]]
            return 1
        elif name == "copy_slot":
            if args[0] in self.slots:
                self.slots[args[1]] = self.slots[args[0]]
        elif name == "store_ok":
            return self.store
        elif name == "peek":
            return self.rb(args[0])
        elif name in ("nmean", "mkind", "mval"):
            e = args[0]
            if name == "nmean":
                return (self.m[e] >> 6) + 1
            p = e + 1
            while self.m[p] < 128:
                p += 1
            p += 1
            for _ in range(args[1]):
                b = self.m[p]
                p += 2 + self.m[p + 1] if b == 0xF5 else (2 if b == 0xF6 else 1)
            b = self.m[p]
            if name == "mkind":
                if b < 72:
                    return 0
                if 0xE0 < b < 0xF0:
                    return 2
                return {0xF2: 3, 0xF3: 4, 0xF4: 6, 0xF5: 5, 0xF6: 5}.get(b, 1)
            if 0xE0 < b < 0xF0:
                return b - 0xE0
            if 0xF2 <= b <= 0xF6:
                return 0
            return b
        elif name == "isword":
            c = args[0]
            return 1 if (97 <= c <= 122 or 65 <= c <= 90 or 48 <= c <= 57 or c == 39 or c == 45) else 0
        elif name == "clear_state":             # all but the random generator's 4 bytes
            self.m[self.state + 4:self.state_end] = bytes(self.state_end - self.state - 4)
        else:
            raise RuntimeError("native " + name)
        return 0

    # -- the interpreter
    def call(self, f, args):
        """Run function f to its return; returns the result."""
        ent = self.functab + 4 * f
        ip = self.rw(ent)
        nparams, nslots = self.m[ent + 2], self.m[ent + 3]
        assert len(args) == nparams
        frame = list(args) + [0] * (nslots - nparams)
        st = []
        calls = []                              # (ip, frame, st, discard)
        m = self.m
        op = self.op
        short = self.short
        sl, ss, sg, sgs, sp = short["LDL"], short["STL"], short["LDG"], short["STG"], short["PUSHS"]
        g = self.globals
        while True:
            self.steps += 1
            c = m[ip]
            ip += 1
            if sl[0] <= c < sl[0] + sl[1]:
                st.append(frame[c - sl[0]])
                continue
            if ss[0] <= c < ss[0] + ss[1]:
                frame[c - ss[0]] = st.pop()
                continue
            if sg[0] <= c < sg[0] + sg[1]:
                st.append(s16(self.rw(g + 2 * (c - sg[0]))))
                continue
            if sgs[0] <= c < sgs[0] + sgs[1]:
                self.ww(g + 2 * (c - sgs[0]), st.pop())
                continue
            if sp[0] <= c < sp[0] + sp[1]:
                st.append(c - sp[0])
                continue
            o = op[c]
            if o == "PUSHB":
                st.append(m[ip]); ip += 1
            elif o == "PUSHW":
                st.append(s16(self.rw(ip))); ip += 2
            elif o == "LDG":
                st.append(s16(self.rw(g + 2 * m[ip]))); ip += 1
            elif o == "STG":
                self.ww(g + 2 * m[ip], st.pop()); ip += 1
            elif o == "LDL":
                st.append(frame[m[ip]]); ip += 1
            elif o == "STL":
                frame[m[ip]] = st.pop(); ip += 1
            elif o in ("LDAB", "LDAW", "STAB", "STAW"):
                adj = self.rw(ip)
                ip += 2
                if o == "LDAB":
                    st.append(self.rb(adj + st.pop()))
                elif o == "LDAW":
                    st.append(s16(self.rw(adj + 2 * st.pop())))
                else:
                    v = st.pop()
                    i = st.pop()
                    if o == "STAB":
                        self.m[(adj + i) & 0xFFFF] = v & 0xFF
                    else:
                        self.ww(adj + 2 * i, v)
            elif o == "LDRB":
                i = st.pop()
                a = st.pop()
                st.append(self.rb(a + i))
            elif o in ("ADD", "SUB", "MUL", "DIV", "MOD", "EQ", "NE", "LT", "LE", "GT", "GE"):
                b = st.pop()
                a = st.pop()
                if o == "ADD":
                    r = a + b
                elif o == "SUB":
                    r = a - b
                elif o == "MUL":
                    r = a * b
                elif o == "DIV":
                    assert a >= 0 and b > 0, ("DIV", a, b)
                    r = a // b
                elif o == "MOD":
                    assert a >= 0 and b > 0, ("MOD", a, b)
                    r = a % b
                elif o == "EQ":
                    r = int(a == b)
                elif o == "NE":
                    r = int(a != b)
                elif o == "LT":
                    r = int(a < b)
                elif o == "LE":
                    r = int(a <= b)
                elif o == "GT":
                    r = int(a > b)
                else:
                    r = int(a >= b)
                st.append(s16(r))
            elif o == "NEG":
                st.append(s16(-st.pop()))
            elif o == "NOT":
                st.append(int(not st.pop()))
            elif o in ("JMP", "JZ", "JNZ"):
                t = self.rw(ip)
                ip += 2
                if o == "JMP" or (o == "JZ") == (st.pop() == 0):
                    ip = t
            elif o in ("JMPS", "JZS", "JNZS"):
                r = s16(m[ip] | (0xFF00 if m[ip] & 0x80 else 0))
                ip += 1
                if o == "JMPS" or (o == "JZS") == (st.pop() == 0):
                    ip += r
            elif o in ("JEQ", "JNE", "JLT", "JLE", "JGT", "JGE", "JEQS", "JNES", "JLTS", "JLES", "JGTS", "JGES"):
                b = st.pop()
                a = st.pop()
                kind = o[1:3]
                take = {"EQ": a == b, "NE": a != b, "LT": a < b, "LE": a <= b, "GT": a > b, "GE": a >= b}[kind]
                if o.endswith("S"):
                    r = s16(m[ip] | (0xFF00 if m[ip] & 0x80 else 0))
                    ip += 1
                    if take:
                        ip += r
                else:
                    t = self.rw(ip)
                    ip += 2
                    if take:
                        ip = t
            elif o in ("JEQB", "JNEB", "JEQBS", "JNEBS"):
                v = m[ip]
                a = st.pop()
                take = (a == v) if o.startswith("JEQ") else (a != v)
                if o.endswith("S"):
                    r = s16(m[ip + 1] | (0xFF00 if m[ip + 1] & 0x80 else 0))
                    ip += 2
                    if take:
                        ip += r
                else:
                    t = self.rw(ip + 1)
                    ip += 3
                    if take:
                        ip = t
            elif o == "DUP":
                st.append(st[-1])
            elif o == "DROP":
                st.pop()
            elif o in ("CALL", "CALLV"):
                f2 = m[ip]
                ip += 1
                ent = self.functab + 4 * f2
                n, k = m[ent + 2], m[ent + 3]
                a = st[len(st) - n:] if n else []
                del st[len(st) - n:]
                calls.append((ip, frame, st, o == "CALLV"))
                frame = a + [0] * (k - n)
                st = []
                ip = self.rw(ent)
                if len(calls) > 64:
                    raise RuntimeError("call stack too deep")
            elif o in ("RET", "RET0"):
                r = 0 if o == "RET0" else st.pop()
                if not calls:
                    return r
                ip, frame, st, discard = calls.pop()
                if not discard:
                    st.append(r)
            elif o in ("NAT", "NATV"):
                name = self.natives[m[ip]]
                ip += 1
                n = self.nargs[name]
                a = st[len(st) - n:] if n else []
                del st[len(st) - n:]
                r = self.native(name, a)
                if o == "NAT":
                    st.append(s16(r))
            elif o == "SHR":
                a = st.pop()
                assert a >= 0, ("SHR", a)
                st.append(a >> m[ip]); ip += 1
            elif o == "ANDB":
                a = st.pop()
                assert a >= 0, ("ANDB", a)
                st.append(a & m[ip]); ip += 1
            elif o == "INCL":
                frame[m[ip]] += 1; ip += 1
            elif o == "DECL":
                frame[m[ip]] -= 1; ip += 1
            elif o in ("SAY", "ADDM", "ARGT", "SAYF"):
                n = self.rw(ip)
                ip += 2
                self.native({"SAY": "say", "ADDM": "add", "ARGT": "arg_text", "SAYF": "sayf"}[o], [n])
            else:
                raise RuntimeError("opcode %d (%s) at %04X" % (c, o, ip - 1))


def main():
    args = sys.argv[1:]
    image = os.path.join(HERE, "build", "IMAGE.BIN")
    if "--image" in args:
        image = args[args.index("--image") + 1]
    if "--build" in args:
        sys.path.insert(0, HERE)
        import build
        img, sym, _ = build.build(int(os.environ.get("SB_BASE", "0x5000"), 0), "--route" in args, "--store" in args)
    else:
        img = open(image, "rb").read()
        sym = json.load(open(os.path.splitext(image)[0] + ".json"))
    vm = VM(img, sym)
    out = sys.stdout
    msg = lambda n: vm.text(n, False)
    vm.call(vm.f_restart, [])           # the constructor's restart, output discarded
    vm.take()
    vm.call(vm.f_restart, [])
    out.write(vm.take())
    for line in sys.stdin:
        line = line.rstrip("\n")
        p = vm.call(vm.f_prompt, [])
        out.write(msg(p) if p else "")
        if line.startswith("#"):
            out.write(line + "\n")
            continue
        vm.input = line.encode("latin-1")
        vm.call(vm.f_input, [])
        out.write(line + "\n\n" + vm.take())
    p = vm.call(vm.f_prompt, [])
    out.write(msg(p) if p else "")
    out.write("\n")
    sys.stderr.write("%d bytecode steps\n" % vm.steps)


if __name__ == "__main__":
    main()
