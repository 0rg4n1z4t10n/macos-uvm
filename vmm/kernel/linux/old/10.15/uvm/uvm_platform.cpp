/* uvm_platform.cpp: a platform driver for a PC-like VM, enough for the kernel to count and start its processors.
 * As ../../../open/uvm_platform.cpp, for a kernel without OSSharedPtr and without a function that counts the processors. */
#include <IOKit/IOLib.h>
#include <IOKit/IOCPU.h>
#include <IOKit/IOPlatformExpert.h>
#include <IOKit/IODeviceTreeSupport.h>
extern "C" {
#include <kern/debug.h>
#include <kern/processor.h>
#include <i386/machine_routines.h>
}

class UVMCPU : public IOCPU
{
	OSDeclareDefaultStructors(UVMCPU);

	IOCPUInterruptController *controller;
	const OSSymbol *cpuName;
	uint32_t lapicID;
	bool boot;

public:
	static UVMCPU *add(IOService *platform, IOCPUInterruptController *controller, uint32_t number, uint32_t lapicID);
	bool startProcessor();
	void initCPU(bool boot) APPLE_KEXT_OVERRIDE;
	void quiesceCPU(void) APPLE_KEXT_OVERRIDE;
	kern_return_t startCPU(vm_offset_t start, vm_offset_t arg) APPLE_KEXT_OVERRIDE;
	void haltCPU(void) APPLE_KEXT_OVERRIDE;
	const OSSymbol *getCPUName(void) APPLE_KEXT_OVERRIDE;
};

class UVMPlatformExpert : public IOPlatformExpert
{
	OSDeclareDefaultStructors(UVMPlatformExpert);

public:
	bool start(IOService *provider) APPLE_KEXT_OVERRIDE;
	bool getModelName(char *name, int maxLength) APPLE_KEXT_OVERRIDE;
	bool getMachineName(char *name, int maxLength) APPLE_KEXT_OVERRIDE;
	int haltRestart(unsigned int type) APPLE_KEXT_OVERRIDE;
	long getGMTTimeOfDay(void) APPLE_KEXT_OVERRIDE;
};

/* The kernel notes which resources are published (and IOFindBSDRoot waits 30 seconds for the note on IOBSD) only when some driver
 * matches IOResources. On a Mac there are many, here it is this one, which does nothing. */
class UVMResources : public IOService
{
	OSDeclareDefaultStructors(UVMResources);
};

OSDefineMetaClassAndStructors(UVMResources, IOService);
OSDefineMetaClassAndStructors(UVMCPU, IOCPU);
OSDefineMetaClassAndStructors(UVMPlatformExpert, IOPlatformExpert);

UVMCPU *
UVMCPU::add(IOService *platform, IOCPUInterruptController *controller, uint32_t number, uint32_t lapicID)
{
	char name[8];
	UVMCPU *cpu = new UVMCPU;

	if (cpu == NULL || !cpu->init() || !cpu->attach(platform) || !cpu->start(platform)) {
		panic("UVMCPU: processor %u", number);
	}
	snprintf(name, sizeof(name), "CPU%u", number);
	cpu->cpuName = OSSymbol::withCString(name);
	cpu->controller = controller;
	cpu->lapicID = lapicID;
	cpu->boot = number == 0;
	cpu->setCPUNumber(number);
	if (ml_processor_register((cpu_id_t)cpu, lapicID, &cpu->machProcessor, cpu->boot, FALSE) != KERN_SUCCESS) {
		panic("UVMCPU: can't register processor %u", number);
	}
	return cpu;
}

bool
UVMCPU::startProcessor()
{
	kern_return_t ret = ml_processor_register((cpu_id_t)this, lapicID, &machProcessor, boot, TRUE);

	registerService();
	return ret == KERN_SUCCESS;
}

void
UVMCPU::initCPU(__unused bool isBoot)
{
	controller->enableCPUInterrupt(this);
	setCPUState(kIOCPUStateRunning);
}

void
UVMCPU::quiesceCPU(void)
{
}

kern_return_t
UVMCPU::startCPU(__unused vm_offset_t start, __unused vm_offset_t arg)
{
	return KERN_FAILURE;
}

void
UVMCPU::haltCPU(void)
{
}

