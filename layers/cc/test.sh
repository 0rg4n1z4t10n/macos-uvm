#!/bin/bash
. "$(dirname "$0")/../tools/lib.sh"
check version cc --version
cat > a.c <<'C'
#include <stdio.h>
#include <pthread.h>
#include <math.h>
#include <sys/stat.h>
static void *f(void *p) { *(double *)p = sqrt(1764); return 0; }
int main(void) { pthread_t t; double d = 0; struct stat s; pthread_create(&t, 0, f, &d); pthread_join(t, 0); printf("%g %d\n", d, stat("/bin/sh", &s)); return 0; }
C
check c cc -O2 -Wall -o a a.c -lpthread -lm
same run-c "42 0" ./a
cat > b.cpp <<'C'
#include <algorithm>
#include <iostream>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>
int main() {
  std::vector<std::string> v{"c", "a", "b"};
  std::thread([&] { std::sort(v.begin(), v.end()); }).join();
  try { throw std::runtime_error(v[0] + v[1] + v[2]); } catch (const std::exception &e) { std::cout << e.what() << "\n"; }
}
C
check c++ c++ -std=c++17 -O2 -o b b.cpp -lpthread
same run-c++ abc ./b
echo 'int twice(int x) { return 2 * x; }' > l.c
echo '#include <stdio.h>
int twice(int); int main(void) { printf("%d\n", twice(21)); return 0; }' > m.c
check object cc -c -fPIC -o l.o l.c
check archive ar rcs libl.a l.o
check static cc -o s m.c -L. -ll
same run-static 42 ./s
check shared cc -shared -o libd.so l.o
check link-shared cc -o d m.c ./libd.so
same run-shared 42 ./d
if [ "$(uname)" = Darwin ]; then
  echo 'extern void *CFStringCreateWithCString(void *, const char *, unsigned); extern long CFStringGetLength(void *);
  #include <stdio.h>
  int main(void) { printf("%ld\n", CFStringGetLength(CFStringCreateWithCString(0, "abcd", 0x08000100))); return 0; }' > cf.c
  check framework cc -o cf cf.c -framework CoreFoundation
  same run-framework 4 ./cf
  echo 'extern int no_such_function(void); int main(void) { return no_such_function(); }' > no.c
  check refuses-missing bash -c '! cc -o no no.c -framework CoreFoundation && [ ! -e no ]'
fi
finish
