// 3.2.42: guardian del build optimizado de whisper.cpp (letras offline).
// whisper-rs-sys compilaba sin /O2 con MSVC; el include de CMake lo corrige
// solo en Windows x64 y los hilos dejan de ser 2 fijos.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _read(List<String> parts) =>
    File(parts.join(Platform.pathSeparator)).readAsStringSync();

void main() {
  test('cargo [env] apunta al include de CMake (raiz, para cargokit)', () {
    final String cfg = _read(<String>['.cargo', 'config.toml']);
    expect(cfg, contains('[env]'));
    expect(cfg, contains('CMAKE_PROJECT_INCLUDE'));
    expect(cfg, contains('rust/cmake/gmx_whisper_opt.cmake'));
    expect(cfg, contains('relative = true'));
  });

  test('el include solo actua con MSVC x64 y fija /O2 + AVX2 sin NATIVE', () {
    final String cm = _read(<String>['rust', 'cmake', 'gmx_whisper_opt.cmake']);
    expect(cm, contains('if(MSVC'));
    expect(cm, contains('NOT CMAKE_C_COMPILER_ID STREQUAL "Clang"'));
    expect(cm, contains('CMAKE_SIZEOF_VOID_P EQUAL 8'));
    expect(cm, contains('/O2 /Ob2 /DNDEBUG'));
    expect(cm, contains('set(GGML_NATIVE OFF CACHE BOOL "gmx" FORCE)'));
    expect(cm, contains('set(GGML_AVX2 ON CACHE BOOL "gmx" FORCE)'));
    expect(cm, contains('set(GGML_AVX512 OFF CACHE BOOL "gmx" FORCE)'));
    expect(cm, contains(r'$ENV{GMX_WHISPER_SIMD}'));
  });

  test('hilos min(4, logicos/2) y guardia de CPU sin AVX2', () {
    final String rs = _read(<String>['rust', 'src', 'api', 'whisper_lrc.rs']);
    expect(rs, isNot(contains('set_n_threads(2)')));
    expect(rs, contains('params.set_n_threads(whisper_threads());'));
    expect(rs, contains('(logical / 2).clamp(1, 4)'));
    expect(rs, contains('is_x86_feature_detected!("avx2")'));
    expect(rs, contains('whisper_cpu_sin_avx2'));
  });

  test('modelo predeterminado sigue en base q5_1 (small medido 4.8x)', () {
    final String k = _read(<String>['lib', 'services', 'karaoke_engine.dart']);
    expect(k, contains("whisperModelFile = 'ggml-base-q5_1.bin'"));
  });
}