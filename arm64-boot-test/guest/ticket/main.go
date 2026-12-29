// ticket VERSION IPSW-URL ECID FOLDER [ap|cryptex1]...: asks Apple's signing service for a macOS VM's tickets, one request for each kind, no second try. ECID is made up.
// It takes nothing from this Mac: the restore image's manifest, the VM's board and chip, ECID and random nonces are all that a request holds. curl carries it, so that the session's proxy and log see it.
package main

import (
	"archive/zip"
	"bytes"
	"crypto/rand"
	"encoding/base64"
	"encoding/binary"
	"encoding/xml"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
)

type dict = map[string]any

func parse(d *xml.Decoder, s xml.StartElement) (any, error) {
	text := func() (string, error) { var t string; err := d.DecodeElement(&t, &s); return t, err }
	switch s.Name.Local {
	case "dict", "array", "plist":
		m, l, key := dict{}, []any{}, ""
		for {
			t, err := d.Token()
			if err != nil {
				return nil, err
			}
			switch t := t.(type) {
			case xml.StartElement:
				if t.Name.Local == "key" {
					if err := d.DecodeElement(&key, &t); err != nil {
						return nil, err
					}
					continue
				}
				v, err := parse(d, t)
				if err != nil {
					return nil, err
				}
				m[key], l = v, append(l, v)
			case xml.EndElement:
				switch s.Name.Local {
				case "dict":
					return m, nil
				case "plist":
					if len(l) != 1 {
						return nil, fmt.Errorf("an empty plist")
					}
					return l[0], nil
				}
				return l, nil
			}
		}
	case "true", "false":
		return s.Name.Local == "true", d.Skip()
	case "integer":
		t, err := text()
		if err != nil {
			return nil, err
		}
		return strconv.ParseInt(strings.TrimSpace(t), 0, 64)
	case "data":
		t, err := text()
		if err != nil {
			return nil, err
		}
		return base64.StdEncoding.DecodeString(strings.Join(strings.Fields(t), ""))
	}
	return text()
}

func read(b []byte) (dict, error) {
	d := xml.NewDecoder(bytes.NewReader(b))
	d.Strict = false
	for {
		t, err := d.Token()
		if err != nil {
			return nil, err
		}
		if s, ok := t.(xml.StartElement); ok {
			v, err := parse(d, s)
			m, ok := v.(dict)
			if err == nil && !ok {
				err = fmt.Errorf("no dictionary")
			}
			return m, err
		}
	}
}

func write(w io.Writer, v any) {
	switch v := v.(type) {
	case dict:
		keys := []string{}
		for k := range v {
			keys = append(keys, k)
		}
		sort.Strings(keys)
		io.WriteString(w, "<dict>")
		for _, k := range keys {
			io.WriteString(w, "<key>")
			xml.EscapeText(w, []byte(k))
			io.WriteString(w, "</key>")
			write(w, v[k])
		}
		io.WriteString(w, "</dict>\n")
	case []byte:
		fmt.Fprintf(w, "<data>%s</data>\n", base64.StdEncoding.EncodeToString(v))
	case bool:
		fmt.Fprintf(w, "<%t/>\n", v)
	case int64, uint64:
		fmt.Fprintf(w, "<integer>%d</integer>\n", v)
	case string:
		io.WriteString(w, "<string>")
		xml.EscapeText(w, []byte(v))
		io.WriteString(w, "</string>\n")
	default:
		panic(fmt.Sprintf("%T", v))
	}
}

func number(v any) any {
	if s, ok := v.(string); ok {
		if n, err := strconv.ParseInt(s, 0, 64); err == nil {
			return n
		}
	}
	return v
}

func random(n int) []byte { b := make([]byte, n); rand.Read(b); return b }

