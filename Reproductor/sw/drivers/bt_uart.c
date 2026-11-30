#include "bt_uart.h"
#include "hw.h"
#include "audio.h"      /* audio_al_codec(): reloj real de 44100 muestras/s */
#include "gic.h"

#define BT_REG_DATOS            (BT_UART_BASE + 0x00u)
#define BT_REG_ESTADO           (BT_UART_BASE + 0x04u)
#define BT_REG_CONTROL          (BT_UART_BASE + 0x08u)
#define BT_REG_DIVISOR          (BT_UART_BASE + 0x0Cu)
#define BT_REG_UMBRAL           (BT_UART_BASE + 0x10u)
#define BT_REG_ID               (BT_UART_BASE + 0x14u)
#define BT_ID                    0x4254010Du
#define BT_EST_RX_NIVEL         0x00003FFFu
#define BT_EST_TX_ESPACIO       0x01FF0000u
#define BT_CTRL_IRQ_EN          (1u << 0)
#define BT_CTRL_LIMPIAR_RX      (1u << 1)
#define BT_CTRL_LIMPIAR_TX      (1u << 2)
#define BT_CTRL_LIMPIAR_ERR     (1u << 3)
#define BT_DIV_115200           434u
#define BT_UMBRAL_RX            256u
#define RAW_TAM                 512u
#define RAW_MASK                (RAW_TAM - 1u)

#define AUDIO_BUF_TAM           1024u   /* potencia de 2; 128 ms @ 8 kHz, prebuffer usa 24 ms */
#define AUDIO_BUF_MASK          (AUDIO_BUF_TAM - 1u)
#define PAYLOAD_MAX             160u    /* >= metadatos (6 + 3*48 = 150) y bloque mu-law de 96 B */
/* ===== CONTRATO DE TRAMAS PC -> PLACA (protocolo v11, UART propio a 115200) =====
 *   [0xAA][0x55][TIPO][SEQ][LEN][PAYLOAD x LEN][CRC8]
 *   CRC8 (poli 0x07, init 0) sobre TIPO, SEQ, LEN y PAYLOAD.
 *   Los bytes TIPO..CRC8 viajan XOR con mascara[i] (ver mascara_iniciar).
 *   Clase CONTROL (SEQ = 0):              BT_RX_META, BT_RX_EVENTO, BT_RX_FIN
 *   Clase DATOS (SEQ++ por trama): BT_RX_MULAW
 * Un CRC malo NO descarta la trama completa: se avanza 1 byte y se busca sincronismo de nuevo
 * dentro de lo ya recibido, asi un byte perdido cuesta 1 trama y no varias. */
#define BT_SYNC2                0x55u
#define HDR_LEN                 5u
#if BT_PROTO_VERSION != 11
#error "El transporte G.711 mu-law requiere BT_PROTO_VERSION 11"
#endif

/* Mantener el audio comprimido ahorra OCRAM; se expande a PCM16 al consumirlo. */
static uint8_t audio_buf[AUDIO_BUF_TAM];
static uint32_t audio_head, audio_tail;
static int audio_fin;

/* Diagnostico */
static uint32_t d_ok, d_mal, d_timeout, d_stall, d_perdidos, d_fifo_max;
static uint32_t d_audio_tramas, d_audio_bytes, d_audio_consumidos;
static uint32_t d_seq_gaps, d_irq, d_raw_total;
static int eco_modo, eco_pasa;   /* SW8: devuelve cada byte crudo para probar el enlace */
static uint32_t eco_ultimo;
static uint8_t dump_buf[48];
static uint8_t dump_len, dump_estado;   /* 0 libre, 1 capturada, 2 ya enviada */
static uint8_t seq_esperada;
static int seq_valida;

static uint32_t eventos_pendientes;

/* Trama validada (la llena bt_uart_procesar y la consume aplicar_trama) */
static uint8_t rx_tipo;
static uint8_t rx_len;
static uint8_t rx_payload[PAYLOAD_MAX];

/* Metadatos actuales */
static int meta_valida;
static uint8_t meta_cancion, meta_total;
static uint16_t meta_duracion, meta_frecuencia;
static char meta_titulo[48];
static char meta_artista[48];
static char meta_album[48];

