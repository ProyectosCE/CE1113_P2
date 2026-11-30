/*
 * Coeficientes de dsp_filter a 44.1 kHz (Q3.15, 18 bits).
 *
 * GENERADO por dsp/model/generate_c_header.py: no editar a mano. Si cambia un filtro en
 * dsp/model/filter_config.py, se vuelve a correr el script.
 *
 * El hardware procesa 8 etapas: de 0 a 2, el filtro de SW[1:0], y de 3 a 7, el ecualizador
 * de 5 bandas. Cada etapa son 5 coeficientes (b0 b1 b2 a1 a2), en el orden de COEF_IDX.
 * Valor real = entero / 32768. El hardware toma los bits 17:0 de cada valor.
 *
 * coeficientes_dsp: una fila por filtro, en el orden de SW[1:0] - 1, con las 8 etapas y el
 * ecualizador de 5 bandas apagado (etapas 3 a 7 identidad):
 *   [0] pasa-altos: Butterworth de segundo orden, corte en 800 Hz
 *   [1] pasa-banda: 300 Hz a 3000 Hz
 *   [2] ecualizador: preganancia -6 dB, low-shelf 200 Hz +6 dB,
 *       peaking 1000 Hz -3 dB (Q 1), high-shelf 3000 Hz +4 dB
 *
 * coeficientes_eq5: la etapa de cada banda del ecualizador de 5 bandas (peaking, -12 dB,
 * Q 1), en el orden de SW3 a SW7; la banda i va en la etapa 3 + i.
 *
 * coeficientes_identidad: la etapa que deja pasar la señal (banda apagada, o etapas 0 a 2
 * sin filtro de SW[1:0]).
 */
#ifndef COEFICIENTES_DSP_H
#define COEFICIENTES_DSP_H

#include <stdint.h>

#define DSP_COEF_FS             44100u
#define DSP_COEF_FILTROS        3u
#define DSP_COEF_ETAPAS         8u
#define DSP_COEF_ETAPAS_FILTRO  3u
#define DSP_COEF_BANDAS         5u
#define DSP_COEF_POR_ETAPA      5u

static const int32_t coeficientes_dsp[DSP_COEF_FILTROS][DSP_COEF_ETAPAS * DSP_COEF_POR_ETAPA] = {
    /* [0] pasa-altos */
    {
          30230,  -60460,   30230,  -60264,   27890,   /* etapa 0: b0 b1 b2 a1 a2 */
          32768,       0,       0,       0,       0,   /* etapa 1: b0 b1 b2 a1 a2 */
          32768,       0,       0,       0,       0,   /* etapa 2: b0 b1 b2 a1 a2 */
          32768,       0,       0,       0,       0,   /* etapa 3: b0 b1 b2 a1 a2 */
          32768,       0,       0,       0,       0,   /* etapa 4: b0 b1 b2 a1 a2 */
          32768,       0,       0,       0,       0,   /* etapa 5: b0 b1 b2 a1 a2 */
          32768,       0,       0,       0,       0,   /* etapa 6: b0 b1 b2 a1 a2 */
          32768,       0,       0,       0,       0,   /* etapa 7: b0 b1 b2 a1 a2 */
    },
    /* [1] pasa-banda */
    {
           5291,       0,   -5291,  -54452,   22185,   /* etapa 0: b0 b1 b2 a1 a2 */
          32768,       0,       0,       0,       0,   /* etapa 1: b0 b1 b2 a1 a2 */
          32768,       0,       0,       0,       0,   /* etapa 2: b0 b1 b2 a1 a2 */
          32768,       0,       0,       0,       0,   /* etapa 3: b0 b1 b2 a1 a2 */
          32768,       0,       0,       0,       0,   /* etapa 4: b0 b1 b2 a1 a2 */
          32768,       0,       0,       0,       0,   /* etapa 5: b0 b1 b2 a1 a2 */
          32768,       0,       0,       0,       0,   /* etapa 6: b0 b1 b2 a1 a2 */
          32768,       0,       0,       0,       0,   /* etapa 7: b0 b1 b2 a1 a2 */
    },
    /* [2] ecualizador de 3 bandas */
    {
          16538,  -32284,   15765,  -64425,   31676,   /* etapa 0: b0 b1 b2 a1 a2 */
          32023,  -59824,   28413,  -59824,   27668,   /* etapa 1: b0 b1 b2 a1 a2 */
          48504,  -71229,   28262,  -43920,   16690,   /* etapa 2: b0 b1 b2 a1 a2 */
          32768,       0,       0,       0,       0,   /* etapa 3: b0 b1 b2 a1 a2 */
          32768,       0,       0,       0,       0,   /* etapa 4: b0 b1 b2 a1 a2 */
          32768,       0,       0,       0,       0,   /* etapa 5: b0 b1 b2 a1 a2 */
          32768,       0,       0,       0,       0,   /* etapa 6: b0 b1 b2 a1 a2 */
          32768,       0,       0,       0,       0,   /* etapa 7: b0 b1 b2 a1 a2 */
    },
};

static const int32_t coeficientes_eq5[DSP_COEF_BANDAS][DSP_COEF_POR_ETAPA] = {
    {   32424,  -64611,   32193,  -64611,   31850 },   /* [0] 100 Hz (SW3) */
    {   31449,  -61912,   30564,  -61912,   29244 },   /* [1] 400 Hz (SW4) */
    {   28483,  -52860,   25608,  -52860,   21323 },   /* [2] 1500 Hz (SW5) */
    {   24182,  -35870,   18422,  -35870,    9836 },   /* [3] 4000 Hz (SW6) */
    {   20580,   -4800,   12403,   -4800,     214 },   /* [4] 10000 Hz (SW7) */
};

static const int32_t coeficientes_identidad[DSP_COEF_POR_ETAPA] = {
      32768,       0,       0,       0,       0,   /* b0 = 1.0: y = x */
};

#endif
