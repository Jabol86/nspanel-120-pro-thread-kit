/*
 * NSPanel Pro Gen1 (EFR32MG21) UART pin probe.
 *
 * Purpose: find out which MG21 pins are wired to the PX30 UART (/dev/ttyS5)
 * without any risk of leaving the radio unreachable.
 *
 * Safety:
 *  - Watchdog (~8 s) is armed first. A watchdog reset or any fault reboots
 *    straight into the Gecko bootloader, which is known to work over UART.
 *  - Candidate pins are only ever configured as plain inputs (high-Z) while
 *    detecting, so nothing fights the host's TX line.
 *  - Whatever happens, after PROBE_TOTAL_MS the probe reboots into the
 *    bootloader, so the next image can be flashed over UART.
 *
 * Protocol (host side):
 *  - Host streams 0x55 at 115200 8N1 on its TX.
 *  - Probe finds the pin with the most edges = MG21 RX.
 *  - Probe tries TX candidates one by one (partner pin first) and on each sends
 *    "NSPROBE RX=Pxn TX=Pxn\r\n" lines for ~1.5 s, listening for 'K'.
 *  - On 'K' it prints a final "NSPROBE OK RX=.. TX=.." line a few times,
 *    plus the idle levels of all candidate pins, then reboots to bootloader.
 */
#include <stdint.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>

#include "em_device.h"
#include "em_chip.h"
#include "em_cmu.h"
#include "em_emu.h"
#include "em_gpio.h"
#include "em_usart.h"
#include "em_wdog.h"
#include "btl_interface.h"

#define PROBE_TOTAL_MS 90000u
#define BAUDRATE 115200u

typedef struct {
  uint8_t port;
  uint8_t pin;
} pin_t;

/* MG21 QFN32 GPIOs, without PA01/PA02 (SWCLK/SWDIO stay untouched). */
static const pin_t candidates[] = {
  { gpioPortA, 0 }, { gpioPortA, 3 }, { gpioPortA, 4 }, { gpioPortA, 5 },
  { gpioPortA, 6 }, { gpioPortB, 0 }, { gpioPortB, 1 }, { gpioPortC, 0 },
  { gpioPortC, 1 }, { gpioPortC, 2 }, { gpioPortC, 3 }, { gpioPortC, 4 },
  { gpioPortC, 5 }, { gpioPortD, 0 }, { gpioPortD, 1 }, { gpioPortD, 2 },
  { gpioPortD, 3 }, { gpioPortD, 4 },
};
#define N_CAND (sizeof(candidates) / sizeof(candidates[0]))

static uint32_t cycles_per_ms;

static void reboot_to_bootloader(void)
{
  bootloader_rebootAndInstall();
  NVIC_SystemReset();
  while (1) {
  }
}

void HardFault_Handler(void)
{
  reboot_to_bootloader();
}

void BusFault_Handler(void)
{
  reboot_to_bootloader();
}

void UsageFault_Handler(void)
{
  reboot_to_bootloader();
}

void MemManage_Handler(void)
{
  reboot_to_bootloader();
}

static void cyc_init(void)
{
  CoreDebug->DEMCR |= CoreDebug_DEMCR_TRCENA_Msk;
  DWT->CYCCNT = 0;
  DWT->CTRL |= DWT_CTRL_CYCCNTENA_Msk;
}

static uint32_t last_cyc;
static uint32_t total_ms;

/* Monotonic elapsed time in ms since start, safe across CYCCNT wrap. */
static uint32_t elapsed_ms(void)
{
  uint32_t c = DWT->CYCCNT;
  uint32_t d = c - last_cyc;
  if (d >= cycles_per_ms) {
    uint32_t ms = d / cycles_per_ms;
    total_ms += ms;
    last_cyc += ms * cycles_per_ms;
  }
  return total_ms;
}

static void check_deadline(void)
{
  WDOGn_Feed(WDOG0);
  if (elapsed_ms() > PROBE_TOTAL_MS) {
    reboot_to_bootloader();
  }
}