// part is what a request says of one part of the system: its hash and whether it counts as a production one, by the manifest's own rules for a Mac that isn't demoted.
func part(p dict) dict {
	out := dict{}
	for k, v := range p {
		if k != "Info" {
			out[k] = v
		}
	}
	now := dict{"ApRawProductionMode": true, "ApCurrentProductionMode": true, "ApRawSecurityMode": true, "ApRequiresImage4": true, "ApInRomDFU": false}
	info, _ := p["Info"].(dict)
	rules, _ := info["RestoreRequestRules"].([]any)
	for _, r := range rules {
		r, _ := r.(dict)
		conditions, _ := r["Conditions"].(dict)
		fits := true
		for k, v := range conditions {
			fits = fits && now[k] == v
		}
		if actions, _ := r["Actions"].(dict); fits {
			for k, v := range actions {
				if v != int64(255) {
					out[k] = v
				}
			}
		}
	}
	if _, ok := out["Digest"]; !ok && out["Trusted"] == true {
		out["Digest"] = []byte{}
	}
	return out
}

var notInTicket = map[string]bool{"BasebandFirmware": true, "SE,UpdatePayload": true, "BaseSystem": true, "Diags": true, "Ap,ExclaveOS": true}

func request(id dict, kind string, ecid uint64) dict {
	u := random(16)
	u[6], u[8] = u[6]&15|64, u[8]&63|128
	r := dict{"@HostPlatformInfo": "mac", "@VersionInfo": "libauthinstall-1033.0.2", "@UUID": fmt.Sprintf("%X-%X-%X-%X-%X", u[:4], u[4:6], u[6:8], u[8:10], u[10:])}
	parts, _ := id["Manifest"].(dict)
	info, _ := id["Info"].(dict)
	for k, v := range id {
		if _, group := v.(dict); group {
			continue
		}
		if kind == "ap" && (strings.HasPrefix(k, "Ap") || k == "UniqueBuildID") || kind == "cryptex1" && strings.HasPrefix(k, "Cryptex1,") {
			r[k] = number(v)
		}
	}
	if kind == "ap" {
		r["@ApImg4Ticket"], r["@BBTicket"], r["ApECID"], r["ApNonce"], r["SepNonce"] = true, true, ecid, random(32), random(20)
		r["ApProductionMode"], r["ApSecurityMode"] = true, true
		names, _ := info["RequestManifestProperties"].([]any)
		for _, n := range names {
			if v, ok := info[n.(string)]; ok {
				r[n.(string)] = number(v)
			}
		}
	} else {
		chip, _ := number(id["ApChipID"]).(int64)
		r["@Cryptex1,Ticket"], r["Cryptex1,UseProductClass"], r["Cryptex1,ProductionMode"], r["Cryptex1,Nonce"], r["Cryptex1,UniqueTagList"] = true, true, true, random(32), []byte{}
		r["Cryptex1,UDID"] = binary.BigEndian.AppendUint64(binary.BigEndian.AppendUint64(nil, uint64(chip)), ecid)
	}
	for k, v := range parts {
		p, _ := v.(dict)
		about, _ := p["Info"].(dict)
		if _, ruled := about["RestoreRequestRules"]; strings.HasPrefix(k, "Cryptex1,") != (kind == "cryptex1") || notInTicket[k] || !ruled {
			continue
		}
		if r[k] = part(p); kind == "cryptex1" {
			r[k] = dict{"Digest": p["Digest"]}
		}
	}
	return r
}

func curl(in []byte, args ...string) ([]byte, error) {
	c := exec.Command("/usr/bin/curl", append([]string{"-sS", "--fail-with-body", "-m", "60"}, args...)...)
	c.Stdin, c.Stderr = bytes.NewReader(in), os.Stderr
	return c.Output()
}

type remote struct {
	url    string
	size   int64
	blocks map[int64][]byte
}

const block = 1 << 20

func (r remote) ReadAt(b []byte, at int64) (n int, err error) {
	for n < len(b) {
		k := (at + int64(n)) / block
		if r.blocks[k] == nil {
			if k*block >= r.size {
				return n, io.EOF
			}
			if r.blocks[k], err = curl(nil, "-r", fmt.Sprintf("%d-%d", k*block, min((k+1)*block, r.size)-1), r.url); err != nil {
				return n, err
			}
		}
		got := copy(b[n:], r.blocks[k][min(at+int64(n)-k*block, int64(len(r.blocks[k]))):])
		if got == 0 {
			return n, io.EOF
		}
		n += got
	}
	return n, nil
}

