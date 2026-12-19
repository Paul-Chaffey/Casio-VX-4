#!/usr/bin/env python3
"""Transfer BASIC programs between a Casio VX-4 (FX-880P / FX-850P compatible) and a PC.

The calculator sends and receives programs as plain ASCII text over its
30-pin port (5 V TTL UART). This script drives a USB-TTL adapter
(/dev/ttyUSB0 by default) and takes care of the two things a plain terminal
gets wrong: the per-line delay the calculator needs while tokenizing incoming
lines, and knowing when a SAVE has finished.

Calculator side (MODE 1 = BASIC; 6 = 4800 baud, 5 = 2400):

    SAVE "COM0:6,N,8,1,N,N,N,N,N"     calculator -> PC   (use: receive)
    LOAD "COM0:6,N,8,1,N,N,N,N,N"     PC -> calculator   (use: send)
    SAVE# / LOAD#                      same for the MEMO area

Examples:

    vx4_transfer.py receive prog.bas
    vx4_transfer.py send prog.bas
    vx4_transfer.py send prog.bas --baud 2400 --line-delay 0.25
    vx4_transfer.py term
"""

import argparse
import os
import sys
import time

try:
    import serial
    import serial.tools.list_ports
except ImportError:  # pragma: no cover
    sys.exit("pyserial is required: pacman -S python-pyserial  (or pip install pyserial)")

DEFAULT_PORT = "/dev/ttyUSB0"
DEFAULT_BAUD = 4800
DEFAULT_LINE_DELAY = 0.15   # seconds to wait after each line when sending
DEFAULT_IDLE_TIMEOUT = 3.0  # seconds of silence that ends a receive
EOT = b"\x1a"               # Ctrl-Z: sent by the calculator at the end of a SAVE


def open_port(port, baud):
    try:
        return serial.Serial(
            port,
            baudrate=baud,
            bytesize=serial.EIGHTBITS,
            parity=serial.PARITY_NONE,
            stopbits=serial.STOPBITS_ONE,
            timeout=0.2,
            xonxoff=False,
            rtscts=False,
            dsrdtr=False,
        )
    except serial.SerialException as exc:
        hint = ""
        if "Permission denied" in str(exc):
            hint = "\n  (on Arch: sudo usermod -aG uucp $USER, then log out and in)"
        available = ", ".join(p.device for p in serial.tools.list_ports.comports()) or "none"
        sys.exit(f"cannot open {port}: {exc}{hint}\n  available ports: {available}")


def normalize_outgoing(text):
    """Return the program as CR/LF-terminated ASCII lines."""
    lines = text.replace("\r\n", "\n").replace("\r", "\n").split("\n")
    # Drop trailing blank lines; keep interior ones out too, the calculator
    # ignores them but they cost a delay each.
    lines = [ln.rstrip() for ln in lines]
    while lines and not lines[-1]:
        lines.pop()
    return [ln for ln in lines if ln]


def load_command(baud=DEFAULT_BAUD):
    """What to type on the calculator before a send."""
    return f'LOAD "COM0:{baud_code(baud)},N,8,1,N,N,N,N,N"'


def send_time(lines, baud=DEFAULT_BAUD, line_delay=DEFAULT_LINE_DELAY):
    """Seconds a send of these lines takes."""
    return sum(len(ln) + 2 for ln in lines) * 10 / baud + len(lines) * line_delay


def send_lines(ser, lines, baud=DEFAULT_BAUD, line_delay=DEFAULT_LINE_DELAY, progress=None, stop=None):
    """Send program lines to a calculator waiting in LOAD "COM0:...", then the
    Ctrl-Z that ends the LOAD. progress(n, total) is called after each line;
    stop() returning True ends the send early (without the Ctrl-Z) and makes
    it return False.

    flush() can return while the adapter is still shifting the line out
    (a CH340 reports it sent almost at once), so the pause is timed from
    when the last bit actually leaves: 10 bits per byte for 8N1."""
    byte_time = 10 / baud
    for n, ln in enumerate(lines, 1):
        if stop and stop():
            return False
        data = ln.encode("ascii", errors="replace") + b"\r\n"
        t0 = time.monotonic()
        ser.write(data)
        ser.flush()
        if progress:
            progress(n, len(lines))
        wait = t0 + len(data) * byte_time + line_delay - time.monotonic()
        if wait > 0:
            time.sleep(wait)
    ser.write(EOT)
    ser.flush()
    return True


def cmd_send(args):
    try:
        with open(args.file, "r", encoding="ascii", errors="replace") as fh:
            lines = normalize_outgoing(fh.read())
    except OSError as exc:
        sys.exit(f"cannot read {args.file}: {exc.strerror}")
    if not lines:
        sys.exit(f"{args.file}: nothing to send")

    ser = open_port(args.port, args.baud)
    print(f"On the calculator type:  {load_command(args.baud)}")
    print(f"Sending {len(lines)} lines from {args.file} at {args.baud} baud "
          f"({args.line_delay:.2f}s/line, ~{send_time(lines, args.baud, args.line_delay):.0f}s)...")
    if not args.no_wait:
        input("Press Enter when the calculator shows it is waiting... ")

    def shown(n, total):
        if args.verbose:
            print(f"{n:4d}: {lines[n - 1]}")
        elif n % 10 == 0 or n == total:
            print(f"\r  {n}/{total}", end="", flush=True)

    try:
        send_lines(ser, lines, args.baud, args.line_delay, progress=shown)
    finally:
        ser.close()
    print("\ndone.")


