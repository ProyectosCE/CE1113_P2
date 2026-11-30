/* dsp_filter_0 (hardware propio): cascada de 8 biquads con coeficientes Q3.15 de 18 bits
 * (etapas 0-2: filtro de SW[1:0]; etapas 3-7: ecualizador de 5 bandas).
 * Registros y uso: docs/dsp/especificacion-modulo.md */
#ifndef DSP_H
#define DSP_H

#include <stdbool.h>
#include <stdint.h>

#define DSP_NUM_COEF    40      /* 8 etapas x (b0 b1 b2 a1 a2) */

int dsp_iniciar(void);                  /* 0 si responde con el ID y la version esperados */
void dsp_habilitar(bool filtrar);       /* false = bypass */
void dsp_cargar_coeficientes(const int32_t c[DSP_NUM_COEF]);   /* Q3.15; borra el estado */
int16_t dsp_procesar(int16_t muestra, int canal);   /* una muestra del canal 0 o 1 */
bool dsp_saturo(void);                  /* alguna etapa o la salida satura desde la ultima carga */
uint32_t dsp_info(void);                /* ID, version, numero de coeficientes */

#endif
