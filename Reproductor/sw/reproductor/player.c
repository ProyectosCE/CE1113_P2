#include "player.h"
#include "audio.h"
#include "bt_uart.h"
#include "fat.h"
#include "hw.h"
#include "keys.h"
#include "remuestreo.h"
#include "tono.h"


static player_estado_t estado;
static uint32_t cancion, total, muestras, segundos, cambios;
static uint32_t total_fallback;
static int usa_sd, modo_bt, abierta, error_apertura;
static int bt_sonando;      /* 0 = llenando el buffer antes de (re)empezar a sonar */

#define BT_PREBUFFER    192u    /* 24 ms: arranque rapido, aun cubre dos bloques UART completos */

static fat_archivo_t archivo;
static wav_info_t wav;
static remuestreo_t rs;

/* Bloque leido del archivo y posicion dentro de el */
static uint8_t bloque[512];
static uint32_t bloque_len, bloque_pos, restantes;

/* Diagnostico */
static uint32_t errores_lectura;
static int ultimo_error_lectura, primer_bloque;
static uint8_t primeros[16];
static uint32_t bt_diag_ultimo;

static void limpiar_wav(void)
{
    wav.frecuencia = 0;
    wav.canales = 0;
    wav.bits = 0;
    wav.inicio_datos = 0;
    wav.bytes_datos = 0;
    wav.duracion_s = 0;
    wav.titulo[0] = '\0';
    wav.artista[0] = '\0';
    wav.album[0] = '\0';
}

static void copiar_texto(char *dst, uint32_t max, const char *src)
{
    uint32_t i = 0;
    while (src[i] && i + 1u < max) {
        dst[i] = src[i];
        ++i;
    }
    dst[i] = '\0';
}

static void bt_aplicar_metadatos(void)
{
    if (!bt_uart_hay_meta())
        return;
    bt_uart_limpiar_meta();

    cancion = bt_uart_meta_cancion();
    total = bt_uart_meta_total();
    muestras = 0;
    segundos = 0;

    wav.frecuencia = bt_uart_meta_frecuencia();
    wav.canales = 1;
    wav.bits = 8;
    wav.inicio_datos = 0;
    wav.duracion_s = bt_uart_meta_duracion();
    wav.bytes_datos = wav.duracion_s * wav.frecuencia;
    copiar_texto(wav.titulo, sizeof wav.titulo, bt_uart_meta_titulo());
    copiar_texto(wav.artista, sizeof wav.artista, bt_uart_meta_artista());
    copiar_texto(wav.album, sizeof wav.album, bt_uart_meta_album());

    remuestreo_iniciar(&rs, wav.frecuencia);
    abierta = 1;
    bt_sonando = 0;
    bt_uart_limpiar_fin();
    ++cambios;
    bt_uart_enviar_estado((uint8_t)estado, (uint8_t)cancion, (uint16_t)segundos);
    /* Confirmar solo despues de que el player quedo abierto y listo para PCM. */
    bt_uart_enviar_cmd(BT_TX_META_OK);
}

/* Camino de arranque robusto por evento corto. Permite reproducir aunque la trama larga de
 * metadatos se pierda; cuando si llega, bt_aplicar_metadatos reemplaza estos valores. */
static void bt_asegurar_stream(void)
{
    if (!modo_bt)
        return;

    if (!abierta) {
        limpiar_wav();
        wav.frecuencia = 8000u;
        wav.canales = 1u;
        wav.bits = 8u;
        copiar_texto(wav.titulo, sizeof wav.titulo, "Streaming Bluetooth");
        total = 1u;
        cancion = 0u;
        muestras = segundos = 0u;
        remuestreo_iniciar(&rs, 8000u);
        abierta = 1;
        bt_sonando = 0;
        bt_uart_vaciar_audio();
        ++cambios;
    }

    bt_uart_enviar_estado((uint8_t)estado, (uint8_t)cancion, (uint16_t)segundos);
}

/* ---------------- Apertura de canciones ---------------- */

static void abrir(uint32_t indice)
{
    abierta = 0;
    error_apertura = 0;
    bloque_len = bloque_pos = 0;

    if (modo_bt) {
        bt_uart_vaciar_audio();
        bt_sonando = 0;
        remuestreo_iniciar(&rs, 8000u);
        return;
    }

    if (!usa_sd) {
        tono_pista(indice);
        return;
    }

    int r = fat_abrir_wav((int)indice, &archivo);
    if (r == 0)
        r = wav_abrir(&archivo, &wav);          /* deja el archivo al inicio de "data" */
    if (r != 0) {
        error_apertura = r;
        return;
    }
    restantes = wav.bytes_datos;
    primer_bloque = 1;
    for (int i = 0; i < 16; ++i)
        primeros[i] = 0;
    remuestreo_iniciar(&rs, wav.frecuencia);
    abierta = 1;
}

