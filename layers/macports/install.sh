#!/bin/bash
set -euo pipefail
cd "$UVM_DATA"
mkdir -p local bin; tar -xf files/local.tar -C local
rm -rf files local/share/man
conf=local/etc/macports
[ -f $conf/macports.conf ] || cp $conf/macports.conf.default $conf/macports.conf
chmod u+w $conf $conf/*
# MacPorts looks for programs only there, and takes no ready-made package without bzip2.
printf 'macportsuser root\nsandbox_enable no\nstartupitem_install no\nbinpath /opt/local/bin:/opt/local/sbin:/bin:/sbin:/usr/bin:/usr/sbin:/Volumes/basics/bin\n' >> $conf/macports.conf
echo 'https://distfiles.macports.org/ports.tar.gz [default]' > $conf/sources.conf
mv setup.sh bin/macports-setup; chmod 755 bin/macports-setup
printf '#!/bin/bash\nexec /opt/local/bin/port "$@"\n' > bin/port; chmod 755 bin/port
echo 'export PATH=/opt/local/bin:/opt/local/sbin:$PATH' > env.sh
