# CPU speed, pause when inactive, scrambled RAM

Last run: 2026-12-24, passed on the TI-99/4A.

Setup: TiMac Test with `-MCPServer YES -AutomationMenu YES`, `carts` granted, `extended_basic.rpk` open.

1. In Extended BASIC enter `10 FOR I=1 TO 1500 :: NEXT I :: PRINT "DONE";1+1`. For each Emulator > Speed, run it and time it until `DONE 2`. Expected: about 5.3 s at Normal, half that at each step (2.6, 1.35, 0.65), and about 0.5 s at Maximum.
2. At the TI title screen, read >8379 a second apart at each speed. Expected: 60 more each time. (Extended BASIC uses >8379 itself, so not there.)
3. Emulator > Reset with Scrambled RAM. Expected: the title screen, and random bytes at >A000 and VRAM >3000. A plain reset leaves >A000 as it is.
4. Turn on Emulator > Pause When Inactive and switch to Finder, then back. Expected: `state` shows `Running false`, then `Running true`. Paused by hand first: still paused after coming back. Turned off: keeps running in the background.
5. Quit and relaunch. Expected: the speed chosen is still checked.
6. Launch with `-CPUSpeed 4 -MasterVolume 0 -SpeechEnabled NO -Memory32kEnabled NO`. Expected: no startup beep, `state` shows `Speed 4×`, `speech` `state` says disabled in Settings, `ramdisk` `state` says memory expansion none. Launched again without them: the saved values are back. (Passed 2026-12-27.)
