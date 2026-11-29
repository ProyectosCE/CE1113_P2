#include "jtag_uart.h"
#include "hw.h"

#define JTAG_UART_DATA  (JTAG_UART_BASE + 0x0u)
#define JTAG_UART_CTRL  (JTAG_UART_BASE + 0x4u)    /* bits 31:16 = espacio libre */

/*
 * Espera espacio en el FIFO de 64 caracteres. Si nadie lee la consola (make consola cerrada),
 * el FIFO no se vacía: la primera vez que se agota la espera se pasa a modo "sin consola" y desde
 * ahí cada carácter se escribe solo si hay espacio y si no se descarta, sin esperar. Así el
 * reproductor corre a velocidad normal sin consola (antes cada carácter esperaba la cuenta
 * completa y el arranque tardaba minutos). En cuanto vuelve a haber espacio (alguien abrió la
 * consola), se vuelve a esperar normalmente.
 */
static int sin_consola;

void uart_putc(char c)
{
    if (sin_consola) {
        if ((REG32(JTAG_UART_CTRL) >> 16) == 0)
            return;                         /* sigue sin consola: descartar */
        sin_consola = 0;                    /* hay espacio: alguien está leyendo */
    }
    for (uint32_t t = 0; t < 2000000u; ++t) {
        if (REG32(JTAG_UART_CTRL) >> 16) {
            REG32(JTAG_UART_DATA) = (uint32_t)c;
            return;
        }
    }
    sin_consola = 1;
}

void uart_puts(const char *s)
{
    while (*s)
        uart_putc(*s++);
}

void uart_putu(uint32_t v)
{
    char buf[11];
    int i = 0;
    do {
        buf[i++] = (char)('0' + v % 10u);
        v /= 10u;
    } while (v);
    while (i)
        uart_putc(buf[--i]);
}

void uart_puthex(uint32_t v)
{
    static const char hex[] = "0123456789ABCDEF";
    uart_puts("0x");
    for (int i = 28; i >= 0; i -= 4)
        uart_putc(hex[(v >> i) & 0xFu]);
}
