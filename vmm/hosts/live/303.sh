echo "the same without the VM kept open"
./hvstress 1000 vcpu && ./hvstress 200 run touch kick smp
