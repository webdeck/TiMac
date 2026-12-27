# BASIC Explorer with ABASIC test

Covers the BASIC Explorer on a Geneve running ABASIC: listing, variables, stack, Step Line, Step Over, Step Statement, both breakpoint kinds, edits, sprites, files, links, Status, saved programs, and a second MDOS task (`docs/basic-explorer.md`, **ABASIC**).

Last run: 2026-12-23, passed: all steps on 4.09 (MDOS 7.46), step 12 on 4.08 and 4.06. Not run: two ABASICs at once (no way found to start a second). The edits of steps 6 and 9 again on 2026-12-26 (4.09, sprites in `(1,1)` only): passed, but one edit of J (1 to 299) was lost, once in about 160; repeating the same steps didn't show it again, and the cause wasn't found.

## Setup

`tools/abasic-check/run.sh` first. Then the test build with `-MCPServer YES -AutomationMenu YES`, Geneve, boot ROM 2.00, HFDC. DSK1: a copy of an MDOS 7.46 disk; DSK2: a copy of an ABASIC 4.09 disk. After about 42 seconds, `type` `B:{ENTER}ABASIC1{ENTER}`, then `pause` and `save_state`, so each step can start from `load_state`. Breakpoints are given to `breakpoints` `set`; "`state` says" means its `BASIC (ABASIC, task …)`, `Statement:` and `Breakpoint hit:` lines.

```
10 DEFINT I
20 DIM A(3),B$(2,1)
25 DEFINT DIM N(2)
30 X=3.5 :: I=7 :: S$="HELLO" :: A(2)=1.25 :: B$(1,1)="ARR" :: N(1)=-5
40 DEF F(Q)=Q*2
50 ON ERROR 500
60 FOR J=1 TO 300
70 GOSUB 200
80 CALL FOO(X,S$)
90 NEXT J
100 WHILE I<10 :: I=I+1 :: WEND
110 Y=F(X) :: T$=LEFT$(S$,3) :: SWAP X,Y
120 GOTO 60
200 Z=Z+1 :: RETURN
400 RETURN
500 PRINT "ERR" :: RETURN NEXT
600 SUB FOO(P,R$) :: L=P+1 :: P=P+1 :: SUBEND
```

## Steps

1. At the prompt: the listing is the program, `SUB FOO` in its own section, "No program running", the buttons disabled.
2. Break at line 30, `RUN`. Step Statement: `I=7`, `S$="HELLO"`, … `DEF F(Q)=Q*2`, `ON ERROR 500`. Step Line: 60, 70, 200. Step Statement: `RETURN`, `CALL FOO(X,S$)`, `L=P+1`, `P=P+1`, `SUBEND`. The statement is marked in the listing.
3. Break at 70, Step Over: 80, then 90, then it's disabled.
4. Kind 17, from a new `RUN` each: `X`: after line 30's first statement, then by line 600 (a parameter's copy back), one more each time. `S$`, `A(2)`, `B$(1,1)` and `N`: each after its own statement. `Z` `eq` 5. `L` and `P` `gt` 10, in FOO. `J`: by line 60, then by line 90 (`NEXT`).
5. `10 K$="KEEP"`, `20 FOR I=1 TO 3000 :: G$=G$&"ABCDEFGHIJ" :: IF LEN(G$)>200 THEN G$=""`, `30 NEXT I`, `60 X=1`, with `K$` and `X` watched. Free string space on the Status tab falls and jumps back up (garbage collection) without a stop; it stops at X, the last line. `RUN` again stops at `K$` "KEEP", not "" (also for a `RUN` statement in a program). `K$="TYPED"` at the prompt doesn't stop.
6. Paused at 70: set I to -5 (40000 is refused), X to -12.25 (`abc` is refused), S$ to `WORLD` (`LONGER` is refused), J to 299, A(1) to 2.5. The program goes on with them: X is -11.25 after line 80, line 100 comes after two loops, T$ is "WOR". `ui` `list` with `frames`: the rows on screen are in the same places paused and running.
7. `OPTION BASE 1`, `DIM C(3)`: C(1) to C(3), and "OPTION BASE 1" below. `IF A=5 THEN B=7 :: C(2)=9 ELSE B=8`: the statement after B is `C(2)=9`. `INPUT N` stops with the value typed. `READ` past the `DATA` with `ON ERROR` goes to the handler; Status says `84: DATA ERROR`.
8. `ON KEY(1) GOSUB`, `KEY(1)=ON`, a breakpoint on a variable of that subroutine, then `{FCTN+1}`: it stops, and the Stack tab says "key or mouse". Status has the `ON KEY(1)` and `ON MOUSE(2)` lines.
9. `CALL GRAPHICS(1,1)`, `(2,3)` and `(3,2)` with `CALL SPRITE(#1,65,16,50,100,3,-4,#5,66,9,1,1)` and `#7,67,5,120,250`: the Sprites tab shows them so (column 249 in `(3,2)`). Edit #7's fields; row 214 is refused. With a column velocity of 6 it moves on `resume`.
10. An open file shows on Files. After `CALL INIT`, Links has ABASIC's routines, `SCAN` first.
11. `SAVE "DSK2.P"`, with `,INTERNAL` and with `,PROTECTED`: the Disk Explorer's catalog says ABASIC, and View Contents and Quick Look (`docs/disks.md`) show the listing. An Extended BASIC program still says Extended BASIC. `LIST "DSK2.L"` has the same text, spaces aside.
12. Other versions: break at the line of a `CALL FOO(X)`, Step Statement twice, Step Line, Step Over a `GOSUB`, a breakpoint on X.
13. A second task: assemble `fork.a99` (`xas99.py -R`), add it to DSK2 as `BGO` (`-f DF80`), `CALL INIT :: CALL LOAD("DSK2.BGO")`, `CALL LINK("BGTASK")`. `mdos` `tasks` has a copy of ABASIC beside it. Step 12 works the same, and the explorer stays on the first task.
14. `tests/basic-explorer/` and `tests/xb-explorer/`.
