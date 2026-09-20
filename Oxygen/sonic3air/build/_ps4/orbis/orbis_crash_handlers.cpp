/* Sonic 3 A.I.R. PS4 port - installs orbis-compat's crash handlers.
 *
 * Adapted from RetroArch ps4/orbis_crash_handlers.cpp (MIT, same maintainer). The RetroArch version
 * had to point orbis_log / orbis_log_fatal at its own ps4_log channel first; here ps4_app_init()
 * (orbis-compat optional/ps4_app.cpp) already registers both sinks - a file on /data for ordinary
 * lines, klog-first for fatal ones - so the only thing left to do is to install the handlers.
 *
 * ⚠ THAT ORDER IS NOT A PREFERENCE. sceKernelDebugOutText is synchronous and has returned by the
 * time the call returns; a file write may not have reached the disk when the process dies, which is
 * the one moment the line matters most. It was a UDP datagram until 2026-09-20, for the same reason
 * inverted: a datagram needs the process to live long enough for the network stack to send it.
 *
 * ⚠ CALL IT AFTER ps4_app_init(). installCrashHandlers() reports what it managed through orbis_log,
 * and before ps4_app_init() that is a null sink: the handlers would be installed and nothing would
 * say so, and a later "fatal: signal" line would go nowhere either.
 *
 * ⚠ AND IT DOES NOT REPLACE orbis_abort_report.c, which catches a different class entirely:
 * abort_message() and __assert_fail() are CALLS a dying library makes on purpose, not signals.
 *
 * SPDX-License-Identifier: MIT
 */
#include <orbis_boot.h>

extern "C" void orbis_install_crash_handlers(void)
{
   orbis::installCrashHandlers();
}
