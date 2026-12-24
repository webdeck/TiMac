# MDOS Explorer

Covers the MDOS Explorer window and MCP `mdos` on a running Geneve: tasks, pages, call log, open files, steps, breakpoints, edits, reset and saved state (`docs/mdos-explorer.md`).

Last run: 2026-12-23, passed on 6.50, 6.70 and 7.46 (15 on all three, its card changes on 7.46; steps 8 and 9 on 6.50 and 7.46, 11 on 7.46, 13 and 14 on 7.46 with a temporary hook for the menus and light mode).

`two-tasks.a99` is an MDOS program that forks. Its parent keeps asking for the time. Its child opens `DSK1.NOTE`, reads sectors, then asks for a key it can't get, and waits until the parent wakes it.

## Setup

Test build with `-MCPServer YES -AutomationMenu YES`, `geneve.zip` in the ROMs folder, HFDC, copies of the disks in a granted folder. The disks and boot ROMs are those of `tests/geneve/README.md`: 6.50 and 6.70 with 0.98, 7.46 with 2.00.

1. Assemble, and put MDOS's 6-byte program header in front:

   ```bash
   xas99.py -R -b --base 0x400 two-tasks.a99 -o two.bin
   ```

   ```bash
   python3 -c "import struct; d=open('two.bin','rb').read(); open('TWO','wb').write(b'\0F'+struct.pack('>HH',len(d),0x400)+d)"
   ```

2. Add it and a small text file `NOTE` (DIS/VAR 80) to the 6.50 and 7.46 disks: `xdm99.py <disk> -a TWO -f PROGRAM -n TWO`. xdm99 can't write the 720K 6.70 disk: put the 6.50 one in DSK2 and run `B:TWO`.

## Steps

On each version, with the window open from before the boot:

1. During the boot, `mdos` and the window say MDOS isn't running, also after a `reset` of a running MDOS. At `A:\>`: the version, one task CLI at >06, "Command line".
2. `mdos` `pages`: 48 of 72 pages free (47 on 7.46, whose page >16 is TIPI code), 7 fast. The free pages listed add up to it, and no page from >00 to >3F or >E8 up is "In none of MDOS's lists".
3. `record`, then `COPY CON NOTE2`, `TYPE NOTE`, `DIR /W`. `log` with `library` 8 has the block reads "OK", 7 has Get pages and Release pages, and there are no keyboard calls.
4. Breakpoint kind 28 at >0801, `TYPE NOTE`: stops at "I/O: Close from CLI". `files` lists `DSK1.NOTE`, Input DIS/VAR 80. `step_over`: the file is gone.
5. `TWO`: three tasks, CLI, PARENT and CHILD, and two fewer free pages. `files` has CHILD's `DSK1.NOTE`. After about 22 seconds: one task, no files, and as many free pages as before.
6. In `TWO`, breakpoint kind 29 from >00 to >FF: each `resume` stops at a switch between >EE and >EF.
7. Breakpoint kind 28 from >0500 to >05FF, `TWO`, `resume` until it stops in CHILD, clear the breakpoint, `step_over`: it stops in CHILD at >0490 or so, and `log` has hundreds of PARENT's calls from meanwhile.
8. Pause. On the Tasks tab change the prompt (same length), Slices (0 is refused) and R3. `resume`, Enter: MDOS shows the new prompt, and `tasks` the slices.
9. In `TWO` with CHILD's file open: `save_state`, `resume`, `reset`, pause, `load_state`. `tasks` and `files` are the same as at the save.
10. `ui` `list` with `frames`, paused and running: the rows of every tab are in the same places. Clear the log first: listing builds all its rows.
11. A copy of the disk `tests/geneve/make-gpl-disk.sh` makes, `&TI1`: `tasks` has a second task, `!`, `log` stops growing once GPL's menu is up, and >33->3F and >EC->EF are in no list.
12. On a TI-99/4A the window says it needs a Geneve.
13. In `TWO`, stop at a switch to >EF and select CHILD on the Tasks tab. Its WP, PC, ST and R4 go to its saved values in its header page (`peek` `space` `physical`); PARENT's go to the CPU (`state`). CHILD's State 01: it waits until PARENT wakes it. CHILD's PC at `DONE` in the listing: it ends.
14. By hand: right-click a task, then a call in the log. "Break on Switch to This Task", "Break on (call)" and "Break on Any (library) Call" make breakpoints that stop. Look at the four tabs in light and dark mode.
15. Files tab and `files`, "Hard disks and TIPI", with the HFDC, SCSI and TIPI: `HDS1` to `HDS3`, `SCS1` to `SCS6` (`SCS3` on 6.x) and, on 7.x, `TIP1`. After `SCSMAP 1A`, `SCSMAP 26` and `SCSMAP 38` they agree with what `SCSMAP` alone prints. Boot without the SCSI card, then with the CorComp controller: "no card found" and "No HFDC found", and the rest stays.
