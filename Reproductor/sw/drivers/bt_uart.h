#ifndef BT_UART_H
#define BT_UART_H

#include <stdint.h>

/* Tramas Placa <-> PC */
#define BT_PRE_TX           0x55u
#define BT_PRE_RX           0xAAu

/* Tipos de trama PC -> Placa */
#define BT_RX_META          0x01u   /* Metadatos de cancion */
#define BT_RX_EVENTO        0x03u   /* Comando remoto (KEY_*) */
#define BT_RX_FIN           0x04u   /* Fin del stream actual */
#define BT_RX_ECO           0x06u   /* entrar temporalmente en eco crudo de diagnostico */
#define BT_RX_MULAW         0x07u   /* G.711 mu-law: una muestra de 8 kHz por byte */

/* Comandos Placa -> PC (despues de BT_PRE_TX). */
#define BT_TX_META_OK       'M'     /* metadatos validados; puede comenzar PCM */
#define BT_TX_DIAG          'D'     /* diagnostico de recepcion/consumo PCM */
#define BT_PROTO_VERSION    11u

/* Bit reservado dentro de BT_RX_EVENTO: consultar fuente/estado actual. */
#define BT_EVENTO_STREAM    0x40u
#define BT_EVENTO_SYNC      0x80u

void bt_uart_iniciar(void);
void bt_uart_enviar_cmd(uint8_t cmd);
void bt_uart_enviar_estado(uint8_t estado, uint8_t cancion, uint16_t segundos);
void bt_uart_enviar_version(void);
void bt_uart_enviar_diag(void);
void bt_uart_modo_eco(int activo);

/* Recoge tambien residuos menores al umbral de IRQ y parsea tramas completas. */
void bt_uart_procesar(void);

/* Eventos remotos recibidos desde la PC (mascara KEY_*) */
uint32_t bt_uart_eventos(void);

/* Buffer circular de muestras PCM16 ya decodificadas desde G.711 mu-law. */
uint32_t bt_uart_audio_disponible(void);
uint32_t bt_uart_audio_libre(void);
int bt_uart_leer_muestra(int16_t *muestra);
void bt_uart_vaciar_audio(void);
int bt_uart_audio_fin(void);
void bt_uart_limpiar_fin(void);

/* Contadores para diagnostico por JTAG/debugger; no imprime dentro del flujo de audio. */
void bt_uart_diag(uint32_t *ok, uint32_t *mal, uint32_t *timeouts, uint32_t *stalls,
                  uint32_t *perdidos, uint32_t *fifo_max);

/* Metadatos de la cancion activa enviados por la PC */
int bt_uart_hay_meta(void);
void bt_uart_limpiar_meta(void);
uint8_t bt_uart_meta_cancion(void);
uint8_t bt_uart_meta_total(void);
uint16_t bt_uart_meta_duracion(void);
uint16_t bt_uart_meta_frecuencia(void);
const char *bt_uart_meta_titulo(void);
const char *bt_uart_meta_artista(void);
const char *bt_uart_meta_album(void);

#endif