static int16_t mulaw_a_pcm16(uint8_t codigo)
{
    uint8_t u = (uint8_t)~codigo;
    int32_t magnitud = (((int32_t)(u & 0x0Fu) << 3) + 0x84) << ((u >> 4) & 7u);
    magnitud -= 0x84;
    return (int16_t)((u & 0x80u) ? -magnitud : magnitud);
}

/* Anillo de bytes crudos. Productor: ISR o sondeo (raw_head, con IRQ deshabilitada).
 * Consumidor: solo el lazo principal (raw_tail). */
static volatile uint8_t raw_buf[RAW_TAM];
static volatile uint32_t raw_head, raw_tail;

static inline void raw_push(uint8_t b)
{
    ++d_raw_total;
    uint32_t sig = (raw_head + 1u) & RAW_MASK;
    if (sig == raw_tail) {
        ++d_perdidos;
        return;
    }
    raw_buf[raw_head] = b;
    raw_head = sig;
}

/* Mueve bytes del FIFO M10K al anillo sin extraer mas de lo que cabe en este. */
static void fifo_hw_a_raw(void)
{
    uint32_t nivel = REG32(BT_REG_ESTADO) & BT_EST_RX_NIVEL;
    if (nivel > d_fifo_max)
        d_fifo_max = nivel;
    while (nivel-- != 0u && ((raw_head + 1u) & RAW_MASK) != raw_tail)
        raw_push((uint8_t)REG32(BT_REG_DATOS));
}

static void recoger_residuo_hw(void)
{
    uint32_t cpsr;
    __asm__ volatile("mrs %0, cpsr" : "=r"(cpsr));
    irq_deshabilitar();
    REG32(BT_REG_CONTROL) = 0u;
    fifo_hw_a_raw();
    REG32(BT_REG_CONTROL) = BT_CTRL_IRQ_EN;
    if ((cpsr & (1u << 7)) == 0u)
        irq_habilitar();
}

void bt_uart_isr(void)
{
    ++d_irq;
    /* IRQ por nivel: deshabilitarla y dejar el vaciado costoso al lazo principal. */
    REG32(BT_REG_CONTROL) = 0u;
}

static uint32_t raw_cuenta(void) { return (raw_head - raw_tail) & RAW_MASK; }
static uint8_t raw_en(uint32_t i) { return raw_buf[(raw_tail + i) & RAW_MASK]; }
static void raw_descartar(uint32_t n) { raw_tail = (raw_tail + n) & RAW_MASK; }

static uint8_t crc8_paso(uint8_t crc, uint8_t b)
{
    crc ^= b;
    for (int k = 0; k < 8; ++k)
        crc = (crc & 0x80u) ? (uint8_t)((crc << 1) ^ 0x07u) : (uint8_t)(crc << 1);
    return crc;
}

/* Mascara anti-rachas: los bytes TIPO..CRC viajan XOR con una secuencia fija (LCG mod 256).
 * El receptor serie de la placa se desfasa un bit con rachas largas de ceros (silencio). */
static uint8_t mascara[HDR_LEN + PAYLOAD_MAX + 1u];

static void mascara_iniciar(void)
{
    uint8_t m = 0xB7u;
    for (uint32_t i = 0; i < sizeof mascara; ++i) {
        mascara[i] = m;
        m = (uint8_t)(m * 5u + 0x3Bu);
    }
}

static uint8_t dato(uint32_t i)      /* byte i de la trama (i >= 2) ya desenmascarado */
{
    return (uint8_t)(raw_en(i) ^ mascara[i - 2u]);
}

static int tipo_valido(uint8_t t)
{
    return t == BT_RX_META || t == BT_RX_EVENTO ||
           t == BT_RX_FIN || t == BT_RX_ECO || t == BT_RX_MULAW;
}

static int tipo_es_datos(uint8_t t)
{
    return t == BT_RX_MULAW;
}

