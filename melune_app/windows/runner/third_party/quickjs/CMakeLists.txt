cmake_minimum_required(VERSION 3.14)
project(quickjs LANGUAGES C)

include(CheckCCompilerFlag)

add_library(quickjs STATIC
  "dtoa.c"
  "libregexp.c"
  "libunicode.c"
  "quickjs.c"
)

set_target_properties(quickjs PROPERTIES
  C_STANDARD 11
  C_STANDARD_REQUIRED ON
  C_EXTENSIONS ON
)

target_compile_definitions(quickjs PRIVATE
  QUICKJS_NG_BUILD
  _GNU_SOURCE
)

if(WIN32)
  target_compile_definitions(quickjs PRIVATE
    WIN32_LEAN_AND_MEAN
    _WIN32_WINNT=0x0601
    _CRT_SECURE_NO_WARNINGS
    _CRT_NONSTDC_NO_DEPRECATE
  )
endif()

if(MSVC)
  check_c_compiler_flag("/experimental:c11atomics" QJS_HAS_C11_ATOMICS)
  if(QJS_HAS_C11_ATOMICS)
    target_compile_options(quickjs PRIVATE /experimental:c11atomics)
  endif()
  target_compile_options(quickjs PRIVATE
    /utf-8
    /wd4018
    /wd4061
    /wd4100
    /wd4200
    /wd4242
    /wd4244
    /wd4245
    /wd4267
    /wd4388
    /wd4389
    /wd4456
    /wd4457
    /wd4710
    /wd4711
    /wd4820
    /wd4996
    /wd5045
  )
endif()

target_include_directories(quickjs PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}")
