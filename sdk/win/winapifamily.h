/* <winapifamily.h>: which kind of program an API is for; here every
   one is a desktop program's (all partitions on) */
#pragma once
#pragma GCC system_header
#define WINAPI_PARTITION_DESKTOP 1
#define WINAPI_PARTITION_APP 1
#define WINAPI_PARTITION_PC_APP 1
#define WINAPI_PARTITION_PHONE_APP 0
#define WINAPI_PARTITION_SYSTEM 1
#define WINAPI_PARTITION_GAMES 1
#define WINAPI_FAMILY_DESKTOP_APP 100
#define WINAPI_FAMILY_PC_APP 2
#define WINAPI_FAMILY_SYSTEM 4
#ifndef WINAPI_FAMILY
#define WINAPI_FAMILY WINAPI_FAMILY_DESKTOP_APP
#endif
#define WINAPI_FAMILY_PARTITION(p) ((p) == 1)
#define WINAPI_FAMILY_ONE_PARTITION(f, p) ((f) == (p))
