/*
 * Reproductor de audio - DE1-SoC o DE10-Standard, HPS en bare metal.
 *
 * Esqueleto de la aplicacion: inicializa todos los perifericos y corre el lazo principal
 * (botones -> player, switches -> filtro y ecualizador de 5 bandas, ADC -> volumen, audio,
 * interfaz). La fuente de audio son los .wav de la SD (player.c); si la SD no responde o no tiene
 * .wav, suena un tono de prueba (tono.c).
 */
#include <stdint.h>

#include "adc.h"
#include "audio.h"
#include "dsp.h"
#include "gic.h"
#include "hex.h"
#include "hps.h"
#include "hw.h"
#include "jtag_uart.h"
#include "keys.h"
#include "placa.h"
#include "sdmmc.h"
#include "switches.h"
#include "bt_uart.h"

#include "fat.h"
#include "filtros.h"
#include "player.h"
#include "ui.h"
#include "volumen.h"

#define CANCIONES_PRUEBA    10u     /* si la SD no tiene .wav (tono de prueba) */

static void informar(const char *nombre, int ok)
{
    uart_puts(nombre);
    uart_puts(ok ? ": ok\r\n" : ": PENDIENTE / no responde\r\n");
}

static void informar_sd(int resultado)
{
    uart_puts("SD: ");
    uart_puts(sdmmc_error(resultado));
    if (resultado != SDMMC_OK) {
        uart_puts(" (paso ");
        uart_putu((uint32_t)sdmmc_info()->paso);
        uart_putc(')');
    }
    uart_puts("\r\n");
}

static void informar_fat(int resultado)
{
    uart_puts("FAT: ");
    uart_puts(fat_error(resultado));
    uart_puts("\r\n");
}

int main(void)
{
    static uint32_t ult_diag;

    hps_iniciar();
    uart_puts("\r\n=== Reproductor " PLACA_NOMBRE " ===\r\n");

    gic_iniciar();
    keys_iniciar();
    audio_iniciar();
    adc_iniciar();
    ui_iniciar();
    filtros_iniciar();
    bt_uart_iniciar();

    informar("hex_ctrl", hex_id() == 0x4E58u);
    informar("dsp_filter", dsp_iniciar() == 0);
    int resultado_sd = sdmmc_iniciar();
    informar_sd(resultado_sd);
    int resultado_fat = resultado_sd == SDMMC_OK ? fat_montar() : FAT_E_SD;
    informar_fat(resultado_fat);

    int n = fat_contar_wav();
    for (int i = 0; i < n; ++i) {                   /* canciones encontradas en la SD */
        uart_puts("  ");
        uart_putu((uint32_t)i + 1u);
        uart_puts(". ");
        uart_puts(fat_nombre_wav(i));
        uart_puts("\r\n");
    }
    uart_puts(n > 0 ? "Fuente: MUSIC\r\n" : "Fuente: TONOS (sin WAV validos)\r\n");
    player_iniciar(n > 0 ? (uint32_t)n : CANCIONES_PRUEBA);
    irq_habilitar();

    for (;;) {
        /* Entradas */
        uint32_t sw = switches_leer();
        bt_uart_modo_eco((int)((sw >> 8) & 1u));  /* SW8=1 y SW9=0: prueba física de eco */
        player_fuente_bt((int)((sw >> 9) & 1u));
        player_eventos(keys_eventos() | bt_uart_eventos());
        if (player_modo_bt()) {
            uint32_t t = audio_al_codec();
            if ((t - ult_diag) >= AUDIO_FS) {      /* 1 s de reloj real del codec */
                ult_diag = t;
                bt_uart_enviar_diag();             /* ~50 B; cabe en el FIFO de TX sin bloquear */
            }
        }
        filtros_actualizar(sw);                 /* SW[1:0] filtro, SW2-SW7 ecualizador */
        volumen_desde_adc(adc_leer(0));

        /* Audio: llenar la cola del codec (la interrupcion la pasa al FIFO) */
        /* Audio: llenar la cola del codec (la interrupcion la pasa al FIFO) */
        for (uint32_t libre = audio_espacio(); libre > 0; --libre) {
            int16_t izq = 0, der = 0;
            if (player_modo_bt() && (libre & 3u) == 0u)
                bt_uart_procesar();

            if (player_modo_bt()) {
                if (!player_muestra(&izq, &der))
                    break;  /* esperar a que lleguen muestras BT sin llenar el FIFO de silencio */
            } else if (player_estado() == PLAYER_REPRODUCIENDO) {
                if (player_muestra(&izq, &der))
                    player_muestra_enviada();
            }

            izq = volumen_aplicar(filtros_procesar(izq, 0));
            der = volumen_aplicar(filtros_procesar(der, 1));
            audio_escribir(izq, der);
        }

        /* Salidas */
        if (player_modo_bt())
            bt_uart_procesar();
        ui_actualizar();
        if (player_modo_bt())
            bt_uart_procesar();
    }
}
