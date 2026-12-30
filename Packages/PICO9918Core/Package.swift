// swift-tools-version: 5.9
//
// visrealm's pico9918-core (MIT), the VDP engine of the PICO9918, built as a C module for the
// emulator. The sources come from the pico9918-core submodule; the files its CMake build
// generates are in include/ and generated/, made by tools/update-pico9918-core.sh.

import PackageDescription

let package = Package(
    name: "PICO9918Core",
    platforms: [.macOS("14.6")],
    products: [
        .library(name: "PICO9918Core", targets: ["PICO9918Core"]),
    ],
    targets: [
        .target(
            name: "PICO9918Core",
            path: ".",
            sources: [
                "pico9918-core/src/pico9918.c",
                "pico9918-core/src/pico9918_config.c",
                "pico9918-core/src/pico9918_debug.c",
                "pico9918-core/src/pico9918_frame.c",
                "pico9918-core/src/pico9918_palette.c",
                "pico9918-core/src/pico9918_util.c",
                "pico9918-core/src/overlay/diag.c",
                "pico9918-core/src/overlay/splash.c",
                "pico9918-core/src/gpu/gpu.c",
                "pico9918-core/src/gpu/tms9900.c",    // the portable C core, not the Pico's Thumb one
                "pico9918-core/src/v9938",
                "generated/overlay",
                "shim",
            ],
            publicHeadersPath: "include",
            cSettings: [
                // As CMake defines them (see tools/update-pico9918-core.sh)
                .define("PICO9918_ASSET_PIXEL_SIZE", to: "2"),
                .define("PICO9918_STATIC"),
                .define("PICO9918_TEXT80_8BPP", to: "1"),
                .define("PICO9918_V9938_BASE", to: "1"),
                .define("TMS9900_STEP_HOOK", to: "1"),
                // At least 16: the core's header declares pico9918_palette_lut without its __aligned(4), so
                // Intel code writes it 16 aligned bytes at a time and crashed on the Geneve (docs/geneve.md)
                .define("__aligned(n)", to: "__attribute__((aligned((n) < 16 ? 16 : (n))))"),
                .headerSearchPath("pico9918-core/src"),
                .headerSearchPath("pico9918-core/src/gpu"),
                .headerSearchPath("pico9918-core/src/platform"),
                .headerSearchPath("generated"),
            ]
        ),
    ],
    cLanguageStandard: .gnu11
)
