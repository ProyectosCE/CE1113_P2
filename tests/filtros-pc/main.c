/*
 * Prueba de la logica de filtros.c en la computadora (sin placa): los filtros de SW[1:0], el
 * ecualizador de 5 bandas (SW2-SW7), el bypass y la medicion del cambio.
 *
 * Se compila el filtros.c real del firmware junto con un driver de dsp_filter falso: en vez de
 * escribir registros, las funciones dsp_* de este archivo anotan lo que se les pidio (cargas de
 * coeficientes, EN, muestras y canal). dsp_procesar devuelve la muestra + 1, asi se sabe si una
 * muestra paso por el "hardware" o no. Las dos funciones de audio que usa la medicion del cambio
 * de filtro (audio_libres y audio_al_codec) tambien son falsas: devuelven lo que pone cada caso.
 *
 * Uso: tests/filtros-pc/ejecutar.sh (compila con gcc y corre la prueba).
 */
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "audio.h"
#include "coeficientes_dsp.h"
#include "dsp.h"
#include "filtros.h"

/* ---------------- Driver falso ---------------- */

static struct {
    int respuesta_iniciar;          /* lo que devuelve dsp_iniciar: 0 = responde */
    bool en;                        /* ultimo valor de EN */
    int cargas;                     /* llamadas a dsp_cargar_coeficientes */
    int32_t ultima_carga[DSP_NUM_COEF];
    int habilitaciones;             /* llamadas a dsp_habilitar */
    int procesadas;                 /* llamadas a dsp_procesar */
    int ultimo_canal;
} dsp;

int dsp_iniciar(void)
{
    dsp.en = false;                 /* como el driver real: EN = 0 y estado en cero */
    return dsp.respuesta_iniciar;
}

void dsp_habilitar(bool filtrar)
{
    dsp.en = filtrar;
    dsp.habilitaciones++;
}

void dsp_cargar_coeficientes(const int32_t c[DSP_NUM_COEF])
{
    memcpy(dsp.ultima_carga, c, sizeof dsp.ultima_carga);
    dsp.cargas++;
}

int16_t dsp_procesar(int16_t muestra, int canal)
{
    dsp.procesadas++;
    dsp.ultimo_canal = canal;
    return (int16_t)(muestra + 1);
}

/* ---------------- Audio falso ---------------- */

static struct {
    uint32_t libres;                /* lugares libres en la cola */
    uint32_t al_codec;              /* muestras enviadas al codec (el reloj de la medicion) */
} audio;

uint32_t audio_libres(void)
{
    return audio.libres;
}

uint32_t audio_al_codec(void)
{
    return audio.al_codec;
}

/* ---------------- Casos ---------------- */

static int fallas_caso;

