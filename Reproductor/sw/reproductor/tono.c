#include "tono.h"

#define AMPLITUD            8000
#define PASO_BASE           (4 * AMPLITUD / 100)   /* 100 muestras por periodo: 441 Hz a 44.1 kHz */
#define MUESTRAS_DURACION   (10u * 44100u)         /* 10 segundos a 44.1 kHz */

/* Frecuencias: 441, 882, 1323, 1764, 2205, 2646, 3528, 4410, 6615, 8820 Hz */
static const int32_t MULT_PISTA[10] = { 1, 2, 3, 4, 5, 6, 8, 10, 15, 20 };

static const char *const NOMBRE_PISTA[10] = {
    "Tono de prueba (441 Hz)",
    "Tono de prueba (882 Hz)",
    "Tono de prueba (1323 Hz)",
    "Tono de prueba (1764 Hz)",
    "Tono de prueba (2205 Hz)",
    "Tono de prueba (2646 Hz)",
    "Tono de prueba (3528 Hz)",
    "Tono de prueba (4410 Hz)",
    "Tono de prueba (6615 Hz)",
    "Tono de prueba (8820 Hz)",
};

static uint32_t pista_actual = 0;
static uint32_t restantes = MUESTRAS_DURACION;
static int32_t valor = -AMPLITUD;
static int32_t dir = 1;

void tono_pista(uint32_t idx)
{
    pista_actual = idx % 10u;
    restantes = MUESTRAS_DURACION;
    valor = -AMPLITUD;
    dir = 1;
}

const char *tono_nombre(void)
{
    return NOMBRE_PISTA[pista_actual];
}

int tono_terminado(void)
{
    return restantes == 0;
}

int16_t tono_siguiente(void)
{
    if (restantes > 0)
        --restantes;

    int16_t m = (int16_t)valor;
    int32_t paso = PASO_BASE * MULT_PISTA[pista_actual];

    valor += dir * paso;
    if (valor >= AMPLITUD) {
        valor = AMPLITUD;
        dir = -1;
    } else if (valor <= -AMPLITUD) {
        valor = -AMPLITUD;
        dir = 1;
    }
    return m;
}