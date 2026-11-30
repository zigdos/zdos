/* winspool.h: the spooler (GDI.ZDL's): no printers, so none to open
   or list */
#ifndef ZDOS_WINSPOOL_H
#define ZDOS_WINSPOOL_H
#pragma GCC system_header
#include "windows.h"
#ifdef __cplusplus
extern "C" {
#endif

#define PRINTER_ENUM_DEFAULT 0x00000001
#define PRINTER_ENUM_LOCAL 0x00000002
#define PRINTER_ENUM_CONNECTIONS 0x00000004
#define PRINTER_ENUM_NAME 0x00000008
#define PRINTER_ENUM_REMOTE 0x00000010
#define PRINTER_ENUM_SHARED 0x00000020
#define PRINTER_ENUM_NETWORK 0x00000040
#define PRINTER_ACCESS_ADMINISTER 0x00000004
#define PRINTER_ACCESS_USE 0x00000008
#define PRINTER_ALL_ACCESS 0x000F000C
#define DC_FIELDS 1
#define DC_PAPERS 2
#define DC_PAPERSIZE 3
#define DC_MINEXTENT 4
#define DC_MAXEXTENT 5
#define DC_BINS 6
#define DC_DUPLEX 7
#define DC_SIZE 8
#define DC_EXTRA 9
#define DC_VERSION 10
#define DC_DRIVER 11
#define DC_BINNAMES 12
#define DC_ENUMRESOLUTIONS 13
#define DC_FILEDEPENDENCIES 14
#define DC_TRUETYPE 15
#define DC_PAPERNAMES 16
#define DC_ORIENTATION 17
#define DC_COPIES 18
#define DC_COLLATE 22
#define DC_COLORDEVICE 32

typedef struct _PRINTER_DEFAULTSW {
    LPWSTR pDatatype;
    LPDEVMODEW pDevMode;
    ACCESS_MASK DesiredAccess;
} PRINTER_DEFAULTSW, *PPRINTER_DEFAULTSW, *LPPRINTER_DEFAULTSW;
typedef struct _PRINTER_DEFAULTSA {
    LPSTR pDatatype;
    LPDEVMODEA pDevMode;
    ACCESS_MASK DesiredAccess;
} PRINTER_DEFAULTSA, *PPRINTER_DEFAULTSA, *LPPRINTER_DEFAULTSA;

typedef struct _PRINTER_INFO_1W { DWORD Flags; LPWSTR pDescription, pName, pComment; } PRINTER_INFO_1W, *PPRINTER_INFO_1W, *LPPRINTER_INFO_1W;
typedef struct _PRINTER_INFO_2W {
    LPWSTR pServerName, pPrinterName, pShareName, pPortName, pDriverName, pComment, pLocation;
    LPDEVMODEW pDevMode;
    LPWSTR pSepFile, pPrintProcessor, pDatatype, pParameters;
    PSECURITY_DESCRIPTOR pSecurityDescriptor;
    DWORD Attributes, Priority, DefaultPriority, StartTime, UntilTime, Status, cJobs, AveragePPM;
} PRINTER_INFO_2W, *PPRINTER_INFO_2W, *LPPRINTER_INFO_2W;
typedef struct _PRINTER_INFO_2A {
    LPSTR pServerName, pPrinterName, pShareName, pPortName, pDriverName, pComment, pLocation;
    LPDEVMODEA pDevMode;
    LPSTR pSepFile, pPrintProcessor, pDatatype, pParameters;
    PSECURITY_DESCRIPTOR pSecurityDescriptor;
    DWORD Attributes, Priority, DefaultPriority, StartTime, UntilTime, Status, cJobs, AveragePPM;
} PRINTER_INFO_2A, *PPRINTER_INFO_2A, *LPPRINTER_INFO_2A;
typedef struct _PRINTER_INFO_4W { LPWSTR pPrinterName, pServerName; DWORD Attributes; } PRINTER_INFO_4W, *PPRINTER_INFO_4W, *LPPRINTER_INFO_4W;
typedef struct _PRINTER_INFO_5W {
    LPWSTR pPrinterName, pPortName;
    DWORD Attributes, DeviceNotSelectedTimeout, TransmissionRetryTimeout;
} PRINTER_INFO_5W, *PPRINTER_INFO_5W, *LPPRINTER_INFO_5W;
typedef struct _PRINTER_INFO_8W { LPDEVMODEW pDevMode; } PRINTER_INFO_8W, *PPRINTER_INFO_8W, *LPPRINTER_INFO_8W;
typedef struct _PRINTER_INFO_9W { LPDEVMODEW pDevMode; } PRINTER_INFO_9W, *PPRINTER_INFO_9W, *LPPRINTER_INFO_9W;
typedef struct _PRINTER_INFO_8A { LPDEVMODEA pDevMode; } PRINTER_INFO_8A, *PPRINTER_INFO_8A, *LPPRINTER_INFO_8A;
typedef struct _PRINTER_INFO_9A { LPDEVMODEA pDevMode; } PRINTER_INFO_9A, *PPRINTER_INFO_9A, *LPPRINTER_INFO_9A;

BOOL WINAPI OpenPrinterW(LPWSTR, LPHANDLE, LPPRINTER_DEFAULTSW);
BOOL WINAPI OpenPrinterA(LPSTR, LPHANDLE, LPPRINTER_DEFAULTSA);
BOOL WINAPI ClosePrinter(HANDLE);
BOOL WINAPI GetPrinterW(HANDLE, DWORD, LPBYTE, DWORD, LPDWORD);
BOOL WINAPI GetPrinterA(HANDLE, DWORD, LPBYTE, DWORD, LPDWORD);
LONG WINAPI DocumentPropertiesW(HWND, HANDLE, LPWSTR, PDEVMODEW, PDEVMODEW, DWORD);
LONG WINAPI DocumentPropertiesA(HWND, HANDLE, LPSTR, PDEVMODEA, PDEVMODEA, DWORD);
BOOL WINAPI SetPortW(LPWSTR, LPWSTR, DWORD, LPBYTE);
BOOL WINAPI SetPortA(LPSTR, LPSTR, DWORD, LPBYTE);
BOOL WINAPI EnumPrintersW(DWORD, LPWSTR, DWORD, LPBYTE, DWORD, LPDWORD, LPDWORD);
BOOL WINAPI EnumPrintersA(DWORD, LPSTR, DWORD, LPBYTE, DWORD, LPDWORD, LPDWORD);
BOOL WINAPI GetDefaultPrinterW(LPWSTR, LPDWORD);
BOOL WINAPI GetDefaultPrinterA(LPSTR, LPDWORD);
int WINAPI DeviceCapabilitiesW(LPCWSTR, LPCWSTR, WORD, LPWSTR, const DEVMODEW *);
int WINAPI DeviceCapabilitiesA(LPCSTR, LPCSTR, WORD, LPSTR, const DEVMODEA *);

#ifdef UNICODE
#define PRINTER_DEFAULTS PRINTER_DEFAULTSW
#define PPRINTER_DEFAULTS PPRINTER_DEFAULTSW
#define LPPRINTER_DEFAULTS LPPRINTER_DEFAULTSW
#define PRINTER_INFO_1 PRINTER_INFO_1W
#define PRINTER_INFO_2 PRINTER_INFO_2W
#define PPRINTER_INFO_2 PPRINTER_INFO_2W
#define LPPRINTER_INFO_2 LPPRINTER_INFO_2W
#define PRINTER_INFO_4 PRINTER_INFO_4W
#define PRINTER_INFO_5 PRINTER_INFO_5W
#define PRINTER_INFO_8 PRINTER_INFO_8W
#define PRINTER_INFO_9 PRINTER_INFO_9W
#define OpenPrinter OpenPrinterW
#define GetPrinter GetPrinterW
#define DocumentProperties DocumentPropertiesW
#define SetPort SetPortW
#define EnumPrinters EnumPrintersW
#define GetDefaultPrinter GetDefaultPrinterW
#define DeviceCapabilities DeviceCapabilitiesW
#else
#define PRINTER_DEFAULTS PRINTER_DEFAULTSA
#define PPRINTER_DEFAULTS PPRINTER_DEFAULTSA
#define LPPRINTER_DEFAULTS LPPRINTER_DEFAULTSA
#define PRINTER_INFO_2 PRINTER_INFO_2A
#define PPRINTER_INFO_2 PPRINTER_INFO_2A
#define LPPRINTER_INFO_2 LPPRINTER_INFO_2A
#define PRINTER_INFO_8 PRINTER_INFO_8A
#define PRINTER_INFO_9 PRINTER_INFO_9A
#define OpenPrinter OpenPrinterA
#define GetPrinter GetPrinterA
#define DocumentProperties DocumentPropertiesA
#define SetPort SetPortA
#define EnumPrinters EnumPrintersA
#define GetDefaultPrinter GetDefaultPrinterA
#define DeviceCapabilities DeviceCapabilitiesA
#endif

#ifdef __cplusplus
}
#endif
#endif
