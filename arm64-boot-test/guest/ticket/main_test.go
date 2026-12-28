package main

import (
	"bytes"
	"strings"
	"testing"
)

const made = `<?xml version="1.0"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "x"><plist version="1.0"><dict>
<key>ApChipID</key><string>0xFE00</string><key>Ap,Target</key><string>VMA2MACOSAP</string><key>UniqueBuildID</key><data>
 AAEC
 </data><key>Cryptex1,ChipID</key><string>0xFF10</string><key>Info</key><dict><key>RequestManifestProperties</key><array><string>Ap,VM</string></array><key>Ap,VM</key><string>0x01</string></dict>
<key>Manifest</key><dict><key>KernelCache</key><dict><key>Digest</key><data>AQ==</data><key>Trusted</key><true/><key>Info</key><dict><key>RestoreRequestRules</key><array>
<dict><key>Actions</key><dict><key>EPRO</key><false/></dict><key>Conditions</key><dict><key>ApRawProductionMode</key><false/></dict></dict>
<dict><key>Actions</key><dict><key>EPRO</key><true/></dict><key>Conditions</key><dict><key>ApRawProductionMode</key><true/><key>ApRequiresImage4</key><true/></dict></dict>
<dict><key>Actions</key><dict><key>EPRO</key><false/></dict><key>Conditions</key><dict><key>ApDemotionPolicyOverride</key><string>Demote</string></dict></dict></array></dict></dict>
<key>Cryptex1,SystemOS</key><dict><key>Digest</key><data>Ag==</data><key>Info</key><dict><key>RestoreRequestRules</key><array></array></dict></dict></dict></dict></plist>`

func TestRequests(t *testing.T) {
	id, err := read([]byte(made))
	if err != nil {
		t.Fatal(err)
	}
	ap, c := request(id, "ap", 1<<63+5), request(id, "cryptex1", 7)
	k := ap["KernelCache"].(dict)
	if ap["ApChipID"] != int64(0xfe00) || ap["Ap,VM"] != int64(1) || ap["Ap,Target"] != "VMA2MACOSAP" || !bytes.Equal(ap["UniqueBuildID"].([]byte), []byte{0, 1, 2}) || k["EPRO"] != true || k["Info"] != nil || ap["Cryptex1,SystemOS"] != nil {
		t.Fatalf("%v", ap)
	}
	if c["Cryptex1,ChipID"] != int64(0xff10) || c["Cryptex1,SystemOS"] == nil || c["KernelCache"] != nil || c["ApECID"] != nil {
		t.Fatalf("%v", c)
	}
	var b bytes.Buffer
	write(&b, ap)
	if !strings.Contains(b.String(), "<key>ApECID</key><integer>9223372036854775813</integer>") {
		t.Fatal(b.String())
	}
}

func TestAnswers(t *testing.T) {
	if _, said, err := answer([]byte("STATUS=94&MESSAGE=This device isn't eligible for the requested build.")); err == nil || !strings.HasPrefix(said, "STATUS=94") {
		t.Fatal(said, err)
	}
	d, _, err := answer([]byte("STATUS=0&MESSAGE=SUCCESS&REQUEST_STRING=<?xml version=\"1.0\"?><plist><dict><key>ApImg4Ticket</key><data>AQI=</data></dict></plist>"))
	if err != nil || !bytes.Equal(d["ApImg4Ticket"].([]byte), []byte{1, 2}) {
		t.Fatal(d, err)
	}
}