static char port_char(uint8_t port)
{
  return (char)('A' + port);
}

static void uart_route(const pin_t *rx, const pin_t *tx)
{
  USART_Enable(USART0, usartDisable);
  GPIO->USARTROUTE[0].ROUTEEN = 0;

  GPIO_PinModeSet((GPIO_Port_TypeDef)rx->port, rx->pin, gpioModeInput, 0);
  GPIO_PinModeSet((GPIO_Port_TypeDef)tx->port, tx->pin, gpioModePushPull, 1);

  GPIO->USARTROUTE[0].RXROUTE = ((uint32_t)rx->port << _GPIO_USART_RXROUTE_PORT_SHIFT)
                                | ((uint32_t)rx->pin << _GPIO_USART_RXROUTE_PIN_SHIFT);
  GPIO->USARTROUTE[0].TXROUTE = ((uint32_t)tx->port << _GPIO_USART_TXROUTE_PORT_SHIFT)
                                | ((uint32_t)tx->pin << _GPIO_USART_TXROUTE_PIN_SHIFT);
  GPIO->USARTROUTE[0].ROUTEEN = GPIO_USART_ROUTEEN_TXPEN;

  USART_Enable(USART0, usartEnable);
}

static void uart_unroute(const pin_t *tx)
{
  USART_Enable(USART0, usartDisable);
  GPIO->USARTROUTE[0].ROUTEEN = 0;
  /* Back to high-Z so a wrong guess stops driving the line. */
  GPIO_PinModeSet((GPIO_Port_TypeDef)tx->port, tx->pin, gpioModeDisabled, 0);
}

static void uart_puts(const char *s)
{
  while (*s) {
    USART_Tx(USART0, (uint8_t)*s++);
  }
  while (!(USART0->STATUS & USART_STATUS_TXC)) {
  }
}

static bool uart_got_k(void)
{
  bool got = false;
  while (USART0->STATUS & USART_STATUS_RXDATAV) {
    uint8_t b = (uint8_t)USART0->RXDATA;
    if (b == 'K') {
      got = true;
    }
  }
  return got;
}

static uint32_t read_all_inputs(void)
{
  /* Pack ports A..D DIN into one 32-bit word, 8 bits per port. */
  return (GPIO->P[0].DIN & 0xFF)
         | ((GPIO->P[1].DIN & 0xFF) << 8)
         | ((GPIO->P[2].DIN & 0xFF) << 16)
         | ((GPIO->P[3].DIN & 0xFF) << 24);
}

static uint32_t bitpos(const pin_t *p)
{
  return (uint32_t)p->port * 8u + p->pin;
}

