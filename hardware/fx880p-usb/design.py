"""Single source of truth for the FX-880P USB adapter: parts, nets, UUIDs.

Imported by generate_sch.py and generate_pcb.py so the schematic and the
board agree on reference designators, footprints and symbol paths.
"""
import uuid

NAMESPACE = uuid.UUID("6d7d5a4e-7c1e-4b1e-9b0e-0f0880b0a5b0")


def uid(name):
    """Deterministic UUID so regenerating the files does not churn them."""
    return str(uuid.uuid5(NAMESPACE, name))


ROOT_SHEET_UUID = uid("root-sheet")

# Casio 30-pin port, from thimet.de. Pin number -> (name, electrical type)
CASIO_PINS = {
    1: ("Vcc", "power_out"), 2: ("DSR", "input"), 3: ("CD", "input"), 4: ("CTS", "input"),
    5: ("NC", "no_connect"), 6: ("Busy", "input"), 7: ("NC", "no_connect"), 8: ("NC", "no_connect"),
    9: ("RxD", "input"), 10: ("Init", "output"), 11: ("Strobe", "output"), 12: ("DTR", "output"),
    13: ("RTS", "output"), 14: ("TxD", "output"), 15: ("Reset", "output"), 16: ("Data4", "bidirectional"),
    17: ("Data5", "bidirectional"), 18: ("Data3", "bidirectional"), 19: ("Data6", "bidirectional"),
    20: ("Data2", "bidirectional"), 21: ("Data7", "bidirectional"), 22: ("Data1", "bidirectional"),
    23: ("Data8", "bidirectional"), 24: ("A0", "output"), 25: ("A1", "output"), 26: ("A2", "output"),
    27: ("OE", "output"), 28: ("WE", "output"), 29: ("CS", "output"), 30: ("GND", "power_in"),
}

# FTDI TTL-232R-5V cable, 6-way socket. Pin -> (name, wire colour, type)
FTDI_PINS = {
    1: ("GND", "black", "power_out"),   # USB ground is the reference
    2: ("CTS", "brown", "input"),      # input to the FTDI
    3: ("VCC", "red", "power_out"),    # 5 V from USB
    4: ("TXD", "orange", "output"),    # FTDI output
    5: ("RXD", "yellow", "input"),     # FTDI input
    6: ("RTS", "green", "output"),     # FTDI output
}

# Components: ref -> dict(lib symbol, value, footprint)
PARTS = {
    "J1": dict(sym="fx880p:Casio_FX-880P_Port", value="Casio 30-pin",
               fp="Connector_PinHeader_1.27mm:PinHeader_2x15_P1.27mm_Horizontal",
               desc="2x15 right-angle 1.27mm pin header (cut from 2x40 strip)"),
    "J2": dict(sym="fx880p:FTDI_TTL-232R", value="TTL-232R-5V",
               fp="Connector_PinHeader_2.54mm:PinHeader_1x06_P2.54mm_Vertical",
               desc="1x6 2.54mm pin header, mates with FTDI TTL-232R-5V cable"),
    "R1": dict(sym="Device:R", value="220", fp="Resistor_SMD:R_0805_2012Metric_Pad1.20x1.40mm_HandSolder", desc="series, Casio TxD"),
    "R2": dict(sym="Device:R", value="220", fp="Resistor_SMD:R_0805_2012Metric_Pad1.20x1.40mm_HandSolder", desc="series, Casio RxD"),
    "R3": dict(sym="Device:R", value="220", fp="Resistor_SMD:R_0805_2012Metric_Pad1.20x1.40mm_HandSolder", desc="series, Casio RTS"),
    "R4": dict(sym="Device:R", value="220", fp="Resistor_SMD:R_0805_2012Metric_Pad1.20x1.40mm_HandSolder", desc="series, Casio CTS"),
    "R5": dict(sym="Device:R", value="2.2k", fp="Resistor_SMD:R_0805_2012Metric_Pad1.20x1.40mm_HandSolder", desc="LED, calc->PC"),
    "R6": dict(sym="Device:R", value="2.2k", fp="Resistor_SMD:R_0805_2012Metric_Pad1.20x1.40mm_HandSolder", desc="LED, PC->calc"),
    "D1": dict(sym="Device:LED", value="GREEN", fp="LED_SMD:LED_0805_2012Metric_Pad1.15x1.40mm_HandSolder", desc="activity calc->PC"),
    "D2": dict(sym="Device:LED", value="BLUE", fp="LED_SMD:LED_0805_2012Metric_Pad1.15x1.40mm_HandSolder", desc="activity PC->calc"),
}

# Netlist: net name -> list of (ref, pad). Local labels get a "/" root-sheet prefix in KiCad.
NETS = {
    "GND":       [("J1", "30"), ("J2", "1")],
    "+5V":       [("J2", "3"), ("D1", "2"), ("D2", "2")],
    "/CASIO_TXD": [("J1", "14"), ("R1", "1")],
    "/FTDI_RXD":  [("R1", "2"), ("J2", "5"), ("R5", "1")],
    "/CASIO_RXD": [("J1", "9"), ("R2", "1")],
    "/FTDI_TXD":  [("R2", "2"), ("J2", "4"), ("R6", "1")],
    "/CASIO_RTS": [("J1", "13"), ("R3", "1")],
    "/FTDI_CTS":  [("R3", "2"), ("J2", "2")],
    "/CASIO_CTS": [("J1", "4"), ("R4", "1")],
    "/FTDI_RTS":  [("R4", "2"), ("J2", "6")],
    # unlabeled in the schematic, so these carry KiCad's automatic names
    "Net-(D1-K)": [("R5", "2"), ("D1", "1")],
    "Net-(D2-K)": [("R6", "2"), ("D2", "1")],
}

BOARD_TITLE = "FX-880P USB adapter"
BOARD_REV = "A"
