/*******************************************************************************
 * @file
 * @brief Core application logic.
 *******************************************************************************
 * # License
 * <b>Copyright 2024 Silicon Laboratories Inc. www.silabs.com</b>
 *******************************************************************************
 *
 * SPDX-License-Identifier: Zlib
 *
 * The licensor of this software is Silicon Laboratories Inc.
 *
 * This software is provided 'as-is', without any express or implied
 * warranty. In no event will the authors be held liable for any damages
 * arising from the use of this software.
 *
 * Permission is granted to anyone to use this software for any purpose,
 * including commercial applications, and to alter it and redistribute it
 * freely, subject to the following restrictions:
 *
 * 1. The origin of this software must not be misrepresented; you must not
 *    claim that you wrote the original software. If you use this software
 *    in a product, an acknowledgment in the product documentation would be
 *    appreciated but is not required.
 * 2. Altered source versions must be plainly marked as such, and must not be
 *    misrepresented as being the original software.
 * 3. This notice may not be removed or altered from any source distribution.
 *
 * MODIFIED for the Sonoff NSPanel Pro Gen1 (this is not the original Silicon Labs
 * file): added a boot-loop guard and the `nspguard` CLI command, see below.
 *
 ******************************************************************************/

// Define module name for Power Manager debuging feature.
#define CURRENT_MODULE_NAME "OPENTHREAD_SAMPLE_APP"

#include <assert.h>
#include <openthread-core-config.h>
#include <openthread/config.h>

#include <openthread/cli.h>
#include <openthread/diag.h>
#include <openthread/tasklet.h>

#include "app.h"
#include "openthread-system.h"

#include "reset_util.h"

#include "sl_component_catalog.h"
#include "sl_memory_manager.h"
#ifdef SL_CATALOG_POWER_MANAGER_PRESENT
#include "sl_power_manager.h"
#endif

#ifdef SL_CATALOG_KERNEL_PRESENT
#include "sl_ot_rtos_adaptation.h"
#endif // SL_CATALOG_KERNEL_PRESENT

#if (defined(SL_CATALOG_BTN0_PRESENT) || defined(SL_CATALOG_BTN1_PRESENT))
#include "sl_button.h"
#include "sl_simple_button.h"
#endif

/**
 * This function initializes the CLI app.
 *
 * @param[in]  aInstance  The OpenThread instance structure.
 *
 */
extern void otAppCliInit(otInstance *aInstance);

#if OPENTHREAD_CONFIG_MULTIPLE_INSTANCE_ENABLE && !OPENTHREAD_CONFIG_MULTIPLE_STATIC_INSTANCE_ENABLE
static uint8_t *sOtInstanceBuffer = NULL;
#endif
static otInstance *sInstance      = NULL;
static bool        sButtonPressed = false;
static bool        sStayAwake     = true;

#if (defined(SL_CATALOG_BTN0_PRESENT) || defined(SL_CATALOG_BTN1_PRESENT))
void sl_button_on_change(const sl_button_t *handle)
{
    if (sl_button_get_state(handle) == SL_SIMPLE_BUTTON_PRESSED)
    {
        sButtonPressed = true;
#ifdef SL_CATALOG_KERNEL_PRESENT
        sl_ot_rtos_set_pending_event(SL_OT_RTOS_EVENT_APP);
#endif
        otSysEventSignalPending();
    }
}
#endif

void sl_ot_rtos_application_tick(void)
{
    if (sButtonPressed)
    {
        sButtonPressed = false;
        sStayAwake     = !sStayAwake;
        if (sStayAwake)
        {
#ifdef SL_CATALOG_POWER_MANAGER_PRESENT
            sl_power_manager_add_em_requirement(SL_POWER_MANAGER_EM1);
#endif
        }
        else
        {
#ifdef SL_CATALOG_POWER_MANAGER_PRESENT
            sl_power_manager_remove_em_requirement(SL_POWER_MANAGER_EM1);
#endif
        }
    }
}

