/* <excpt.h>: structured exceptions' dispositions and filters'
   answers (winbase.h's) */
#pragma once
#pragma GCC system_header
#include "windows.h"
#ifndef ZDOS_EXCPT_H
#define ZDOS_EXCPT_H
typedef enum _EXCEPTION_DISPOSITION { ExceptionContinueExecution, ExceptionContinueSearch, ExceptionNestedException, ExceptionCollidedUnwind } EXCEPTION_DISPOSITION;
#endif
