#!/usr/bin/env python3
"""End-to-end test of vx4mon.py's put, del and restore against the monitor in
the emulator, starting from a RAM image (by default the calculator backup in
backups/). Every step is checked against what BASIC would see: the pointer
table, the bytes of every area, and the text get returns.

    python3 test_vx4mon.py [ram.bin]
"""
import glob
import os
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import vx4mon as v  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
EXAMPLES = os.path.join(HERE, "..", "examples")
failures = 0


def check(name, ok, detail=""):
    global failures
    print(f"{'pass' if ok else 'FAIL'}  {name}" + (f"  ({detail})" if detail else ""))
    failures += not ok


def snapshot(m):
    """All areas' bytes, by name, plus the pointer table."""
    t = m.table()
    a = t["areas"]
    return t, {n: m.read(a[i], a[i + 1] - a[i]) if a[i + 1] > a[i] else b"" for i, n in enumerate(v.AREAS)}


def text(path):
    with open(path, newline="") as f:
        return [ln.rstrip() for ln in f.read().replace("\r", "").split("\n") if ln.strip()]


def main():
    images = sys.argv[1:] or sorted(glob.glob(os.path.join(HERE, "..", "..", "backups", "vx4-ram-*.bin")))
    if not images:
        sys.exit("no RAM image: give one, or make a backup first")
    image = images[-1]
    print(f"starting the emulator from {os.path.relpath(image)}")
    backups = tempfile.mkdtemp(prefix="vx4mon-test-")
    m = v.Monitor(ser=v.EmuSerial(image))
    quiet = open(os.devnull, "w")

    def run(fn, *args):
        old, sys.stdout = sys.stdout, quiet
        try:
            return fn(*args)
        finally:
            sys.stdout = old

    t0, before = snapshot(m)
    wumpus = os.path.join(EXAMPLES, "WUMPUS.BAS")
    rmon = os.path.join(HERE, "RMON.BAS")
    primes = os.path.join(EXAMPLES, "PRIMES.BAS")

    # 1. P0 grows: RMON (619 bytes) -> Wumpus (3095 bytes); P9 must move up intact
    run(v.cmd_put, m, "P0", wumpus, backups)
    t1, after = snapshot(m)
    check("put P0 Wumpus: P0 holds the tokenized program", after["P0"] == v.tokenize(wumpus))
    check("put P0: P9 moved up, contents unchanged", after["P9"] == before["P9"],
          f"P9 &H{t0['areas'][9]:04X} -> &H{t1['areas'][9]:04X}")
    check("put P0: MEMEN grew by the size difference",
          t1["areas"][20] - t0["areas"][20] == len(after["P0"]) - len(before["P0"]))
    got = os.path.join(backups, "p0.bas")
    run(v.cmd_get, m, "P0", got)
    check("get P0 returns Wumpus's text", text(got) == text(wumpus))

    # 2. An empty area in the middle gets a program
    run(v.cmd_put, m, "P3", rmon, backups)
    t2, s2 = snapshot(m)
    check("put P3 RMON: P3 holds it", s2["P3"] == v.tokenize(rmon))
    check("put P3: P0 and P9 unchanged", s2["P0"] == after["P0"] and s2["P9"] == before["P9"])
    check("put P3: empty areas still 1 byte", all(len(s2[n]) == 1 for n in v.AREAS if n not in ("P0", "P3", "P9")))

    # 3. P0 shrinks: Wumpus -> Primes; everything above moves down intact
    run(v.cmd_put, m, "P0", primes, backups)
    t3, s3 = snapshot(m)
    check("put P0 Primes (smaller): P0 holds it", s3["P0"] == v.tokenize(primes))
    check("shrink: P3 and P9 unchanged", s3["P3"] == s2["P3"] and s3["P9"] == s2["P9"],
          f"MEMEN &H{t2['areas'][20]:04X} -> &H{t3['areas'][20]:04X}")

    # 4. del
    run(v.cmd_del, m, "P3", backups)
    t4, s4 = snapshot(m)
    check("del P3: P3 empty (1 byte, 00)", s4["P3"] == b"\x00")
    check("del P3: P0 and P9 unchanged", s4["P0"] == s3["P0"] and s4["P9"] == s3["P9"])

    # 5. restore from the safety copy taken before step 1: back to the start
    first = min(glob.glob(os.path.join(backups, "auto-*.bin")), key=os.path.getmtime)
    run(v.cmd_restore, m, first, backups)
    t5, s5 = snapshot(m)
    check("restore: every area as at the start", s5 == before)
    check("restore: pointer table as at the start", t5["areas"] == t0["areas"])

    # 6. Refuses what doesn't fit, and leaves memory alone
    big = os.path.join(backups, "big.bas")
    with open(big, "w") as f:
        for n in range(1, 900):
            f.write(f'{n} PRINT "{"X" * 60}"\r\n')
    try:
        run(v.cmd_put, m, "P5", big, backups)
        check("put of a program larger than free memory refused", False)
    except v.MonitorError as e:
        t6, s6 = snapshot(m)
        check("put of a program larger than free memory refused", s6 == before, str(e))

    # 7. P9 holds the launcher: put/del refuse it without --force
    try:
        run(v.cmd_del, m, "P9", backups)
        check("del P9 refused without --force", False)
    except v.MonitorError as e:
        check("del P9 refused without --force", snapshot(m)[1] == before, str(e))

    # 8. RUN: a program that leaves a mark and calls the monitor again, as
    #    S then 9 would; the monitor coming back proves BASIC ran it
    prog = os.path.join(backups, "mark.bas")
    with open(prog, "w") as f:
        f.write("10 POKE &H8000,123:MODE110(62464)\r\n")
    run(v.cmd_put, m, "P1", prog, backups)
    m.write(0x8000, b"\x00")
    m.run(1)
    back = False
    for _ in range(40):
        if m.ping():
            back = True
            break
    check("run P1: the program ran and called the monitor back", back and m.read(0x8000, 1) == b"\x7b",
          f"&H8000 = {m.read(0x8000, 1).hex() if back else '?'}")
    check("run P1: memory intact afterwards", snapshot(m)[1]["P9"] == before["P9"])

    # 9. A machine-code package (Snowball). Deleting only its launcher leaves
    #    the code above RAMTOP (what the GUI used to do); uninstall gives the
    #    memory back, with or without the launcher.
    pkgs = v.find_packages(os.path.join(HERE, ".."), saves_only=False)
    snow = next(((p, d) for p, d in pkgs if d["name"] == "Snowball"), None)
    if not snow:
        check("Snowball package found in programs/", False)
    else:
        path, desc = snow
        area = desc["launcher"]
        run(v.install_package, m, path, backups)
        found = v.package_in_memory(m, m.table(), pkgs)
        check("install: the package is found, with its launcher",
              bool(found) and found[1]["name"] == "Snowball" and found[2])
        flag = desc["new_game"]["flag"]
        check("new game: not started yet, nothing to clear", run(v.new_game, m, path, desc) is False)
        m.write(flag, b"\x01")                          # as the game leaves it once started
        check("new game: the started flag is cleared",
              run(v.new_game, m, path, desc) is True and m.read(flag, 1) == b"\x00")
        near = m.read(flag + 1, 1)
        m.write(flag + 1, bytes([near[0] ^ 0xFF]))      # as if another build were installed
        m.write(flag, b"\x01")
        try:
            run(v.new_game, m, path, desc)
            check("new game: refused on a different build", False)
        except v.MonitorError as e:
            check("new game: refused on a different build", m.read(flag, 1) == b"\x01", str(e))
        m.write(flag + 1, near)
        m.write(flag, b"\x00")
        run(v.cmd_del, m, area, backups)
        t9 = m.table()
        found = v.package_in_memory(m, t9, pkgs)
        check(f"del {area} alone: the code is still there, its launcher gone",
              bool(found) and not found[2] and t9["ramtop"] == desc["ramtop"], f"RAMTOP &H{t9['ramtop']:04X}")
        run(v.uninstall_package, m, desc, backups)
        t10, s10 = snapshot(m)
        low = v.monitor_low(m)
        check("uninstall without a launcher: RAMTOP just under the monitor", t10["ramtop"] == low - 1,
              f"RAMTOP &H{t10['ramtop']:04X}, monitor from &H{low:04X}")
        check("uninstall: nothing found any more", v.package_in_memory(m, t10, pkgs) is None)
        run(v.install_package, m, path, backups)
        run(v.uninstall_package, m, desc, backups)
        t11, s11 = snapshot(m)
        check(f"uninstall with the launcher: {area} empty, RAMTOP back, other areas unchanged",
              s11[area] == b"\x00" and t11["ramtop"] == low - 1
              and all(s11[n] == s10[n] for n in v.AREAS if n != area))
        try:
            run(v.uninstall_package, m, desc, backups)
            check("uninstall when not installed is refused", False)
        except v.MonitorError as e:
            check("uninstall when not installed is refused", m.table()["ramtop"] == low - 1, str(e))

    # 10. PCALC, the programmer's calculator: installed just under the monitor,
    #     found by the GUI, and uninstalled with the memory given back.
    pc = next(((p, d) for p, d in pkgs if d["name"] == "PCALC"), None)
    if not pc:
        check("PCALC package found in programs/", False)
    else:
        path, desc = pc
        area = desc["launcher"]
        low = v.monitor_low(m)
        before_t, before_s = snapshot(m)
        run(v.install_package, m, path, backups)
        t12 = m.table()
        found = v.package_in_memory(m, t12, pkgs)
        check("PCALC: installed, found with its launcher, RAMTOP below it",
              bool(found) and found[1]["name"] == "PCALC" and found[2] and t12["ramtop"] == desc["ramtop"],
              f"RAMTOP &H{t12['ramtop']:04X}")
        check("PCALC: it ends below the monitor", desc["load"] + desc["size"] <= low)
        with open(path, "rb") as f:
            check("PCALC: the bytes in memory are the package's", m.read(desc["load"], desc["size"]) == f.read())
        run(v.uninstall_package, m, desc, backups)
        t13, s13 = snapshot(m)
        check(f"PCALC: uninstalled: {area} empty, RAMTOP back, other areas unchanged",
              s13[area] == b"\x00" and t13["ramtop"] == low - 1
              and all(s13[n] == before_s[n] for n in v.AREAS if n != area))

    # 11. Two packages, one under the other: PCALC just under the monitor and
    #     SCRAMBLE just under PCALC. Each can be put in again or removed
    #     without handing the other's memory to BASIC.
    sc = next(((p, d) for p, d in pkgs if d["name"] == "SCRAMBLE"), None)
    if not (pc and sc):
        check("PCALC and SCRAMBLE packages found in programs/", False)
    else:
        (ppath, pdesc), (spath, sdesc) = pc, sc
        low = v.monitor_low(m)
        h = lambda x: f"&H{x:04X}"

        def intact(path, desc):
            with open(path, "rb") as f:
                return m.read(desc["load"], desc["size"]) == f.read()

        def names():
            return [(f[1]["name"], f[2]) for f in v.packages_in_memory(m, m.table(), pkgs)]

        check("SCRAMBLE sits just under PCALC", sdesc["load"] + sdesc["size"] <= pdesc["load"],
              f"SCRAMBLE to {h(sdesc['load'] + sdesc['size'] - 1)}, PCALC from {h(pdesc['load'])}")
        before_t, before_s = snapshot(m)
        run(v.install_package, m, ppath, backups)
        run(v.install_package, m, spath, backups)
        t = m.table()
        check("both installed: RAMTOP under SCRAMBLE, both found with their launchers, both intact",
              t["ramtop"] == sdesc["ramtop"] and names() == [("SCRAMBLE", True), ("PCALC", True)]
              and intact(ppath, pdesc) and intact(spath, sdesc), f"RAMTOP {h(t['ramtop'])}, {names()}")
        check("both installed: the blocks are SCRAMBLE's (P7) and PCALC's (P8)",
              v.installed_blocks(m) == [(sdesc["entry"], sdesc["launcher"], sdesc["load"] + sdesc["size"]),
                                        (pdesc["entry"], pdesc["launcher"], pdesc["load"] + pdesc["size"])],
              str(v.installed_blocks(m)))
        snow = next(((p, d) for p, d in pkgs if d["name"] == "Snowball"), None)
        if snow:
            why = v.package_check(m.table(), snow[1], v.launcher_entry(m, snow[1]["launcher"]), v.installed_blocks(m))
            check("Snowball (just under the monitor too) is refused while they are there",
                  bool(why) and ("P8" in why or "P7" in why), str(why))
        run(v.install_package, m, ppath, backups)
        t = m.table()
        check("PCALC put in again: RAMTOP stays under SCRAMBLE, SCRAMBLE intact",
              t["ramtop"] == sdesc["ramtop"] and intact(spath, sdesc) and intact(ppath, pdesc),
              f"RAMTOP {h(t['ramtop'])}")
        run(v.install_package, m, spath, backups)
        t = m.table()
        check("SCRAMBLE put in again: RAMTOP under it, PCALC intact",
              t["ramtop"] == sdesc["ramtop"] and intact(ppath, pdesc), f"RAMTOP {h(t['ramtop'])}")
        run(v.uninstall_package, m, pdesc, backups)
        t, s1 = snapshot(m)
        check("PCALC removed with SCRAMBLE under it: P8 empty, RAMTOP stays, SCRAMBLE found and intact",
              s1[pdesc["launcher"]] == b"\x00" and t["ramtop"] == sdesc["ramtop"]
              and names() == [("SCRAMBLE", True)] and intact(spath, sdesc), f"RAMTOP {h(t['ramtop'])}, {names()}")
        run(v.install_package, m, ppath, backups)
        run(v.uninstall_package, m, sdesc, backups)
        t, s2 = snapshot(m)
        check("SCRAMBLE removed with PCALC above it: P7 empty, RAMTOP under PCALC, PCALC found and intact",
              s2[sdesc["launcher"]] == b"\x00" and t["ramtop"] == pdesc["ramtop"]
              and names() == [("PCALC", True)] and intact(ppath, pdesc), f"RAMTOP {h(t['ramtop'])}, {names()}")
        run(v.install_package, m, spath, backups)
        run(v.cmd_del, m, sdesc["launcher"], backups)
        check("del P7 alone (both installed): SCRAMBLE's code is found without its launcher",
              names() == [("SCRAMBLE", False), ("PCALC", True)], str(names()))
        run(v.uninstall_package, m, sdesc, backups)
        t = m.table()
        check("...and removing it puts RAMTOP under PCALC", t["ramtop"] == pdesc["ramtop"] and intact(ppath, pdesc),
              f"RAMTOP {h(t['ramtop'])}")
        run(v.uninstall_package, m, pdesc, backups)
        t, s3 = snapshot(m)
        check("both removed: RAMTOP under the monitor, P7 and P8 empty, the other areas as they were",
              t["ramtop"] == low - 1 and names() == []
              and all(s3[n] == before_s[n] for n in v.AREAS if n not in (pdesc["launcher"], sdesc["launcher"])),
              f"RAMTOP {h(t['ramtop'])}")

    m.quit()
    m.ser.close()
    upgrade_test(image)


