#!/bin/bash
. "$(dirname "$0")/../tools/lib.sh"
check version cmake --version
check ninja-version ninja --version
printf 'message(STATUS "sum")\nmath(EXPR x "6*7")\nfile(SHA256 "${CMAKE_CURRENT_LIST_FILE}" h)\nmessage("${x}")\n' > s.cmake
check script cmake -P s.cmake
mkdir -p plain && printf 'cmake_minimum_required(VERSION 3.20)\nproject(p NONE)\nadd_custom_target(t ALL COMMAND ${CMAKE_COMMAND} -E echo built)\n' > plain/CMakeLists.txt
check configure cmake -G Ninja -S plain -B plain/b
check build cmake --build plain/b
check archive cmake -E tar cJf a.tar.xz s.cmake
if command -v cc > /dev/null; then
  mkdir -p c && cd c
  printf '#include <vector>\n#include <numeric>\n#include <iostream>\nint main() { std::vector<int> v(10, 7); std::cout << std::accumulate(v.begin(), v.end(), 0) << "\\n"; }\n' > m.cpp
  printf 'cmake_minimum_required(VERSION 3.20)\nproject(c CXX)\nenable_testing()\nadd_executable(m m.cpp)\nadd_test(NAME m COMMAND m)\n' > CMakeLists.txt
  check configure-c++ cmake -G Ninja -S . -B b
  check build-c++ cmake --build b
  same run 70 b/m
  check ctest ctest --test-dir b
else
  echo "SKIP c++: no C compiler (needs the clt layer)"
fi
finish
