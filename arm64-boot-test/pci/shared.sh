# SPDX-License-Identifier: Apache-2.0
# Sourced from arm64-boot-test by what builds the devices: the sources that they share with Intel's VMM.
shared_devices=$(echo ../vmm/hv/src/lib/{block_if,block_cow,block_map,first_write,md5c,pci_virtio_block,net_unixgram,pci_virtio_net_tap,pci_virtio_sock,virtio_ring}.c ../vmm/hv/src/modern/virtio_modern.c)