#define REVISAR(cond)                                                       \
    do {                                                                    \
        if (!(cond)) {                                                      \
            printf("        no se cumple: %s (linea %d)\n", #cond, __LINE__); \
            fallas_caso++;                                                  \
        }                                                                   \
    } while (0)

/* Driver falso en cero y filtros.c recien iniciado */
static void reiniciar(int respuesta_iniciar)
{
    memset(&dsp, 0, sizeof dsp);
    dsp.respuesta_iniciar = respuesta_iniciar;
    audio.libres = AUDIO_COLA - 1u;         /* cola vacia */
    audio.al_codec = 0;
    filtros_iniciar();
}

static bool carga_es_fila(int fila)
{
    return memcmp(dsp.ultima_carga, coeficientes_dsp[fila], sizeof dsp.ultima_carga) == 0;
}

static void caso_arranque(void)
{
    reiniciar(0);
    REVISAR(filtros_actual() == FILTRO_BYPASS);
    REVISAR(!dsp.en);
    REVISAR(dsp.cargas == 0);
}

static void caso_cada_filtro_carga_su_fila(void)
{
    for (int f = FILTRO_PASA_ALTOS; f <= FILTRO_ECUALIZADOR; ++f) {
        reiniciar(0);
        filtros_seleccionar((filtro_t)f);
        REVISAR(filtros_actual() == (filtro_t)f);
        REVISAR(dsp.cargas == 1);
        REVISAR(carga_es_fila(f - 1));
        REVISAR(dsp.en);
    }
}

static void caso_repetir_no_recarga(void)
{
    reiniciar(0);
    filtros_seleccionar(FILTRO_BYPASS);         /* ya estaba en bypass */
    REVISAR(dsp.habilitaciones == 0);
    for (int i = 0; i < 1000; ++i)              /* una llamada por vuelta del lazo */
        filtros_seleccionar(FILTRO_PASA_BANDA);
    REVISAR(dsp.cargas == 1);
    REVISAR(dsp.habilitaciones == 1);
}

static void caso_cambio_entre_filtros(void)
{
    reiniciar(0);
    filtros_seleccionar(FILTRO_PASA_ALTOS);
    filtros_seleccionar(FILTRO_ECUALIZADOR);
    REVISAR(dsp.cargas == 2);
    REVISAR(carga_es_fila(FILTRO_ECUALIZADOR - 1));
    REVISAR(dsp.en);
}

static void caso_volver_a_bypass(void)
{
    reiniciar(0);
    filtros_seleccionar(FILTRO_PASA_BANDA);
    filtros_seleccionar(FILTRO_BYPASS);
    REVISAR(filtros_actual() == FILTRO_BYPASS);
    REVISAR(!dsp.en);
    REVISAR(filtros_procesar(1234, 0) == 1234);
    REVISAR(filtros_procesar(-32768, 1) == -32768);
    REVISAR(dsp.procesadas == 0);
}

static void caso_canales(void)
{
    reiniciar(0);
    filtros_seleccionar(FILTRO_ECUALIZADOR);
    REVISAR(filtros_procesar(100, 0) == 101);
    REVISAR(dsp.ultimo_canal == 0);
    REVISAR(filtros_procesar(100, 1) == 101);
    REVISAR(dsp.ultimo_canal == 1);
    REVISAR(dsp.procesadas == 2);
}

static void caso_sin_dsp_filter(void)
{
    reiniciar(-1);                              /* ID o version incorrectos */
    for (int f = FILTRO_BYPASS; f <= FILTRO_ECUALIZADOR; ++f) {
        filtros_seleccionar((filtro_t)f);
        REVISAR(filtros_actual() == (filtro_t)f);   /* la consola y el VGA siguen al switch */
        REVISAR(filtros_procesar(-5, 0) == -5);
        REVISAR(filtros_procesar(7, 1) == 7);
    }
    REVISAR(dsp.cargas == 0);
    REVISAR(dsp.habilitaciones == 0);
    REVISAR(dsp.procesadas == 0);
}

static void caso_nombres(void)
{
    static const char *const esperados[] = {
        "bypass", "pasa-altos 800 Hz", "pasa-banda 300-3000 Hz", "ecualizador 3 bandas",
    };
    for (int f = FILTRO_BYPASS; f <= FILTRO_ECUALIZADOR; ++f) {
        const char *nombre = filtros_nombre((filtro_t)f);
        REVISAR(strcmp(nombre, esperados[f]) == 0);
        REVISAR(strlen(nombre) > 0 && strlen(nombre) <= 30);   /* ancho de la lista del VGA */
    }
}

/* La cola tiene 4000 muestras viejas y la vuelta del lazo duro 50 muestras */
static void caso_medicion_del_cambio(void)
{
    reiniciar(0);
    audio.al_codec = 1000;
    filtros_seleccionar(FILTRO_BYPASS);         /* primera vuelta: sin cambio */
    REVISAR(filtros_medicion()->cambios == 0);
    audio.al_codec = 1050;
    audio.libres = (AUDIO_COLA - 1u) - 4000u;
    filtros_seleccionar(FILTRO_PASA_ALTOS);
    const filtros_medicion_t *m = filtros_medicion();
    REVISAR(m->cambios == 1);
    REVISAR(m->en_cola == 4000);
    REVISAR(m->vuelta == 50);
    REVISAR(m->total == 50 + 4000 + FILTROS_FIFO_CODEC);
}

static void caso_sin_cambio_no_mide(void)
{
    reiniciar(0);
    filtros_seleccionar(FILTRO_BYPASS);
    audio.al_codec = 40;
    audio.libres = (AUDIO_COLA - 1u) - 3000u;
    filtros_seleccionar(FILTRO_PASA_BANDA);
    for (int i = 1; i <= 100; ++i) {            /* mas vueltas con el mismo filtro */
        audio.al_codec = 40u + 300u * (uint32_t)i;
        audio.libres = 123;
        filtros_seleccionar(FILTRO_PASA_BANDA);
    }
    const filtros_medicion_t *m = filtros_medicion();
    REVISAR(m->cambios == 1);
    REVISAR(m->en_cola == 3000);
    REVISAR(m->vuelta == 40);
}

/* El arranque (SD, FAT) tarda mucho: si el switch ya estaba en un filtro, esa vuelta no cuenta */
static void caso_primera_vuelta_no_cuenta(void)
{
    reiniciar(0);
    audio.al_codec = 50000;
    filtros_seleccionar(FILTRO_ECUALIZADOR);
    REVISAR(filtros_medicion()->cambios == 1);
    REVISAR(filtros_medicion()->vuelta == 0);
}

/* audio_al_codec es de 32 bits y da la vuelta a las ~27 h: la resta sin signo lo resuelve */
static void caso_contador_da_la_vuelta(void)
{
    reiniciar(0);
    audio.al_codec = 0xFFFFFF00u;
    filtros_seleccionar(FILTRO_BYPASS);
    audio.al_codec = 0x40u;
    filtros_seleccionar(FILTRO_PASA_ALTOS);
    REVISAR(filtros_medicion()->vuelta == 0x140u);
}

/* ---------------- Ecualizador de 5 bandas (SW2-SW7) ---------------- */

#define SW_EQ5          FILTROS_SW_EQ5                          /* SW2 */
#define SW_BANDA(i)     (1u << (FILTROS_SW_BANDA0 + (i)))       /* SW3 + i */
#define SW_TODAS        (0x1Fu << FILTROS_SW_BANDA0)            /* SW3-SW7 */

/* La etapa e de la ultima carga es igual a los 5 coeficientes dados */
static bool etapa_es(unsigned e, const int32_t esperado[DSP_COEF_POR_ETAPA])
{
    return memcmp(&dsp.ultima_carga[e * DSP_COEF_POR_ETAPA], esperado,
                  DSP_COEF_POR_ETAPA * sizeof(int32_t)) == 0;
}

/* La ultima carga tiene el filtro f (identidad si es bypass) y las bandas b en las etapas 3-7 */
static bool carga_es(filtro_t f, uint32_t b)
{
    for (unsigned e = 0; e < DSP_COEF_ETAPAS_FILTRO; ++e) {
        const int32_t *esperado = f == FILTRO_BYPASS ? coeficientes_identidad
                                  : &coeficientes_dsp[f - 1][e * DSP_COEF_POR_ETAPA];
        if (!etapa_es(e, esperado))
            return false;
    }
    for (unsigned i = 0; i < DSP_COEF_BANDAS; ++i) {
        const int32_t *esperado = (b & (1u << i)) ? coeficientes_eq5[i] : coeficientes_identidad;
        if (!etapa_es(DSP_COEF_ETAPAS_FILTRO + i, esperado))
            return false;
    }
    return true;
}

static void caso_sw2_apagado_ignora_las_bandas(void)
{
    reiniciar(0);
    filtros_actualizar(SW_TODAS);               /* SW3-SW7 arriba pero SW2 abajo */
    REVISAR(filtros_bandas() == 0u);
    REVISAR(dsp.cargas == 0);
    REVISAR(!dsp.en);
    REVISAR(filtros_procesar(10, 0) == 10);
    filtros_actualizar(FILTRO_PASA_BANDA | SW_TODAS);
    REVISAR(filtros_bandas() == 0u);
    REVISAR(carga_es(FILTRO_PASA_BANDA, 0u));
}

static void caso_una_banda_sin_filtro(void)
{
    reiniciar(0);
    filtros_actualizar(SW_EQ5 | SW_BANDA(0));   /* SW[1:0] = 0, SW2 y SW3 */
    REVISAR(filtros_actual() == FILTRO_BYPASS);
    REVISAR(filtros_bandas() == 1u);
    REVISAR(dsp.cargas == 1);
    REVISAR(carga_es(FILTRO_BYPASS, 1u));       /* etapas 0-2 identidad, banda de 100 Hz */
    REVISAR(dsp.en);                            /* el hardware se usa aunque SW[1:0] = 0 */
    REVISAR(filtros_procesar(10, 1) == 11);
    REVISAR(dsp.ultimo_canal == 1);
}

static void caso_cada_banda_en_su_etapa(void)
{
    for (unsigned i = 0; i < FILTROS_BANDAS; ++i) {
        reiniciar(0);
        filtros_actualizar(SW_EQ5 | SW_BANDA(i));
        REVISAR(filtros_bandas() == (1u << i));
        REVISAR(carga_es(FILTRO_BYPASS, 1u << i));
        REVISAR(etapa_es(DSP_COEF_ETAPAS_FILTRO + i, coeficientes_eq5[i]));
    }
}

static void caso_filtro_y_todas_las_bandas(void)
{
    for (int f = FILTRO_PASA_ALTOS; f <= FILTRO_ECUALIZADOR; ++f) {
        reiniciar(0);
        filtros_actualizar((uint32_t)f | SW_EQ5 | SW_TODAS);
        REVISAR(filtros_actual() == (filtro_t)f);
        REVISAR(filtros_bandas() == 0x1Fu);
        REVISAR(dsp.cargas == 1);
        REVISAR(carga_es((filtro_t)f, 0x1Fu));
        REVISAR(dsp.en);
    }
}

static void caso_sw2_sin_bandas(void)
{
    reiniciar(0);
    filtros_actualizar(SW_EQ5);                 /* sin filtro y sin bandas: bypass */
    REVISAR(dsp.cargas == 0);
    REVISAR(!dsp.en);
    filtros_actualizar(FILTRO_PASA_ALTOS | SW_EQ5);
    REVISAR(carga_es_fila(FILTRO_PASA_ALTOS - 1));   /* igual que el filtro solo */
}

static void caso_cambiar_una_banda_recarga_y_mide(void)
{
    reiniciar(0);
    filtros_actualizar(FILTRO_PASA_BANDA | SW_EQ5 | SW_BANDA(2));
    audio.al_codec = 200;
    audio.libres = (AUDIO_COLA - 1u) - 3500u;
    for (int i = 0; i < 100; ++i)               /* mismas posiciones: no recarga */
        filtros_actualizar(FILTRO_PASA_BANDA | SW_EQ5 | SW_BANDA(2));
    REVISAR(dsp.cargas == 1);
    filtros_actualizar(FILTRO_PASA_BANDA | SW_EQ5 | SW_BANDA(2) | SW_BANDA(4));
    REVISAR(dsp.cargas == 2);
    REVISAR(carga_es(FILTRO_PASA_BANDA, (1u << 2) | (1u << 4)));
    const filtros_medicion_t *m = filtros_medicion();
    REVISAR(m->cambios == 2);
    REVISAR(m->en_cola == 3500);
    REVISAR(m->total == m->vuelta + 3500u + FILTROS_FIFO_CODEC);
}

static void caso_apagar_bandas_vuelve_a_bypass(void)
{
    reiniciar(0);
    filtros_actualizar(SW_EQ5 | SW_BANDA(3));
    REVISAR(dsp.en);
    filtros_actualizar(SW_BANDA(3));            /* se baja SW2 */
    REVISAR(filtros_bandas() == 0u);
    REVISAR(!dsp.en);
    REVISAR(dsp.cargas == 1);                   /* el bypass no carga coeficientes */
    REVISAR(filtros_procesar(-7, 0) == -7);
    REVISAR(dsp.procesadas == 0);
}

static void caso_seleccionar_apaga_las_bandas(void)
{
    reiniciar(0);
    filtros_actualizar(FILTRO_ECUALIZADOR | SW_EQ5 | SW_TODAS);
    filtros_seleccionar(FILTRO_PASA_ALTOS);
    REVISAR(filtros_bandas() == 0u);
    REVISAR(carga_es_fila(FILTRO_PASA_ALTOS - 1));
}

static void caso_sin_dsp_filter_con_bandas(void)
{
    reiniciar(-1);
    filtros_actualizar(FILTRO_ECUALIZADOR | SW_EQ5 | SW_TODAS);
    REVISAR(filtros_bandas() == 0x1Fu);         /* la interfaz sigue a los switches */
    REVISAR(filtros_procesar(5, 0) == 5);
    REVISAR(dsp.cargas == 0);
    REVISAR(dsp.habilitaciones == 0);
}

static void caso_nombres_de_las_bandas(void)
{
    static const char *const esperados[] = { "100 Hz", "400 Hz", "1,5 kHz", "4 kHz", "10 kHz" };
    for (unsigned i = 0; i < FILTROS_BANDAS; ++i) {
        const char *nombre = filtros_banda_nombre(i);
        REVISAR(strcmp(nombre, esperados[i]) == 0);
        REVISAR(strlen(nombre) > 0 && strlen(nombre) <= 7);   /* ancho de cada banda en el VGA */
    }
    REVISAR(strcmp(filtros_banda_nombre(FILTROS_BANDAS), "?") == 0);
}

int main(void)
{
    static const struct {
        const char *nombre;
        void (*correr)(void);
    } casos[] = {
        { "arranque en bypass",                         caso_arranque },
        { "cada filtro carga su fila y habilita EN",    caso_cada_filtro_carga_su_fila },
        { "repetir la misma posicion no recarga",       caso_repetir_no_recarga },
        { "cambio de un filtro a otro",                 caso_cambio_entre_filtros },
        { "volver a bypass no usa el hardware",         caso_volver_a_bypass },
        { "cada canal llega al driver",                 caso_canales },
        { "sin dsp_filter todo queda en bypass",        caso_sin_dsp_filter },
        { "nombres de los filtros",                     caso_nombres },
        { "medicion del cambio de filtro",              caso_medicion_del_cambio },
        { "sin cambio de filtro no se mide",            caso_sin_cambio_no_mide },
        { "la vuelta del arranque no cuenta",           caso_primera_vuelta_no_cuenta },
        { "el contador del codec da la vuelta",         caso_contador_da_la_vuelta },
        { "SW2 apagado ignora SW3-SW7",                 caso_sw2_apagado_ignora_las_bandas },
        { "una banda sin filtro usa el hardware",       caso_una_banda_sin_filtro },
        { "cada banda va en su etapa",                  caso_cada_banda_en_su_etapa },
        { "cada filtro con las 5 bandas",               caso_filtro_y_todas_las_bandas },
        { "SW2 sin bandas es el filtro solo",           caso_sw2_sin_bandas },
        { "cambiar una banda recarga y se mide",        caso_cambiar_una_banda_recarga_y_mide },
        { "bajar SW2 sin filtro vuelve a bypass",       caso_apagar_bandas_vuelve_a_bypass },
        { "filtros_seleccionar apaga las bandas",       caso_seleccionar_apaga_las_bandas },
        { "sin dsp_filter las bandas no usan hardware", caso_sin_dsp_filter_con_bandas },
        { "nombres de las bandas",                      caso_nombres_de_las_bandas },
    };
    const int total = (int)(sizeof casos / sizeof casos[0]);
    int pasaron = 0;

    printf("Prueba de filtros.c (dsp_filter y audio falsos)\n");
    for (int i = 0; i < total; ++i) {
        fallas_caso = 0;
        casos[i].correr();
        printf("  %-5s %d. %s\n", fallas_caso == 0 ? "ok" : "FALLA", i + 1, casos[i].nombre);
        if (fallas_caso == 0)
            pasaron++;
    }
    printf("%d/%d casos pasaron\n", pasaron, total);
    return pasaron == total ? 0 : 1;
}
