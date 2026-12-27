import re

NAME = re.compile(rb"[ -~]*(?:vma[12_]|vma[12]?(?:macos)?ap\b|vmapple|virtualmac|avpbooter|avpsep|applevirtualplatform|vmac\d|vmm-x86|vmm-arm|vmacos)[ -~]*", re.I)
WIDE = re.compile(rb"(?:[ -~]\0){0,40}(?:v\0m\0a\0(?:[12]\0|a\0p\0)|V\0i\0r\0t\0u\0a\0l\0M\0a\0c\0)(?:[ -~]\0){0,40}", re.I)