func manifest(url, file string) ([]byte, error) {
	if b, err := os.ReadFile(file); err == nil {
		return b, nil
	}
	head, err := curl(nil, "-I", url)
	if err != nil {
		return nil, err
	}
	var size int64
	for _, l := range strings.Split(string(head), "\n") {
		if k, v, ok := strings.Cut(l, ":"); ok && strings.EqualFold(k, "content-length") {
			size, _ = strconv.ParseInt(strings.TrimSpace(v), 10, 64)
		}
	}
	z, err := zip.NewReader(remote{url, size, map[int64][]byte{}}, size)
	if err != nil {
		return nil, err
	}
	f, err := z.Open("BuildManifest.plist")
	if err != nil {
		return nil, err
	}
	b, err := io.ReadAll(f)
	if err == nil {
		err = os.WriteFile(file, b, 0o600)
	}
	return b, err
}

// answer takes the ticket out of what the service said.
func answer(b []byte) (dict, string, error) {
	said, list, ok := strings.Cut(string(b), "REQUEST_STRING=")
	said = strings.TrimSuffix(strings.TrimSpace(said), "&")
	if !ok || !strings.Contains(said, "STATUS=0") {
		return nil, said, fmt.Errorf("refused")
	}
	d, err := read([]byte(list))
	return d, said, err
}

func main() {
	if len(os.Args) < 5 {
		fmt.Fprintln(os.Stderr, "usage: ticket VERSION IPSW-URL ECID FOLDER [ap|cryptex1]...")
		os.Exit(2)
	}
	fail := func(err error) {
		if err != nil {
			fmt.Fprintln(os.Stderr, "ticket:", err)
			os.Exit(1)
		}
	}
	ecid, err := strconv.ParseUint(os.Args[3], 0, 64)
	fail(err)
	folder, kinds := os.Args[4], os.Args[5:]
	if len(kinds) == 0 {
		kinds = []string{"ap", "cryptex1"}
	}
	fail(os.MkdirAll(folder, 0o700))
	b, err := manifest(os.Args[2], filepath.Join(folder, "BuildManifest.plist"))
	fail(err)
	m, err := read(b)
	fail(err)
	if m["ProductVersion"] != os.Args[1] {
		fail(fmt.Errorf("the manifest is for %v", m["ProductVersion"]))
	}
	var id dict
	for _, one := range m["BuildIdentities"].([]any) {
		one := one.(dict)
		if info, _ := one["Info"].(dict); info["DeviceClass"] == "vma2macosap" && info["Variant"] == "macOS Customer" {
			id = one
		}
	}
	if id == nil {
		fail(fmt.Errorf("no VM in the manifest"))
	}
	for _, kind := range kinds {
		var out bytes.Buffer
		out.WriteString("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n<plist version=\"1.0\">\n")
		r := request(id, kind, ecid)
		write(&out, r)
		out.WriteString("</plist>\n")
		fail(os.WriteFile(filepath.Join(folder, kind+"-request.plist"), out.Bytes(), 0o600))
		if os.Getenv("DRY") != "" {
			fmt.Printf("%s %s: a request of %d bytes with %d names, not sent\n", os.Args[1], kind, out.Len(), len(r))
			continue
		}
		b, err := curl(out.Bytes(), "-H", "Content-Type: text/xml; charset=\"utf-8\"", "-A", "InetURL/1.0", "-H", "Cache-Control: no-cache", "-H", "Expect:", "--data-binary", "@-", "https://gs.apple.com/TSS/controller?action=2")
		fail(err)
		got, said, err := answer(b)
		fmt.Printf("%s %s: %.200s\n", os.Args[1], kind, said)
		if err != nil {
			continue
		}
		for k, v := range got {
			if t, ok := v.([]byte); ok {
				name := kind + "-" + strings.NewReplacer(",", "-", "/", "-").Replace(k) + ".im4m"
				fail(os.WriteFile(filepath.Join(folder, name), t, 0o600))
				fmt.Printf("  %s: %d bytes\n", name, len(t))
			}
		}
	}
}
