/*
 * Prueba del hardware propio en la placa: hex_ctrl y dsp_filter.
 *
 * - dsp_filter (version 0x03, 8 etapas): prueba bit a bit con los vectores de 44.1 kHz
 *   (vectores_dsp.h). Usa el mismo driver (Reproductor/sw/drivers/dsp.c) y la misma tabla de
 *   coeficientes (coeficientes_dsp.h) que el reproductor: cada filtro, el bypass, los dos canales
 *   intercalados y dos casos del ecualizador de 5 bandas (las 5 bandas solas y el ecualizador de
 *   3 bandas seguido de las 5) deben dar exactamente la salida del modelo. Imprime el resultado
 *   por la JTAG UART.
 * - hex_ctrl: HEX3-0 muestran un cronometro MM:SS y HEX5-4 el valor de SW[6:0] (numero de
 *   cancion, se satura en 99). La base de tiempo es el codec: se envian ceros al Audio Core y
 *   cada 44100 muestras pasa 1 s.
 *
 * hex_ctrl y el codec se manejan con acceso directo a registros (sin HAL). Se compila con
 * ../hps-ocram/start.S, ocram.ld y el driver dsp.c (ver README.md).
 */
#include <stdbool.h>
#include <stdint.h>

#include "coeficientes_dsp.h"
#include "dsp.h"
#include "vectores_dsp.h"

#define REG(dir)            (*(volatile uint32_t *)(dir))

#define RSTMGR_BRGMODRST    0xFFD0501Cu
#define L3_REMAP            0xFF800000u

#define LW_BASE             0xFF200000u
#define LEDS                (LW_BASE + 0x0000u)
#define SWITCHES            (LW_BASE + 0x0040u)
#define JTAG_UART_DATA      (LW_BASE + 0x1000u)
#define JTAG_UART_CTRL      (LW_BASE + 0x1004u)
#define AUDIO_CTRL          (LW_BASE + 0x3040u)
#define AUDIO_FIFOSPACE     (LW_BASE + 0x3044u)
#define AUDIO_LEFT          (LW_BASE + 0x3048u)
#define AUDIO_RIGHT         (LW_BASE + 0x304Cu)

#define HEX_BASE            (LW_BASE + 0x0020u)
#define HEX_CTRL            (HEX_BASE + 0x0u)
#define HEX_TIEMPO          (HEX_BASE + 0x4u)
#define HEX_CANCION         (HEX_BASE + 0x8u)
#define HEX_STATUS          (HEX_BASE + 0xCu)

/* Solo para revisar que LISTO subio: el driver devuelve la muestra sin cambios si no responde */
#define DSP_STATUS          (LW_BASE + 0x5000u + 0x04u)

#define FS                  44100u

/* Espera a que haya espacio en el FIFO de 64 caracteres; si no hay terminal leyendo, se rinde
 * tras un tiempo y descarta el caracter (asi el programa no se cuelga sin terminal). */
static void uart_putc(char c)
{
    for (uint32_t t = 0; t < 2000000u; ++t) {
        if (REG(JTAG_UART_CTRL) >> 16) {
            REG(JTAG_UART_DATA) = (uint32_t)c;
            return;
        }
    }
}

static void uart_puts(const char *s)
{
    while (*s)
        uart_putc(*s++);
}

static void uart_puthex(uint32_t v)
{
    static const char hex[] = "0123456789ABCDEF";
    uart_puts("0x");
    for (int i = 28; i >= 0; i -= 4)
        uart_putc(hex[(v >> i) & 0xFu]);
}

static void uart_putdec(uint32_t v)
{
    char t[10];
    int n = 0;
    do {
        t[n++] = (char)('0' + v % 10u);
        v /= 10u;
    } while (v);
    while (n)
        uart_putc(t[--n]);
}

static void uart_puthex16(int16_t v)
{
    static const char hex[] = "0123456789ABCDEF";
    for (int i = 12; i >= 0; i -= 4)
        uart_putc(hex[((uint16_t)v >> i) & 0xFu]);
}

