package forwarder

import (
	"net"
	"testing"

	"gvisor.dev/gvisor/pkg/tcpip"
)

func TestRefused(t *testing.T) {
	for _, s := range []string{
		"127.0.0.1", "127.8.9.10", "10.1.2.3", "172.16.0.1", "172.31.255.254", "192.168.1.1", "169.254.169.254",
		"100.64.0.1", "100.127.255.254", "224.0.0.251", "239.255.255.250", "255.255.255.255", "0.0.0.0", "240.0.0.1",
		"::1", "::", "fe80::1", "fd00::1", "fc12::3", "ff02::1", "::ffff:10.0.0.1", "::ffff:127.0.0.1",
		"64:ff9b::a00:1", "2002:a00:1::1",
	} {
		if !refusedIP(net.ParseIP(s), false) {
			t.Errorf("%s is reachable", s)
		}
		if refusedIP(net.ParseIP(s), true) {
			t.Errorf("%s is refused with UVM_NET_LOCAL=1", s)
		}
	}
	for _, s := range []string{"140.82.112.3", "1.1.1.1", "8.8.8.8", "100.128.0.1", "172.32.0.1", "2606:4700::1111", "::ffff:1.1.1.1"} {
		if refusedIP(net.ParseIP(s), false) {
			t.Errorf("%s is refused", s)
		}
	}
	list, err := net.InterfaceAddrs()
	if err != nil {
		t.Fatal(err)
	}
	for _, a := range list {
		if n, ok := a.(*net.IPNet); ok && !refusedIP(n.IP, false) {
			t.Errorf("this machine's own address %s is reachable", n.IP)
		}
	}
	if !Refused(tcpip.AddrFromSlice(net.ParseIP("192.168.1.1").To4())) {
		t.Error("Refused takes a tcpip.Address of 4 bytes")
	}
}
