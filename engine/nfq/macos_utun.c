#ifdef __APPLE__

#include "macos_utun.h"

#include <errno.h>
#include <signal.h>
#include <fcntl.h>
#include <net/if_utun.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/event.h>
#include <sys/kern_control.h>
#include <sys/socket.h>
#include <sys/sys_domain.h>
#include <unistd.h>

int macos_utun_open(char *ifname, unsigned long ifname_size)
{
	if (getenv("ZAPRET_SHARED_UTUN")) {
		socklen_t len = (socklen_t)ifname_size;
		if (getsockopt(9, SYSPROTO_CONTROL, UTUN_OPT_IFNAME, ifname, &len) < 0 ||
		    strcmp(ifname, "utun50")) return -1;
		return 9;
	}
	const char *unit_text = getenv("ZAPRET_UTUN_UNIT");
	unsigned long unit = unit_text && *unit_text ? strtoul(unit_text, NULL, 10) : 51;
	if (unit < 1 || unit > 1024)
	{
		errno = EINVAL;
		return -1;
	}

	int fd = socket(PF_SYSTEM, SOCK_DGRAM, SYSPROTO_CONTROL);
	if (fd < 0) return -1;
	struct ctl_info info;
	memset(&info, 0, sizeof(info));
	strlcpy(info.ctl_name, UTUN_CONTROL_NAME, sizeof(info.ctl_name));
	if (ioctl(fd, CTLIOCGINFO, &info) < 0)
	{
		close(fd);
		return -1;
	}

	struct sockaddr_ctl addr;
	memset(&addr, 0, sizeof(addr));
	addr.sc_len = sizeof(addr);
	addr.sc_family = AF_SYSTEM;
	addr.ss_sysaddr = AF_SYS_CONTROL;
	addr.sc_id = info.ctl_id;
	addr.sc_unit = (uint32_t)unit;
	if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0)
	{
		close(fd);
		return -1;
	}

	socklen_t len = (socklen_t)ifname_size;
	if (getsockopt(fd, SYSPROTO_CONTROL, UTUN_OPT_IFNAME, ifname, &len) < 0)
	{
		close(fd);
		return -1;
	}
	return fd;
}

// The service shell retains descriptor 9 across worker replacements. No named
// socket or user-writable control file is involved in descriptor transfer.
int macos_utun_owner(void)
{
	char name[64] = {0};
	if (geteuid() || getenv("ZAPRET_SHARED_UTUN")) return 1;
	int fd = macos_utun_open(name, sizeof(name));
	if (fd < 0 || strcmp(name, "utun50") || dup2(fd, 9) < 0) return 1;
	if (fd != 9) close(fd);
	if (fcntl(9, F_SETFD, 0) || setenv("ZAPRET_SHARED_UTUN", "1", 1) ||
	    setenv("ZAPRET_HANDOFF_V2", "1", 1)) return 1;
	execl("/bin/bash", "bash", "/opt/zapret-macos/nfqws/run.sh", (char *)NULL);
	return 1;
}

// Do not consume packets until the previous reader has gone. A worker only
// reports ready after the BPF sender, capture, privilege drop and Lua init.
int macos_utun_ready(void)
{
	const char *prior = getenv("ZAPRET_PREVIOUS_PID");
	if (!prior || !*prior) return 0;
	char *end;
	long pid = strtol(prior, &end, 10);
	if (*end || pid <= 1 || pid > 999999 || !getenv("ZAPRET_SHARED_UTUN")) return -1;
	pid_t parent = getppid();
	if (parent <= 1) return -1;

	// Subscribe before telling the supervisor to stop the previous reader.
	// Older kernels may deny the subscription after the privilege drop.
	int queue = kqueue();
	struct kevent ev;
	EV_SET(&ev, (uintptr_t)pid, EVFILT_PROC, EV_ADD | EV_ONESHOT, NOTE_EXIT, 0, NULL);
	if (queue >= 0 && kevent(queue, &ev, 1, NULL, 0, NULL) < 0) {
		close(queue);
		queue = -1;
	}
	if (write(8, "R", 1) != 1) {
		if (queue >= 0) close(queue);
		return -1;
	}
	int ready = 0;
	if (queue >= 0) {
		struct timespec timeout = { 8, 0 };
		ready = kevent(queue, NULL, 0, &ev, 1, &timeout) == 1 &&
		        !(ev.flags & EV_ERROR) && (ev.fflags & NOTE_EXIT);
		close(queue);
	} else {
		for (int i = 0; i < 4000 && getppid() == parent; ++i) {
			if (kill((pid_t)pid, 0) == -1 && errno == ESRCH) { ready = 1; break; }
			usleep(2000);
		}
	}
	ready = ready && getppid() == parent && write(8, "A", 1) == 1;
	close(8);
	return ready ? 0 : -1;
}
#endif