def upgrade_test(image):
    """11. The upgrade from v25 (at &HEE00, from git) to this build, which
    starts lower (&HEC00 from v26): RAMTOP goes down first; refused while
    machine code is installed under the old monitor."""
    import json
    import subprocess
    old = os.path.join(tempfile.mkdtemp(prefix="vx4mon-v25-"), "MON.BIN")
    show = lambda name: subprocess.run(["git", "show", f"1176df9:programs/monitor/{name}"], cwd=HERE,
                                       capture_output=True, check=True).stdout
    with open(old, "wb") as f:      # MONUPG.BIN is the copier, then the monitor
        f.write(show("MONUPG.BIN")[-json.loads(show("MONUPG.json"))["monitor_size"]:])
    with open(os.path.join(HERE, "MONUPG.json")) as f:
        new = json.load(f)
    os.environ["EMU_MONITOR"] = f"{old}@{0xEE00}"
    try:
        m = v.Monitor(ser=v.EmuSerial(image))
    finally:
        del os.environ["EMU_MONITOR"]
    quiet = open(os.devnull, "w")
    t0, before = snapshot(m)
    check("v25 in the emulator, RAMTOP &HEDFF", m.read(0xF408, 1)[0] == 25 and v.monitor_low(m) == 0xEE00
          and t0["ramtop"] == 0xEDFF, f"v{m.read(0xF408, 1)[0]}, RAMTOP &H{t0['ramtop']:04X}")
    pcalc = os.path.join(tempfile.mkdtemp(prefix="vx4mon-pc-"), "l.bas")
    with open(pcalc, "w") as f:                    # as if PCALC (v25's build, &HBEC0) were installed
        f.write("1 REM PCALC\r\n10 MODE110(48832)\r\n")
    old_out, sys.stdout = sys.stdout, quiet
    v.cmd_put(m, "P8", pcalc, None)
    sys.stdout = old_out
    m.write(0x18D1, bytes([0xBF, 0xBE]))
    try:
        old_out, sys.stdout = sys.stdout, quiet
        v.upgrade_monitor(m)
        sys.stdout = old_out
        check("upgrade refused with machine code under the old monitor", False)
    except v.MonitorError as e:
        sys.stdout = old_out
        check("upgrade refused with machine code under the old monitor",
              m.read(0xF408, 1)[0] == 25 and m.table()["ramtop"] == 0xBEBF, str(e))
    old_out, sys.stdout = sys.stdout, quiet
    v.cmd_del(m, "P8", None)
    sys.stdout = old_out
    m.write(0x18D1, bytes([0xFF, 0xEC]))           # RAMTOP &HECFF, as v24's upgrade left it: a gap, no code
    t0, before = snapshot(m)
    old_out, sys.stdout = sys.stdout, quiet
    try:
        ver = v.upgrade_monitor(m)
    finally:
        sys.stdout = old_out
    t1, after = snapshot(m)
    check(f"upgrade to v{new['version']} at &H{new['load']:04X}: it answers, RAMTOP just under it",
          ver == new["version"] and t1["ramtop"] == new["load"] - 1 and v.monitor_low(m) == new["load"],
          f"v{ver}, RAMTOP &H{t1['ramtop']:04X}")
    with open(os.path.join(HERE, "MON.BIN"), "rb") as f:
        code = f.read()
    sig = m.read(0xF403, 8)        # (its variables, inside the image, change as it runs)
    check("...the new monitor is in place: its low part and its signature",
          m.read(new["load"], 512) == code[:512] and sig[6] | sig[7] << 8 == new["build"])
    check("...the programs and files are unchanged", after == before and t1["areas"] == t0["areas"])
    m.quit()
    m.ser.close()
    print(f"\n{failures} FAILED" if failures else "\nall passed")
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
