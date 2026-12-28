#!/usr/bin/env python3
"""Builds a Myarc HFDC hard disk image (MAME CHD) that mirrors a TIPI folder.

    python3 tools/tipi-to-chd.py library/disks/COLLECT/tipi_disk library/disks/HARDDISK/tipi.chd [--dsk-dir library/disks/COLLECT/tipi_dsk]

Every file in the folder goes into the CHD, in the same directory tree:

- TIFILES files keep their FDR fields and data.
- Native host files are converted the way TIPI opens them with a default PAB:
  .txt .cmd .a99 .b99 .bas .xb .tb become DIS/VAR 80 (one record per line, long
  lines split), everything else DIS/FIX 128.
- Names follow TIPI's tinames.encodeName: a host '.' becomes '/', and a name over
  10 characters (or not ASCII) becomes its first 6 characters, a backtick and the
  base-36 CRC-15/CAN of its UTF-8 bytes. Any character still invalid on the HFDC
  becomes '_'.
- A directory with more than 114 subdirectories (the HFDC's limit) gets groups
  <NAME>1, <NAME>2, ... holding up to 114 of them each, in name order.

A directory that holds a .sectors file (TIPI's raw sector dump of a floppy) also
gets a .dsk copy in --dsk-dir, named after its path (INFOCOM/WITNESS ->
INFOCOM_WITNESS.dsk).

The file system follows what the HFDC DSR writes (checked on geneve.chd) and
TIImageTool's HFDCFileSystem: VIB in sector 0, allocation map in sectors 1-31
(backup in 32-63), root file index at sector 64, then directories and FDRs, then
every file's data in one contiguous cluster.
"""

import argparse
import os
import struct
import sys
import time
import unicodedata

SECTOR = 256
MAX_AUS = 0xF800             # 31 map sectors x 2048 bits
MAX_FILES = 127              # file index entries per directory
MAX_SUBDIRS = 114            # DDR subdirectory list (>1C-->FF)
SPT, HEADS, MAX_CYLS = 32, 16, 2048
TEXT_SUFFIXES = {'.txt', '.cmd', '.a99', '.b99', '.bas', '.xb', '.tb'}


# MARK: Names

def crc15(data):
    """CRC-15/CAN (crccheck's Crc15, which TIPI uses): poly >4599, init 0, unreflected."""
    crc = 0
    for byte in data:
        crc ^= byte << 7
        for _ in range(8):
            crc = ((crc << 1) ^ 0x4599) if (crc & 0x4000) else (crc << 1)
            crc &= 0x7FFF
    return crc


def base36(n):
    digits = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ'
    out = ''
    while True:
        n, r = divmod(n, 36)
        out = digits[r] + out
        if n == 0:
            return out


def ascii_fold(text):
    """A small stand-in for unidecode, enough for the names TIPI folders hold."""
    special = {'¯': '-', 'ª': 'a', 'º': 'o', 'ß': 'ss'}
    out = ''
    for ch in text:
        if ch.isascii():
            out += ch
        elif ch in special:
            out += special[ch]
        else:
            out += ''.join(c for c in unicodedata.normalize('NFKD', ch) if c.isascii())
    return out


def tipi_name(host_name):
    name = host_name.replace('.', '/')
    if name.isascii() and len(name) <= 10:
        short = name
    else:
        short = ascii_fold(name)[:6] + '`' + base36(crc15(name.encode('utf-8')))
    return ''.join(c if (0x21 <= ord(c) <= 0x7E and c != '.') else '_' for c in short)[:10]


def unique_name(name, taken):
    if name not in taken:
        return name
    for n in range(1, 1000):
        suffix = str(n)
        candidate = name[:10 - len(suffix)] + suffix
        if candidate not in taken:
            return candidate
    raise SystemExit(f'No free name for {name}')


def sort_key(name):
    return name.encode('latin-1').ljust(10, b' ')


# MARK: Files

