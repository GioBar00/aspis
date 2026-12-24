// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#ifndef ASPIS_RESOLVER_SHIM_H
#define ASPIS_RESOLVER_SHIM_H

#include <stddef.h>

/// Writes the addresses of the system's DNS servers to `out`, one per line, and returns how many.
/// Swift cannot call libresolv itself: `resolv.h` is in no module and renames its functions by macro.
int aspis_system_dns_servers(char *out, size_t size);

/// Writes the domains that the network gives its devices, such as "fritz.box", in the same way.
int aspis_system_search_domains(char *out, size_t size);

#endif
