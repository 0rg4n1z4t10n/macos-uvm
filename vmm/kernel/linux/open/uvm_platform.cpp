/* uvm_platform.cpp: a platform driver for a PC-like VM, enough for the kernel to count and start its processors. */
#define IOKIT_ENABLE_SHARED_PTR
#include <IOKit/IOLib.h>
#include <IOKit/IOCPU.h>
#include <IOKit/IOPlatformExpert.h>
#include <libkern/c++/OSSharedPtr.h>
extern "C" {
#include <kern/processor.h>
#include <i386/machine_routines.h>
uint32_t acpi_count_enabled_logical_processors(void);
}

class UVMCPU : public IOCPU
{
	OSDeclareDefaultStructors(UVMCPU);

	IOCPUInterruptController *controller;
	OSSharedPtr<const OSSymbol> cpuName;
	uint32_t lapicID;

public:
	static UVMCPU *add(IOService *platform, IOCPUInterruptController *controller, uint32_t number);
	bool startProcessor();
	void initCPU(bool boot) APPLE_KEXT_OVERRIDE;
	void quiesceCPU(void) APPLE_KEXT_OVERRIDE;
	kern_return_t startCPU(vm_offset_t start, vm_offset_t arg) APPLE_KEXT_OVERRIDE;
	void haltCPU(void) APPLE_KEXT_OVERRIDE;
	const OSSymbol *getCPUName(void) APPLE_KEXT_OVERRIDE;
};

/* The kernel looks this class up without checking that IOStorageFamily is there. */
class IOMedia : public IOService
{
	OSDeclareDefaultStructors(IOMedia);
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
OSDefineMetaClassAndStructors(IOMedia, IOService);
OSDefineMetaClassAndStructors(UVMPlatformExpert, IOPlatformExpert);

UVMCPU *
UVMCPU::add(IOService *platform, IOCPUInterruptController *controller, uint32_t number)
{
	char name[8];
	UVMCPU *cpu = OSTypeAlloc(UVMCPU);

	if (cpu == NULL || !cpu->init() || !cpu->attach(platform) || !cpu->start(platform)) {
		panic("UVMCPU: processor %u", number);
	}
	snprintf(name, sizeof(name), "CPU%u", number);
	cpu->cpuName = OSSymbol::withCString(name);
	cpu->controller = controller;
	cpu->lapicID = number;
	cpu->setCPUNumber(number);
	if (ml_processor_register((cpu_id_t)cpu, number, &cpu->machProcessor, number == 0, FALSE) != KERN_SUCCESS) {
		panic("UVMCPU: can't register processor %u", number);
	}
	return cpu;
}

bool
UVMCPU::startProcessor()
{
	kern_return_t ret = ml_processor_register((cpu_id_t)this, lapicID, &machProcessor, lapicID == 0, TRUE);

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
	return cpuName.get();
}

bool
UVMPlatformExpert::start(IOService *provider)
{
	uint32_t count = acpi_count_enabled_logical_processors() ?: 1;
	OSSharedPtr<OSArray> cpus = OSArray::withCapacity(count);

	if (!IOPlatformExpert::start(provider)) {
		return false;
	}
	IOLog("UVMPlatformExpert: %u processors\n", count);
	IOLog("This test kernel is built from source under the Apple Public Source License 2.0: https://github.com/0rg4n1z4t10n/macos-uvm\n");

	IOCPUInterruptController *controller = OSTypeAlloc(IOCPUInterruptController);
	if (controller->initCPUInterruptController(count) != kIOReturnSuccess) {
		panic("UVMPlatformExpert: no interrupt controller");
	}
	controller->attach(this);
	controller->registerCPUInterruptController();

	for (uint32_t i = 0; i < count; i++) {
		UVMCPU *cpu = UVMCPU::add(this, controller, i);
		cpus->setObject(cpu);
		cpu->release();
	}
	for (uint32_t i = 0; i < count; i++) {
		if (!OSDynamicCast(UVMCPU, cpus->getObject(i))->startProcessor()) {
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

#ifdef IOService_CreatePMAssertion_ID
kern_return_t
IOService::CreatePMAssertion_Impl(uint32_t assertionBits, uint64_t *assertionID, bool synced)
{
	return kIOReturnUnsupported;
}

kern_return_t
IOService::ReleasePMAssertion_Impl(uint64_t assertionID)
{
	return kIOReturnUnsupported;
}
#endif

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
