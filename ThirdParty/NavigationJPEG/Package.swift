// swift-tools-version: 5.9
import PackageDescription

let turboSources = [
    "turbo/jcapimin.c", "turbo/jcapistd.c", "turbo/jccoefct.c",
    "turbo/jccolor.c", "turbo/jcdctmgr.c", "turbo/jchuff.c",
    "turbo/jcinit.c", "turbo/jcmainct.c", "turbo/jcmarker.c",
    "turbo/jcmaster.c", "turbo/jcomapi.c", "turbo/jcparam.c",
    "turbo/jcphuff.c", "turbo/jcprepct.c", "turbo/jcsample.c",
    "turbo/jerror.c", "turbo/jfdctflt.c", "turbo/jfdctfst.c",
    "turbo/jfdctint.c", "turbo/jmemmgr.c", "turbo/jmemnobs.c",
    "turbo/jsimd_none.c", "turbo/jutils.c",
]

let mozSources = [
    "moz/jcapimin.c", "moz/jcapistd.c", "moz/jccoefct.c",
    "moz/jccolor.c", "moz/jcdctmgr.c", "moz/jcext.c", "moz/jchuff.c",
    "moz/jcinit.c", "moz/jcmainct.c", "moz/jcmarker.c", "moz/jcmaster.c",
    "moz/jcomapi.c", "moz/jcparam.c", "moz/jcphuff.c", "moz/jcprepct.c",
    "moz/jcsample.c", "moz/jdatadst.c", "moz/jerror.c", "moz/jfdctflt.c",
    "moz/jfdctfst.c", "moz/jfdctint.c", "moz/jmemmgr.c", "moz/jmemnobs.c",
    "moz/jsimd_none.c", "moz/jutils.c",
]

let sjpegSources = [
    "sjpeg/api.cc", "sjpeg/bit_writer.cc", "sjpeg/colors_rgb.cc",
    "sjpeg/dichotomy.cc", "sjpeg/enc.cc", "sjpeg/encoders.cc",
    "sjpeg/enc_parallel.cc", "sjpeg/entropy.cc", "sjpeg/fdct.cc",
    "sjpeg/headers.cc", "sjpeg/histogram.cc", "sjpeg/jpeg_tools.cc",
    "sjpeg/quantize.cc", "sjpeg/score_175.cc", "sjpeg/yuv_convert.cc",
]

let adapterSources = [
    "adapters/TurboEncoder.cpp",
    "adapters/MozEncoder.cpp",
    "adapters/SjpegEncoder.cpp",
]

let package = Package(
    name: "NavigationJPEG",
    platforms: [.iOS(.v16)],
    products: [
        .library(name: "NavigationJPEG", targets: ["NavigationJPEG"]),
    ],
    targets: [
        .target(
            name: "NavigationJPEG",
            path: ".",
            exclude: [
                "AndroidJPEG.cc",
                "CMakeLists.txt",
                "turbo/jccolext.c",
                "turbo/jstdhuff.c",
                "moz/jccolext.c",
                "moz/jstdhuff.c",
            ],
            sources: ["NavigationJPEG.cc"] + adapterSources + turboSources
                + mozSources + sjpegSources,
            publicHeadersPath: "include",
            cxxSettings: [
                .define("SJPEG_NO_PROGRESSIVE"),
                .define("SJPEG_NO_MULTITHREADING"),
                .define("SJPEG_NO_METADATA"),
                .define("SJPEG_NO_SEARCH"),
                .define("SJPEG_NO_RISKINESS"),
            ]
        ),
    ],
    cLanguageStandard: .c99,
    cxxLanguageStandard: .cxx17
)
