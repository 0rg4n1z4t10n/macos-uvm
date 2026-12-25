#!/bin/bash
set -euo pipefail
cd "$UVM_DATA"
mkdir -p bin
tar -xf files/uv-*.tar.gz -C bin --strip-components 1
tar -xf files/cpython-*.tar.gz
rm -rf files
cat > env.sh <<'ENV'
state=${UVM_STATE:-/Volumes/uvmwork}/uv
export UV_CACHE_DIR=$state/cache UV_TOOL_DIR=$state/tools UV_TOOL_BIN_DIR=$state/bin UV_PYTHON_INSTALL_DIR=$state/python UV_PYTHON_PREFERENCE=system UV_NO_CONFIG=1
# Without Apple's certificate service uv can't ask macOS about a server; with this it uses the certificates that curl uses.
export SSL_CERT_FILE=${SSL_CERT_FILE:-/etc/ssl/cert.pem}
export PYTHONPYCACHEPREFIX=$state/pycache PATH=$UV_TOOL_BIN_DIR:$PATH
unset state
ENV
