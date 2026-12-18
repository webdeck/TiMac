// swift-tools-version: 5.9
//
// libresidfp (GPL-2.0-or-later), the reSIDfp SID emulation that MAME and VICE use, built for the
// SID Master 99 card. The sources come from the libresidfp submodule; the two headers its configure
// generates are in generated/, made by tools/update-residfp.sh. shim/ gives Swift a C interface.

import PackageDescription

let package = Package(
    name: "ReSIDfp",
    platforms: [.macOS("14.6")],
    products: [
        .library(name: "ReSIDfp", targets: ["ReSIDfp"]),
    ],
    targets: [
        .target(
            name: "ReSIDfp",
            path: ".",
            sources: [
                "libresidfp/src/Dac.cpp",
                "libresidfp/src/EnvelopeGenerator.cpp",
                "libresidfp/src/ExternalFilter.cpp",
                "libresidfp/src/Filter.cpp",
                "libresidfp/src/Filter6581.cpp",
                "libresidfp/src/Filter8580.cpp",
                "libresidfp/src/FilterModelConfig.cpp",
                "libresidfp/src/FilterModelConfig6581.cpp",
                "libresidfp/src/FilterModelConfig8580.cpp",
                "libresidfp/src/Integrator6581.cpp",
                "libresidfp/src/Integrator8580.cpp",
                "libresidfp/src/OpAmp.cpp",
                "libresidfp/src/SID.cpp",
                "libresidfp/src/Spline.cpp",
                "libresidfp/src/State.cpp",
                "libresidfp/src/WaveformCalculator.cpp",
                "libresidfp/src/WaveformGenerator.cpp",
                "libresidfp/src/resample/SincResampler.cpp",
                "libresidfp/src/version.cc",
                "libresidfp/src/residfp/residfp.cpp",
                "shim/residfp_shim.cpp",
            ],
            publicHeadersPath: "include",
            cxxSettings: [
                .headerSearchPath("libresidfp/src"),
                .headerSearchPath("libresidfp/src/residfp"),
                .headerSearchPath("generated"),
                .define("NDEBUG"),
            ]
        ),
    ],
    cxxLanguageStandard: .cxx20
)
