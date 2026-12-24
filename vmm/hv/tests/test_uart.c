/*
 * uart_emul.c on standard input and output, with mevent.c behind it.
 */
#include "check.h"
#include <fcntl.h>
#include <stdint.h>
#include <pthread.h>
#include <time.h>
#include <string.h>
#include <unistd.h>
#include <xhyve/mevent.h>
#include <xhyve/uart_emul.h>
#include <xhyve/support/ns16550.h>

static struct uart_softc *com;
static int in[2], out[2];

void log_init(void) { }
void log_put(uint8_t c) { (void)c; }
static void line(void *arg) { (void)arg; }
static void *dispatch(void *arg) { (void)arg; mevent_dispatch(); return (NULL); }

static void
test_output(void)
{
	char buf[64] = "";

	uart_write(com, REG_FCR, FCR_ENABLE | FCR_RCV_RST | FCR_XMT_RST);
	for (const char *s = "Hello"; *s; s++) {
		CHECK(uart_read(com, REG_LSR) & LSR_THRE);
		uart_write(com, REG_DATA, (uint8_t)*s);
	}
	CHECK(read(out[0], buf, sizeof(buf)) == 5 && strcmp(buf, "Hello") == 0);
}

/* More than the FIFO holds, read as fast as it comes. */
static void
test_input(void)
{
	char sent[1000], got[sizeof(sent)];
	double end = now_s() + 5;
	size_t n = 0;

	for (size_t i = 0; i < sizeof(sent); i++)
		sent[i] = (char)i;
	CHECK(write(in[1], sent, sizeof(sent)) == sizeof(sent));
	while (n < sizeof(sent)) {
		if (uart_read(com, REG_LSR) & LSR_RXRDY)
			got[n++] = (char)uart_read(com, REG_DATA);
		CHECK(now_s() < end);
	}
	CHECK(memcmp(got, sent, sizeof(sent)) == 0);
	usleep(10000);
	CHECK((uart_read(com, REG_LSR) & LSR_RXRDY) == 0);
}

static void
test_input_ends(void)
{
	clock_t cpu;

	CHECK(write(in[1], "z", 1) == 1);
	close(in[1]);
	usleep(20000);
	cpu = clock();
	usleep(200000);
	CHECK((double)(clock() - cpu) / CLOCKS_PER_SEC < 0.05);
	CHECK((uart_read(com, REG_LSR) & LSR_RXRDY) != 0);
	CHECK(uart_read(com, REG_DATA) == 'z');
	uart_write(com, REG_FCR, 0);
	cpu = clock();
	usleep(200000);
	CHECK((double)(clock() - cpu) / CLOCKS_PER_SEC < 0.05);
	test_output();
}

int
main(void)
{
	pthread_t t;
	FILE *say = fdopen(dup(1), "w");

	setvbuf(say, NULL, _IOLBF, 0);
	alarm(60);
	CHECK(pipe(in) == 0 && pipe(out) == 0);
	CHECK(dup2(in[0], 0) == 0 && dup2(out[1], 1) == 1);
	close(in[0]);
	com = uart_init(line, line, NULL);
	CHECK(uart_set_backend(com, strdup("stdio"), "com1") == 0);
	pthread_create(&t, NULL, dispatch, NULL);
	stdout = say;
	RUN(test_output());
	RUN(test_input());
	RUN(test_input_ends());
	_exit(0);
}
