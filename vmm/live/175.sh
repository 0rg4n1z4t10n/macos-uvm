#now
# Which of dyld's steps fails on the library cache with its signature in two parts, asked of the host's own kernel: no VM.
W=$GITHUB_WORKSPACE; sw_vers -productVersion; make -C "$W/vmm/guest" build/signed > /dev/null; cp "$W/vmm/guest/build/signed" signed-host
for i in hfsall hfslater; do
  d=$(hdiutil attach -nobrowse -noverify -nomount -readonly -imagekey diskimage-class=CRawDiskImage $i/disk.img | awk '/HFS/ {print $1; exit}'); mkdir -p mnts
  sudo mount -t hfs -o nobrowse,rdonly "$d" "$PWD/mnts"; f=mnts/System/Library/dyld/dyld_shared_cache_x86_64; ls -l $f*
  for x in $f $f.01; do rm -f copy; cp $x copy; echo "$i $x"; ./signed-host -a copy; done
  codesign -dvvv --file-list - copy 2>&1 | head -5; sudo umount "$PWD/mnts"; hdiutil detach "$d" > /dev/null
done
sudo log show --last 1m --predicate 'sender == "AppleMobileFileIntegrity" OR eventMessage CONTAINS "code signature"' 2> /dev/null | cut -c1-220 | tail -8