/*
 * Provide, if required an "otPlatLog()" function
 */
#if OPENTHREAD_CONFIG_LOG_OUTPUT == OPENTHREAD_CONFIG_LOG_OUTPUT_APP
void otPlatLog(otLogLevel aLogLevel, otLogRegion aLogRegion, const char *aFormat, ...)
{
    OT_UNUSED_VARIABLE(aLogLevel);
    OT_UNUSED_VARIABLE(aLogRegion);
    OT_UNUSED_VARIABLE(aFormat);

    va_list ap;
    va_start(ap, aFormat);
    otCliPlatLogv(aLogLevel, aLogRegion, aFormat, ap);
    va_end(ap);
}
#endif

/*
 * NSPanel boot-loop guard.
 *
 * The radio in the NSPanel Pro has no reset line from the host, so a firmware
 * that keeps crashing would never get back to the Gecko bootloader on its own.
 * A counter in .noinit RAM (survives resets, not power loss) counts crash or
 * watchdog resets that happen before the firmware has run stably for
 * BOOT_GUARD_STABLE_MS. After
 * BOOT_GUARD_MAX_FAST_BOOTS such boots we jump to the bootloader, which is
 * reachable over the same UART (PD1/PD0, 115200).
 */
#include "btl_interface.h"
#include <string.h>
#include <openthread/dataset.h>
#include <openthread/error.h>
#include <openthread/ip6.h>
#include <openthread/thread.h>
#include <openthread/platform/alarm-milli.h>

#define BOOT_GUARD_MAGIC 0x4E535047u /* "NSPG" */
#define BOOT_GUARD_MAX_FAST_BOOTS 3u
#define BOOT_GUARD_STABLE_MS 120000u

/*
 * Only resets caused by a failure count towards the guard. Power-on,
 * brown-out, pin, software (CLI "reset") and bootloader resets never do,
 * so power flicker or deliberate reboots cannot strand the radio in the
 * bootloader. Values are the legacy HAL base reset types (reset-def.h).
 */
extern uint8_t  halGetResetInfo(void);
extern uint16_t halGetExtendedResetInfo(void);

#define NSP_RESET_POWERON 0x04u
#define NSP_RESET_WATCHDOG 0x05u
#define NSP_RESET_CRASH 0x07u
#define NSP_RESET_FLASH 0x08u
#define NSP_RESET_FATAL 0x09u
#define NSP_RESET_FAULT 0x0Au
#define NSP_RESET_BROWNOUT 0x0Bu

static volatile uint32_t sBootGuard[2] __attribute__((section(".noinit")));
static bool              sBootGuardCleared = false;
static uint16_t          sBootGuardReason  = 0;
static bool              sBootGuardCounted = false;

static bool boot_guard_is_failure(uint8_t aBase)
{
    switch (aBase)
    {
    case NSP_RESET_WATCHDOG:
    case NSP_RESET_CRASH:
    case NSP_RESET_FLASH:
    case NSP_RESET_FATAL:
    case NSP_RESET_FAULT:
        return true;
    default:
        return false;
    }
}

static void boot_guard_on_boot(void)
{
    uint8_t base = halGetResetInfo();

    sBootGuardReason = halGetExtendedResetInfo();

    if (sBootGuard[0] != BOOT_GUARD_MAGIC || base == NSP_RESET_POWERON || base == NSP_RESET_BROWNOUT)
    {
        sBootGuard[0] = BOOT_GUARD_MAGIC;
        sBootGuard[1] = 0;
    }

    if (!boot_guard_is_failure(base))
    {
        return;
    }

    sBootGuardCounted = true;
    sBootGuard[1]++;

    if (sBootGuard[1] >= BOOT_GUARD_MAX_FAST_BOOTS)
    {
        sBootGuard[1] = 0;
        bootloader_rebootAndInstall();
    }
}

