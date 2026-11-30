/* C++ in a Win32 program (zdos-c++ given -D_WIN32): libc++'s
   configuration taken first, as on ZDOS (its C library is ZDOS's,
   not Microsoft's runtime it assumes with _WIN32), then _WIN32 for
   the program's own #ifs. Known difference: on 32-bit x86,
   std::make_exception_ptr's destructor call (libc++ declares it
   __thiscall under _WIN32). */
#pragma once
#pragma GCC system_header
#ifdef __cplusplus
#include <__config>
#endif
#ifndef _WIN32
#define _WIN32 1
#endif
