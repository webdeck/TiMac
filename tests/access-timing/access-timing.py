#!/usr/bin/env python3
"""Times one MOVB to each kind of memory, port and P-Code GROM in the running test build. See README.md."""
import json, re, time, urllib.request

def call(tool, **arguments):
    body = json.dumps({"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {"name": tool, "arguments": arguments}})
    request = urllib.request.Request("http://127.0.0.1:9950/mcp", body.encode(), {"Content-Type": "application/json"})
    reply = json.load(urllib.request.urlopen(request, timeout=30))
    result = reply.get("result", {"isError": True})
    assert not result.get("isError"), (tool, arguments, reply)
    return "".join(c.get("text", "") for c in result["content"])

def set_pc(address):
    field = re.search(r'"PC:"[^\n]*\n\s*(\d+) TextField', call("ui", action="list", window="cpuExplorer"))
    call("ui", action="set", window="cpuExplorer", id=int(field[1]), value="%04X" % address, submit=True)
    time.sleep(0.2)
    assert "PC >%04X" % address in call("state")

failures = 0
def check(name, code, *expected, org=0xA000, wp=0x8300, card=False):
    """Loops MOVB, JMP; with two expected ranges, two MOVBs (each followed by a JMP) and times both."""
    global failures
    call("pause")
    setup = "0300 0000 02E0 %04X 04C0 " % wp + ("020C 1F00 1D00 " if card else "")  # LIMI 0, LWPI, CLR R0, LI R12, SBO 0
    loop = code + (" 1000 " + code + " 10FA" if len(expected) == 2 else " 10FD")
    call("poke", address="%04X" % org, bytes=setup + loop)
    set_pc(org)
    start = org + len(setup.replace(" ", "")) // 2
    for i, (low, high) in enumerate(expected):
        at = start + 6 * i
        call("cycles", action="start", **{"from": "%04X" % at, "to": "%04X" % (at + 4)})
        call("resume"); time.sleep(0.15); call("pause")
        text = call("cycles", action="state")
        average = re.search(r"average (\d+)", text)
        ok = average is not None and low <= int(average[1]) <= high
        failures += not ok
        print("ok  " if ok else "FAIL", name + (" (%d)" % (i + 1) if len(expected) == 2 else ""), "expected %d-%d:" % (low, high), " ".join(text.split()))

def speech(on):
    call("open_window", window="settings", tab="Emulator")
    box = r'(\d+) CheckBox "Enable Speech Synthesizer" ="(\d)"'
    find = lambda: re.search(box, call("ui", action="list", window="settings", filter="Enable Speech"))
    if (find()[2] == "1") != on:
        call("ui", action="press", window="settings", id=int(find()[1])); time.sleep(0.3)
    assert (find()[2] == "1") == on
    call("close_window", window="settings")

def same(cycles): return (cycles, cycles)
READ, WRITE = "D020 %04X", "D800 %04X"      # MOVB @x,R0 and MOVB R0,@x

call("pcode", action="set", enabled=False)
call("ramdisk", action="set", memory="32k")
call("open_window", window="cpuExplorer"); time.sleep(1)
speech(True)
check("16-bit RAM read", READ % 0x8300, same(38), wp=0xB000)
check("16-bit RAM write", WRITE % 0x8300, same(34), wp=0xB000)
check("8-bit RAM read", READ % 0xA000, same(26), org=0x8300, wp=0x8320)
check("8-bit RAM write", WRITE % 0xA000, same(30), org=0x8300, wp=0x8320)
check("VDP read", READ % 0x8800, same(34))
check("VDP write", WRITE % 0x8C00, same(38))
check("sound read", READ % 0x8400, same(34))
check("sound write", WRITE % 0x8400, same(66))
check("speech read", READ % 0x9000, same(82))
check("speech write", WRITE % 0x9400, same(102))
check("GROM data read", READ % 0x9800, (53, 54))
check("GROM address read", READ % 0x9802, (53, 54))
check("GROM data write", WRITE % 0x9C00, (59, 60))
check("GROM address write", WRITE % 0x9C02, (59, 60), (53, 54))
speech(False)
check("speech read, no synthesizer", READ % 0x9000, same(34))
check("speech write, no synthesizer", WRITE % 0x9400, same(38))
speech(True)
call("pcode", action="set", enabled=True); time.sleep(1)
check("P-Code GROM data read", READ % 0x5BFC, same(57), card=True)
check("P-Code GROM address read", READ % 0x5BFE, same(49), card=True)
check("P-Code GROM data write", WRITE % 0x5FFC, same(64), card=True)
check("P-Code GROM address write", WRITE % 0x5FFE, same(56), same(63), card=True)
call("cycles", action="stop")
call("pcode", action="set", enabled=False)
call("close_window", window="cpuExplorer")
print("FAILED: %d" % failures if failures else "All passed")
raise SystemExit(failures > 0)