static void putc_bt(uint8_t c)
{
    if (eco_modo && !eco_pasa)
        return;                  /* en eco no mezclar telemetria con los bytes devueltos */
    while ((REG32(BT_REG_ESTADO) & BT_EST_TX_ESPACIO) == 0u)
        ;
    REG32(BT_REG_DATOS) = c;
}

static void copiar_cstr(char *dst, uint32_t max_dst, const uint8_t *src, uint32_t *idx, uint32_t len)
{
    uint32_t k = 0;
    while (*idx < len && src[*idx] != 0u) {
        if (k + 1u < max_dst)
            dst[k++] = (char)src[*idx];
        ++(*idx);
    }
    if (*idx < len && src[*idx] == 0u)
        ++(*idx);
    dst[k] = '\0';
}

static void aplicar_trama(void)
{
    if (rx_tipo == BT_RX_META && rx_len >= 6u) {
        audio_fin = 0;
        audio_head = audio_tail = 0;   /* cancion nueva: descartar lo viejo */
        meta_cancion = rx_payload[0];
        meta_total = rx_payload[1] ? rx_payload[1] : 1u;
        meta_duracion = (uint16_t)(rx_payload[2] | ((uint16_t)rx_payload[3] << 8));
        meta_frecuencia = (uint16_t)(rx_payload[4] | ((uint16_t)rx_payload[5] << 8));
        if (meta_frecuencia < 4000u || meta_frecuencia > 48000u)
            meta_frecuencia = 8000u;

        uint32_t idx = 6u;
        copiar_cstr(meta_titulo, sizeof meta_titulo, rx_payload, &idx, rx_len);
        copiar_cstr(meta_artista, sizeof meta_artista, rx_payload, &idx, rx_len);
        copiar_cstr(meta_album, sizeof meta_album, rx_payload, &idx, rx_len);
        meta_valida = 1;
    } else if (rx_tipo == BT_RX_MULAW) {
        audio_fin = 0;
        ++d_audio_tramas;
        for (uint32_t i = 0; i < rx_len; ++i) {
            uint32_t sig = (audio_head + 1u) & AUDIO_BUF_MASK;
            if (sig == audio_tail) {
                ++d_perdidos;
                break;
            }
            audio_buf[audio_head] = rx_payload[i];
            audio_head = sig;
            ++d_audio_bytes;
        }
    } else if (rx_tipo == BT_RX_EVENTO && rx_len >= 1u) {
        eventos_pendientes |= rx_payload[0];
    } else if (rx_tipo == BT_RX_FIN) {
        audio_fin = 1;
    } else if (rx_tipo == BT_RX_ECO) {
        /* Confirmar antes de silenciar las respuestas normales. */
        bt_uart_enviar_cmd('K');
        eco_ultimo = audio_al_codec();
        eco_modo = 1;
    }
}

void bt_uart_iniciar(void)
{
    audio_head = audio_tail = 0;
    audio_fin = 0;
    d_ok = d_mal = d_timeout = d_stall = d_perdidos = d_fifo_max = 0;
    d_audio_tramas = d_audio_bytes = d_audio_consumidos = 0;
    eventos_pendientes = 0;
    d_seq_gaps = d_irq = d_raw_total = 0;
    eco_modo = eco_pasa = 0;
    eco_ultimo = 0;
    dump_estado = 0;
    seq_valida = 0;
    meta_valida = 0;
    meta_cancion = 0;
    meta_total = 1;
    meta_duracion = 0;
    meta_frecuencia = 8000;
    meta_titulo[0] = meta_artista[0] = meta_album[0] = '\0';

    mascara_iniciar();
    raw_head = raw_tail = 0;
    /* Configuracion del UART propio. La identidad permite detectar un Qsys desactualizado. */
    if (REG32(BT_REG_ID) != BT_ID)
        ++d_stall;
    REG32(BT_REG_CONTROL) = BT_CTRL_LIMPIAR_RX | BT_CTRL_LIMPIAR_TX | BT_CTRL_LIMPIAR_ERR;
    REG32(BT_REG_DIVISOR) = BT_DIV_115200;
    REG32(BT_REG_UMBRAL) = BT_UMBRAL_RX;
    gic_registrar(IRQ_BT_UART, bt_uart_isr);
    REG32(BT_REG_CONTROL) = BT_CTRL_IRQ_EN;
}

