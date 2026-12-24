"""Runs the same list of bus operations through the PGRAM and the HSGPL in MAME and in TiMac, and
compares every byte read.

python3 compare.py pgram|flash|normal ROMS CARTS
  ROMS: a folder with ti99_4a.zip as MAME has it. CARTS: the folder granted to TiMac Test, which runs
  with -MCPServer YES -AutomationMenu YES. Its PGRAM and HSGPL contents are replaced.

ops: ('w', addr, value) ('r', addr) ('o', cru address, bit) ('d', loops)."""
import json, os, re, shutil, struct, subprocess, sys, tempfile, time, urllib.request, zipfile
MODE, ROMS, CARTS = sys.argv[1], os.path.abspath(sys.argv[2]), os.path.abspath(sys.argv[3]) + '/'
os.chdir(tempfile.mkdtemp())
sid = None
def post(method, params, id=1):
    global sid
    h = {"Content-Type": "application/json", "Accept": "application/json, text/event-stream"}
    if sid: h["Mcp-Session-Id"] = sid
    m = {"jsonrpc": "2.0", "method": method, "params": params}
    if id: m["id"] = id
    r = urllib.request.urlopen(urllib.request.Request("http://127.0.0.1:9950/mcp", json.dumps(m).encode(), h), timeout=320)
    sid = r.headers.get("Mcp-Session-Id") or sid
    b = r.read().decode()
    if b.startswith("event") or b.startswith("data"): b = [l[5:] for l in b.splitlines() if l.startswith("data:")][-1]
    return json.loads(b) if b.strip() else None
def t(name, /, **a):
    global sid
    if not sid:
        post("initialize", {"protocolVersion": "2025-03-26", "capabilities": {}, "clientInfo": {"name": "test", "version": "1"}})
    r = post("tools/call", {"name": name, "arguments": a})
    if "error" in r: return "ERROR " + r["error"]["message"]
    out = []
    for c in r["result"]["content"]:
        if c["type"] == "text": out.append(c["text"])
        else:
            out.append(c['type'])
    return ("ERROR " if r["result"].get("isError") else "") + "\n".join(out)
def words(*w): return b''.join(struct.pack('>H', x & 0xffff) for x in w)
def cart(ops, name):
    base = 0xa000
    # interpreter, at >A000
    code = [0x0300,0, 0x02e0,0x8300, 0x0201,0, 0x0202,0x8320]
    loop = len(code); code += [0xc0f1]; jeq = len(code); code += [0]
    code += [0xc131, 0xc171, 0x0453]
    def jmp(op, frm, to): return op | ((to - frm - 1) & 0xff)
    lab = {}
    lab['w'] = len(code); code += [0xd505]; code += [jmp(0x1000, len(code), loop)]
    lab['r'] = len(code); code += [0xdc94]; code += [jmp(0x1000, len(code), loop)]
    lab['o'] = len(code); code += [0xc304, 0xc145]; j = len(code); code += [0, 0x1d00]; code += [jmp(0x1000, len(code), loop)]
    code[j] = jmp(0x1300, j, len(code)); code += [0x1e00]; code += [jmp(0x1000, len(code), loop)]
    lab['d'] = len(code); code += [0xc004, 0x0600]; code += [jmp(0x1600, len(code), len(code)-1)]; code += [jmp(0x1000, len(code), loop)]
    code[jeq] = jmp(0x1300, jeq, len(code)); code += [0x0200, 0xa55a, 0xc800, 0x831e, 0x10ff]
    table = base + 2 * len(code); code[5] = table
    n = 0
    for o in ops:
        a, v = o[1], o[2] if len(o) > 2 else 0
        if o[0] == 'r': n += 1
        code += [base + 2 * lab[o[0]], a, v << 8 if o[0] == 'w' else v]
    code += [0]
    assert n <= 220, n
    nm = b'CARD TEST'
    hdr = words(0xaa01, 0x0100, 0, 0x6010, 0, 0, 0, 0)
    start = 0x6010 + 4 + 1 + len(nm); start += start & 1
    hdr += words(0, start) + bytes([len(nm)]) + nm; hdr += b'\0' * (start - 0x6000 - len(hdr))
    cp = words(0x0300,0,0x02e0,0x8300,0x0200, start + 30, 0x0201, base, 0x0202, 2*len(code), 0xcc70, 0x0642, 0x16fd, 0x0460, base)
    global last_code; last_code = words(*code)
    rom = (hdr + cp + words(*code)); assert len(rom) <= 8192, len(rom); rom = rom.ljust(8192, b'\0')
    xml = '<?xml version="1.0"?><romset version="1.0"><resources><rom id="r" file="c.bin"/></resources><configuration><pcb type="standard"><socket id="rom_socket" uses="r"/></pcb></configuration></romset>'
    with zipfile.ZipFile(name, 'w') as z: z.writestr('layout.xml', xml); z.writestr('c.bin', rom)
    return n
