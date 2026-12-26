package forwarder

import (
	"net"
	"os"
	"sync"
	"time"

	"gvisor.dev/gvisor/pkg/tcpip"
)

// What a VM reaches through gvproxy, as macos-uvm builds it: the internet, but nothing on the Mac, on the networks the
// Mac sits on, or on any address that isn't routed on the internet. The check is on the address a connection or packet
// finally goes to, after gvproxy's own address translation. UVM_NET_LOCAL=1, set by the person who starts the VM,
// lifts it.
var allowLocal = os.Getenv("UVM_NET_LOCAL") == "1"

var refusedNets = func() []*net.IPNet {
	var nets []*net.IPNet
	for _, cidr := range []string{
		"0.0.0.0/8", "10.0.0.0/8", "100.64.0.0/10", "127.0.0.0/8", "169.254.0.0/16", "172.16.0.0/12", "192.0.0.0/24",
		"192.168.0.0/16", "198.18.0.0/15", "224.0.0.0/4", "240.0.0.0/4",
		"::/128", "::1/128", "64:ff9b::/96", "64:ff9b:1::/48", "2002::/16", "fc00::/7", "fe80::/10", "ff00::/8",
	} {
		_, n, _ := net.ParseCIDR(cidr)
		nets = append(nets, n)
	}
	return nets
}()

var own struct {
	sync.Mutex
	at    time.Time
	addrs []net.IP
}

// ownAddresses are the Mac's own addresses, public ones too, read again at most once a second.
func ownAddresses() []net.IP {
	own.Lock()
	defer own.Unlock()
	if time.Since(own.at) > time.Second {
		own.addrs = own.addrs[:0]
		if list, err := net.InterfaceAddrs(); err == nil {
			for _, a := range list {
				if n, ok := a.(*net.IPNet); ok {
					own.addrs = append(own.addrs, n.IP)
				}
			}
		}
		own.at = time.Now()
	}
	return own.addrs
}

// Refused says whether the VM may not reach a.
func Refused(a tcpip.Address) bool {
	return refusedIP(net.IP(a.AsSlice()), allowLocal)
}

func refusedIP(ip net.IP, allow bool) bool {
	if allow {
		return false
	}
	if ip == nil {
		return true
	}
	if v4 := ip.To4(); v4 != nil {
		ip = v4
	}
	for _, n := range refusedNets {
		if n.Contains(ip) {
			return true
		}
	}
	for _, mine := range ownAddresses() {
		if mine.Equal(ip) {
			return true
		}
	}
	return false
}
