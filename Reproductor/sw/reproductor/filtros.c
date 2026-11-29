#include "filtros.h"
#include "audio.h"
#include "coeficientes_dsp.h"
#include "dsp.h"
#include "hw.h"

#include <stdbool.h>

_Static_assert(DSP_COEF_FS == AUDIO_FS, "los coeficientes deben ser de la frecuencia del codec");
_Static_assert(sizeof coeficientes_dsp[0] / sizeof coeficientes_dsp[0][0] == DSP_NUM_COEF,
               "cada filtro debe tener DSP_NUM_COEF coeficientes");

static filtro_t actual = FILTRO_BYPASS;
static bool hay_dsp = false;    /* dsp_filter respondio con el ID y la version esperados */

/* Medicion del cambio: el reloj es el codec (audio_al_codec cuenta 44100 muestras por segundo) */
static filtros_medicion_t medicion;
static uint32_t al_codec_previo;
static bool primera_llamada;

void filtros_iniciar(void)
{
    actual = FILTRO_BYPASS;
    hay_dsp = (dsp_iniciar() == 0);     /* deja EN = 0 y el estado en cero */
    medicion.cambios = medicion.en_cola = medicion.vuelta = medicion.total = 0u;
    primera_llamada = true;
}

void filtros_seleccionar(filtro_t f)
{
    /* Se llama una vez por vuelta del lazo: lo que salio al codec desde la llamada anterior es
     * la duracion de esta vuelta (cota de cuanto tardo en verse el switch). La primera vuelta
     * incluye el arranque y no cuenta. */
    uint32_t ahora = audio_al_codec();
    uint32_t vuelta = primera_llamada ? 0u : ahora - al_codec_previo;
    al_codec_previo = ahora;
    primera_llamada = false;

    if (f == actual)
        return;
    actual = f;

    /* La cola todavia tiene las muestras procesadas con el filtro anterior */
    medicion.en_cola = (AUDIO_COLA - 1u) - audio_libres();
    medicion.vuelta = vuelta;
    medicion.total = vuelta + medicion.en_cola + FILTROS_FIFO_CODEC;
    medicion.cambios++;

    if (!hay_dsp)
        return;
    if (f == FILTRO_BYPASS) {
        dsp_habilitar(false);
    } else {
        /* Cada COEF_DATA borra el estado: el filtro nuevo arranca sin memoria del anterior */
        dsp_cargar_coeficientes(coeficientes_dsp[f - 1]);
        dsp_habilitar(true);
    }
}

filtro_t filtros_actual(void)
{
    return actual;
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
    if (actual == FILTRO_BYPASS || !hay_dsp)
        return muestra;
    return dsp_procesar(muestra, canal);
}

const filtros_medicion_t *filtros_medicion(void)
{
    return &medicion;
}
