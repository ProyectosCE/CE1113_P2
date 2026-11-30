#include "bt_uart.h"
#include "hw.h"

/* 1 = altera_up_avalon_rs232 (con FIFO de 128B); 0 = altera_avalon_uart */
#define BT_UART_USA_RS232_UP    1

#if BT_UART_USA_RS232_UP
#define BT_REG_DATA             (BT_UART_BASE + 0x0u)
#define BT_REG_CTRL             (BT_UART_BASE + 0x4u)
#define BT_RVALID               (1u << 15)
#else
#define BT_REG_RXDATA           (BT_UART_BASE + 0x0u)
#define BT_REG_TXDATA           (BT_UART_BASE + 0x4u)
#define BT_REG_STATUS           (BT_UART_BASE + 0x8u)
#define BT_STATUS_TRDY          (1u << 6)
#define BT_STATUS_RRDY          (1u << 7)
#endif

#define AUDIO_BUF_TAM           1024u
#define AUDIO_BUF_MASK          (AUDIO_BUF_TAM - 1u)
#define PAYLOAD_MAX             260u

static uint8_t audio_buf[AUDIO_BUF_TAM];
static uint32_t audio_head, audio_tail;
static int audio_fin;

static uint32_t eventos_pendientes;

/* Maquina de estados para tramas [0xAA, TIPO, LEN, PAYLOAD...] */
static uint8_t rx_estado;
static uint8_t rx_tipo;
static uint8_t rx_len;
static uint16_t rx_pos;
static uint8_t rx_payload[PAYLOAD_MAX];

/* Metadatos actuales */
static int meta_valida;
static uint8_t meta_cancion, meta_total;
static uint16_t meta_duracion, meta_frecuencia;
static char meta_titulo[48];
static char meta_artista[48];
static char meta_album[48];

static void putc_bt(uint8_t c)
{
#if BT_UART_USA_RS232_UP
    while ((REG32(BT_REG_CTRL) >> 16) == 0u)
        ;
    REG32(BT_REG_DATA) = c;
#else
    while ((REG32(BT_REG_STATUS) & BT_STATUS_TRDY) == 0u)
        ;
    REG32(BT_REG_TXDATA) = c;
#endif
}

static int getc_bt(uint8_t *out)
{
#if BT_UART_USA_RS232_UP
    uint32_t r = REG32(BT_REG_DATA);
    if ((r & BT_RVALID) == 0u)
        return 0;
    *out = (uint8_t)(r & 0xFFu);
    return 1;
#else
    if ((REG32(BT_REG_STATUS) & BT_STATUS_RRDY) == 0u)
        return 0;
    *out = (uint8_t)(REG32(BT_REG_RXDATA) & 0xFFu);
    return 1;
#endif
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
    } else if (rx_tipo == BT_RX_AUDIO) {
        audio_fin = 0;
        for (uint32_t i = 0; i < rx_len; ++i) {
            uint32_t sig = (audio_head + 1u) & AUDIO_BUF_MASK;
            if (sig == audio_tail)
                break;
            audio_buf[audio_head] = rx_payload[i];
            audio_head = sig;
        }
    } else if (rx_tipo == BT_RX_EVENTO && rx_len >= 1u) {
        eventos_pendientes |= rx_payload[0];
    } else if (rx_tipo == BT_RX_FIN) {
        audio_fin = 1;
    }
}

void bt_uart_iniciar(void)
{
    audio_head = audio_tail = 0;
    audio_fin = 0;
    eventos_pendientes = 0;
    rx_estado = 0;
    meta_valida = 0;
    meta_cancion = 0;
    meta_total = 1;
    meta_duracion = 0;
    meta_frecuencia = 8000;
    meta_titulo[0] = meta_artista[0] = meta_album[0] = '\0';

    /* Limpiar basura inicial de la FIFO */
    uint8_t dummy;
    while (getc_bt(&dummy))
        ;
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

void bt_uart_procesar(void)
{
    uint8_t b;
    while (getc_bt(&b)) {
        switch (rx_estado) {
        case 0:
            if (b == BT_PRE_RX)
                rx_estado = 1;
            break;
        case 1:
            rx_tipo = b;
            rx_estado = 2;
            break;
        case 2:
            rx_len = b;
            rx_pos = 0;
            if (rx_len == 0u) {
                aplicar_trama();
                rx_estado = 0;
            } else {
                rx_estado = 3;
            }
            break;
        case 3:
            if (rx_pos < PAYLOAD_MAX)
                rx_payload[rx_pos] = b;
            ++rx_pos;
            if (rx_pos >= rx_len) {
                aplicar_trama();
                rx_estado = 0;
            }
            break;
        default:
            rx_estado = 0;
            break;
        }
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

int bt_uart_leer_muestra(uint8_t *muestra)
{
    if (audio_head == audio_tail)
        return 0;
    *muestra = audio_buf[audio_tail];
    audio_tail = (audio_tail + 1u) & AUDIO_BUF_MASK;
    return 1;
}

void bt_uart_vaciar_audio(void)
{
    audio_head = audio_tail = 0;
    audio_fin = 0;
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
