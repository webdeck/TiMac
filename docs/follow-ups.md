# Possible follow-ups

- Add support for PGRAM(+) memory card
- Add support for SNUG High-speed GPL card
- Add support for Western Horizon Technologies SCSI host adapter
- Add support for Nouspikel USB/Smaertmedia card
- Add support for Hexbus system - Hexbus peripheral interface and HX5012 Hexbus floppy drive
- Review Module Library support via alternative GROM bases (MAME -gromport multi)
- Grommy2: run the real firmware (a Cortex-M0+ core and the STM32G0 peripherals it uses: GPIO, EXTI, NVIC, SysTick, FLASH, RCC, USART1) from `grommy2-*.bin` in the ROMs folder, in place of the Swift model (`docs/grommy2.md`). Gives commands 06/07 and exact 1.0.20 behavior
- StrangeCart: run the real firmware (LPC54114: Cortex-M4F + M0+) for StrangeBASIC and the ARM demos, in place of the Swift model (`docs/strangecart.md`)
- GPL symbols of your own programs: load an xga99 listing or symbol file, as TI's listing of the console GROMs does (`docs/object-files.md`, **Symbols**).
- Labels for one bank of a bank-switched cartridge (xas99's `BANK n`): the table would have to follow the bank selected.
- Add support to emulate the Geneve 9640 (TMS9995 + V9938) (with or without GenMod + 2MB MEMEX card)
- Horizon RAMdisk: Phoenix split, Geneve mode and the hide switch (`docs/memory-cards.md`)