void bt_uart_enviar_cmd(uint8_t cmd)
{
    putc_bt(BT_PRE_TX);
    putc_bt(cmd);
}

void bt_uart_enviar_estado(uint8_t estado, uint8_t cancion, uint16_t segundos)
{
    putc_bt(BT_PRE_TX);
    putc_bt('E');
    putc_bt(estado);
    putc_bt(cancion);
    putc_bt((uint8_t)(segundos & 0xFFu));
    putc_bt((uint8_t)((segundos >> 8) & 0xFFu));
}

void bt_uart_enviar_version(void)
{
    putc_bt(BT_PRE_TX);
    putc_bt('V');
    putc_bt(BT_PROTO_VERSION);
}

static uint8_t tx_crc;

static void putc_c(uint8_t c)
{
    tx_crc = crc8_paso(tx_crc, c);
    putc_bt(c);
}

static void enviar_u16(uint32_t v)
{
    putc_c((uint8_t)(v & 0xFFu));
    putc_c((uint8_t)((v >> 8) & 0xFFu));
}

static void enviar_u32(uint32_t v)
{
    enviar_u16(v);
    enviar_u16(v >> 16);
}

/* Trama fija: 55 'D' + <tramas:u32, bytes_rx:u32, consumidos:u32,
 *                         buffer:u16, raw:u16, malas:u32, perdidos:u32>.
 * Se envia una vez por segundo desde player.c; no interviene en el audio. */
void bt_uart_enviar_diag(void)
{
    uint32_t raw = raw_cuenta();
    putc_bt(BT_PRE_TX);
    putc_bt(BT_TX_DIAG);
    tx_crc = 0;
    enviar_u32(d_audio_tramas);
    enviar_u32(d_audio_bytes);
    enviar_u32(d_audio_consumidos);
    enviar_u16(bt_uart_audio_disponible());
    enviar_u16(raw);
    enviar_u32(d_mal + d_timeout);
    enviar_u32(d_perdidos);
    enviar_u32(d_seq_gaps);           /* tramas de datos que nunca llegaron */
    enviar_u16(d_fifo_max);           /* maximo nivel observado en el FIFO M10K de 8192 B */
    enviar_u16(d_irq);                /* 0 = la IRQ de RX nunca dispara */
    enviar_u32(d_raw_total);          /* bytes crudos que llegaron al RX de la placa */
    putc_bt(tx_crc);
    if (dump_estado == 1u) {          /* 55 'X' <n> <n bytes>: primera trama con CRC malo */
        putc_bt(BT_PRE_TX);
        putc_bt('X');
        tx_crc = 0;
        putc_c(dump_len);
        for (uint32_t i = 0; i < dump_len; ++i)
            putc_c(dump_buf[i]);
        putc_bt(tx_crc);
        dump_estado = 2u;
    }
}

void bt_uart_modo_eco(int activo)
{
    if (activo) {
        eco_modo = 1;
        eco_ultimo = audio_al_codec();
    }
}

