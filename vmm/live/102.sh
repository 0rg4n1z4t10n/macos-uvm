# Apple's launchd: its boot task list (names, programs, flags only) and hints for the hand-over.
d=$(hdiutil attach -nobrowse -noverify -nomount -readonly -imagekey diskimage-class=CRawDiskImage vm/BaseSystem.cdr | awk 'NR==1 {print $1}')
v=$(python3 "$GITHUB_WORKSPACE/vmm/recovery/volumes.py" "$d" | awk -F'\t' '$2 ~ /Base System/ {print $1}')
sudo mkdir -p /tmp/bs && sudo mount -t apfs -o rdonly "/dev/$v" /tmp/bs; s=/tmp/bs
launchctl plist __TEXT,__config $s/sbin/launchd > /tmp/config.txt 2>&1; wc /tmp/config.txt
grep -v -E '^\s*[{}]' /tmp/config.txt | cut -c1-150 | head -400
echo "== strings"; strings -a $s/sbin/launchd | grep -iE 'USERSPACE_REBOOT|unsecure_cache|launchd_[a-z_]+=?|boot-task|ondemand|rc\.server|bootarg' | sort -u | head -60
echo "== sizes"; sudo du -sh $s/System/Library/Templates/Data; sudo find $s/System/Library/Templates/Data | wc -l
file $s/sbin/mount_tmpfs; ls $s/usr/sbin/sshd $s/usr/libexec/sshd* $s/usr/bin/dig $s/usr/bin/host $s/usr/bin/md5 $s/sbin/md5 $s/usr/bin/cksum $s/bin/dd $s/bin/stty $s/usr/libexec/sftp-server
sudo umount /tmp/bs; hdiutil detach "$d"
