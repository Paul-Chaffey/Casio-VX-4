#!/usr/bin/env python3
"""The monitor's desk clock, drawn on the PC exactly as the calculator draws
it (CLKDRAW in MON.S), so vx4gui can show it without asking the calculator
(which is asleep at 1/16 speed while it shows).

    python3 deskclock.py HOUR MIN DAY MONTH YEAR WEEKDAY [COUNTDOWN]
                        prints the 768-byte dot image in hex; COUNTDOWN is
                        the minutes left on the monitor's countdown (v26+)
Weekday 0 = Monday. clocktest.ts compares this with the emulated monitor's screen.
"""
import sys

COLS = 192    # the dot image: 4 bands of 192 columns, bit 7 = top dot

# The ROM's font (CHRPAT, &H0336) for characters &H20-&H5F, 6 columns each,
# read out by running CHRPAT in fx870p-emulator
FONT = bytes.fromhex(
    "0000000000000000f200000000e000e0000028fe28fe28002454fe544800c4c8102646006c926a041a0000a0c0000000"
    "00384482000000824438000028107c10280010107c101000000506000000101010101000000606000000040810204000"
    "7c8a92a27c000042fe02000042868a9262008482a2d28c00182848fe0800e4a2a2a29c003c5292920c00808e90a0c000"
    "6c9292926c00609292947800006c6c000000006a6c00000010284482000028282828280000824428100040808a906000"
    "4c929e827c007e9090907e00fe9292926c007c8282824400fe8282443800fe9292928200fe90909080007c8292925e00"
    "fe101010fe000082fe820000040282fc8000fe1028448200fe0202020200fe403040fe00fe201008fe007c8282827c00"
    "fe90909060007c828a847a00fe9098946200649292924c008080fe808000fc020202fc00f8040204f800fc021c02fc00"
    "c6281028c600e0100e10e000868a92a2c20000fe82820000a8683e68a800008282fe0000204080402000020202020200")

M_GLYPH = bytes.fromhex("3e201e201e00")   # the ROM's "m" (CHRPAT &H6D), for the countdown

DAYS = ["MONDAY", "TUESDAY", "WEDNESDAY", "THURSDAY", "FRIDAY", "SATURDAY", "SUNDAY"]
MONTHS = ["JANUARY", "FEBRUARY", "MARCH", "APRIL", "MAY", "JUNE", "JULY", "AUGUST",
          "SEPTEMBER", "OCTOBER", "NOVEMBER", "DECEMBER"]
# DBLT: 4 dots (bit 3 = top) with each dot doubled
DBL = [sum(3 << 2 * b for b in range(4) if n >> b & 1) for n in range(16)]


def glyph(ch):
    if ch == "m":
        return M_GLYPH
    i = (ord(ch) - 0x20) * 6
    return FONT[i:i + 6] if 0 <= i < len(FONT) else bytes(6)


def centx(text, width):
    """CENTX: the column that centres text of width dots a character (an
    8-bit count, as the monitor keeps it)."""
    n, x = len(text) * width & 0xFF, 0
    while n < 0xC0:
        n, x = (n + 2) & 0xFF, x + 1
    return x


def frame(hour, minute, day, month, year, weekday, countdown=None):
    """The desk clock's dot image: "TUESDAY 14:35" in double-size bold
    letters across bands 0-1, "1 DECEMBER 2026" in band 3, both centred;
    with a countdown, its minutes left at the bottom right (" 5m", x = 173)."""
    out = bytearray(4 * COLS)
    big = f"{DAYS[weekday]} {hour:02d}:{minute:02d}"
    x = centx(big, 12)
    for ch in big:            # BIGTXT
        prev_hi = prev_lo = 0
        for c in glyph(ch):
            hi, lo = DBL[c >> 4], DBL[c & 0x0F]
            if x + 1 < COLS:
                out[x], out[x + 1] = hi | prev_hi, hi
                out[COLS + x], out[COLS + x + 1] = lo | prev_lo, lo
            prev_hi, prev_lo = hi, lo
            x += 2
    date = f"{day} {MONTHS[month - 1]} {year}"
    x = 3 * COLS + centx(date, 6)
    for ch in date:           # TEXT
        out[x:x + 6] = glyph(ch)
        x += 6
    if countdown:
        x = 3 * COLS + 173
        for ch in f"{countdown:>2}m":
            out[x:x + 6] = glyph(ch)
            x += 6
    return bytes(out[:4 * COLS])


def frame_now(t, countdown=None):
    """frame() for a time.struct_time."""
    return frame(t.tm_hour, t.tm_min, t.tm_mday, t.tm_mon, t.tm_year, t.tm_wday, countdown)


if __name__ == "__main__":
    print(frame(*map(int, sys.argv[1:8])).hex())