int main(void)
{
  CHIP_Init();

  /* Arm the watchdog before anything that could hang. */
  CMU_ClockSelectSet(cmuClock_WDOG0, cmuSelect_LFRCO);
  CMU_ClockEnable(cmuClock_WDOG0, true);
  WDOG_Init_TypeDef wd = WDOG_INIT_DEFAULT;
  wd.perSel = wdogPeriod_256k; /* 256k / 32768 Hz = 8 s */
  WDOGn_Init(WDOG0, &wd);

  /* A previous watchdog reset means something went wrong: go to bootloader. */
  uint32_t cause = EMU->RSTCAUSE;
  EMU->CMD = EMU_CMD_RSTCAUSECLR;
  if (cause & EMU_RSTCAUSE_WDOG0) {
    reboot_to_bootloader();
  }

  /* Same clock source the Gecko bootloader uses for its UART. */
  CMU_HFRCODPLLBandSet(cmuHFRCODPLLFreq_38M0Hz);
  CMU_ClockSelectSet(cmuClock_SYSCLK, cmuSelect_HFRCODPLL);
  cycles_per_ms = CMU_ClockFreqGet(cmuClock_SYSCLK) / 1000u;
  cyc_init();
  last_cyc = DWT->CYCCNT;

  CMU_ClockEnable(cmuClock_GPIO, true);
  CMU_ClockEnable(cmuClock_USART0, true);

  /* All candidates as plain inputs (still high-Z, no pulls). */
  for (unsigned i = 0; i < N_CAND; i++) {
    GPIO_PinModeSet((GPIO_Port_TypeDef)candidates[i].port, candidates[i].pin, gpioModeInput, 0);
  }

  /* Record idle levels before the host starts streaming. */
  uint32_t idle = read_all_inputs();

  USART_InitAsync_TypeDef ui = USART_INITASYNC_DEFAULT;
  ui.baudrate = BAUDRATE;
  ui.enable = usartDisable;
  USART_InitAsync(USART0, &ui);

  static char line[160];

  while (1) {
    /* --- Phase 1: find the RX pin (the one the host is toggling). --- */
    static uint32_t edges[32];
    memset(edges, 0, sizeof(edges));
    uint32_t prev = read_all_inputs();
    uint32_t start = elapsed_ms();
    while (elapsed_ms() - start < 300u) {
      for (int k = 0; k < 256; k++) {
        uint32_t cur = read_all_inputs();
        uint32_t x = cur ^ prev;
        prev = cur;
        while (x) {
          uint32_t b = (uint32_t)__builtin_ctz(x);
          edges[b]++;
          x &= x - 1;
        }
      }
      check_deadline();
    }

    int rx_idx = -1;
    uint32_t best = 0;
    for (unsigned i = 0; i < N_CAND; i++) {
      uint32_t e = edges[bitpos(&candidates[i])];
      if (e > best) {
        best = e;
        rx_idx = (int)i;
      }
    }
    if (rx_idx < 0 || best < 2000u) {
      continue; /* host not streaming yet, try again until the deadline */
    }
    const pin_t *rx = &candidates[rx_idx];

    /* --- Phase 2: try TX candidates, partner pin first. --- */
    int order[N_CAND];
    unsigned n = 0;
    /* Neighbouring pins on the same port first (e.g. PA05<->PA06). */
    for (unsigned i = 0; i < N_CAND; i++) {
      const pin_t *c = &candidates[i];
      if ((int)i == rx_idx) {
        continue;
      }
      if (c->port == rx->port && (c->pin == rx->pin + 1 || c->pin + 1 == rx->pin)) {
        order[n++] = (int)i;
      }
    }
    for (unsigned i = 0; i < N_CAND; i++) {
      const pin_t *c = &candidates[i];
      if ((int)i == rx_idx) {
        continue;
      }
      bool already = false;
      for (unsigned j = 0; j < n; j++) {
        if (order[j] == (int)i) {
          already = true;
        }
      }
      /* Only pins that idled high (host RX lines idle high) are tried. */
      if (!already && (idle & (1u << bitpos(c)))) {
        order[n++] = (int)i;
      }
    }

    for (unsigned j = 0; j < n; j++) {
      const pin_t *tx = &candidates[order[j]];
      uart_route(rx, tx);
      (void)uart_got_k();
      uint32_t t0 = elapsed_ms();
      bool ok = false;
      while (elapsed_ms() - t0 < 1500u) {
        snprintf(line, sizeof(line), "NSPROBE RX=P%c%u TX=P%c%u\r\n",
                 port_char(rx->port), rx->pin, port_char(tx->port), tx->pin);
        uart_puts(line);
        if (uart_got_k()) {
          ok = true;
          break;
        }
        check_deadline();
      }
      if (ok) {
        for (int r = 0; r < 5; r++) {
          snprintf(line, sizeof(line),
                   "NSPROBE OK RX=P%c%u TX=P%c%u RXEDGES=%lu IDLE=%08lX\r\n",
                   port_char(rx->port), rx->pin, port_char(tx->port), tx->pin,
                   (unsigned long)best, (unsigned long)idle);
          uart_puts(line);
          WDOGn_Feed(WDOG0);
        }
        uart_unroute(tx);
        reboot_to_bootloader();
      }
      uart_unroute(tx);
    }
    check_deadline();
  }
}
