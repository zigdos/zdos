/* <crtdbg.h>: Microsoft's debug heap and reports; ZDOS's C library
   has none: as a release build (they do nothing) */
#pragma once
#pragma GCC system_header
#define _CRTDBG_ALLOC_MEM_DF 0x01
#define _CRTDBG_DELAY_FREE_MEM_DF 0x02
#define _CRTDBG_CHECK_ALWAYS_DF 0x04
#define _CRTDBG_LEAK_CHECK_DF 0x20
#define _CRTDBG_REPORT_FLAG (-1)
#define _CRT_WARN 0
#define _CRT_ERROR 1
#define _CRT_ASSERT 2
#define _CRTDBG_MODE_FILE 0x1
#define _CRTDBG_MODE_DEBUG 0x2
#define _CRTDBG_MODE_WNDW 0x4
#define _CRTDBG_FILE_STDERR ((void *)-5)
#define _ASSERT(e) ((void)0)
#define _ASSERTE(e) ((void)0)
#define _ASSERT_EXPR(e, m) ((void)0)
#define _RPT0(t, m) ((void)0)
#define _RPT1(t, m, a) ((void)0)
#define _RPT2(t, m, a, b) ((void)0)
#define _RPT3(t, m, a, b, c) ((void)0)
#define _RPT4(t, m, a, b, c, d) ((void)0)
#define _RPTF0(t, m) ((void)0)
#define _RPTF1(t, m, a) ((void)0)
#define _RPTF2(t, m, a, b) ((void)0)
#define _RPTW0(t, m) ((void)0)
#define _RPTW1(t, m, a) ((void)0)
#define _CrtSetDbgFlag(f) 0
#define _CrtSetReportMode(t, m) 0
#define _CrtSetReportFile(t, f) ((void *)0)
#define _CrtSetBreakAlloc(n) 0L
#define _CrtDumpMemoryLeaks() 0
#define _CrtCheckMemory() 1
#define _CrtIsValidHeapPointer(p) 1
#define _CrtDbgBreak() ((void)0)
#define _malloc_dbg(n, t, f, l) malloc(n)
#define _calloc_dbg(c, n, t, f, l) calloc(c, n)
#define _realloc_dbg(p, n, t, f, l) realloc(p, n)
#define _free_dbg(p, t) free(p)
#define _NORMAL_BLOCK 1
#define _CLIENT_BLOCK 4