def cmd_receive(args):
    if os.path.exists(args.file) and not args.force:
        sys.exit(f"{args.file} exists, use --force to overwrite")

    ser = open_port(args.port, args.baud)
    ser.reset_input_buffer()
    print(f"On the calculator type:  SAVE \"COM0:{baud_code(args.baud)},N,8,1,N,N,N,N,N\"")
    print(f"Waiting for data on {args.port} at {args.baud} baud "
          f"(ends after {args.idle_timeout:.1f}s of silence or Ctrl-Z; Ctrl-C to abort)...")

    buf = bytearray()
    last = None
    try:
        while True:
            chunk = ser.read(256)
            now = time.monotonic()
            if chunk:
                buf += chunk
                last = now
                if args.verbose:
                    sys.stdout.write(chunk.decode("ascii", errors="replace"))
                    sys.stdout.flush()
                if EOT in chunk:
                    break
            elif last is not None and now - last > args.idle_timeout:
                break
    except KeyboardInterrupt:
        print("\naborted.")
    finally:
        ser.close()

    if not buf:
        sys.exit("no data received")

    text = buf.split(EOT)[0].decode("ascii", errors="replace")
    text = text.replace("\r\n", "\n").replace("\r", "\n")
    if not text.endswith("\n"):
        text += "\n"
    with open(args.file, "w", encoding="ascii", errors="replace", newline="\n") as fh:
        fh.write(text)
    nlines = text.count("\n")
    print(f"\nreceived {len(buf)} bytes, {nlines} lines -> {args.file}")


def cmd_term(args):
    """Minimal interactive terminal (raw bytes both ways) for experiments."""
    try:
        from serial.tools import miniterm
    except ImportError:
        sys.exit("serial.tools.miniterm not available")
    ser = open_port(args.port, args.baud)
    print(f"--- terminal on {args.port} @ {args.baud} 8N1; quit with Ctrl-] ---")
    term = miniterm.Miniterm(ser, echo=False, eol="crlf", filters=["default"])
    term.exit_character = "\x1d"  # Ctrl-]
    term.menu_character = "\x14"  # Ctrl-T
    term.set_rx_encoding("ascii", errors="replace")
    term.set_tx_encoding("ascii", errors="replace")
    term.start()
    try:
        term.join(True)
    except KeyboardInterrupt:
        pass
    term.join()
    term.close()


def baud_code(baud):
    codes = {150: 1, 300: 2, 600: 3, 1200: 4, 2400: 5, 4800: 6}
    return codes.get(baud, "?")


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    common = argparse.ArgumentParser(add_help=False)
    common.add_argument("-p", "--port", default=os.environ.get("VX4_PORT", DEFAULT_PORT),
                        help=f"serial device (default {DEFAULT_PORT}, or $VX4_PORT)")
    common.add_argument("-b", "--baud", type=int, default=DEFAULT_BAUD,
                        choices=[150, 300, 600, 1200, 2400, 4800],
                        help=f"baud rate; must match the COM0: code on the calculator (default {DEFAULT_BAUD})")
    sub = p.add_subparsers(dest="cmd", required=True)

    s = sub.add_parser("send", parents=[common],
                       help="send a BASIC program file to the calculator (calculator does LOAD)")
    s.add_argument("file")
    s.add_argument("--line-delay", type=float, default=DEFAULT_LINE_DELAY,
                   help=f"seconds to pause after each line has finished sending (default {DEFAULT_LINE_DELAY})")
    s.add_argument("--no-wait", action="store_true", help="do not prompt before sending")
    s.add_argument("-v", "--verbose", action="store_true", help="echo each line as it is sent")
    s.set_defaults(func=cmd_send)

    r = sub.add_parser("receive", parents=[common],
                       help="receive a program from the calculator into a file (calculator does SAVE)")
    r.add_argument("file")
    r.add_argument("--idle-timeout", type=float, default=DEFAULT_IDLE_TIMEOUT,
                   help=f"seconds of silence that end the transfer (default {DEFAULT_IDLE_TIMEOUT})")
    r.add_argument("-f", "--force", action="store_true", help="overwrite an existing file")
    r.add_argument("-v", "--verbose", action="store_true", help="echo data as it arrives")
    r.set_defaults(func=cmd_receive)

    t = sub.add_parser("term", parents=[common], help="interactive serial terminal")
    t.set_defaults(func=cmd_term)

    args = p.parse_args(argv)
    args.func(args)


if __name__ == "__main__":
    main()
