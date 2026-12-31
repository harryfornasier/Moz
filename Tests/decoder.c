/* Whether Windows, or Wine, can decode AAC: ends with 0 if so. */
#define COBJMACROS
#include <windows.h>
#include <objbase.h>

static const GUID decoder = {0x32d186a7, 0x218f, 0x4c75, {0x88, 0x76, 0xdd, 0x77, 0x27, 0x3a, 0x89, 0x99}};
static const GUID transform = {0xbf94c121, 0x5b05, 0x4e6f, {0x80, 0x00, 0xba, 0x59, 0x89, 0x61, 0x41, 0x4d}};

void WINAPI entry(void)
{
    IUnknown *object = NULL;

    CoInitializeEx(NULL, COINIT_MULTITHREADED);
    ExitProcess(CoCreateInstance(&decoder, NULL, CLSCTX_INPROC_SERVER, &transform, (void **)&object) != S_OK || !object);
}
