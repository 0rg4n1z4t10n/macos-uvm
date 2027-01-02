# SPDX-License-Identifier: Apache-2.0
# Sourced by everything that builds Apple silicon's devices: their sources, the ones that Intel's VMM builds too among them,
# and the compiler's flags for both. $hv is this checkout's vmm/hv.
hv=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
device_flags=(-DUVM_VIRTIO_MODERN "-I$hv/src/modern/include" "-I$hv/src/modern" "-I$hv/src/include")
devices=("$hv"/src/lib/{block_if,block_cow,block_map,first_write,md5c,pci_virtio_block,net_unixgram,pci_virtio_net,pci_virtio_sock,virtio_ring}.c "$hv"/src/modern/*.c)