/* vaciar = 1: descarta lo que queda en la cola de audio (botones); 0: fin de cancion */
static void cambiar(uint32_t nueva, int vaciar)
{
    cancion = nueva;
    muestras = 0;
    segundos = 0;
    ++cambios;
    if (vaciar)
        audio_vaciar();
    abrir(cancion);
}

static void cambiar_cancion(uint32_t nueva)
{
    cambiar(nueva, 1);
}

/* ---------------- Lectura del WAV ---------------- */

static int16_t le16s(const uint8_t *p)
{
    return (int16_t)(uint16_t)(p[0] | (p[1] << 8));
}

/* Una muestra a la frecuencia original del WAV (mono se duplica). 0 = fin del audio. */
static int leer_muestra_wav(int16_t *izq, int16_t *der)
{
    uint32_t tam = wav.canales * 2u;
    if (bloque_pos + tam > bloque_len) {
        uint32_t pedir = restantes < sizeof bloque ? restantes : sizeof bloque;
        pedir -= pedir % tam;
        if (pedir == 0)
            return 0;
        int n = fat_leer(&archivo, bloque, pedir);
        if (n <= 0) {
            ++errores_lectura;
            ultimo_error_lectura = n;
            return 0;
        }
        if (primer_bloque) {
            primer_bloque = 0;
            for (int i = 0; i < 16 && i < n; ++i)
                primeros[i] = bloque[i];
        }
        bloque_len = (uint32_t)n;
        bloque_pos = 0;
        restantes -= (uint32_t)n;
    }
    *izq = le16s(bloque + bloque_pos);
    *der = (wav.canales == 2) ? le16s(bloque + bloque_pos + 2) : *izq;
    bloque_pos += tam;
    return 1;
}

/* Muestra a 44.1 kHz de la cancion abierta. 0 = la cancion termino. */
static int muestra_sd(int16_t *izq, int16_t *der)
{
    while (remuestreo_necesita(&rs)) {
        int16_t a, b;
        if (!leer_muestra_wav(&a, &b))
            return 0;
        remuestreo_entrada(&rs, a, b);
    }
    remuestreo_salida(&rs, izq, der);
    return 1;
}

static int muestra_bt(int16_t *izq, int16_t *der)
{
    /* main.c ya procesa la UART antes de llenar la cola. No sondear el puente LW por cada
     * muestra de 44.1 kHz: seria trabajo redundante y aumentaria la latencia del audio. */
    bt_aplicar_metadatos();

    /* Pre-llenado: no empezar a sonar hasta tener un colchon; asi la latencia del enlace
     * no produce cortes. Se devuelve 0 (el codec recibe silencio) mientras se llena. */
    if (!bt_sonando) {
        if (bt_uart_audio_disponible() < BT_PREBUFFER && !bt_uart_audio_fin())
            return 0;
        bt_sonando = 1;
    }

    while (remuestreo_necesita(&rs)) {
        int16_t m;
        if (!bt_uart_leer_muestra(&m)) {
            if (bt_uart_audio_fin()) {
                bt_uart_limpiar_fin();
                estado = PLAYER_DETENIDO;
                abierta = 0;
                bt_uart_enviar_estado((uint8_t)estado, (uint8_t)cancion,
                                      (uint16_t)segundos);
            } else {
                bt_sonando = 0;         /* buffer vacio: volver a llenar en vez de tartamudear */
            }
            return 0;
        }
        remuestreo_entrada(&rs, m, m);
    }
    remuestreo_salida(&rs, izq, der);
    return 1;
}

int player_muestra(int16_t *izq, int16_t *der)
{
    if (modo_bt)
        return muestra_bt(izq, der);

    if (!usa_sd) {
        if (!tono_terminado()) {
            *izq = *der = tono_siguiente();
            return 1;
        }
        cambiar((cancion + 1u) % total, 0);
        return 0;
    }
    if (abierta && muestra_sd(izq, der))
        return 1;

    /* Termino la cancion o no se pudo abrir: pasar a la siguiente sin cortar lo que suena */
    if (abierta || total > 1)
        cambiar((cancion + 1u) % total, 0);
    else
        estado = PLAYER_DETENIDO;               /* unica cancion y no abre */
    return 0;
}

/* ---------------- Estados y botones ---------------- */

void player_iniciar(uint32_t total_canciones)
{
    int n = fat_contar_wav();
    usa_sd = n > 0;
    modo_bt = 0;
    total_fallback = total_canciones ? total_canciones : 1u;
    total = usa_sd ? (uint32_t)n : total_fallback;
    estado = PLAYER_DETENIDO;
    cambiar_cancion(0);
}

