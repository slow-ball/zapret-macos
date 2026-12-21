#include "checksum.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

int main(void)
{
    uint8_t bytes[40];
    for (unsigned offset=0; offset<8; ++offset) {
        memset(bytes, 0, sizeof(bytes));
        uint8_t *src=bytes+offset, *dst=src+16;
        src[0]=dst[0]=0x20; src[1]=dst[1]=1; src[15]=1; dst[15]=2;
        // Pseudo-header for an 8-byte UDP segment, without payload sum.
        assert(ntohs(csum_ipv6_magic(src,dst,8,IPPROTO_UDP,0)) == (uint16_t)~(0x2001*2+3+8+17));
    }
    puts("IPv6 checksums at all offsets OK");
}
