const crypto = require("crypto"), fs = require("fs");
const [algo, check, ...files] = process.argv.slice(2);
const name = "sha" + algo;
const hash = f => crypto.createHash(name).update(fs.readFileSync(f === "-" ? 0 : f)).digest("hex");
let bad = 0;
if (check === "1") {
  for (const f of files.length ? files : ["-"]) {
    for (const line of fs.readFileSync(f === "-" ? 0 : f, "utf8").split("\n")) {
      const m = line.match(/^([0-9a-fA-F]+)\s+\*?(.+)$/);
      if (!m) continue;
      const ok = hash(m[2]) === m[1].toLowerCase();
      console.log(`${m[2]}: ${ok ? "OK" : "FAILED"}`);
      if (!ok) bad++;
    }
  }
} else {
  for (const f of files.length ? files : ["-"]) console.log(`${hash(f)}  ${f}`);
}
process.exit(bad ? 1 : 0);
