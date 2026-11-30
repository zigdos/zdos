/* <roapi.h>: the Windows Runtime's start and activation (OLE.ZDL):
 * the classes a program registers only (no system ones here) */
#pragma once
#pragma GCC system_header
#include "objbase.h"
#include "winstring.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum RO_INIT_TYPE { RO_INIT_SINGLETHREADED = 0, RO_INIT_MULTITHREADED = 1 } RO_INIT_TYPE;
typedef struct _RO_REGISTRATION_COOKIE *RO_REGISTRATION_COOKIE;
typedef HRESULT(WINAPI *PFNGETACTIVATIONFACTORY)(HSTRING, IUnknown **);
typedef struct APARTMENT_SHUTDOWN_REGISTRATION_COOKIE__ *APARTMENT_SHUTDOWN_REGISTRATION_COOKIE;

HRESULT WINAPI RoInitialize(RO_INIT_TYPE);
void WINAPI RoUninitialize(void);
HRESULT WINAPI RoGetActivationFactory(HSTRING, REFIID, void **);
HRESULT WINAPI RoActivateInstance(HSTRING, IUnknown **);
HRESULT WINAPI RoRegisterActivationFactories(HSTRING *, PFNGETACTIVATIONFACTORY *, UINT32, RO_REGISTRATION_COOKIE *);
void WINAPI RoRevokeActivationFactories(RO_REGISTRATION_COOKIE);
HRESULT WINAPI RoGetApartmentIdentifier(UINT64 *);
HRESULT WINAPI RoRegisterForApartmentShutdown(IUnknown *, UINT64 *, APARTMENT_SHUTDOWN_REGISTRATION_COOKIE *);
HRESULT WINAPI RoUnregisterForApartmentShutdown(APARTMENT_SHUTDOWN_REGISTRATION_COOKIE);

/* errors (roerrorapi.h's): no debugger takes them (FALSE) */
BOOL WINAPI RoOriginateError(HRESULT, HSTRING);
BOOL WINAPI RoOriginateErrorW(HRESULT, UINT, PCWSTR);
BOOL WINAPI RoTransformError(HRESULT, HRESULT, HSTRING);
BOOL WINAPI RoTransformErrorW(HRESULT, HRESULT, UINT, PCWSTR);
HRESULT WINAPI SetRestrictedErrorInfo(IUnknown *);
HRESULT WINAPI GetRestrictedErrorInfo(IUnknown **);

#ifdef __cplusplus
}
#endif
