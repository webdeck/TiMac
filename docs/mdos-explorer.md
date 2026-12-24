# MDOS Explorer

Window > MDOS Explorer (`⌥⇧⌘D`) shows what MDOS, the Geneve 9640's operating system, is doing: its tasks, who has each memory page, its system calls, and open files. The MCP tool `mdos` gives the same (`docs/mcp.md`).

Tested on MDOS 6.50, 6.70 and 7.46. 7.30 has the same tables on disk but hasn't been run.

| Part | File |
|---|---|
| Reader: tasks, strings, page owners, drives; call names, arguments and results | `Emulator/MDOS.swift` (`MDOSReader`, `MDOSCall`) |
| Call log and open files | `Emulator/MDOSLog.swift` |
| Call and return hooks, Step Call, Step Over | `TMS9900CPU.swift`, under **MDOS** |
| Window | `Models/MDOSViewModel.swift`, `Views/MDOSView.swift` |

`tools/mdos-check/run.sh` tests the reader on a made-up memory image, broken lists included. Give it a dump of the 2 MB of physical memory and it prints what it finds.

## How MDOS is read

Nothing depends on the version. Physical page 0 is the kernel, and everything else is found from its tables:

- **Tasks:** >0028 has the head of a circular list, >002A its tail and >002C the current task's entry. An entry is the next one's address, slices per turn (a byte) and the task's header page (a byte).
- **Libraries:** the table at >0400 has 8 bytes for each: its four pages, the entry for calls and the one for interrupts. Pages of the memory manager (7) and the I/O library (8) come from it.
- **A task's header page** is the first 8K of its memory: state >0102, slices left >0103, name >0104, saved WP, PC and ST >010C, page list >0112, map >0114, drive >011C, PATH >011E, prompt >0124, command line >0128, drive aliases >012A, handles >016A. Its >F000->F07F are kept at >0180 while another task runs.
- **Pages:** the memory manager's page, from >200E: counts, the lists of free fast and slow pages, and the shared types.
- **Drives, RAM disk, spoolers:** the I/O library's code points at its tables from >200A up.
- **Hard disks:** page >15 (the HFDC's code) has the CRU address of the HFDC MDOS found at >0016 and the SCSI card's at >0018, 0 for none. It starts with "HD", which MDOS clears when there's no HFDC. Page >12 (the SCSI code) has `SCSMAP`'s table at >040A, a word for each `SCSn`: 0 to 6 a SCSI ID, 7 IDE1, 8 and 9 the Horizons at >1400 and >1600, 17 to 24 IDE1 to IDE8. MDOS takes `HDS1` to `HDS3`, and `SCS1` to `SCS6` (`SCS3` in 6.x). These two page numbers are fixed in the source, and the same in 6.50, 6.70 and 7.46.
- **TIPI:** the first page of library 12 (7.x only) has the enabled flag at >0002 and, at >0008, the CRU address MDOS found the card at, 0 for none.

The list is what MDOS is set to use, not what is inserted. It doesn't say whether a drive has a disk, or whether an IDE card or a Horizon is there.

`GPL` takes the pages for its GROMs, cartridge and TI memory out of these lists (>33->3F and >EC->EF, usually). They show as "In no list", and MDOS's free count leaves them out too.

Reads are of physical memory, under the CPU's lock. A pause can come while MDOS changes a list, so every walk checks its pointers and has a limit. A broken task list shows as "MDOS isn't running".

After a reset, the old MDOS is still in memory until the new one has loaded. So MDOS only counts as running once a task has run since the reset (`TMS9900CPU.mdosReader`).

States: 0 ready, 1 waiting for the keyboard (the task asked for a key while its input is redirected), >FE a command of the command line running, which MDOS never interrupts for another task, >FF the command line. >FD and up aren't given turns; resident programs sleep in >FD.

## Calls

A task calls MDOS with `XOP @LIBRARY,0`, its registers holding the opcode and arguments. The entry is >0080 in the task's own header page, with WP >F0A0 and native mode. An I/O call's R0 points at a PAB, whose first byte is the opcode.

Every return is the `RTWP` at >00AA. It is a call's return when it goes back to the caller's page, WP and return address. Fork's child comes back one word later.

- **Not shown:** calls MDOS makes to itself (its entry at >0180), and TI software in GPL mode, which doesn't use the XOP.
- **PAB flag >10 is variable,** as in a TI PAB. GenREF says fixed, but MDOS's code and its command line disagree with it.
- **Block reads and writes** return the count of sectors not done, so 0 is success.

## Stepping and breakpoints

- **Step Call** runs to the next call of any task.
- **Step Over**, at a call, runs until that call returns to its task, whatever other tasks do meanwhile. `ReturnTracker` can't do this: it checks workspaces, and most tasks use >F000.
- **MDOS call** (kind 28): the address is the library, then the opcode. >0701 is Memory: Get pages; >0700->07FF is all of the library's.
- **MDOS task switch** (kind 29): the address is the header page of the task switched to.

MDOS switches tasks on a video interrupt, and not during a call, except one that waits.

## Log and open files

Recording is off until **Record**, and holds the last 10,000 calls. While recording, the table shows the newest 500 of them, updated twice a second, since changing its rows kept the main thread busy; **Stop** shows them all. **Hide keyboard polling** leaves out library 5, which programs call all the time.

Open files are always tracked, from the calls that open, use and close them: MDOS's own buffers are in a different place for each controller, and a TIPI has none. They are saved with a saved state. A task that ends has its files dropped.

## Editing

Paused only: state, slices, WP, PC, ST, registers and strings. The current task's registers are the CPU's own, which can be MDOS's while it's inside a call. A string keeps its length, as MDOS allocated its nodes for it: shorter text is filled with spaces. Slices can't be 0.

Page owners and lists can't be edited: a wrong value crashes MDOS.
