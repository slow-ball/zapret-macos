#include <assert.h>
#include <stdio.h>
#include "../engine/nfq/tx_policy.h"
static int script[4], calls, delays;
static ssize_t fake_write(int fd, const void *buf, size_t len)
{
	assert(fd == 42 && buf && len == 4 && calls < 4);
	int v = script[calls++];
	if (v < 0) { errno = -v; return -1; }
	return v;
}
static int fake_sleep(useconds_t t) { assert(t == 500); delays++; return 0; }
static struct tx_stats stats;
static bool run(int a, int b, int c)
{
	script[0]=a; script[1]=b; script[2]=c; calls=delays=0;
	return tx_frame(&stats,42,"test",4,fake_write,fake_sleep);
}
int main(void)
{
	assert(run(4,0,0) && !delays && calls==1);
	assert(run(-EINTR,-ENOBUFS,4) && delays==1 && calls==3);
	assert(!run(-EAGAIN,-ENOBUFS,4) && errno==ENOBUFS && calls==2 && delays==1);
	assert(!run(-ENOBUFS,4,0) && !delays && calls==1);
	assert(run(4,0,0) && !stats.saturated);
	assert(!run(1,4,0) && errno==EIO && calls==1);
	assert(!run(-ENETDOWN,4,0) && errno==ENETDOWN && calls==1);
	assert(stats.retries==2 && stats.failures==4);
	puts("BPF queue fixtures OK");
}
