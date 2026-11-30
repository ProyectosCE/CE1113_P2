#include "filtros.h"
#include "audio.h"
#include "coeficientes_dsp.h"
#include "dsp.h"
#include "hw.h"

#include <stdbool.h>

_Static_assert(DSP_COEF_FS == AUDIO_FS, "los coeficientes deben ser de la frecuencia del codec");
_Static_assert(sizeof coeficientes_dsp[0] / sizeof coeficientes_dsp[0][0] == DSP_NUM_COEF,
               "cada filtro debe tener DSP_NUM_COEF coeficientes");
_Static_assert(DSP_COEF_BANDAS == FILTROS_BANDAS, "una etapa por banda del ecualizador");
_Static_assert(DSP_COEF_ETAPAS_FILTRO + DSP_COEF_BANDAS == DSP_COEF_ETAPAS,
               "las bandas ocupan las etapas que siguen al filtro de SW[1:0]");

static filtro_t actual = FILTRO_BYPASS;
static uint32_t bandas = 0u;    /* bandas activas del ecualizador de 5 bandas */
static bool hay_dsp = false;    /* dsp_filter respondio con el ID y la version esperados */

/* Medicion del cambio: el reloj es el codec (audio_al_codec cuenta 44100 muestras por segundo) */
static filtros_medicion_t medicion;
static uint32_t al_codec_previo;
static bool primera_llamada;

void filtros_iniciar(void)
{
    actual = FILTRO_BYPASS;
    bandas = 0u;
    hay_dsp = (dsp_iniciar() == 0);     /* deja EN = 0 y el estado en cero */
    medicion.cambios = medicion.en_cola = medicion.vuelta = medicion.total = 0u;
    primera_llamada = true;
}

/* El hardware hace falta si hay filtro de SW[1:0] o alguna banda encendida */
static bool usa_hardware(void)
{
    return hay_dsp && (actual != FILTRO_BYPASS || bandas != 0u);
}

/* Arma los 40 coeficientes: etapas 0-2 del filtro de SW[1:0] (identidad sin filtro) y etapas
 * 3-7 con la banda de cada switch encendido (identidad si esta apagado) */
static void armar_coeficientes(int32_t c[DSP_NUM_COEF])
{
    for (unsigned etapa = 0; etapa < DSP_COEF_ETAPAS; ++etapa) {
        const int32_t *origen = coeficientes_identidad;
        if (etapa < DSP_COEF_ETAPAS_FILTRO) {
            if (actual != FILTRO_BYPASS)
                origen = &coeficientes_dsp[actual - 1][etapa * DSP_COEF_POR_ETAPA];
        } else {
            unsigned banda = etapa - DSP_COEF_ETAPAS_FILTRO;
            if (bandas & (1u << banda))
                origen = coeficientes_eq5[banda];
        }
        for (unsigned k = 0; k < DSP_COEF_POR_ETAPA; ++k)
            c[etapa * DSP_COEF_POR_ETAPA + k] = origen[k];
    }
}

static void aplicar(filtro_t f, uint32_t b)
{
    /* Se llama una vez por vuelta del lazo: lo que salio al codec desde la llamada anterior es
     * la duracion de esta vuelta (cota de cuanto tardo en verse el switch). La primera vuelta
     * incluye el arranque y no cuenta. */
    uint32_t ahora = audio_al_codec();
    uint32_t vuelta = primera_llamada ? 0u : ahora - al_codec_previo;
    al_codec_previo = ahora;
    primera_llamada = false;

    if (f == actual && b == bandas)
        return;
    actual = f;
    bandas = b;

    /* La cola todavia tiene las muestras procesadas con el filtro anterior */
    medicion.en_cola = (AUDIO_COLA - 1u) - audio_libres();
    medicion.vuelta = vuelta;
    medicion.total = vuelta + medicion.en_cola + FILTROS_FIFO_CODEC;
    medicion.cambios++;

    if (!hay_dsp)
        return;
    if (!usa_hardware()) {
        dsp_habilitar(false);   /* sin filtro ni bandas: bypass, sin cargar coeficientes */
    } else {
        /* Cada COEF_DATA borra el estado: el filtro nuevo arranca sin memoria del anterior */
        int32_t c[DSP_NUM_COEF];
        armar_coeficientes(c);
        dsp_cargar_coeficientes(c);
        dsp_habilitar(true);
    }
}

void filtros_actualizar(uint32_t switches)
{
    uint32_t b = 0u;
    if (switches & FILTROS_SW_EQ5)
        b = (switches >> FILTROS_SW_BANDA0) & ((1u << FILTROS_BANDAS) - 1u);
    aplicar((filtro_t)(switches & 0x3u), b);
}

void filtros_seleccionar(filtro_t f)
{
    aplicar(f, 0u);
}

filtro_t filtros_actual(void)
{
    return actual;
}

uint32_t filtros_bandas(void)
{
    return bandas;
}

const char *filtros_banda_nombre(unsigned banda)
{
    static const char *const nombres[FILTROS_BANDAS] = {
        "100 Hz", "400 Hz", "1,5 kHz", "4 kHz", "10 kHz",
    };
    return banda < FILTROS_BANDAS ? nombres[banda] : "?";
}

const char *filtros_nombre(filtro_t f)
{
    switch (f) {
    case FILTRO_BYPASS:      return "bypass";
    case FILTRO_PASA_ALTOS:  return "pasa-altos 800 Hz";
    case FILTRO_PASA_BANDA:  return "pasa-banda 300-3000 Hz";
    case FILTRO_ECUALIZADOR: return "ecualizador 3 bandas";
    }
    return "?";
}

int16_t filtros_procesar(int16_t muestra, int canal)
{
    if (!usa_hardware())
        return muestra;
    return dsp_procesar(muestra, canal);
}

const filtros_medicion_t *filtros_medicion(void)
{
    return &medicion;
}
