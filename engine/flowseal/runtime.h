#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <sys/socket.h>

typedef bool (*flowseal_sender)(const char *iface, sa_family_t family, const void *packet, size_t length);
int flowseal_init(int argc, char **argv, flowseal_sender sender);
uint8_t flowseal_packet(const char *in, const char *out, const uint8_t *packet, size_t len,
                        uint8_t *modified, size_t *modified_len);
