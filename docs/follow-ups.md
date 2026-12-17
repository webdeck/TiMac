# Possible follow-ups

- Add support for PGRAM(+) memory card
- Add support for SNUG High-speed GPL card
- Add support for TI Thermal Printer
- Add support for RS232 card (up to 2 with different CRU bases)
- Add support for SID Master 99
- Add support for FORTi Sound card
- Add support for Nouspikel IDE interface
- Add support for Western Horizon Technologies SCSI host adapter
- Add support for Nouspikel USB/Smaertmedia card
- Add support for Hexbus system - Hexbus peripheral interface and HX5012 Hexbus floppy drive
- Review Module Library support via alternative GROM bases (MAME -gromport multi)
- Grommy2: run the real firmware (a Cortex-M0+ core and the STM32G0 peripherals it uses: GPIO, EXTI, NVIC, SysTick, FLASH, RCC, USART1) from `grommy2-*.bin` in the ROMs folder, in place of the Swift model (`docs/grommy2.md`). Gives commands 06/07 and exact 1.0.20 behavior
- StrangeCart: run the real firmware (LPC54114: Cortex-M4F + M0+) for StrangeBASIC and the ARM demos, in place of the Swift model (`docs/strangecart.md`)
- Assembly symbol loading: load symbol file to show labels instead of addresses in disassembly listings and breakpoint addresses.
- GPL symbol loading: load an xga99 listing or symbol file so the GROM Explorer's GPL disassembly, the GPL Explorer and GPL PC breakpoints show labels instead of bare GROM addresses.
- Add support to emulate the Geneve 9640 (TMS9995 + V9938) (with or without GenMod + 2MB MEMEX card)
- Horizon RAMdisk: Phoenix split, Geneve mode and the hide switch (`docs/memory-cards.md`)
- P-Code card: import, rename and delete files on p-System volumes in the Disk Explorer (the catalog is read-only)
