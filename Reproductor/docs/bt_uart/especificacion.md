# UART Bluetooth propio

## Objetivo

Recibir audio G.711 mu-law mono, 8 kHz y 8 bits desde una PC Linux mediante un HC-06. El UART es
RTL propio; no usa `altera_up_avalon_rs232` ni otro IP UART. El reloj del módulo es 50 MHz y el
enlace normal trabaja a 115200 bit/s, 8N1.

## Arquitectura

La entrada RX pasa por dos flip-flops de sincronización. La FSM detecta el flanco descendente,
confirma el bit de inicio en su centro y luego muestrea ocho bits LSB primero cada `DIVISOR`
ciclos; solo inserta el byte si el bit de parada es alto. La FSM TX extrae bytes de su FIFO y
genera inicio, ocho datos y parada. La salida permanece alta en reposo.

El FIFO RX contiene 8192 bytes y el TX 256 bytes. Ambos se infieren como M10K. El divisor y el
umbral se pueden cambiar desde el HPS sin regenerar el hardware. Con 50 MHz:

- 115200 bit/s: divisor 434 (error aproximado de +0,0064 %).
- 9600 bit/s: divisor 5208 (error aproximado de +0,0064 %).

## Registros Avalon-MM

Base física: `0xFF206000`. Las direcciones Avalon están expresadas en palabras de 32 bits.

| Offset | Nombre | Acceso | Contenido |
|---:|---|---|---|
| `0x00` | DATOS | R/W | Leer extrae RX; escribir agrega TX |
| `0x04` | ESTADO | R | `[13:0]` nivel RX, `[24:16]` espacio TX, bit 30 overflow RX, bit 31 overflow TX |
| `0x08` | CONTROL | R/W | bit 0 IRQ; bits 1/2 vacían RX/TX; bit 3 limpia desbordes |
| `0x0C` | DIVISOR | R/W | Ciclos por bit, mínimo 4 |
| `0x10` | UMBRAL | R/W | Nivel RX para IRQ, entre 1 y 8192 |
| `0x14` | ID | R | `0x4254010D` (`BT`, versión 1, log2 RX=13) |

La interrupción es por nivel: `IRQ_EN && RX_NIVEL >= UMBRAL`. Sale por `f2h_irq0[2]`, que el GIC
del Cortex-A9 presenta como ID 74.

## Protocolo y audio

Aunque el análisis inicial proponía un único byte `A5`, cada trama PC a placa usa el doble
sincronismo `AA 55 TIPO SEQ LEN PAYLOAD CRC8`, que reduce falsos positivos al resincronizar.

Los bytes desde TIPO hasta CRC8 se blanquean con la secuencia LCG documentada en el cliente. El
CRC8 usa polinomio `0x07`, valor inicial cero, sobre TIPO, SEQ, LEN y PAYLOAD antes del
blanqueado. El tipo `0x07` lleva una muestra G.711 mu-law por byte. Cada bloque contiene 96
muestras (12 ms); la secuencia permite medir tramas perdidas y el doble sincronismo permite
recuperarse después de un byte perdido.

El firmware conserva mu-law comprimido en su anillo de 8192 bytes (~1 s) y decodifica a PCM16 al
consumir. El remuestreador existente convierte 8 kHz a 44,1 kHz antes del DSP, ecualizador,
volumen y codec. SW9 selecciona Bluetooth; botones y estado viajan en sentido inverso para que el
cliente pause o reanude su productor temporizado.

## Conexión

Cruzar las señales: TX de la FPGA a RXD del HC-06 y TXD del HC-06 a RX de la FPGA. Compartir
GND y usar lógica de 3,3 V. En DE1-SoC se usan GPIO_0[0] (RX FPGA, `PIN_AC18`) y GPIO_0[1]
(TX FPGA, `PIN_Y17`); en DE10-Standard, GPIO[0] (`PIN_W15`) y GPIO[1] (`PIN_AK2`).
