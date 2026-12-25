/* uvm_platform.cpp: a platform driver for a PC-like VM, enough for 2013's kernel to count and start its processors. */
#include <IOKit/IOLib.h>
#include <IOKit/IOCPU.h>
#include <IOKit/IODeviceTreeSupport.h>
#include <IOKit/IOPlatformExpert.h>
extern "C" {
#include <kern/processor.h>
#include <i386/machine_routines.h>
}

class UVMCPU : public IOCPU
{
	OSDeclareDefaultStructors(UVMCPU);

	IOCPUInterruptController *controller;
	const OSSymbol *cpuName;
	uint32_t lapicID;

public:
	static UVMCPU *add(IOService *platform, IOCPUInterruptController *controller, uint32_t number, uint32_t lapicID);
	bool startProcessor();
	virtual void initCPU(bool boot);
	virtual void quiesceCPU(void);
	virtual kern_return_t startCPU(vm_offset_t start, vm_offset_t arg);
	virtual void haltCPU(void);
	virtual const OSSymbol *getCPUName(void);
};

class UVMPlatformExpert : public IOPlatformExpert
{
	OSDeclareDefaultStructors(UVMPlatformExpert);

public:
	virtual bool start(IOService *provider);
	virtual bool getModelName(char *name, int maxLength);
	virtual bool getMachineName(char *name, int maxLength);
	virtual int haltRestart(unsigned int type);
	virtual long getGMTTimeOfDay(void);
};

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
	cpu->setCPUNumber(number);
	if (ml_processor_register((cpu_id_t)cpu, lapicID, &cpu->machProcessor, number == 0, FALSE) != KERN_SUCCESS) {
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

static uint32_t
read32(addr64_t at)
{
	return ml_phys_read_word_64(at);
}

/* The local APICs that are switched on, from ACPI's MADT. The kernel leaves this to AppleACPIPlatform. */
static uint32_t
findProcessors(uint32_t *ids, uint32_t max)
{
	IORegistryEntry *entry = IORegistryEntry::fromPath("/efi/configuration-table/8868E871-E4F1-11D3-BC22-0080C73C8881", gIODTPlane);
	OSData *table = entry ? OSDynamicCast(OSData, entry->getProperty("table")) : NULL;
	uint32_t count = 0;

	if (table != NULL && table->getLength() >= sizeof(uint64_t)) {
		addr64_t xsdt = ml_phys_read_double_64(*(const uint64_t *)table->getBytesNoCopy() + 24);
		for (uint32_t at = 36; at < read32(xsdt + 4); at += 8) {
			addr64_t madt = ml_phys_read_double_64(xsdt + at);
			if (read32(madt) != 'CIPA') {
				continue;
			}
			for (uint32_t p = 44; p + 8 <= read32(madt + 4) && count < max;) {
				uint32_t head = read32(madt + p);
				if ((head & 0xff) == 0 && (read32(madt + p + 4) & 1)) {
					ids[count++] = head >> 24;
				}
				p += (head >> 8 & 0xff) ?: 8;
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
	UVMCPU *cpus[64];
	uint32_t ids[64], count;

	if (!IOPlatformExpert::start(provider)) {
		return false;
	}
	count = findProcessors(ids, 64);
	if (count == 0) {
		ids[0] = 0;
		count = 1;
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
		cpus[i] = UVMCPU::add(this, controller, i, ids[i]);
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
