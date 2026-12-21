#pragma once

#ifdef __APPLE__
int macos_utun_open(char *ifname, unsigned long ifname_size);
int macos_utun_owner(void);
int macos_utun_ready(void);
#endif