void bt_uart_procesar(void)
{
    recoger_residuo_hw();

    if (eco_modo) {
        int hubo = 0;
        while (raw_cuenta() > 0u) {
            uint8_t b = raw_en(0);
            raw_descartar(1);
            hubo = 1;
            eco_pasa = 1;
            putc_bt(b);
            eco_pasa = 0;
        }
        if (hubo)
            eco_ultimo = audio_al_codec();
        else if ((audio_al_codec() - eco_ultimo) > (3u * AUDIO_FS))
            eco_modo = 0;
        return;
    }

    for (;;) {
        uint32_t n = raw_cuenta();
        if (n == 0u)
            return;
        if (raw_en(0) != BT_PRE_RX) { raw_descartar(1); continue; }
        if (n < 2u)
            return;
        if (raw_en(1) != BT_SYNC2) { raw_descartar(1); continue; }
        if (n < HDR_LEN)
            return;

        uint8_t tipo = dato(2);
        uint8_t seq  = dato(3);
        uint8_t len  = dato(4);
        if (!tipo_valido(tipo) || len > PAYLOAD_MAX) {
            ++d_mal;
            raw_descartar(1);
            continue;
        }
        uint32_t total = HDR_LEN + len + 1u;
        if (n < total)
            return;                          /* trama incompleta: esperar mas bytes */

        uint8_t crc = 0;
        for (uint32_t i = 2u; i < HDR_LEN + len; ++i)
            crc = crc8_paso(crc, dato(i));
        int crc_ok = crc == dato(HDR_LEN + len);
        if (!crc_ok) {
            if (dump_estado == 0u && total <= sizeof dump_buf) {   /* primera trama mala */
                for (uint32_t i = 0; i < total; ++i)
                    dump_buf[i] = raw_en(i);
                dump_len = (uint8_t)total;
                dump_estado = 1u;
            }
            ++d_mal;
            /* G.711 mu-law no tiene estado: si el encabezado sobrevivio, reproducir el
             * payload aunque tenga bits malos. El dano queda limitado a muestras aisladas. */
            if (tipo != BT_RX_MULAW || len != 96u) {
                raw_descartar(1);            /* buscar el siguiente doble sincronismo */
                continue;
            }
        }

        rx_tipo = tipo;
        rx_len = len;
        for (uint32_t i = 0; i < len; ++i)
            rx_payload[i] = dato(HDR_LEN + i);
        raw_descartar(total);
        if (crc_ok)
            ++d_ok;

        if (tipo_es_datos(tipo)) {
            if (seq_valida && seq != seq_esperada)
                d_seq_gaps += (uint8_t)(seq - seq_esperada);
            seq_esperada = (uint8_t)(seq + 1u);
            seq_valida = 1;
        }
        aplicar_trama();
    }
}

uint32_t bt_uart_eventos(void)
{
    bt_uart_procesar();
    uint32_t ev = eventos_pendientes;
    eventos_pendientes = 0;
    return ev;
}

uint32_t bt_uart_audio_disponible(void)
{
    return (audio_head - audio_tail) & AUDIO_BUF_MASK;
}

uint32_t bt_uart_audio_libre(void)
{
    return (AUDIO_BUF_TAM - 1u) - bt_uart_audio_disponible();
}

int bt_uart_leer_muestra(int16_t *muestra)
{
    if (audio_head == audio_tail)
        return 0;
    *muestra = mulaw_a_pcm16(audio_buf[audio_tail]);
    audio_tail = (audio_tail + 1u) & AUDIO_BUF_MASK;
    ++d_audio_consumidos;
    return 1;
}

void bt_uart_vaciar_audio(void)
{
    seq_valida = 0;
    audio_head = audio_tail = 0;
    audio_fin = 0;
}

/* Diagnostico opcional del enlace; se consulta sin imprimir dentro del camino de audio. */
void bt_uart_diag(uint32_t *ok, uint32_t *mal, uint32_t *timeouts, uint32_t *stalls,
                  uint32_t *perdidos, uint32_t *fifo_max)
{
    *ok = d_ok;
    *mal = d_mal;
    *timeouts = d_timeout;
    *stalls = d_stall;
    *perdidos = d_perdidos;
    *fifo_max = d_fifo_max;
}

int bt_uart_audio_fin(void)              { return audio_fin; }
void bt_uart_limpiar_fin(void)           { audio_fin = 0; }

int bt_uart_hay_meta(void)               { return meta_valida; }
void bt_uart_limpiar_meta(void)          { meta_valida = 0; }
uint8_t bt_uart_meta_cancion(void)       { return meta_cancion; }
uint8_t bt_uart_meta_total(void)         { return meta_total; }
uint16_t bt_uart_meta_duracion(void)     { return meta_duracion; }
uint16_t bt_uart_meta_frecuencia(void)   { return meta_frecuencia; }
const char *bt_uart_meta_titulo(void)    { return meta_titulo; }
const char *bt_uart_meta_artista(void)   { return meta_artista; }
const char *bt_uart_meta_album(void)     { return meta_album; }