const OSSymbol *
UVMCPU::getCPUName(void)
{
	return cpuName;
}

static uint32_t
read32(uint64_t pa)
{
	return ml_phys_read_word_64(pa);
}

static uint64_t
read64(uint64_t pa)
{
	return read32(pa) | (uint64_t)read32(pa + 4) << 32;
}

/* The local APIC numbers of the enabled processors, from ACPI's MADT, the boot processor's first. */
static uint32_t
findProcessors(uint32_t *ids, uint32_t max)
{
	IORegistryEntry *entry = IORegistryEntry::fromPath("/efi/configuration-table/8868E871-E4F1-11D3-BC22-0080C73C8881", gIODTPlane);
	OSData *data = entry ? OSDynamicCast(OSData, entry->getProperty("table")) : NULL;
	uint32_t count = 0;

	if (data == NULL || data->getLength() != sizeof(uint64_t)) {
		IOLog("UVMPlatformExpert: no ACPI table in the device tree\n");
		OSSafeReleaseNULL(entry);
		return 0;
	}
	uint64_t xsdt = read64(*(const uint64_t *)data->getBytesNoCopy() + 24);

	for (uint64_t at = xsdt + 36; at < xsdt + read32(xsdt + 4); at += 8) {
		uint64_t table = read64(at);

		if (read32(table) != 0x43495041) {
			continue;
		}
		uint64_t end = table + read32(table + 4);
		for (uint64_t e = table + 44; e < end && ml_phys_read_byte_64(e + 1) != 0; e += ml_phys_read_byte_64(e + 1)) {
			if (ml_phys_read_byte_64(e) == 0 && (read32(e + 4) & 1) && count < max) {
				ids[count++] = ml_phys_read_byte_64(e + 3);
			}
		}
	}
	entry->release();
	return count;
}

bool
UVMPlatformExpert::start(IOService *provider)
{
	uint32_t ids[64] = {};
	uint32_t count = findProcessors(ids, sizeof(ids) / sizeof(ids[0])) ?: 1;
	OSArray *cpus = OSArray::withCapacity(count);

	if (!IOPlatformExpert::start(provider)) {
		return false;
	}
	IOLog("UVMPlatformExpert: %u processors\n", count);
	IOLog("This test kernel is built from source under the Apple Public Source License 2.0: https://github.com/0rg4n1z4t10n/macos-uvm\n");

	IOCPUInterruptController *controller = new IOCPUInterruptController;
	if (controller->initCPUInterruptController(count) != kIOReturnSuccess) {
		panic("UVMPlatformExpert: no interrupt controller");
	}
	controller->attach(this);
	controller->registerCPUInterruptController();

	for (uint32_t i = 0; i < count; i++) {
		UVMCPU *cpu = UVMCPU::add(this, controller, i, ids[i]);
		cpus->setObject(cpu);
		cpu->release();
	}
	for (uint32_t i = 0; i < count; i++) {
		if (!OSDynamicCast(UVMCPU, cpus->getObject(i))->startProcessor()) {
			IOLog("UVMPlatformExpert: processor %u didn't start\n", i);
		}
	}
	cpus->release();

	publishResource("IORTC");
	publishResource("IONVRAM");
	registerService();
	return true;
}

bool
UVMPlatformExpert::getModelName(char *name, int maxLength)
{
	strlcpy(name, "uvm", maxLength);
	return true;
}

bool
UVMPlatformExpert::getMachineName(char *name, int maxLength)
{
	return getModelName(name, maxLength);
}

int
UVMPlatformExpert::haltRestart(unsigned int type)
{
	if (type == kPEHaltCPU || type == kPERestartCPU || type == kPEPanicRestartCPU) {
		__asm__ volatile ("outb %b0, %w1" : : "a" (0xfe), "Nd" (0x64));
	}
	return 0;
}

long
UVMPlatformExpert::getGMTTimeOfDay(void)
{
	return 0;
}

extern "C" uint64_t
__llvm_profile_get_size_for_buffer_internal(const char *, const char *, const char *, const char *, const char *, const char *)
{
	return 0;
}

extern "C" int
__llvm_profile_write_buffer_internal(char *, const char *, const char *, const char *, const char *, const char *, const char *)
{
	return -1;
}