def hfdc_timestamp(t):
    tm = time.localtime(t)
    return ((tm.tm_hour << 11) | (tm.tm_min << 5) | (tm.tm_sec // 2),
            ((tm.tm_year % 100) << 9) | (tm.tm_mon << 5) | tm.tm_mday)


class TIFile:
    def __init__(self, name, host_path, flags, recs_per_sector, eof, rec_len, level3, data, kind):
        self.name = name
        self.host_path = host_path
        self.flags = flags
        self.recs_per_sector = recs_per_sector
        self.eof = eof
        self.rec_len = rec_len
        self.level3 = level3          # 2 bytes, little-endian, as stored
        self.data = data              # whole sectors
        self.kind = kind
        self.mtime = os.path.getmtime(host_path)

    @property
    def sectors(self):
        return len(self.data) // SECTOR


def load_file(name, path, report):
    raw = open(path, 'rb').read()
    if len(raw) >= 128 and raw[0] == 7 and raw[1:8] == b'TIFILES':
        count = struct.unpack('>H', raw[8:10])[0]
        data = raw[128:128 + count * SECTOR]
        if len(data) < count * SECTOR:
            report['short'].append(path)
            data = data.ljust(count * SECTOR, b'\0')
        return TIFile(name, path, raw[10], raw[11], raw[12], raw[13], raw[14:16], data, 'tifiles')

    if os.path.splitext(path)[1].lower() in TEXT_SUFFIXES:
        # DIS/VAR 80: NativeFile.loadLines, latin-1, right-stripped lines split at 80
        records = []
        for line in raw.decode('latin-1').splitlines():
            line = line.rstrip().encode('latin-1')
            records.append(line[:80])
            for i in range(80, len(line), 80):
                records.append(line[i:i + 80])
        sectors, current = [], bytearray()
        for record in records:
            if len(current) + 1 + len(record) + 1 > SECTOR:
                sectors.append(current)
                current = bytearray()
            current += bytes([len(record)]) + record
        eof = 0
        if records:
            eof = len(current)
            sectors.append(current)
        data = b''.join(bytes(s + b'\xff').ljust(SECTOR, b'\0') for s in sectors)
        report['var80'] += 1
        return TIFile(name, path, 0x80, 3, eof, 80, struct.pack('<H', len(sectors)), data, 'var80')

    # DIS/FIX 128: NativeFile.loadBytes, the last record zero-padded
    records = (len(raw) + 127) // 128
    data = raw.ljust(((records + 1) // 2) * SECTOR, b'\0')
    report['fix128'] += 1
    return TIFile(name, path, 0x00, 2, 0, 128, struct.pack('<H', records & 0xFFFF), data, 'fix128')


class TIDir:
    def __init__(self, name, host_path):
        self.name = name
        self.host_path = host_path
        self.files = []
        self.dirs = []
        self.ddr_au = 0
        self.fdir_au = 0


def build_tree(path, name, report, dsk_sources, rel=''):
    directory = TIDir(name, path)
    try:
        entries = sorted(os.listdir(path))
    except OSError as error:
        report['skipped'].append(f'{path}: {error}')
        return directory
    taken = set()
    subdirs, files = [], []
    for entry in entries:
        full = os.path.join(path, entry)
        if entry == '.sectors' and os.path.isfile(full):
            dsk_sources.append((rel, full))
            continue
        if entry.startswith('.') or os.path.islink(full):
            continue
        ti = tipi_name(entry)
        unique = unique_name(ti, taken)
        taken.add(unique)
        if unique != ti:
            report['renamed'].append(f'{full}: {ti} -> {unique} (name in use)')
        if os.path.isdir(full):
            subdirs.append((unique, full, entry))
        elif os.path.isfile(full):
            files.append((unique, full))

    for ti, full in files:
        directory.files.append(load_file(ti, full, report))
    for ti, full, entry in subdirs:
        directory.dirs.append(build_tree(full, ti, report, dsk_sources, f'{rel}/{entry}' if rel else entry))
    directory.files.sort(key=lambda f: sort_key(f.name))
    directory.dirs.sort(key=lambda d: sort_key(d.name))

    if len(directory.files) > MAX_FILES:
        # Move files into groups, as for directories
        groups = split(directory.files, MAX_FILES)
        directory.files = []
        for n, group in enumerate(groups, 1):
            g = TIDir(unique_name(group_name(name, n), {d.name for d in directory.dirs}), path)
            g.files = group
            directory.dirs.append(g)
            report['split'].append(f'{path}: {len(group)} files into {g.name}')
        directory.dirs.sort(key=lambda d: sort_key(d.name))

    if len(directory.dirs) > MAX_SUBDIRS:
        groups = split(directory.dirs, MAX_SUBDIRS)
        taken = {f.name for f in directory.files}
        directory.dirs = []
        for n, group in enumerate(groups, 1):
            g = TIDir(unique_name(group_name(name, n), taken), path)
            taken.add(g.name)
            g.dirs = group
            directory.dirs.append(g)
            report['split'].append(f'{path}: {group[0].name}..{group[-1].name} into {g.name}')
        if len(directory.dirs) > MAX_SUBDIRS:
            raise SystemExit(f'{path} has too many subdirectories even after grouping')
    return directory


def split(items, size):
    count = (len(items) + size - 1) // size
    per = (len(items) + count - 1) // count     # even groups
    return [items[i:i + per] for i in range(0, len(items), per)]


def group_name(name, n):
    base = name if name else 'GROUP'
    suffix = str(n)
    return base[:10 - len(suffix)] + suffix


def walk(directory):
    yield directory
    for d in directory.dirs:
        yield from walk(d)


# MARK: Layout

def needed_aus(root, au):
    meta = data = 0
    for d in walk(root):
        if d is not root:
            meta += 2                       # DDR, file index
        for f in d.files:
            meta += 1                       # FDR
            data += (f.sectors + au - 1) // au
    fixed = 64 // au + 1                    # VIB, map, backup, root file index
    return fixed, meta, data


def choose_geometry(root, args):
    if args.cylinders:
        cylinders, heads, spt = args.cylinders, args.heads, args.sectors
        total = cylinders * heads * spt
        for au in (1, 2, 4, 8, 16):
            if total // au <= MAX_AUS and sum(needed_aus(root, au)) <= total // au:
                return cylinders, heads, spt, au
        raise SystemExit('The files do not fit in the geometry given.')

    # The smallest AU that fits, with 25% free space when there's room for it (else the largest disk)
    for au in (1, 2, 4, 8, 16):
        need = sum(needed_aus(root, au))
        if need > MAX_AUS:
            continue
        aus = min(MAX_AUS, int(need * 1.25) + 1)
        cylinders = min(MAX_CYLS, (aus * au) // (SPT * HEADS))
        if need <= cylinders * SPT * HEADS // au:
            return cylinders, HEADS, SPT, au
    fixed, meta, data = needed_aus(root, 16)
    raise SystemExit(f'The files need {fixed + meta + data} AUs of 16 sectors; an HFDC disk holds {MAX_AUS}.')


def build_image(root, cylinders, heads, spt, au, volume_name):
    total_sectors = cylinders * heads * spt
    total_aus = min(MAX_AUS, total_sectors // au)
    image = bytearray(total_aus * au * SECTOR)
    used = bytearray(total_aus)
    now = hfdc_timestamp(time.time())

    def put16(buffer, offset, value):
        struct.pack_into('>H', buffer, offset, value)

    def sector_at(au_number, index=0):
        start = (au_number * au + index) * SECTOR
        return memoryview(image)[start:start + SECTOR]

    def padded(name):
        return name.encode('latin-1').ljust(10, b' ')

    next_au = [0]

    def take(count):
        start = next_au[0]
        if start + count > total_aus:
            raise SystemExit('Out of space while laying out the image.')
        for a in range(start, start + count):
            used[a] = 1
        next_au[0] += count
        return start

    # Sectors 0-64: VIB, map, backup, root file index
    take(64 // au + 1)
    root.ddr_au = 0
    root.fdir_au = 64 // au

    # Directories and FDRs first, depth first
    fdr_aus = {}
    for d in walk(root):
        if d is not root:
            d.ddr_au = take(1)
            d.fdir_au = take(1)
        for f in d.files:
            fdr_aus[id(f)] = take(1)
    meta_end = next_au[0]

    # Then each file's data, contiguous
    for d in walk(root):
        for f in d.files:
            aus = (f.sectors + au - 1) // au
            f.first_au = take(aus) if aus else 0
            f.aus = aus
            image[f.first_au * au * SECTOR:f.first_au * au * SECTOR + len(f.data)] = f.data

    parents = {}
    for d in walk(root):
        for sub in d.dirs:
            parents[id(sub)] = d

    for d in walk(root):
        # File index: FDR AUs sorted by name; the last word is the DDR's AU
        fdir = sector_at(d.fdir_au)
        for i, f in enumerate(d.files):
            put16(fdir, i * 2, fdr_aus[id(f)])
        put16(fdir, 254, d.ddr_au)

        for f in d.files:
            fdr = sector_at(fdr_aus[id(f)])
            ctime = hfdc_timestamp(f.mtime)
            fdr[0:10] = padded(f.name)
            fdr[0x0C] = f.flags
            fdr[0x0D] = f.recs_per_sector
            put16(fdr, 0x0E, f.sectors & 0xFFFF)
            fdr[0x10] = f.eof
            fdr[0x11] = f.rec_len
            fdr[0x12:0x14] = f.level3
            put16(fdr, 0x14, ctime[0])
            put16(fdr, 0x16, ctime[1])
            put16(fdr, 0x18, ctime[0])
            put16(fdr, 0x1A, ctime[1])
            fdr[0x1C:0x1E] = b'FI'
            put16(fdr, 0x22, f.aus)
            put16(fdr, 0x24, d.fdir_au)
            fdr[0x26] = ((f.sectors >> 16) & 0x0F) << 4
            if f.aus:
                put16(fdr, 0x28, f.first_au)
                put16(fdr, 0x2A, f.first_au + f.aus - 1)

        header = sector_at(d.ddr_au)
        if d is not root:
            header[0:10] = padded(d.name)
            put16(header, 0x0A, total_aus)
            header[0x0D:0x10] = b'DIR'
            put16(header, 0x12, now[0])
            put16(header, 0x14, now[1])
            header[0x16] = len(d.files)
            header[0x17] = len(d.dirs)
            put16(header, 0x18, d.fdir_au)
            put16(header, 0x1A, parents[id(d)].ddr_au)
        else:
            # VIB (TIImageTool HFDCFileSystem.createVIBContents)
            header[0:10] = padded(volume_name)
            put16(header, 0x0A, total_aus)
            header[0x0C] = spt
            reserved = min(255, -(-meta_end // 64))
            header[0x0D] = reserved
            header[0x0E] = 1                                  # step rate
            header[0x0F] = min(255, cylinders >> 3)           # reduced write current cylinder / 8
            header[0x10] = ((au - 1) << 4) | (heads - 1)
            header[0x11] = 0x80 | min(0x7F, cylinders >> 4)   # buffered step, precompensation / 16
            put16(header, 0x12, now[0])
            put16(header, 0x14, now[1])
            header[0x16] = len(d.files)
            header[0x17] = len(d.dirs)
            put16(header, 0x18, d.fdir_au)
            put16(header, 0x1A, 0)
        for i, sub in enumerate(d.dirs):
            put16(header, 0x1C + i * 2, sub.ddr_au)

    # Allocation map, most significant bit first, from sector 1; backup of 0-31 in 32-63
    bitmap = bytearray(31 * SECTOR)
    for a in range(total_aus):
        if used[a]:
            bitmap[a // 8] |= 0x80 >> (a % 8)
    image[SECTOR:32 * SECTOR] = bitmap
    image[32 * SECTOR:64 * SECTOR] = image[0:32 * SECTOR]

    stats = {'total_aus': total_aus, 'used_aus': sum(used), 'meta_end': meta_end}
    return image, total_sectors, stats


# MARK: CHD

def write_chd(path, image, cylinders, heads, spt):
    """Uncompressed CHD v5 with MAME's GDDD hard disk metadata (CHDFile.createHardDisk)."""
    hunk_bytes = 4096
    logical = cylinders * heads * spt * SECTOR
    hunks = (logical + hunk_bytes - 1) // hunk_bytes
    header_size = 124
    map_offset = header_size
    meta_offset = map_offset + hunks * 4
    text = f'CYLS:{cylinders},HEADS:{heads},SECS:{spt},BPS:{SECTOR}'.encode() + b'\0'
    meta = struct.pack('>I', int.from_bytes(b'GDDD', 'big')) + bytes([1]) + len(text).to_bytes(3, 'big') + bytes(8)
    data_start = -(-(meta_offset + len(meta) + len(text)) // hunk_bytes) * hunk_bytes

    header = bytearray(header_size)
    header[0:8] = b'MComprHD'
    struct.pack_into('>II', header, 8, header_size, 5)
    struct.pack_into('>QQQII', header, 32, logical, map_offset, meta_offset, hunk_bytes, SECTOR)

    hunk_map = bytearray(hunks * 4)
    zero = bytes(hunk_bytes)
    with open(path, 'wb') as out:
        out.write(header)
        out.write(hunk_map)
        out.write(meta)
        out.write(text)
        out.write(bytes(data_start - out.tell()))
        position = data_start // hunk_bytes
        for h in range(hunks):
            chunk = bytes(image[h * hunk_bytes:(h + 1) * hunk_bytes]).ljust(hunk_bytes, b'\0')
            if chunk != zero:
                struct.pack_into('>I', hunk_map, h * 4, position)
                out.write(chunk)
                position += 1
        out.seek(map_offset)
        out.write(hunk_map)


# MARK: .dsk

def write_dsks(sources, dsk_dir, report):
    if not sources:
        return
    os.makedirs(dsk_dir, exist_ok=True)
    for rel, path in sorted(sources):
        data = open(path, 'rb').read()
        name = (rel.replace('/', '_') or 'ROOT') + '.dsk'
        if not data or len(data) % SECTOR:
            report['dsk_skipped'].append(f'{path}: {len(data)} bytes, not whole sectors')
            continue
        total = struct.unpack('>H', data[10:12])[0]
        if data[13:16] != b'DSK' or total * SECTOR != len(data):
            report['dsk_notes'].append(f'{name}: VIB says {total} sectors, the dump has {len(data) // SECTOR} '
                                       f'(all kept)')
        with open(os.path.join(dsk_dir, name), 'wb') as out:
            out.write(data)
        report['dsk'].append(f'{name} ({len(data) // SECTOR} sectors, {data[0:10].decode("latin-1").rstrip()})')


# MARK: Main

def main():
    parser = argparse.ArgumentParser(description='Mirror a TIPI folder into a Myarc HFDC CHD hard disk image.')
    parser.add_argument('source', help='the TIPI folder (tipi_disk)')
    parser.add_argument('output', help='the CHD to write')
    parser.add_argument('--dsk-dir', help='where .dsk copies of .sectors files go (default: <output folder>/tipi_dsk)')
    parser.add_argument('--name', default='TIPI', help='volume name (default TIPI)')
    parser.add_argument('--cylinders', type=int)
    parser.add_argument('--heads', type=int, default=HEADS)
    parser.add_argument('--sectors', type=int, default=SPT)
    parser.add_argument('-v', '--verbose', action='store_true', help='list every renamed file')
    args = parser.parse_args()

    if args.cylinders and not (1 <= args.cylinders <= MAX_CYLS and 1 <= args.heads <= 16 and 1 <= args.sectors <= 32):
        raise SystemExit('Geometry out of range: cylinders 1-2048, heads 1-16, sectors 1-32.')
    if not os.path.isdir(args.source):
        raise SystemExit(f'{args.source} is not a folder.')

    report = {'short': [], 'renamed': [], 'split': [], 'skipped': [], 'dsk': [], 'dsk_skipped': [], 'dsk_notes': [],
              'var80': 0, 'fix128': 0}
    dsk_sources = []
    root = build_tree(args.source, '', report, dsk_sources)

    cylinders, heads, spt, au = choose_geometry(root, args)
    image, total_sectors, stats = build_image(root, cylinders, heads, spt, au, args.name[:10])
    write_chd(args.output, image, cylinders, heads, spt)
    dsk_dir = args.dsk_dir or os.path.join(os.path.dirname(os.path.abspath(args.output)), 'tipi_dsk')
    write_dsks(dsk_sources, dsk_dir, report)

    dirs = sum(1 for _ in walk(root)) - 1
    files = sum(len(d.files) for d in walk(root))
    long_names = sum(1 for d in walk(root) for f in d.files if '`' in f.name)
    print(f'{args.output}: {cylinders} cylinders, {heads} heads, {spt} sectors ({total_sectors * SECTOR / 1048576:.1f} MB), '
          f'AU {au} sectors')
    print(f'  {files} files, {dirs} directories; {stats["used_aus"]} of {stats["total_aus"]} AUs used '
          f'({100 * stats["used_aus"] / stats["total_aus"]:.0f}%)')
    print(f'  native files converted: {report["var80"]} DIS/VAR 80, {report["fix128"]} DIS/FIX 128')
    print(f'  {long_names} files with TIPI short names (name`CRC)')
    for title, key in (('Split', 'split'), ('Renamed', 'renamed'), ('TIFILES shorter than their header says', 'short'),
                       ('Skipped', 'skipped')):
        if report[key]:
            print(f'{title}:')
            for line in report[key]:
                print(f'  {line}')
    print(f'{dsk_dir}: {len(report["dsk"])} disk images')
    for line in report['dsk'] if args.verbose else []:
        print(f'  {line}')
    for line in report['dsk_notes'] + report['dsk_skipped']:
        print(f'  {line}')


if __name__ == '__main__':
    main()
