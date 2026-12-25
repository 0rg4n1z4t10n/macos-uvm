#!/bin/bash
# PureDarwin's open iig, plus one thing that Apple's does and the kernel's source relies on: a method that overrides one with
# INVOKEREPLY gets the message as well.
"@TOOLS@/bin/iig" "$@" || exit 1
while [ $# -gt 0 ] && [ "$1" != --header ]; do shift; done
exec sed -i 's/^#define IO\(Interrupt\|DataQueue\|ServiceNotification\)DispatchSource_CheckForWork_Args \\$/&\n        const IORPC rpc, \\/' "$2"
