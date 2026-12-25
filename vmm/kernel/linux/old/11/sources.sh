# What build.sh and prepare.sh need to know of a release: its SDK and Darwin version, the header folders in EXTERNAL_HEADERS to delete, its sources.
sdk=11.3 darwin=20.6.0
closed="corecrypto img4 coretrust"
XNU_TAG=xnu-7195.141.2
MIG_TAG=bootstrap_cmds-121
sources="xnu $XNU_TAG 776661b72c2db9861865df68d309f6f35faccff4
bootstrap_cmds $MIG_TAG fc6df393ac97bd4a4a5d06b1be099cbcb1d90771
AvailabilityVersions AvailabilityVersions-80.3 c5d16a4820c345bf7d6abfa88899a41d04fa7999
libdispatch libdispatch-1271.120.2 6d29adec75a4cf1d03d826fffa57e2364504d35c
libplatform libplatform-254.80.2 c8b140a4b2cf36665497f4f9df3797d2ed10e857"
