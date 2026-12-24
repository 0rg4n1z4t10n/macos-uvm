#include <DriverKit/DriverKit.h>
OSSymbol *OSSymbol::table[4096];
static OSBooleanT yes(true), no(false);
OSBooleanT *const kOSBooleanTrue = &yes, *const kOSBooleanFalse = &no;
#include XNU_PARSER
