cmake_minimum_required(VERSION 3.22)
project(NavigationJPEG LANGUAGES C CXX)

if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE Release CACHE STRING "Build type" FORCE)
endif()

set(CMAKE_C_STANDARD 99)
set(CMAKE_C_STANDARD_REQUIRED ON)
set(CMAKE_C_EXTENSIONS OFF)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

set(NAV_TURBO_SOURCES
    turbo/jcapimin.c
    turbo/jcapistd.c
    turbo/jccoefct.c
    turbo/jccolor.c
    turbo/jcdctmgr.c
    turbo/jchuff.c
    turbo/jcinit.c
    turbo/jcmainct.c
    turbo/jcmarker.c
    turbo/jcmaster.c
    turbo/jcomapi.c
    turbo/jcparam.c
    turbo/jcphuff.c
    turbo/jcprepct.c
    turbo/jcsample.c
    turbo/jerror.c
    turbo/jfdctflt.c
    turbo/jfdctfst.c
    turbo/jfdctint.c
    turbo/jmemmgr.c
    turbo/jmemnobs.c
    turbo/jsimd_none.c
    turbo/jutils.c
)

set(NAV_MOZ_SOURCES
    moz/jcapimin.c
    moz/jcapistd.c
    moz/jccoefct.c
    moz/jccolor.c
    moz/jcdctmgr.c
    moz/jcext.c
    moz/jchuff.c
    moz/jcinit.c
    moz/jcmainct.c
    moz/jcmarker.c
    moz/jcmaster.c
    moz/jcomapi.c
    moz/jcparam.c
    moz/jcphuff.c
    moz/jcprepct.c
    moz/jcsample.c
    moz/jdatadst.c
    moz/jerror.c
    moz/jfdctflt.c
    moz/jfdctfst.c
    moz/jfdctint.c
    moz/jmemmgr.c
    moz/jmemnobs.c
    moz/jsimd_none.c
    moz/jutils.c
)

set(NAV_SJPEG_SOURCES
    sjpeg/api.cc
    sjpeg/bit_writer.cc
    sjpeg/colors_rgb.cc
    sjpeg/dichotomy.cc
    sjpeg/enc.cc
    sjpeg/encoders.cc
    sjpeg/enc_parallel.cc
    sjpeg/entropy.cc
    sjpeg/fdct.cc
    sjpeg/headers.cc
    sjpeg/histogram.cc
    sjpeg/jpeg_tools.cc
    sjpeg/quantize.cc
    sjpeg/score_175.cc
    sjpeg/yuv_convert.cc
)

set(NAV_ADAPTER_SOURCES
    adapters/TurboEncoder.cpp
    adapters/MozEncoder.cpp
    adapters/SjpegEncoder.cpp
)

set(NAV_SOURCES
    NavigationJPEG.cc
    ${NAV_ADAPTER_SOURCES}
    ${NAV_TURBO_SOURCES}
    ${NAV_MOZ_SOURCES}
    ${NAV_SJPEG_SOURCES}
)

if(ANDROID)
    list(APPEND NAV_SOURCES AndroidJPEG.cc)
endif()

add_library(navigationjpeg SHARED ${NAV_SOURCES})

target_include_directories(navigationjpeg PRIVATE
    "${CMAKE_CURRENT_SOURCE_DIR}/include"
)

target_compile_definitions(navigationjpeg PRIVATE
    CW_NAVIGATION_JPEG_BUILD
    SJPEG_NO_PROGRESSIVE
    SJPEG_NO_MULTITHREADING
    SJPEG_NO_METADATA
    SJPEG_NO_SEARCH
    SJPEG_NO_RISKINESS
)

if(MSVC)
    target_compile_definitions(navigationjpeg PRIVATE _CRT_SECURE_NO_WARNINGS)
else()
    target_compile_options(navigationjpeg PRIVATE
        $<$<COMPILE_LANGUAGE:C>:-fvisibility=hidden>
        $<$<COMPILE_LANGUAGE:CXX>:-fvisibility=hidden>
        $<$<COMPILE_LANGUAGE:CXX>:-fvisibility-inlines-hidden>
    )
endif()

if(ANDROID)
    target_link_libraries(navigationjpeg PRIVATE jnigraphics log)
    target_link_options(navigationjpeg PRIVATE
        "-Wl,-z,max-page-size=16384"
        "-Wl,--exclude-libs,ALL"
    )
endif()
