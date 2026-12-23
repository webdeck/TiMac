#!/usr/bin/env python3
"""Compares two result dumps of timing.a99 (hex, as timing.lua prints them, or MCP peek's lines).

usage: timing.py ours.txt mame.txt [percent]    lists the timings further apart than percent (1)
       timing.py run timing.bin > ours.txt      runs it in TiMac (-MCPServer YES), a Geneve with no disk
                                                controller or IDE card, boot ROM 0.98
"""
import json, os, re, sys, time, urllib.request

def mcp(tool, **arguments):
    body = {'jsonrpc': '2.0', 'id': 1, 'method': 'tools/call', 'params': {'name': tool, 'arguments': arguments}}
    request = urllib.request.Request('http://127.0.0.1:9950/mcp', json.dumps(body).encode(),
                                     {'Content-Type': 'application/json', 'Accept': 'application/json, text/event-stream'})
    reply = urllib.request.urlopen(request, timeout=60).read().decode()
    result = json.loads(reply[reply.index('{'):reply.rindex('}') + 1])['result']
    text = '\n'.join(c.get('text', '') for c in result['content'])
    if result.get('isError'):
        sys.exit(f'{tool}: {text}')
    return text

def run(program):
    mcp('breakpoints', set={})
    mcp('reset')
    mcp('resume')
    time.sleep(9)           # to the wait for a key, at >099E
    mcp('pause')
    mcp('poke', space='physical', address='0', bytes=program.hex())
    mcp('poke', space='physical', address='1F40', bytes='00')
    mcp('poke', space='physical', address='1E09A2', bytes='100004602000')    # NOP, B @>2000
    mcp('resume')
    start = time.time()
    while 'FF' not in mcp('peek', space='physical', address='1F40', length=1).split(':')[1][:4]:
        if time.time() - start > 60:
            sys.exit('no results')
        time.sleep(0.05)
    print(f'{time.time() - start:.2f} seconds', file=sys.stderr)
    mcp('pause')
    print(mcp('peek', address='3000', length=1836))
    mcp('poke', space='physical', address='1E09A2', bytes='13FD1E091D09')    # the ROM as it was
    mcp('resume')

if sys.argv[1] == 'run':
    run(open(sys.argv[2], 'rb').read())
    sys.exit()

def words(path):
    text = open(path).read()
    if 'RESULTS' in text:
        text = text.split('RESULTS')[1].split()[0]
    else:
        text = ''.join(re.findall(r'^>[0-9A-F]{4}: ((?:[0-9A-F]{2} ){1,16})', text, re.M)).replace(' ', '')
    return [int(text[i:i + 4], 16) for i in range(0, len(text), 4)]

source = open(os.path.join(os.path.dirname(__file__), 'timing.a99')).read()
names = re.findall(r'^ +DATA \(E\d+-S\d+\)/2 +\* (.+)$', source, re.M)
ours, theirs = (words(p) for p in sys.argv[1:3])
limit = float(sys.argv[3]) if len(sys.argv) > 3 else 1
places = ['chip', 'SRAM', 'DRAM']
assert len(ours) == len(theirs) == len(names) * 27, (len(ours), len(theirs), len(names) * 27)
apart = 0
for i, (a, b) in enumerate(zip(ours, theirs)):
    if abs(a - b) * 100 > limit * b:
        apart += 1
        test, place = i % len(names), i // len(names)
        print(f'{names[test]:14} code {places[place % 3]}  registers {places[place // 3 % 3]}  data {places[place // 9]}'
              f'  ours {a / 64:6.2f}  theirs {b / 64:6.2f} cycles a loop')
print(f'{len(ours) - apart} of {len(ours)} within {limit}%')
