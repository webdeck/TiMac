# TIPI mouse

Checks Settings > TIPI > **Send the Mac Mouse to the TIPI** end to end: the Mac mouse reaches a TI program through TIPI message `>20`.

## Setup

1. Assemble the reader into the TIPI folder's `tipi_disk` with the runtime's xdt99:
   `build/tipi-runtime/python/bin/python3 build/tipi-runtime/xdt99/xas99.py -R tools/tipi-xb/MOUSE.a99 -o MOUSE.obj`, then
   `build/tipi-runtime/python/bin/python3 build/tipi-runtime/xdt99/xdm99.py -T MOUSE.obj -f DIS/FIX80 -n MOUSE -o <TIPI folder>/tipi_disk/MOUSE`.
2. Launch with `-MCPServer YES -AutomationMenu YES`, Enable TIPI (built-in), turn on **Send the Mac Mouse to the TIPI**.
3. `open` `extended_basic.rpk`, then `type`:
   ```
    2{READY}CALL INIT::CALL LOAD("TIPI.MOUSE")
   100 CALL LINK("M")::CALL PEEK(16128,X,Y,B)::IF X+Y=0 AND B=8 THEN 100
   110 X=X+256*(X>127)::Y=Y+256*(Y>127)::PRINT X;Y;B::GOTO 100
   RUN
   ```

## Steps and expected results

1. Click the emulator screen: the window subtitle says the mouse is captured.
2. Move the mouse: lines with nonzero dx, dy and `8` print (right and down are positive).
3. Hold the left button: `0 0 9` lines print while it is held (right gives 10, middle 12; a click shorter than one loop is missed, as on a Pi).
4. Press Escape: the pointer comes back, nothing more prints.
5. With joystick 1 held left (MCP `joystick`), `CALL JOYST(1,X,Y)` gives X = -4: the joysticks still work.
6. Settings > Joysticks > Joystick Port > Mechatronics Mouse, `RUN` again: steps 1–3 still print.
7. Turn the TIPI mouse off with Joysticks on the port: a click on the screen doesn't capture the pointer.

Tested 2026-12-10: all steps (right, middle and positive right/down motion checked by hand).

Rerun 2026-12-25 on `main`, with a real mouse: steps 1 to 5 and 7. Step 14 of `tests/mbx` (the Mechatronics mouse) too.