def mame(rpk, n, slot, ports={}, wait=0, nv={}, tag='', code=None):
    d = 'nv_' + str(os.getpid()) + tag; shutil.rmtree(d, ignore_errors=True); os.makedirs(d + '/ti99_4a')
    for k, v in nv.items(): open(d + '/ti99_4a/' + k, 'wb').write(b'\0\0' + v)
    P = ''.join("m.ioport.ports[':ioport:peb:slot3:%s:%s'].fields['%s'].user_value=%d;" % (slot, a, b, c) for (a, b), c in ports.items())
    lua = """local m=manager.machine; local f=0; local it=emu.item(m.devices[':scratchpad'].items['0/m_pointer']); local s={read_u8=function(_,a) return it:read(a-0x8300) end,read_u16=function(_,a) return it:read(a-0x8300)*256+it:read(a-0x82ff) end}
%s
_G.gen=(_G.gen or 0)+1; local g=_G.gen
emu.register_frame_done(function() if g~=_G.gen then return end f=f+1
 if f==5 and not _G.set then _G.set=true; %s m:soft_reset() end
 if f==300 then m.natkeyboard:post(' ') end
 if f==460 then m.natkeyboard:post('2') end
  if f>500 and (s:read_u16(0x831e)==0xa55a or f>%d) then local o={} for i=0,%d do o[#o+1]=string.format('%%02X',s:read_u8(0x8320+i)) end
  print('MARK '..string.format('%%04X',s:read_u16(0x831e))..' '..table.concat(o,' ')); m:exit() end end)""" % ('', P, 1500 + wait, n - 1)
    if code:
        inj = """if f==480 then local r=emu.item(m.devices[':ioport:peb:slot2:32kmem:ram32k'].items['0/m_pointer']); local h='%s'
 for i=0,#h/2-1 do r:write(i,tonumber(h:sub(2*i+1,2*i+2),16)~(i%%2==0 and 255 or 0)) end local st=m.devices[':maincpu'].state; st['PC'].value=0xa000 end
 """ % code.hex()
        lua = lua.replace(" if f==460 then m.natkeyboard:post('2') end", inj)
    open(d + '/l.lua', 'w').write(lua)
    r = subprocess.run(['mame','ti99_4a','-rompath',ROMS,'-ioport','peb','-ioport:peb:slot2','32kmem','-ioport:peb:slot3',slot]+(['-cart1',rpk] if rpk else [])+[
        '-video','none','-sound','none','-nothrottle','-skip_gameinfo','-snapshot_directory',d,'-cfg_directory',d,'-nvram_directory',d,'-autoboot_script',d+'/l.lua','-autoboot_delay','0','-seconds_to_run','90'],
        capture_output=True, text=True, timeout=110)
    m = [l for l in (r.stdout + r.stderr).splitlines() if l.startswith('MARK')]
    return m[0][5:] if m else (r.stdout + r.stderr)[-600:]
def timac(rpk, n):
    dst = CARTS + 'zz-cardtest.rpk'; shutil.copy(rpk, dst)
    t('open', path='zz-cardtest.rpk'); t('type', text=' {READY}2')
    for i in range(40):
        time.sleep(.25)
        if 'A5 5A' in t('peek', address='>831E', count=2) or 'A55A' in t('peek', address='>831E', count=2): break
    raw = t('peek', address='>831E', count=2 + n); os.remove(dst); return raw

