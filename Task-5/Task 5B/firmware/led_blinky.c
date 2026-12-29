#include <stdint.h>

#define LED_OUT_ADDR 0x40001000u
#define LED_OUT (*(volatile uint32_t *)LED_OUT_ADDR)

/* Mapping verified on this board/bitstream. */
#define LED_OFF   0u
#define LED_BLUE  1u
#define LED_RED   2u
#define LED_GREEN 4u

#define DELAY_COUNT 300000u

static void delay(void)
{
    for (volatile uint32_t i = 0; i < DELAY_COUNT; ++i) {
        __asm__ volatile ("nop");
    }
}

int main(void)
{
    LED_OUT = LED_OFF;

    while (1) {
        LED_OUT = LED_RED;
        delay();

        LED_OUT = LED_GREEN;
        delay();

        LED_OUT = LED_BLUE;
        delay();

        LED_OUT = LED_OFF;
        delay();
    }
}
