/* <ws2spi.h>: the Winsock catalog for providers (WS2.ZDL): MSAFD
   Tcpip's TCP and UDP, mswsock's. Link -lws2. */
#pragma once
#pragma GCC system_header
#include "winsock2.h"
#ifdef __cplusplus
extern "C" {
#endif
int WINAPI WSCEnumProtocols(LPINT, LPWSAPROTOCOL_INFOW, LPDWORD, LPINT);
int WINAPI WSCGetProviderPath(LPGUID, WCHAR *, LPINT, LPINT);
#ifdef __cplusplus
}
#endif
