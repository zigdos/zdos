#pragma once
#pragma GCC system_header
#ifndef _ZDOS_ERROR_H_
#define _ZDOS_ERROR_H_

#ifdef __cplusplus
extern "C" {
#endif

/* glibc's: "PROGRAM: message: strerror(errnum)" on stderr (errnum 0:
   without it), then exit(status) unless status is 0 */
void error(int status, int errnum, const char *format, ...) __attribute__((format(printf, 3, 4)));
/* "PROGRAM:FILE:LINE: message ..." */
void error_at_line(int status, int errnum, const char *file, unsigned int line, const char *format, ...)
    __attribute__((format(printf, 5, 6)));
extern unsigned int error_message_count;
extern int error_one_per_line; /* error_at_line: a line once in a row */
extern void (*error_print_progname)(void); /* prints the name instead */

#ifdef __cplusplus
}
#endif
#endif
