/* uvm_platform.cpp: a platform driver for a PC-like VM, enough for the kernel to count and start its processors. */
#include <IOKit/IOLib.h>
#include <IOKit/IOCPU.h>
#include <IOKit/IODeviceTreeSupport.h>
#include <IOKit/IOPlatformExpert.h>
extern "C" {
#include <kern/debug.h>
#include <kern/processor.h>
#include <i386/machine_routines.h>
#include "uvm_crypto.h"
}

class UVMCPU : public IOCPU
{
	OSDeclareDefaultStructors(UVMCPU);

	IOCPUInterruptController *controller;
	const OSSymbol *cpuName;
	uint32_t lapicID;

public:
	static UVMCPU *add(IOService *platform, IOCPUInterruptController *controller, uint32_t number, uint32_t lapic);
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

OSDefineMetaClassAndStructors(UVMCPU, IOCPU);
OSDefineMetaClassAndStructors(UVMPlatformExpert, IOPlatformExpert);

/* This kernel has no table of start-up functions, but it runs its C++ constructors before any driver and any process. */
static struct UVMRegister {
	UVMRegister()
	{
		uvm_crypto_register();
		uvm_pthread_register();
	}
} uvm_register;

UVMCPU *
UVMCPU::add(IOService *platform, IOCPUInterruptController *controller, uint32_t number, uint32_t lapic)
{
	char name[8];
	UVMCPU *cpu = new UVMCPU;

	if (cpu == NULL || !cpu->init() || !cpu->attach(platform) || !cpu->start(platform)) {
		panic("UVMCPU: processor %u", number);
	}
	snprintf(name, sizeof(name), "CPU%u", number);
	cpu->cpuName = OSSymbol::withCString(name);
	cpu->controller = controller;
	cpu->lapicID = lapic;
	cpu->setCPUNumber(number);
	if (ml_processor_register((cpu_id_t)cpu, lapic, &cpu->machProcessor, number == 0, FALSE) != KERN_SUCCESS) {
		panic("UVMCPU: can't register processor %u", number);
	}
	return cpu;
}

bool
UVMCPU::startProcessor()
{
	kern_return_t ret = ml_processor_register((cpu_id_t)this, lapicID, &machProcessor, getCPUNumber() == 0, TRUE);

	registerService();
	return ret == KERN_SUCCESS;
}

void
UVMCPU::initCPU(bool boot)
{
	controller->enableCPUInterrupt(this);
	setCPUState(kIOCPUStateRunning);
}

void
UVMCPU::quiesceCPU(void)
{
}

kern_return_t
UVMCPU::startCPU(vm_offset_t start, vm_offset_t arg)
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

/* The local APICs of the ACPI table "APIC", found from the pointer in the device tree. */
static uint32_t
find_processors(uint8_t *lapics, uint32_t room)
{
	uint32_t count = 0;
	IORegistryEntry *entry = IORegistryEntry::fromPath("/efi/configuration-table/8868E871-E4F1-11D3-BC22-0080C73C8881", gIODTPlane);
	OSData *address = entry ? OSDynamicCast(OSData, entry->getProperty("table")) : NULL;

	if (address != NULL && address->getLength() == sizeof(uint64_t)) {
		uint64_t rsdp = *(const uint64_t *)address->getBytesNoCopy();
		bool wide = ml_phys_read_byte_64(rsdp + 15) >= 2 && ml_phys_read_double_64(rsdp + 24) != 0;
		uint64_t root = wide ? ml_phys_read_double_64(rsdp + 24) : ml_phys_read_word_64(rsdp + 16);
		uint32_t step = wide ? 8 : 4;

		for (uint64_t p = root + 36, end = root + ml_phys_read_word_64(root + 4); p < end; p += step) {
			uint64_t table = wide ? ml_phys_read_double_64(p) : ml_phys_read_word_64(p);

			if (ml_phys_read_word_64(table) != 0x43495041) {
				continue;
			}
			for (uint64_t e = table + 44, last = table + ml_phys_read_word_64(table + 4); e < last && ml_phys_read_byte_64(e + 1) != 0;
			    e += ml_phys_read_byte_64(e + 1)) {
				if (ml_phys_read_byte_64(e) == 0 && (ml_phys_read_word_64(e + 4) & 1) && count < room) {
					lapics[count++] = ml_phys_read_byte_64(e + 3);
				}
			}
		}
	}
	if (entry != NULL) {
		entry->release();
	}
	return count;
}

bool
UVMPlatformExpert::start(IOService *provider)
{
	static uint8_t lapics[64];
	static UVMCPU *cpus[64];
	uint32_t count = find_processors(lapics, 64) ?: 1;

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
		cpus[i] = UVMCPU::add(this, controller, i, lapics[i]);
	}
	for (uint32_t i = 0; i < count; i++) {
		if (!cpus[i]->startProcessor()) {
			IOLog("UVMPlatformExpert: processor %u didn't start\n", i);
		}
	}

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

/* Profile data of a kernel built with -fprofile-instr-generate, which this one isn't. */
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
