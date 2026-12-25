/* uvm_resources.cpp: the kernel notes which resources are published (and IOFindBSDRoot waits 30 seconds for the note on IOBSD) only
 * when some driver matches IOResources. On a Mac there are many, here it is this one, which does nothing. */
#include <IOKit/IOService.h>

class UVMResources : public IOService
{
	OSDeclareDefaultStructors(UVMResources);
};

OSDefineMetaClassAndStructors(UVMResources, IOService);
