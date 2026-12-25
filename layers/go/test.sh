#!/bin/bash
. "$(dirname "$0")/../tools/lib.sh"
check version go version
mkdir -p hello && cd hello
cat > go.mod <<'MOD'
module hello

go 1.22
MOD
cat > main.go <<'GO'
package main

import (
	"crypto/sha256"
	"fmt"
	"net/http"
	"os"
	"os/user"
	"time"
)

func Fib(n int) int {
	if n < 2 {
		return n
	}
	return Fib(n-1) + Fib(n-2)
}

func main() {
	if len(os.Args) > 1 && os.Args[1] == "https" {
		c := http.Client{Timeout: 30 * time.Second}
		r, err := c.Get("https://proxy.golang.org/golang.org/x/text/@v/list")
		if err != nil {
			fmt.Println(err)
			os.Exit(1)
		}
		fmt.Println(r.StatusCode)
		return
	}
	if len(os.Args) > 1 && os.Args[1] == "user" {
		u, err := user.Current()
		if err != nil {
			fmt.Println(err)
			os.Exit(1)
		}
		fmt.Println(u.Username)
		return
	}
	fmt.Printf("%x %d\n", sha256.Sum256([]byte("abc")), Fib(20))
}
GO
cat > main_test.go <<'GO'
package main

import "testing"

func TestFib(t *testing.T) {
	if Fib(20) != 6765 {
		t.Fatal(Fib(20))
	}
}
GO
export CGO_ENABLED=0
check build go build -o hello .
same run "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad 6765" ./hello
check test go test ./...
check vet go vet ./...
check user ./hello user
if [ "${NET:-1}" = 1 ]; then
  same https 200 ./hello https
  check install go install golang.org/x/tools/cmd/stringer@v0.24.0
fi
if command -v cc > /dev/null; then
  cat > ../cgo.go <<'GO'
package main

// static int twice(int x) { return 2 * x; }
import "C"
import "fmt"

func main() { fmt.Println(C.twice(21)) }
GO
  CGO_ENABLED=1 same cgo 42 go run ../cgo.go
else
  echo "SKIP cgo: no C compiler (needs the clt layer)"
fi
finish