/* Resultado de una prueba: muestras distintas, sin respuesta y la primera diferencia */
typedef struct {
    uint32_t distintas, sin_respuesta;
    uint32_t primera;
    int16_t obtenida, esperada;
} resultado_t;

/* Campo por campo: sin biblioteca de C, un "= { 0 }" podria convertirse en una llamada a memset */
static void limpiar(resultado_t *r)
{
    r->distintas = 0u;
    r->sin_respuesta = 0u;
    r->primera = 0u;
    r->obtenida = 0;
    r->esperada = 0;
}

static void anotar(resultado_t *r, uint32_t i, int16_t obtenida, int16_t esperada)
{
    if ((REG(DSP_STATUS) & 1u) == 0u)       /* LISTO no subio */
        r->sin_respuesta++;
    if (obtenida != esperada) {
        if (r->distintas++ == 0u) {
            r->primera = i;
            r->obtenida = obtenida;
            r->esperada = esperada;
        }
    }
}

/* Imprime una linea por prueba; devuelve 1 si paso */
static int informar(const char *nombre, const resultado_t *r, uint32_t total,
                    int saturo, int saturo_esperado)
{
    int ok = r->distintas == 0u && r->sin_respuesta == 0u && saturo == saturo_esperado;
    uart_puts(nombre);
    uart_puts(": ");
    uart_putdec(total - r->distintas);
    uart_putc('/');
    uart_putdec(total);
    uart_puts(" iguales, SATURO ");
    uart_putdec((uint32_t)saturo);
    uart_puts(ok ? "  OK\r\n" : "  FALLA\r\n");
    if (r->distintas) {
        uart_puts("  primera i=");
        uart_putdec(r->primera);
        uart_puts(" sale ");
        uart_puthex16(r->obtenida);
        uart_puts(" espera ");
        uart_puthex16(r->esperada);
        uart_puts("\r\n");
    }
    if (r->sin_respuesta) {
        uart_puts("  LISTO no subio en ");
        uart_putdec(r->sin_respuesta);
        uart_puts(" muestras\r\n");
    }
    if (saturo != saturo_esperado)
        uart_puts("  SATURO distinto al modelo\r\n");
    return ok;
}

/* Un filtro por el canal 0: cargar coeficientes (borra el estado), EN = 1 y 3700 muestras */
static int probar_filtro(const char *nombre, unsigned fila)
{
    resultado_t r;
    limpiar(&r);
    dsp_cargar_coeficientes(coeficientes_dsp[fila]);
    dsp_habilitar(true);
    for (uint32_t i = 0; i < VECTOR_MUESTRAS; ++i)
        anotar(&r, i, dsp_procesar(vector_entrada[i], 0), vector_esperado[fila][i]);
    return informar(nombre, &r, VECTOR_MUESTRAS, dsp_saturo(), saturo_esperado[fila]);
}

/* Bypass: coeficientes del ecualizador cargados y EN = 0; la salida debe ser la entrada */
static int probar_bypass(void)
{
    resultado_t r;
    limpiar(&r);
    dsp_cargar_coeficientes(coeficientes_dsp[2]);
    dsp_habilitar(false);
    for (uint32_t i = 0; i < VECTOR_MUESTRAS; ++i)
        anotar(&r, i, dsp_procesar(vector_entrada[i], (int)(i & 1u)), vector_entrada[i]);
    return informar("bypass", &r, VECTOR_MUESTRAS, dsp_saturo(), 0);
}

/* Un caso del ecualizador de 5 bandas por el canal 0, con sus 40 coeficientes de los vectores */
static int probar_eq5(const char *nombre, unsigned caso)
{
    resultado_t r;
    limpiar(&r);
    dsp_cargar_coeficientes(coeficientes_casos_eq5[caso]);
    dsp_habilitar(true);
    for (uint32_t i = 0; i < VECTOR_MUESTRAS; ++i)
        anotar(&r, i, dsp_procesar(vector_entrada[i], 0), vector_esperado_eq5[caso][i]);
    return informar(nombre, &r, VECTOR_MUESTRAS, dsp_saturo(), saturo_esperado_eq5[caso]);
}

