#!/bin/bash
. "$(dirname "$0")/../tools/lib.sh"
check version rustc --version
check cargo-version cargo --version
mkdir -p hello/src && cd hello
cat > Cargo.toml <<'TOML'
[package]
name = "hello"
version = "0.1.0"
edition = "2021"
TOML
cat > src/main.rs <<'RS'
use std::{collections::HashMap, thread};

fn fib(n: u32) -> u32 {
    if n < 2 { n } else { fib(n - 1) + fib(n - 2) }
}

fn main() {
    let sums: Vec<_> = (0..4).map(|i| thread::spawn(move || fib(20 + i))).map(|t| t.join().unwrap()).collect();
    let map: HashMap<_, _> = sums.iter().enumerate().collect();
    println!("{} {}", sums[0], map.len());
}

#[test]
fn twenty() {
    assert_eq!(fib(20), 6765);
}
RS
check fmt cargo fmt --check -- --config max_width=140
check check cargo check --offline
check clippy cargo clippy --offline
check library rustc --crate-type rlib --crate-name lib - <<< 'pub fn a() {}'
if command -v cc > /dev/null; then
  check build cargo build --offline --release
  same run "6765 4" target/release/hello
  check test cargo test --offline
else
  echo "SKIP build: no C compiler (needs the clt layer)"
fi
finish
