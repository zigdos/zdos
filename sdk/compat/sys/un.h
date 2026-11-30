#pragma once
#pragma GCC system_header
#ifndef _ZDOS_SYS_UN_H_
#define _ZDOS_SYS_UN_H_

#include <sys/socket.h>

struct sockaddr_un {
    sa_family_t sun_family;
    char sun_path[108];
};

#endif
