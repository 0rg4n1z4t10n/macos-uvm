#include <CoreFoundation/CoreFoundation.h>
#include <stdio.h>
#include <string.h>

static void str(CFTypeRef v, char *buf, size_t n) {
	buf[0] = 0;
	if (v && CFGetTypeID(v) == CFStringGetTypeID())
		CFStringGetCString(v, buf, (CFIndex)n, kCFStringEncodingUTF8);
}

int main(int argc, char **argv) {
	if (argc != 2) { fprintf(stderr, "usage: apfs-volumes DISK\n"); return 2; }
	const char *disk = argv[1];
	if (!strncmp(disk, "/dev/", 5)) disk += 5;
	size_t dl = strlen(disk);
	FILE *p = popen("/usr/sbin/diskutil list -plist", "r");
	if (!p) return 1;
	CFMutableDataRef data = CFDataCreateMutable(NULL, 0);
	UInt8 b[65536];
	size_t r;
	while ((r = fread(b, 1, sizeof(b), p)) > 0) CFDataAppendBytes(data, b, (CFIndex)r);
	if (pclose(p) != 0) return 1;
	CFPropertyListRef pl = CFPropertyListCreateWithData(NULL, data, kCFPropertyListImmutable, NULL, NULL);
	if (!pl || CFGetTypeID(pl) != CFDictionaryGetTypeID()) return 1;
	CFArrayRef all = CFDictionaryGetValue(pl, CFSTR("AllDisksAndPartitions"));
	if (!all) return 0;
	char id[256], name[1024];
	for (CFIndex i = 0; i < CFArrayGetCount(all); i++) {
		CFDictionaryRef d = CFArrayGetValueAtIndex(all, i);
		CFArrayRef stores = CFDictionaryGetValue(d, CFSTR("APFSPhysicalStores"));
		int match = 0;
		for (CFIndex j = 0; stores && j < CFArrayGetCount(stores); j++) {
			str(CFDictionaryGetValue(CFArrayGetValueAtIndex(stores, j), CFSTR("DeviceIdentifier")), id, sizeof(id));
			if (!strcmp(id, disk) || (!strncmp(id, disk, dl) && id[dl] == 's')) match = 1;
		}
		if (!match) continue;
		CFArrayRef vols = CFDictionaryGetValue(d, CFSTR("APFSVolumes"));
		for (CFIndex j = 0; vols && j < CFArrayGetCount(vols); j++) {
			CFDictionaryRef v = CFArrayGetValueAtIndex(vols, j);
			str(CFDictionaryGetValue(v, CFSTR("DeviceIdentifier")), id, sizeof(id));
			str(CFDictionaryGetValue(v, CFSTR("VolumeName")), name, sizeof(name));
			printf("%s\t%s\n", id, name);
		}
	}
	return 0;
}
