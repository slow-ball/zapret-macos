#pragma once
#include <errno.h>
#include <stdbool.h>
#include <unistd.h>

struct tx_stats { unsigned long long retries, failures; bool saturated; };

// BPF writes one complete frame. Replaying a short write could duplicate traffic.
static inline bool tx_frame(struct tx_stats *stats, int fd, const void *buf, size_t len,
                             ssize_t (*send_frame)(int, const void *, size_t), int (*pause_us)(useconds_t))
{
	for (unsigned attempt = 0;; attempt++) {
		ssize_t n;
		do { n = send_frame(fd, buf, len); } while (n < 0 && errno == EINTR);
		if (n == (ssize_t)len) { stats->saturated = false; return true; }
		if (n >= 0) errno = EIO;
		if (attempt || stats->saturated || (errno != EAGAIN && errno != ENOBUFS)) {
			stats->saturated = errno == EAGAIN || errno == ENOBUFS;
			stats->failures++;
			return false;
		}
		stats->retries++;
		pause_us(500);
	}
}