static otError nsp_cmd_guard(void *aContext, uint8_t aArgsLength, char *aArgs[])
{
    OT_UNUSED_VARIABLE(aContext);

    if (aArgsLength >= 1 && strcmp(aArgs[0], "crash") == 0)
    {
        otCliOutputFormat("nspanel: simulating a crash\r\n");
        __builtin_trap();
    }

    otCliOutputFormat("reset 0x%04x counted=%s failures=%lu/%u stable=%s\r\n", sBootGuardReason,
                      sBootGuardCounted ? "yes" : "no", (unsigned long)sBootGuard[1], BOOT_GUARD_MAX_FAST_BOOTS,
                      sBootGuardCleared ? "yes" : "no");
    return OT_ERROR_NONE;
}

static const otCliCommand kNspCommands[] = {{"nspguard", nsp_cmd_guard}};

static void boot_guard_tick(void)
{
    if (!sBootGuardCleared && otPlatAlarmMilliGetNow() > BOOT_GUARD_STABLE_MS)
    {
        sBootGuard[1]     = 0;
        sBootGuardCleared = true;
    }
}

void sl_ot_create_instance(void)
{
    boot_guard_on_boot();

#if OPENTHREAD_CONFIG_MULTIPLE_INSTANCE_ENABLE
#if !OPENTHREAD_CONFIG_MULTIPLE_STATIC_INSTANCE_ENABLE
    size_t otInstanceBufferLength = 0;

    // Call to query the buffer size
    (void)otInstanceInit(NULL, &otInstanceBufferLength);

    // Call to allocate the buffer
    sOtInstanceBuffer = (uint8_t *)sl_malloc(otInstanceBufferLength);
    assert(sOtInstanceBuffer);

    // Initialize OpenThread with the buffer
    sInstance = otInstanceInit(sOtInstanceBuffer, &otInstanceBufferLength);
#else
    sInstance = otInstanceInitMultiple(0);
#endif
#else
    sInstance = otInstanceInitSingle();
#endif
    assert(sInstance);
}

void sl_ot_cli_init(void)
{
    otAppCliInit(sInstance);
    (void)otCliSetUserCommands(kNspCommands, (uint8_t)(sizeof(kNspCommands) / sizeof(kNspCommands[0])), NULL);
}

/******************************************************************************
 * Application Init.
 *****************************************************************************/

void app_init(void)
{
    OT_SETUP_RESET_JUMP(argv);

    otCliOutputFormat("nspanel: reset 0x%04x guard %s, failures %lu/%u\r\n", sBootGuardReason,
                      sBootGuardCounted ? "counted" : "ignored", (unsigned long)sBootGuard[1],
                      BOOT_GUARD_MAX_FAST_BOOTS);

    /*
     * NSPanel autostart: the radio has no host software driving it at boot,
     * so if a network was committed earlier, bring Thread up on our own.
     * The dataset lives in NVM3 and survives resets and power loss.
     */
    if (otDatasetIsCommissioned(sInstance))
    {
        otError ifErr     = otIp6SetEnabled(sInstance, true);
        otError threadErr = otThreadSetEnabled(sInstance, true);
        otCliOutputFormat("nspanel: autostart ifconfig=%s thread=%s\r\n", otThreadErrorToString(ifErr),
                          otThreadErrorToString(threadErr));
    }
    else
    {
        otCliOutputFormat("nspanel: no dataset, waiting for configuration\r\n");
    }
}

/******************************************************************************
 * Application Process Action.
 *****************************************************************************/
void app_process_action(void)
{
    otTaskletsProcess(sInstance);
    otSysProcessDrivers(sInstance);
    boot_guard_tick();
}

/******************************************************************************
 * Application Exit.
 *****************************************************************************/
void app_exit(void)
{
    otInstanceFinalize(sInstance);
#if OPENTHREAD_CONFIG_MULTIPLE_INSTANCE_ENABLE && !OPENTHREAD_CONFIG_MULTIPLE_STATIC_INSTANCE_ENABLE
    sl_free(sOtInstanceBuffer);
#endif
    // TO DO : pseudo reset?
}
