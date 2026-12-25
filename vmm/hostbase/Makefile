CFLAGS ?= -O2
CFLAGS += -std=gnu11 -Wall -Wextra
build/hostfs: hostfs.c hostfs.h
	@mkdir -p build
	$(CC) $(CFLAGS) -pthread -o $@ hostfs.c
test: build/hostfs ; python3 test_hostfs.py build/hostfs && python3 test_base_spec.py build/hostfs && python3 test_secure_spec.py build/hostfs && ./test_recipe.sh
clean: ; rm -rf build
.PHONY: test clean
