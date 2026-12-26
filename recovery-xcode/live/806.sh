#now
# On the Mac: where devicectl leads, and what altool reads at its start that Xcode's disk may lack.
x=$(readlink -f /Applications/Xcode.app)/Contents; ls -l "$x/Developer/usr/bin/devicectl"; readlink -f "$x/Developer/usr/bin/devicectl"
a=$x/SharedFrameworks/ContentDeliveryServices.framework; find "$a" -maxdepth 5 | head -40; find "$a" -name "*.properties" | head
strings -a "$x"/SharedFrameworks/ContentDeliveryServices.framework/Versions/A/ContentDeliveryServices 2> /dev/null | grep -i "properties\|itms" | head -12
