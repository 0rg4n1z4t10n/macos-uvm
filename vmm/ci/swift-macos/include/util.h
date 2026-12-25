// Pseudo terminals, written from macOS's manual pages.
#pragma once
#include <sys/ioctl.h>
#include <sys/types.h>
#include <termios.h>

int openpty(int *primary, int *replica, char *name, struct termios *settings, struct winsize *size);
int login_tty(int fd);
pid_t forkpty(int *primary, char *name, struct termios *settings, struct winsize *size);
