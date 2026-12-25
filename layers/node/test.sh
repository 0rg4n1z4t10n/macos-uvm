#!/bin/bash
. "$(dirname "$0")/../tools/lib.sh"
check version node --version
same javascript 832040 node -e 'let a=0,b=1;for(let i=0;i<30;i++)[a,b]=[b,a+b];console.log(a)'
same sha256 ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad node -p 'require("crypto").createHash("sha256").update("abc").digest("hex")'
same worker 42 node -e 'const {Worker}=require("worker_threads");new Worker("require(\"worker_threads\").parentPort.postMessage(42)",{eval:true}).on("message",console.log)'
same subprocess hi node -p 'require("child_process").execFileSync("/bin/echo",["hi"]).toString().trim()'
check npm-version npm --version
mkdir -p pkg && cat > pkg/package.json <<'JSON'
{"name":"t","version":"1.0.0","scripts":{"test":"node t.js"},"dependencies":{"is-odd":"3.0.1"}}
JSON
echo 'if (!require("is-odd")(3)) process.exit(1); console.log("odd")' > pkg/t.js
if [ "${NET:-1}" = 1 ]; then
  check npm-install npm --prefix pkg install --no-audit --no-fund
  check npm-test npm --prefix pkg test
  same https 200 node -e 'fetch("https://registry.npmjs.org/is-odd").then(r=>console.log(r.status))'
fi
finish
