/* Filtros de audio: uno de SW[1:0] seguido del ecualizador de 5 bandas (SW2 lo enciende, SW3-SW7
 * eligen las bandas). Todo va en hardware (dsp_filter_0, 8 etapas): el mismo nucleo con distintos
 * coeficientes (coeficientes_dsp.h). */
#ifndef FILTROS_H
#define FILTROS_H

#include <stdint.h>

typedef enum {
    FILTRO_BYPASS       = 0,    /* sin filtro: la muestra no pasa por el hardware */
    FILTRO_PASA_ALTOS   = 1,    /* 800 Hz */
    FILTRO_PASA_BANDA   = 2,    /* 300 a 3000 Hz */
    FILTRO_ECUALIZADOR  = 3,    /* 3 bandas: low-shelf, peaking y high-shelf */
} filtro_t;

/* Ecualizador de 5 bandas: bit i = banda i encendida (bit 0 = 100 Hz, SW3 ... bit 4 = 10 kHz,
 * SW7). Cada banda encendida baja 12 dB alrededor de su frecuencia. */
#define FILTROS_BANDAS      5u
#define FILTROS_SW_EQ5      (1u << 2)   /* SW2: enciende el ecualizador de 5 bandas */
#define FILTROS_SW_BANDA0   3u          /* SW3: primera banda */

/* Medicion del ultimo cambio de filtro o de bandas, en muestras del codec (44100 por segundo). La latencia
 * hasta que se oye el filtro nuevo es, como maximo, total = vuelta + en_cola + FIFO del codec. */
typedef struct {
    uint32_t cambios;   /* cambios medidos desde el arranque */
    uint32_t en_cola;   /* muestras ya filtradas con el filtro anterior que esperaban en la cola */
    uint32_t vuelta;    /* duracion de la vuelta del lazo en que se detecto el cambio */
    uint32_t total;     /* cota superior de la latencia */
} filtros_medicion_t;

#define FILTROS_FIFO_CODEC  128u    /* muestras del FIFO de salida del Audio Core */

void filtros_iniciar(void);             /* arranca en bypass; si dsp_filter no responde, todo es bypass */
/* Lee SW[1:0], SW2 y SW3-SW7 (valor de switches_leer) y carga los coeficientes si algo cambio
 * (requisito < 100 ms). Se llama una vez por vuelta del lazo. */
void filtros_actualizar(uint32_t switches);
void filtros_seleccionar(filtro_t f);   /* solo el filtro, con el ecualizador de 5 bandas apagado */
filtro_t filtros_actual(void);
uint32_t filtros_bandas(void);          /* bandas activas (0 si SW2 esta apagado) */
const char *filtros_nombre(filtro_t f);
const char *filtros_banda_nombre(unsigned banda);   /* "100 Hz" ... "10 kHz" */
int16_t filtros_procesar(int16_t muestra, int canal);   /* canal 0 = izq, 1 = der */
const filtros_medicion_t *filtros_medicion(void);

#endif
