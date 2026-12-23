#!/usr/bin/env python3
"""Random CRU writes and memory accesses on the Horizon RAMdisk, split and not, against a model of
the HRD4000B guide's address decoding. Clears the Horizon's RAM in the TiMac it runs in.

usage: horizon.py folder [config...]     folder: the one TiMac was granted (open -g -a <app> folder)
Needs TiMac running as a TI-99/4A with -MCPServer YES, and XAS99 set to xas99.py's path.
"""
import json, os, random, re, subprocess, sys, time, urllib.request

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

def peek(address, count):
    text = ''.join(mcp('peek', address=f'>{address + i:04X}', count=256) + '\n' for i in range(0, count, 256))
    return bytes.fromhex(''.join(re.findall(r'^>[0-9A-F]{4}: ((?:[0-9A-F]{2} ){1,16})', text, re.M)))[:count]

class Card:
    """What the guide says a CRU write and an address select"""
    def __init__(self, kb, count, split, main, phoenix, rambo, ros32k):
        self.kb, self.count, self.split, self.rambo = kb, count, split, rambo
        self.main, self.phoenix = main, phoenix
        self.ros32k = ros32k or split != 'single'
        self.bases = {'single': [main], 'dual': [main, phoenix], 'phoenix': [phoenix]}[split]
        self.latches = 0                # CRU bits 0-15
        self.is_phoenix = False
        self.contents = {}

    def write_cru(self, r12, value, count):
        for i in range(count):
            bit = (r12 // 2 + i) & 15
            self.is_phoenix = {'single': False, 'dual': r12 & 0xff00 == self.phoenix, 'phoenix': bit >= 8}[self.split]
            self.latches = self.latches & ~(1 << bit) | (value >> i & 1) << bit

    def place(self, address):
        """('ram' or 'ros', offset), or None where nothing answers"""
        if self.kb == 128:
            page, bank = self.latches >> 1 & 0x3f, self.latches >> 7 & 0x1f
        else:
            page, bank = self.latches >> 1 & 0xff, self.latches >> 9 & 0x1f
        if self.split != 'single':
            bank = bank & ~8 | (0 if self.is_phoenix else 8)
        rambo = self.rambo and self.latches & 0x8000
        if address >= 0x6000:
            if not rambo: return None
            page = page & 0xfc | (address & 0x800) >> 10 | (address & 0x1000) >> 12
        else:
            if not self.latches & 1: return None
            if rambo or address < 0x5800:
                half = (0 if self.is_phoenix else 0x4000) | (0x2000 if self.latches & 0x4000 else 0)
                return 'ros', address & 0x1fff | (half if self.ros32k else 0)
        offset = address & 0x7ff | page << 11 | bank << (17 if self.kb == 128 else 19)
        return ('ram', offset) if offset < self.count * self.kb * 1024 else None

def generate(card, seed, length=1850):
    """The operations for horizon.a99, and (value, address, latches, half, place) for each read"""
    rng = random.Random(seed)
    low = [1, 3, 0x81, 0xff, 0x41, 0x21, 0]
    high = [0, 1, 2, 4, 8, 0x10, 0x20, 0x40, 0x3f, 0x0c, 0x1f] + ([0x80, 0x81, 0x84, 0xc0] if card.rambo else [])
    addresses = [0x5800, 0x5802, 0x5ffe, 0x4000, 0x47fe, 0x57fe] + ([0x6000, 0x6800, 0x7000, 0x7800, 0x7ffe] if card.rambo else [])
    ops, reads, value = [], [], 0x1111
    while len(ops) < length:
        base, kind, l, h = rng.choice(card.bases), rng.random(), rng.choice(low), rng.choice(high)
        if kind < 0.4:
            ops.append((1, base, l << 8))
            card.write_cru(base, l, 8)
        elif kind < 0.7:
            ops.append((1, base + 16, h << 8))
            card.write_cru(base + 16, h, 8)
        else:
            ops.append((2, base, h << 8 | l))
            card.write_cru(base, h << 8 | l, 16)
        for address in rng.sample(addresses, 3):
            place = card.place(address)
            if not place: continue
            if place in card.contents:
                ops.append((4, address, 0))
                reads.append((card.contents[place], address, card.latches, card.is_phoenix, place))
            if rng.random() < 0.7:
                value = value * 13 + 7 & 0xffff
                ops.append((3, address, value))
                card.contents[place] = value
    return ops, reads

CONFIGS = {     # chip KB, chips, split, CRU base, Phoenix base, RAMBO, 32K ROS
    'single128': (128, 16, 'single', 0x1200, 0, False, False),
    'single512': (512, 32, 'single', 0x1200, 0, True, True),
    'dual128': (128, 32, 'dual', 0x1200, 0x1600, True, True),
    'dual512': (512, 32, 'dual', 0x1700, 0x1400, True, True),
    'dual8chips': (128, 8, 'dual', 0x1200, 0x1400, False, True),
    'phoenix128': (128, 32, 'phoenix', 0, 0x1400, False, True),
    'phoenix512': (512, 32, 'phoenix', 0, 0x1600, True, True),
}

folder = sys.argv[1]
failed = False
for name in sys.argv[2:] or CONFIGS:
    kb, count, split, main, phoenix, rambo, ros32k = CONFIGS[name]
    ops, reads = generate(Card(*CONFIGS[name]), name)
    w = [word for op in ops for word in op] + [0]
    source = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'horizon.a99')).read() + ' AORG >A100\n'
    source += ''.join(' DATA ' + ','.join(f'>{x:04X}' for x in w[i:i + 8]) + '\n' for i in range(0, len(w), 8)) + ' AORG >CFFE\n DATA 0\n END\n'
    a99 = os.path.join(folder, 'horizon-test.a99')
    open(a99, 'w').write(source)
    subprocess.run([sys.executable, os.environ['XAS99'], '-R', a99, '-o', a99[:-3] + 'obj'], check=True)
    settings = dict(memory='32k', horizon=True, chip_size=kb, chip_count=count, split=split, rambo=rambo, ros_32k=ros32k, card_32k=False, hide=False)
    if main: settings['horizon_cru'] = f'>{main:04X}'
    if phoenix: settings['phoenix_cru'] = f'>{phoenix:04X}'
    mcp('ramdisk', action='set', **settings)
    time.sleep(1.5)
    mcp('load_object', files=['horizon-test.obj'], start='START', run=True)
    start = time.time()
    while peek(0xcffe, 2) != b'\x60\x0d':
        if time.time() - start > 20: sys.exit(f'{name}: the program did not finish')
        time.sleep(0.2)
    data = peek(0xd000, 2 * len(reads))
    wrong = [r for i, r in enumerate(reads) if r[0] != data[2 * i] << 8 | data[2 * i + 1]]
    failed = failed or bool(wrong)
    print(f'{name}: {len(reads)} reads, {sum(r[4][0] == "ram" for r in reads)} of them RAM, {len(wrong)} wrong', wrong[:2] or '')
sys.exit(failed)
