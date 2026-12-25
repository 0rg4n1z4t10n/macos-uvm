CFLAGS ?= -O2
CFLAGS += -std=gnu11 -Wall -Wextra
build/hostfs: hostfs.c hostfs.h
	@mkdir -p build
	$(CC) $(CFLAGS) -pthread -o $@ hostfs.c
# The second has so many unused catalog nodes that the list of them needs nodes of its own, as with 1.5 million files.
test: build/hostfs
	python3 test_hostfs.py build/hostfs && python3 test_base_spec.py build/hostfs && python3 test_secure_spec.py build/hostfs && ./test_recipe.sh
	$(CC) $(CFLAGS) -DSPARE_NODES=150000 -pthread -o build/hostfs-many hostfs.c
	python3 test_hostfs.py build/hostfs-many
clean: ; rm -rf build
.PHONY: test clean
