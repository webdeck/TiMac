import sys, os, zipfile, re, collections
import xml.etree.ElementTree as ET
root = sys.argv[1]
groups = collections.defaultdict(list)
problems = []
for dirpath, _, files in os.walk(root):
    for f in files:
        if not f.lower().endswith(".rpk"): continue
        path = os.path.join(dirpath, f); rel = os.path.relpath(path, root)
        try:
            z = zipfile.ZipFile(path)
            names = {n.lower(): n for n in z.namelist()}
            if "layout.xml" not in names:
                problems.append((rel, "no layout.xml")); continue
            text = z.read(names["layout.xml"]).decode("utf-8", "replace")
            m = re.search(r'<pcb[^>]*\btype\s*=\s*"([^"]*)"', text)
            pcb = m.group(1).strip().lower() if m else None
            if not pcb:
                problems.append((rel, "no pcb type in layout.xml")); continue
            sockets = sorted(set(re.findall(r'<socket[^>]*\bid\s*=\s*"([^"]*)"', text)))
            title = ""
            if "meta-inf.xml" in names:
                mt = z.read(names["meta-inf.xml"]).decode("utf-8", "replace")
                mm = re.search(r'<name>(.*?)</name>', mt, re.S)
                if mm: title = " ".join(mm.group(1).split())
            groups[pcb].append((rel, title, sockets))
        except Exception as e:
            problems.append((rel, f"unreadable: {e}"))
total = sum(len(v) for v in groups.values())
out = []
out.append(f"RPK cartridges in {os.path.basename(os.path.abspath(root))}/ grouped by PCB type (layout.xml <pcb type>)")
out.append(f"{total + len(problems)} files: {total} read, {len(problems)} with problems")
out.append("")
out.append("Summary")
for pcb in sorted(groups, key=lambda p: (-len(groups[p]), p)):
    out.append(f"  {pcb:<14} {len(groups[pcb]):>4}")
if problems: out.append(f"  {'(problems)':<14} {len(problems):>4}")
for pcb in sorted(groups, key=lambda p: (-len(groups[p]), p)):
    out.append(""); out.append(f"== {pcb} ({len(groups[pcb])}) ==")
    for rel, title, sockets in sorted(groups[pcb], key=lambda t: t[0].lower()):
        line = f"  {rel}"
        if title: line += f"  —  {title}"
        line += f"  [sockets: {', '.join(sockets)}]"
        out.append(line)
if problems:
    out.append(""); out.append(f"== problems ({len(problems)}) ==")
    for rel, why in sorted(problems): out.append(f"  {rel}  —  {why}")
open(sys.argv[2], "w").write("\n".join(out) + "\n")
print("\n".join(out[:40]))
