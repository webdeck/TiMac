# Settings: Choose New… and Reveal in Finder

Last run: 2026-12-25 on both branches, passed (step 4 with the modules folder; step 5's CompactFlash row not looked at).

Setup: TiMac Test with `-MCPServer YES -AutomationMenu YES`. Read the buttons with `ui` `list` on the Settings window.

1. With something chosen: ROMs folder, FinalGROM 99 modules folder, StrangeCart flash image and SCD1 folder, TIPI folder, an IDE drive (`ide` `set` `master`). Expected: **Choose New Folder…** for a folder, **Choose New…** for a file, and **Reveal in Finder** beside each.
2. With nothing chosen: Clear the flash image, eject the IDE drive, and apply a favorite saved before the folders were chosen. Expected: only **Choose…** or **Choose Folder…**. The SCD1 and TIPI folders then show their default in Application Support, without Reveal.
3. CompactFlash card (`cf7` `set` `adapter`, `insert`). Expected: **Insert…** always, **Reveal in Finder** only with a card in.
4. Press **Reveal in Finder**. Expected: Finder opens the enclosing folder with the item selected.
5. Look at the Cartridges, TIPI, Disks and ROMs tabs with long paths. Expected: the path shortens in the middle, no button is cut off.
