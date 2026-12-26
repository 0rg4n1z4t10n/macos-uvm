# The base with its version number and a security session for commands, then the browsers' layers, without any of Apple's services.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare basics node playwright firefox chrome || exit 1
start plain || exit 1
inside 'sysctl kern.osproductversion; perl -e "\$b = \"\\0\" x 48; print \"getaudit \", syscall(357, \$b, 48), \" session \", unpack(\"x36 l\", \$b), \"\\n\""; dmesg | tail -5'
stop
round web basics node playwright
start web2 basics node playwright && { inside 'NODE_OPTIONS= node -e "process.title = \"abc\"; console.log(process.title, process.version)"'; stop; }
round browsers basics firefox chrome
summary