def compare(ops, n, want, raw):
    got = ''.join(re.sub(r'^\s*>?[0-9A-F]{4}:\s*', '', l)[:47] + ' ' for l in raw.splitlines()).split()
    want = want.split(); reads = [o for o in ops if o[0] == 'r']
    ok = want[0] == 'A55A' and got[:2] == ['A5', '5A'] and want[1:] == got[2:2 + n]
    print('same' if ok else 'DIFFERENT', n, 'reads', want[0], got[:2],
          [('%04X' % reads[i][1], a, b) for i, (a, b) in enumerate(zip(want[1:], got[2:])) if a != b])
    return ok
def pgram():
    B=0x1700
    def crubits(**k): return [('o', B+2*int(b[1:]), v) for b,v in k.items()]
    def gaddr(a, base=0): return [('w',0x9c02+base*4,a>>8),('w',0x9c02+base*4,a&255)]
    ops=[]
    # GRAM/RAM on, writable, low bank locked (bit3=0, bit4=1)
    ops+=crubits(b0=0,b1=1,b2=0,b3=0,b4=1)
    ops+=[('w',0x6000,0x11),('w',0x6001,0x12),('w',0x7ffe,0x13)]
    ops+=crubits(b3=1,b4=0)            # high bank
    ops+=[('w',0x6000,0x21),('w',0x6001,0x22),('w',0x7ffe,0x23)]
    ops+=[('r',0x6000),('r',0x7ffe)]
    ops+=crubits(b4=1,b2=1)            # banking, protected
    ops+=[('r',0x6001),('w',0x6000,0x99),('r',0x6000),('r',0x7ffe),('w',0x6002,0x99),('r',0x6000),('r',0x6001),
          ('w',0x7ffe,0x55),('r',0x7ffe),('w',0x7ffc,0x55),('r',0x7ffe)]
    ops+=crubits(b3=0,b4=0)+[('r',0x6000)]+crubits(b3=1,b4=0)+[('r',0x6000)]+crubits(b3=0,b4=1)+[('r',0x6000)]+crubits(b3=1,b4=1)+[('r',0x6000)]
    # banking while writable: old bank gets the write
    ops+=crubits(b2=0)+[('w',0x6102,0x31),('r',0x6102),('w',0x6100,0x32),('r',0x6100),('r',0x6102)]
    # DSR
    ops+=crubits(b0=1,b3=0,b4=1)+[('w',0x4000,0x41),('w',0x5ffe,0x42)]+crubits(b3=1,b4=0)+[('w',0x4000,0x43),('w',0x5ffe,0x44)]
    ops+=crubits(b4=1,b2=1)+[('w',0x4000,0),('r',0x4000),('r',0x5ffe),('r',0x6000),('w',0x4002,0),('r',0x4000),('r',0x5ffe),('r',0x6000)]
    ops+=crubits(b1=0)+[('r',0x6000),('w',0x4000,0),('r',0x4000)]+crubits(b0=0)+[('r',0x4000)]+crubits(b1=1)
    # GRAM
    for base in range(4):
        ops+=crubits(b2=0)
        for a in (0x6000,0x7ffe,0x8000,0xe100): 
            ops+=gaddr(a,base)+[('w',0x9c00+base*4,0x50+base*16+(a>>13)),('w',0x9c00+base*4,0x51+base*16+(a>>13))]
    ops+=crubits(b2=1)
    for base in range(5):
        for a in (0x6000,0x7ffe,0x8000,0xe100): ops+=gaddr(a,base)+[('r',0x9800+base*4),('r',0x9800+base*4)]
    ops+=gaddr(0x6001)+[('r',0x9802),('r',0x9802)]+gaddr(0)+[('r',0x9800),('r',0x9800),('r',0x9800)]
    ops+=crubits(b1=0)+gaddr(0x6000)+[('r',0x9800),('r',0x9804)]
    # clock RAM and set time
    ops+=[('w',0x8650+2*i,0x90+i) for i in range(8)]+[('r',0x8650+2*i) for i in range(8)]
    ops+=[('w',0x8666,0xff)]+[('r',0x8650),('r',0x865e)]
    ops+=[('w',0x8644,0x15),('w',0x8646,0x59),('w',0x8648,0x23),('w',0x864e,0x03),('w',0x864c,0x31),('w',0x864a,0x04)]
    clk=[('r',0x8646),('r',0x8648),('r',0x864a),('r',0x864c),('r',0x864e)]
    ops+=clk
    n = cart(ops, 'pg.rpk'); ok = True
    for plus in (0, 1):
        want = mame('pg.rpk', n, 'pgram', {('SIZE','Memory size'): plus, ('SW1','CRU base'): 7, ('SW2','Activate switch'): 1})
        print(t('gromcards', action='set', pgram=192 if plus else 72, pgram_cru='>1700', pgram_active=True, hsgpl=False))
        ok = compare(ops, n, want, timac('pg.rpk', n)) and ok
    return ok
