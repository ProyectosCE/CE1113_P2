#ifndef BT_UART_H
#define BT_UART_H

#include <stdint.h>

/* Tramas Placa <-> PC */
#define BT_PRE_TX           0x55u
#define BT_PRE_RX           0xAAu

/* Tipos de trama PC -> Placa */
#define BT_RX_META          0x01u   /* Metadatos de cancion */
#define BT_RX_AUDIO         0x02u   /* Bloque PCM 8-bit mono */
#define BT_RX_EVENTO        0x03u   /* Comando remoto (KEY_*) */
#define BT_RX_FIN           0x04u   /* Fin del stream actual */

/* Bit reservado dentro de BT_RX_EVENTO: consultar fuente/estado actual. */
#define BT_EVENTO_SYNC      0x80u

void bt_uart_iniciar(void);
void bt_uart_enviar_cmd(uint8_t cmd);
void bt_uart_enviar_estado(uint8_t estado, uint8_t cancion, uint16_t segundos);

/* Drena la FIFO hardware al buffer interno y parsea tramas completas */
void bt_uart_procesar(void);

/* Eventos remotos recibidos desde la PC (mascara KEY_*) */
uint32_t bt_uart_eventos(void);

/* Buffer circular de muestras PCM 8-bit recibidas */
uint32_t bt_uart_audio_disponible(void);
uint32_t bt_uart_audio_libre(void);
int bt_uart_leer_muestra(uint8_t *muestra);
void bt_uart_vaciar_audio(void);
int bt_uart_audio_fin(void);
void bt_uart_limpiar_fin(void);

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
