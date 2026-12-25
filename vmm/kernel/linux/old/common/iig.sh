#!/bin/bash
# PureDarwin's open iig, and what Apple's does besides: a method that overrides one with INVOKEREPLY gets the message as well, and from
# macOS 14 on the message is in rpc.kernelContent.
"@TOOLS@/iig" "$@" || exit 1
while [ $# -gt 0 ] && [ "$1" != -- ]; do
	case $1 in --header) header=$2 ;; --impl) impl=$2 ;; esac
	shift
done
sed -i 's/^#define IO\(Interrupt\|DataQueue\|ServiceNotification\)DispatchSource_CheckForWork_Args \\$/&\n        const IORPC rpc, \\/' "$header"
case @SDK@ in 1[4-9].*) sed -i 's/IORPCMessageFromMach(rpc.message, false)/rpc.kernelContent/' "$impl" ;; esac
