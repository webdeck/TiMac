# Speak Screen

Last run: 2026-12-24, passed on the TI-99/4A. It is heard on the Mac's speaker; `speak_screen` returns the words.

Setup: TiMac Test with `-MCPServer YES -AutomationMenu YES`, `extended_basic.rpk`, at the Extended BASIC prompt.

1. `speak_screen` `changes` true, wait 3 s. Expected: nothing said (the cursor blinks).
2. `type` `10 PRINT "HELLO"{ENTER}`, then `RUN{ENTER}`. Expected: `10 print "hello"`, `run`, `hello`, `* ready *`.
3. `10 FOR I=1 TO 30 :: PRINT "LINE";I :: NEXT I`, `RUN`. Expected: line 1 to line 30 in order, spoken while the program prints. A line repeated now and then is fine.
4. `changes` false, reset to the title screen, `menu` Edit > Speak Screen. Expected: the title screen's words. Edit > Stop Speaking: `silent`.
