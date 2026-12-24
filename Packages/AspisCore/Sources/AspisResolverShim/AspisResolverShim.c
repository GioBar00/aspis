// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#include "AspisResolverShim.h"

#include <netdb.h>
#include <resolv.h>
#include <string.h>
#include <sys/socket.h>

int aspis_system_dns_servers(char *out, size_t size) {
    if (size == 0) return 0;
    out[0] = '\0';

    struct __res_state state;
    memset(&state, 0, sizeof(state));
    if (res_ninit(&state) != 0) return 0;

    union res_sockaddr_union servers[MAXNS];
    int count = res_getservers(&state, servers, MAXNS);
    int written = 0;
    for (int i = 0; i < count; i++) {
        const struct sockaddr *address = (const struct sockaddr *)&servers[i];
        char host[NI_MAXHOST];
        if (address->sa_len == 0) continue;
        if (getnameinfo(address, address->sa_len, host, sizeof(host), NULL, 0, NI_NUMERICHOST) != 0) continue;
        if (strlen(out) + strlen(host) + 2 > size) break;
        strlcat(out, host, size);
        strlcat(out, "\n", size);
        written++;
    }
    res_ndestroy(&state);
    return written;
}

int aspis_system_search_domains(char *out, size_t size) {
    if (size == 0) return 0;
    out[0] = '\0';

    struct __res_state state;
    memset(&state, 0, sizeof(state));
    if (res_ninit(&state) != 0) return 0;

    int written = 0;
    for (int i = 0; i < MAXDNSRCH && state.dnsrch[i] != NULL; i++) {
        if (strlen(out) + strlen(state.dnsrch[i]) + 2 > size) break;
        strlcat(out, state.dnsrch[i], size);
        strlcat(out, "\n", size);
        written++;
    }
    res_ndestroy(&state);
    return written;
}
