# libakkharawhisper.so: whisper.cpp (static) and the few calls Dictation.kt makes. Built by ../build-whisper.sh.
cmake_minimum_required(VERSION 3.22)
project(akkharawhisper C CXX)
set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(WHISPER_BUILD_TESTS OFF CACHE BOOL "")
set(WHISPER_BUILD_EXAMPLES OFF CACHE BOOL "")
set(GGML_OPENMP OFF CACHE BOOL "")
set(GGML_NATIVE OFF CACHE BOOL "")
# Every arm64 phone since 2018: half-precision and dot product, much faster than the plain baseline.
set(GGML_CPU_ARM_ARCH "armv8.2-a+fp16+dotprod" CACHE STRING "")
add_subdirectory(${WHISPER_CPP} whisper.cpp)
add_library(akkharawhisper SHARED jni.c)
target_link_libraries(akkharawhisper whisper)