def hsgpl(mode):
    global last_code
    C=0x1b00
    def hcru(**k): return [('o', C+2*int(b[1:]), v) for b,v in k.items()]
    def ga(a): return [('w',0x9c02,a>>8),('w',0x9c02,a&255)]
    def gw(port,a,*v): return ga(a)+[('w',0x9c00+4*port,x) for x in v]
    def gr(port,a,n=1): return ga(a)+[('r',0x9800+4*port)]*n
    def cmd(port,*c): 
        o=[]
        for x in c: o+=gw(port,0x5555,0xaa)+gw(port,0x2aaa,0x55)+gw(port,0x5555,x)
        return o
    W=[('d',9000)]
    # ---- Flash mode
    f=hcru(b10=1)
    for chip in (16,0,8,24):
        f+=cmd(chip,0x90)+gr(chip,0,3)+cmd(chip,0xf0)
        f+=gw(chip,0x100,*[0x10+chip+i for i in range(4)])+W+gr(chip,0x100,5)
    f+=gw(17,0x0002,0x77)+W+gr(17,2)+gr(16,2)                      # second 64K
    f+=cmd(16,0xa0)+gw(16,0x100,0x61,0x62)+W+gr(16,0x100,3)       # protected from now on
    f+=gw(16,0x100,0x71)+W+gr(16,0x100)
    f+=cmd(16,0x80,0x20)+gw(16,0x100,0x72)+W+gr(16,0x100)+gw(16,0x100,0x73)+W+gr(16,0x100)
    f+=gw(16,0x2100,0x55,0x66)+[('d',80)]+gr(16,0x2100,3)+W+gr(16,0x2100,2)  # polling while programming
    f+=hcru(b10=0)+gw(16,0x100,0x74)+W+gr(16,0x100)
    f+=hcru(b0=1,b3=0)+[('r',0x4100)]+hcru(b3=1)+[('r',0x4100),('r',0x4101)]+hcru(b0=0)+[('r',0x4100)]
    f+=[('r',0x6000)]                                                # the cartridge, in Flash mode
    f+=ga(0x1234)+[('r',0x9802),('r',0x9802),('r',0x9802)]
    f+=hcru(b9=0)+gr(8,0x100)+gr(8,0x7000)+ga(0x6000)+[('r',0x9802),('r',0x9802)]+hcru(b9=1)
    f+=gr(32,0x10)+hcru(b10=1)+gw(32,0x10,0xc1,0xc2)+gr(32,0x10,2)+gr(33,0x10)+gw(33,0x10,0xc3)+gr(33,0x10)
    f+=hcru(b1=1)+gr(0,0x10)+gr(1,0x10)+gw(48,0x10,0xd1)+gr(48,0x10)+gr(50,0x10)
    nf=cart(f,'hf.rpk'); 
    # ---- Normal mode: console from the flash, the program in ROM6
    g=[('r',0x6000),('r',0x6001)]
    g+=[('w',0x6002,0),('r',0x6000),('w',0x6004,0),('r',0x6000),('w',0x6006,0),('r',0x6000),('w',0x6000,0),('r',0x6000),('w',0x6002,0)]
    g+=gr(1,0x7000)+[('r',0x6000)]+gr(9,0x7000)+[('r',0x6000)]+gr(17,0)+[('r',0x6000)]+gr(0,0x7000)+[('r',0x6000)]
    g+=hcru(b2=1)+[('w',0x6004,0),('r',0x6000)]+hcru(b2=0)
    # GRAM and RAM through bank 16/17
    g+=hcru(b10=1)+gw(32,0x6000,0xa1)+[('w',0x6000,0xb1),('w',0x7ffe,0xb2),('r',0x6000),('r',0x7ffe)]
    g+=gw(33,0x6000,0xa2)+[('w',0x6000,0xb3),('r',0x6000)]+gr(48,0x2000)+gr(49,0x2000)+[('r',0x6000)]
    g+=hcru(b10=0)+[('w',0x6000,0xb9),('r',0x6000)]
    # RAM in bank 0 with RAMENA
    g+=gr(0,0)+hcru(b10=1,b15=1,b2=1)+[('w',0x6100,0xe1),('r',0x6100)]+gr(48,0x2100)+hcru(b1=1)+gr(0,0)+[('r',0x6100)]+gr(0,0x7000)+gr(1,0x7000)
    # MBX and SuperCart
    g+=hcru(b14=1)+[('w',0x6ffe,3),('r',0x6000),('w',0x6ffe,1),('r',0x6000)]+hcru(b10=0)+[('w',0x6c00,0x3c),('r',0x6c00),('w',0x6400,0x3d),('r',0x6400)]
    g+=hcru(b14=0,b11=1)+[('o',0x802,1),('r',0x6000),('o',0x806,1),('r',0x6100),('o',0x80a,1),('r',0x6000),('o',0x80e,1),('r',0x6000)]+hcru(b11=0,b1=0)
    g+=hcru(b9=0)+[('r',0x6000)]+gr(0,0x7000)+gr(0,0x0000)+hcru(b9=1)
    g+=ga(0x5fff)+[('r',0x9800),('r',0x9800),('r',0x9802),('r',0x9802)]
    ng=cart(g,'hn.rpk'); prog=last_code; rom=zipfile.ZipFile('hn.rpk').read('c.bin')
    S=0x80000
    ga_=bytearray(b'\xff'*S)
    def grom(i):
        z=zipfile.ZipFile(ROMS + '/ti99_4a.zip')
        q=sorted(q for q in z.namelist() if len(z.read(q))==0x1800)
        return z.read(q[i])
    for i in range(3):
        b=grom(i); assert b,i
        ga_[i*0x2000:i*0x2000+len(b)]=b
    for p in range(1,8): ga_[(p<<16)+0x7000:(p<<16)+0x7800]=bytes([p])*0x800
    con=bytes(ga_[:0x6000])
    for p in range(8): ga_[p<<16:(p<<16)+0x6000]=con
    ga_[0x7000]=0x5a; ga_[0x1*65536+0x7000]=0x5b
    gb=b''.join(con+b'\xff'*0x1000+bytes([0x80+p])*0x9000 for p in range(8)); d=b''.join(bytes([p])*8192 for p in range(64))
    r6=bytearray(b''.join(bytes([0x40+p])*8192 for p in range(64))); r6[0:8192]=rom
    chips={'u9_dsr':d,'u4_grom':gb,'u1_grom':bytes(ga_),'u6_rom6':bytes(r6)}
    flash = mode == 'flash'
    rpk, n, nv, ops = ('hf.rpk', nf, {k: b'\xff' * S for k in chips}, f) if flash else (None, ng, chips, g)
    want = mame(rpk, n, 'hsgpl', {('HSGPLMODE','HSGPL mode'): 0 if flash else 1}, wait=3000,
                nv={'ioport_peb_slot3_hsgpl_' + k: v for k, v in nv.items()}, code=None if flash else prog)
    print(t('gromcards', action='set', pgram=0, hsgpl=True, flash_mode=flash))
    for k, v in nv.items():
        open(CARTS + 'zz-chip.bin', 'wb').write(v)
        assert 'Loaded' in t('gromcards', action='load', chip=k, path='zz-chip.bin'), k
    os.remove(CARTS + 'zz-chip.bin')
    if flash: raw = timac(rpk, n)
    else:       # the console starts from the flash; its menu doesn't list a program with only ROM
        t('remove_cartridge'); t('type', text=' {READY}')
        open(CARTS + 'ZZPROG', 'wb').write(words(0, len(prog) + 6, 0xa000) + prog)
        t('load_object', files=['ZZPROG'], start='>A000'); os.remove(CARTS + 'ZZPROG')
        time.sleep(3); raw = t('peek', address='>831E', count=2 + n)
    return compare(ops, n, want, raw)

ok = pgram() if MODE == 'pgram' else hsgpl(MODE)
t('gromcards', action='set', pgram=0, hsgpl=False)
sys.exit(0 if ok else 1)
