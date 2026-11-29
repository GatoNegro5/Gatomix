# 3.2.42: whisper.cpp optimizado en Windows x64 con MSVC.
# CMake lo incluye al final de cada project() (CMAKE_PROJECT_INCLUDE, desde
# .cargo/config.toml de la raiz). Solo cambia flags de compilacion: la salida
# de whisper es la misma (medido: 170/170 palabras, 0 ms de diferencia).
#
# - /O2 /Ob2: cmake-rs deja CMAKE_<LANG>_FLAGS_RELEASE sin optimizacion.
# - GGML_NATIVE OFF: con MSVC, NATIVE prueba la CPU del equipo que compila
#   (FindSIMD); en el CI eso podria dejar AVX512 y romper en otra PC.
# - SIMD fijo: AVX2+FMA+F16C (Haswell 2013 en adelante). Escape:
#   GMX_WHISPER_SIMD=AVX o SSE42 en el entorno del build.
if(GMX_WHISPER_OPT_DONE)
  return()
endif()
set(GMX_WHISPER_OPT_DONE ON)

if(MSVC
   AND NOT CMAKE_C_COMPILER_ID STREQUAL "Clang"
   AND CMAKE_SIZEOF_VOID_P EQUAL 8
   AND CMAKE_SYSTEM_PROCESSOR MATCHES "^(AMD64|amd64|x86_64|X86_64)$")
  string(APPEND CMAKE_C_FLAGS_RELEASE " /O2 /Ob2 /DNDEBUG")
  string(APPEND CMAKE_CXX_FLAGS_RELEASE " /O2 /Ob2 /DNDEBUG")
  set(GGML_NATIVE OFF CACHE BOOL "gmx" FORCE)
  set(_gmx_simd "$ENV{GMX_WHISPER_SIMD}")
  if(_gmx_simd STREQUAL "")
    set(_gmx_simd "AVX2")
  endif()
  set(GGML_AVX512 OFF CACHE BOOL "gmx" FORCE)
  set(GGML_AVX_VNNI OFF CACHE BOOL "gmx" FORCE)
  if(_gmx_simd STREQUAL "AVX2")
    set(GGML_AVX ON CACHE BOOL "gmx" FORCE)
    set(GGML_AVX2 ON CACHE BOOL "gmx" FORCE)
    set(GGML_FMA ON CACHE BOOL "gmx" FORCE)
    set(GGML_F16C ON CACHE BOOL "gmx" FORCE)
    set(GGML_BMI2 ON CACHE BOOL "gmx" FORCE)
  elseif(_gmx_simd STREQUAL "AVX")
    set(GGML_AVX ON CACHE BOOL "gmx" FORCE)
    set(GGML_AVX2 OFF CACHE BOOL "gmx" FORCE)
    set(GGML_FMA OFF CACHE BOOL "gmx" FORCE)
    set(GGML_F16C OFF CACHE BOOL "gmx" FORCE)
    set(GGML_BMI2 OFF CACHE BOOL "gmx" FORCE)
  else()
    set(GGML_AVX OFF CACHE BOOL "gmx" FORCE)
    set(GGML_AVX2 OFF CACHE BOOL "gmx" FORCE)
    set(GGML_FMA OFF CACHE BOOL "gmx" FORCE)
    set(GGML_F16C OFF CACHE BOOL "gmx" FORCE)
    set(GGML_BMI2 OFF CACHE BOOL "gmx" FORCE)
    set(GGML_SSE42 ON CACHE BOOL "gmx" FORCE)
  endif()
  message(STATUS "GMX whisper opt: /O2 /Ob2, SIMD=${_gmx_simd}, NATIVE=OFF")
endif()