void player_fuente_bt(int activo)
{
    activo = activo ? 1 : 0;
    if (activo == modo_bt) {
        if (modo_bt) {
            bt_uart_procesar();
            bt_aplicar_metadatos();
            uint32_t reloj = audio_al_codec();
            if ((reloj - bt_diag_ultimo) >= AUDIO_FS) {
                bt_diag_ultimo = reloj;
                bt_uart_enviar_diag();
            }
        }
        return;
    }

    modo_bt = activo;
    estado = PLAYER_DETENIDO;
    audio_vaciar();

    if (modo_bt) {
        total = 1u;
        cancion = 0;
        muestras = 0;
        segundos = 0;
        abierta = 0;
        bt_uart_vaciar_audio();
        bt_uart_limpiar_meta();
        limpiar_wav();
        remuestreo_iniciar(&rs, 8000u);
        bt_diag_ultimo = audio_al_codec();
        ++cambios;
        bt_uart_enviar_cmd('I');
        bt_uart_enviar_version();
        /* SW9 basta para dejar el receptor PCM listo; metadata y botones son opcionales. */
        bt_asegurar_stream();
    } else {
        bt_uart_enviar_cmd('O');
        int n = fat_contar_wav();
        usa_sd = n > 0;
        total = usa_sd ? (uint32_t)n : total_fallback;
        cambiar_cancion(0);
    }
}

void player_eventos(uint32_t eventos)
{
    if ((eventos & BT_EVENTO_STREAM) && modo_bt) {
        /* Mientras estaba detenido, main mantiene llena la cola con silencio. El stream debe
         * comenzar con PCM nuevo, no esperar a que se reproduzca ese silencio acumulado. */
        audio_vaciar();
        estado = PLAYER_REPRODUCIENDO;
        ++cambios;
        bt_asegurar_stream();
    }
    if (eventos & BT_EVENTO_SYNC) {
        bt_uart_enviar_cmd(modo_bt ? 'I' : 'O');
        bt_uart_enviar_version();
        if (modo_bt)
            bt_asegurar_stream();
        else
            bt_uart_enviar_estado((uint8_t)estado, (uint8_t)cancion,
                                  (uint16_t)segundos);
    }
    if (eventos & KEY_PLAY_PAUSA) {
        estado = (estado == PLAYER_REPRODUCIENDO) ? PLAYER_PAUSADO : PLAYER_REPRODUCIENDO;
        ++cambios;
        if (modo_bt)
            bt_uart_enviar_estado((uint8_t)estado, (uint8_t)cancion, (uint16_t)segundos);
    }
    if (eventos & KEY_STOP) {
        estado = PLAYER_DETENIDO;
        cambiar_cancion(cancion);               /* vuelve al inicio */
        if (modo_bt) {
            bt_uart_enviar_cmd('S');
            bt_uart_enviar_estado((uint8_t)estado, (uint8_t)cancion, 0u);
        }
    }
    if (eventos & KEY_ANTERIOR) {
        cambiar_cancion(cancion == 0 ? total - 1 : cancion - 1);
        if (modo_bt) {
            bt_uart_enviar_cmd('P');
            bt_uart_enviar_estado((uint8_t)estado, (uint8_t)cancion, 0u);
        }
    }
    if (eventos & KEY_SIGUIENTE) {
        cambiar_cancion((cancion + 1) % total);
        if (modo_bt) {
            bt_uart_enviar_cmd('N');
            bt_uart_enviar_estado((uint8_t)estado, (uint8_t)cancion, 0u);
        }
    }
}

void player_muestra_enviada(void)
{
    if (++muestras == AUDIO_FS) {
        muestras = 0;
        ++segundos;
        if (modo_bt)
            bt_uart_enviar_estado((uint8_t)estado, (uint8_t)cancion, (uint16_t)segundos);
    }
}

player_estado_t player_estado(void)   { return estado; }
uint32_t player_cancion(void)         { return cancion; }
uint32_t player_total(void)           { return total; }
uint32_t player_segundos(void)        { return segundos; }
uint32_t player_cambios(void)         { return cambios; }
int player_usa_sd(void)               { return usa_sd || modo_bt; }
int player_modo_bt(void)              { return modo_bt; }
int player_error(void)                { return error_apertura; }
const wav_info_t *player_wav(void)    { return ((usa_sd || modo_bt) && abierta) ? &wav : 0; }

uint32_t player_errores_lectura(void)     { return errores_lectura; }
int player_ultimo_error_lectura(void)     { return ultimo_error_lectura; }
const uint8_t *player_primeros(void)      { return primeros; }

const char *player_titulo(void)
{
    if (modo_bt)
        return wav.titulo[0] ? wav.titulo : "Esperando Bluetooth (PC)...";
    if (!usa_sd)
        return tono_nombre();
    if (abierta && wav.titulo[0])
        return wav.titulo;
    return fat_nombre_wav((int)cancion);
}

const char *player_estado_nombre(player_estado_t e)
{
    switch (e) {
    case PLAYER_DETENIDO:      return "detenido";
    case PLAYER_REPRODUCIENDO: return "reproduciendo";
    case PLAYER_PAUSADO:       return "pausado";
    }
    return "?";
}
