#pragma once
/*
 * The real one is for Mach-O. Tests find a device by its symbol (test_<name>)
 * or, for sources that walk a set, in an ELF section.
 */
#define DATA_SET(set, sym) DATA_SET_NAMED(set, sym, __COUNTER__)
#define DATA_SET_NAMED(set, sym, n) DATA_SET_BOTH(set, sym, n)
#define DATA_SET_BOTH(set, sym, n) \
	__attribute__((weak)) const void *test_##sym = &(sym); \
	static const void *const set_##n##_##sym \
	__attribute__((section("set_" #set), used)) = &(sym)
#define SET_DECLARE(set, ptype) \
	extern __attribute__((weak)) ptype *__start_set_##set[]; \
	extern __attribute__((weak)) ptype *__stop_set_##set[]
#define SET_BEGIN(set) (__start_set_##set)
#define SET_LIMIT(set) (__stop_set_##set)
#define SET_FOREACH(pvar, set) \
	for (pvar = SET_BEGIN(set); pvar < SET_LIMIT(set); pvar++)
