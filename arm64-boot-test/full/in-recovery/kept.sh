cd /
U=$(ls -d private/var/folders/24/* | head -1)
Z=private/var/folders/zz
R=$Z/zyxvpxvq6csfxvn_n0000000000000
W=$(ls -d $Z/*b000002r | head -1)
{
	ls -d $U/0/com.apple.LaunchServices.dv $R/0/com.apple.LaunchServices.dv
	ls -d $U/C/com.apple.iconservices $U/C/com.apple.FontRegistry $U/C/com.apple.IntlDataCache* $R/C/com.apple.iconservices $R/C/com.apple.FontRegistry
	find $U/C $W/C $R/C/com.apple.iconservicesagent -type d \( -name com.apple.metal -o -name com.apple.metalfe \)
} > /private/tmp/kept.list 2> /dev/null
while read x; do while [ $x != private/var/folders ]; do x=${x%/*}; echo $x; done; done < /private/tmp/kept.list | sort -u | grep folders/ > /private/tmp/kept.folders
tar cf /private/tmp/kept.tar --no-recursion -T /private/tmp/kept.folders
tar rf /private/tmp/kept.tar -T /private/tmp/kept.list
[ -s /private/tmp/kept.tar ]
