# Mechatronics mouse

Reads the mouse as TI-Artist's `MECHA` driver does, with keyboard and joystick scans between readings. For a Geneve in GPL mode; the same program runs on a TI-99/4A.

## Setup

1. With xdt99, in a scratch folder: `xas99.py -R MECHTEST.a99 -o MECHTEST.obj`, `xdm99.py mt.dsk -X DSDD -n MTEST`, `xdm99.py mt.dsk -a MECHTEST.obj -n MECHTEST -f DIS/FIX80`.
2. Settings > Joysticks > Joystick Port: Mechatronics Mouse. On the Geneve, start Extended BASIC in GPL mode (`tests/geneve/README.md`), then insert `mt.dsk` in DSK1.
3. Type:
   ```
   CALL INIT :: CALL LOAD("DSK1.MECHTEST")
   10 CALL LOAD(16128,0,0,0,0,0,0)
   20 CALL LINK("M")::CALL KEY(0,K,S)::CALL JOYST(1,A,B)::GOTO 20
   RUN
   ```

## Steps and expected results

`peek` >3F00: the X total, the Y total (signed words), then a byte for each button. Move with MCP's `mouse`, and allow 3 s.

1. `dx` 60: X +30, Y unchanged. `dx` -60: back. `dy` 40: Y +20, X unchanged. `dx` 50, `dy` -20: +25 and -10.
2. Left: >FF00. Right: >0001. Both: >FF01. None: >0000.
3. Joystick Port: Joysticks. `CALL JOYST(1,X,Y)` follows MCP's `joystick`.
4. Settings > Joysticks: MBX is disabled on the Geneve.

Tested 2026-12-23 on the Geneve, all steps. On the TI-99/4A, with TI-Artist 2.01 and `DSK1.MECHA`: the pointer moves 30 pixels for 60 points on each axis.