/* Dos canales intercalados con el ecualizador: si los estados se mezclaran, no coincidiria */
static int probar_canales(void)
{
    resultado_t r;
    limpiar(&r);
    dsp_cargar_coeficientes(coeficientes_dsp[2]);
    dsp_habilitar(true);
    for (uint32_t i = 0; i < VECTOR_MUESTRAS; ++i) {
        anotar(&r, i, dsp_procesar(vector_entrada[i], 0), vector_esperado[2][i]);
        anotar(&r, i, dsp_procesar(vector_entrada[i], 1), vector_esperado[2][i]);
    }
    return informar("dos canales", &r, 2u * VECTOR_MUESTRAS, dsp_saturo(), saturo_esperado[2]);
}

static void probar_dsp(void)
{
    int pasaron = 0;
    const int total = 8;

    uint32_t info = dsp_info();
    uart_puts("dsp_filter INFO = ");
    uart_puthex(info);
    if (dsp_iniciar() == 0) {
        uart_puts("  (ID y version correctos)\r\n");
        pasaron++;
    } else {
        uart_puts("  (ID o version INCORRECTOS)\r\n");
        uart_puts("dsp_filter: 0/8 pruebas OK\r\n");
        return;
    }

    pasaron += probar_filtro("pasa-altos", 0);
    pasaron += probar_filtro("pasa-banda", 1);
    pasaron += probar_filtro("ecualizador", 2);
    pasaron += probar_bypass();
    pasaron += probar_canales();
    pasaron += probar_eq5("5 bandas", 0);
    pasaron += probar_eq5("ecualizador + 5 bandas", 1);
    dsp_habilitar(false);

    uart_puts("dsp_filter: ");
    uart_putdec((uint32_t)pasaron);
    uart_putc('/');
    uart_putdec((uint32_t)total);
    uart_puts(" pruebas OK\r\n");
}

int main(void)
{
    REG(RSTMGR_BRGMODRST) = 0;
    REG(L3_REMAP) |= (1u << 3) | (1u << 4);

    uart_puts("\r\nprueba hex-dsp\r\n");
    probar_dsp();

    uint32_t hex_status = REG(HEX_STATUS);
    uart_puts("hex_ctrl STATUS = ");
    uart_puthex(hex_status);
    uart_puts((hex_status >> 16) == 0x4E58u ? "  (ID correcto)\r\n" : "  (ID INCORRECTO)\r\n");

    REG(HEX_CTRL) = 0x3u;          /* tiempo y cancion encendidos */
    REG(AUDIO_CTRL) = 1u << 3;     /* vaciar FIFOs de salida */
    REG(AUDIO_CTRL) = 0;

    uint32_t muestras = 0, segundos = 0;
    REG(HEX_TIEMPO) = 0;

    for (;;) {
        uint32_t sw = REG(SWITCHES) & 0x3FFu;
        REG(LEDS) = sw;
        REG(HEX_CANCION) = sw & 0x7Fu;

        uint32_t libre = REG(AUDIO_FIFOSPACE);
        uint32_t n = ((libre >> 24) & 0xFFu) < ((libre >> 16) & 0xFFu) ?
                     ((libre >> 24) & 0xFFu) : ((libre >> 16) & 0xFFu);
        while (n--) {
            REG(AUDIO_LEFT) = 0;
            REG(AUDIO_RIGHT) = 0;
            if (++muestras == FS) {
                muestras = 0;
                ++segundos;
                uint32_t m = (segundos / 60u) % 100u, s = segundos % 60u;
                REG(HEX_TIEMPO) = (m << 8) | s;
            }
        }
    }
}
