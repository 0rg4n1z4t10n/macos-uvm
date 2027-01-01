# Where Apple offers its systems

`apple-index.py` asks Apple's servers what they offer and writes one list, [macs.json](macs.json): version, build, kind, models, address, size and checksum. It needs Python alone, 7-Zip with `--images`, and no Mac, account or
serial number. The workflow "Where Apple offers its systems" runs it on Linux; the sandboxes of our sessions can't reach Apple.

    python3 apple-index.py macs.json                                        # two minutes
    python3 apple-index.py macs.json --images /tmp/images                   # also opens recovery systems that the list doesn't know yet (0.5 to 1 GB each)
    python3 apple-index.py macs.json --devices devices.json                 # and the restore images of iPhones, iPads, Apple TVs, HomePods, Vision Pro and the T2

`fetch.py` gets one file by the list, checked piece by piece against Apple's signed list:

    python3 fetch.py 14.8.10 recovery BaseSystem.dmg                        # Intel's recovery system of any release that the list has
    python3 fetch.py 26.7.5 diagnostics AppleDiagnostics.dmg

## The sources

| Source | Who asks it | What it names | What guards it |
|---|---|---|---|
| `mesu.apple.com/assets/macos/com_apple_macOSIPSW/com_apple_macOSIPSW.xml` | Finder, Apple Configurator and `VZMacOSRestoreImage` | The newest macOS restore image, for every model with Apple silicon and the virtual Mac. `bridgeos/…` and `visionos/…` beside it do the same for the T2 and Vision Pro | https, SHA-1 of the file |
| `s.mzstatic.com/version` | Finder and iTunes | The newest restore image of every iPhone, iPad, iPod, Apple TV and HomePod | https, SHA-1 |
| `gdmf.apple.com/v2/pmv` | Device management | Versions that a Mac may still be told to install, the boards and the day that each ends. No addresses | https with Apple's own root certificate |
| `gdmf.apple.com/v2/assets` | Software Update | Whole updates: the newest of each release and, asked by version, those in `pmv`. **No restore images**, it answers 404 for those kinds | the same, and a signed answer with a checksum |
| `swscan.apple.com/content/catalogs` | Older Software Update, `softwareupdate --list-full-installers` | Installers: `InstallAssistant.pkg` from macOS 11 on, the parts of 10.13 to 10.15's | Packages signed by Apple, signed lists of pieces |
| `osrecovery.apple.com/InstallationPayload/RecoveryImage` and `/Diagnostics` | An Intel Mac's firmware | One recovery system and Apple Diagnostics for a board and the code of a model | Signed lists of pieces. The files come by http alone |
| `support.apple.com` 102662, 106383, 106387 | People | Installers of 10.7, 10.8 and 10.10 to 10.12 | https, packages signed by Apple |
| [AppleDB](https://github.com/littlebyteorg/appledb) | | Every version since the first, also those that Apple no longer names, with Apple's addresses and sums | We take only addresses on Apple's servers, ask each for its size, and check what we download by Apple's signature |

**To rely on:** Apple's lists for what is new, AppleDB for what was. Apple names only the newest restore image but deletes almost none. If AppleDB goes away, `macs.json` here still has the addresses, and ipsw.me keeps the same
history with its own sums. AppleSN.info looks like a copy of AppleDB: the same fields, and no address for macOS that AppleDB lacks.

## How long files stay

On 1 January 2027, of all public releases that were ever listed:

| | Still there | Oldest |
|---|---|---|
| Restore images of macOS | 99 of 100 | 11.0.1, November 2020 |
| Whole updates of macOS | 190 of 190 | 11.0.1 |
| `InstallAssistant.pkg` | 31 of 195 | The last of each release; of the newest ones those of about a year |
| Parts of the installers of 10.13 to 10.15 | 13 of the 13 in the catalog | 10.13.5 |

So a restore image or a whole update is an address to keep, and an `InstallAssistant.pkg` isn't.

## Intel's recovery systems

The recovery service gives a board two versions at most, by `os=default` and `os=latest`, and another one when the number ends with the code of a model that shipped with an older system. The 77 boards of OpenCore's list and 26 more from
`pmv` and the catalogs give 21 builds together. The field `ask` of an entry says what to ask; the address alone isn't enough, as the file wants a token from the answer.

Whole updates since 11.0.1 hold both recovery systems and Apple Diagnostics as separate files. `holds` says where: name in the zip file, offset of its header and packed size, for one request by range instead of 12 to 18 GB. That covers
every public version of macOS 11 and later for Intel.

## Good to know

- `digest` is what the catalog says of a package: the SHA-1 of its packed table of contents, not of the file. `sha1` and `sha256` are of the file.
- `for` is the number of a list in `models`.
- `until` is the day on which Apple stops offering a version to managed Macs, not the day on which the file goes.
