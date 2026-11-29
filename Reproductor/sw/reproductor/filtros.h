/* Filtros de audio seleccionables con SW[1:0]. Los tres van en hardware (dsp_filter_0): el mismo
 * nucleo con distintos coeficientes (coeficientes_dsp.h). */
#ifndef FILTROS_H
#define FILTROS_H

#include <stdint.h>

typedef enum {
    FILTRO_BYPASS       = 0,    /* sin filtro: la muestra no pasa por el hardware */
    FILTRO_PASA_ALTOS   = 1,    /* 800 Hz */
    FILTRO_PASA_BANDA   = 2,    /* 300 a 3000 Hz */
    FILTRO_ECUALIZADOR  = 3,    /* 3 bandas: low-shelf, peaking y high-shelf */
} filtro_t;

void filtros_iniciar(void);             /* arranca en bypass; si dsp_filter no responde, todo es bypass */
void filtros_seleccionar(filtro_t f);   /* carga los coeficientes al cambiar (requisito < 100 ms) */
filtro_t filtros_actual(void);
const char *filtros_nombre(filtro_t f);
int16_t filtros_procesar(int16_t muestra, int canal);   /* canal 0 = izq, 1 = der */

#endif
