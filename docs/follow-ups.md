# Possible follow-ups

- Add support for Nouspikel USB/Smaertmedia card
- TI-99/4A Hexbus interface, for the HX5102 (`docs/hx5102.md`): needs its DSR ROM
- Grommy2: run the real firmware (a Cortex-M0+ core and the STM32G0 peripherals it uses: GPIO, EXTI, NVIC, SysTick, FLASH, RCC, USART1) from `grommy2-*.bin` in the ROMs folder, in place of the Swift model (`docs/grommy2.md`). Gives commands 06/07 and exact 1.0.20 behavior
- StrangeCart: run the real firmware (LPC54114: Cortex-M4F + M0+) for StrangeBASIC and the ARM demos, in place of the Swift model (`docs/strangecart.md`)
- Quick Look for `.ARC` archives (Archiver files, also seen as `.ark`): list the members, as it does for disks. `TIArchive.swift` already reads them, and is in the `TIFilePreview` extension
