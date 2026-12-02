# Cliente Bluetooth (crédito extra)

Aplicación de escritorio en Python que transmite audio desde la PC al reproductor por el módulo
Bluetooth HC-06 conectado a la placa. Convierte cualquier WAV PCM (8/16/24/32 bits, mono o
estéreo, cualquier frecuencia de muestreo) a 8 kHz y 8 bits mono, lo codifica en G.711 μ-law y lo
envía en tramas con CRC8. Desde la misma ventana se controla Play, Pause y Stop.

Protocolo, FIFO y registros del lado de la placa: [`bt_uart` en el diseño de hardware](../docs/diseno/hardware-propio.md#4-bt_uart--uart-para-bluetooth)
y [*Streaming Bluetooth*](../Reproductor/sw/README.md#streaming-bluetooth) en el software.

## Requisitos

- Python 3 con Tkinter y `pyserial`:
  ```bash
  sudo apt install python3-tk
  pip install pyserial
  ```
- HC-06 conectado a la placa (GPIO_0[0] y GPIO_0[1] en la DE1-SoC; ver
  [`Reproductor/docs/bt_uart/especificacion.md`](../Reproductor/docs/bt_uart/especificacion.md))
  y configurado una sola vez a 115200 baudios con
  `Reproductor/sw/tests/configurar_hc06_115200.py` (`AT+BAUD8`).
- El HC-06 emparejado con la PC y expuesto como puerto serie. En Linux, por ejemplo:
  ```bash
  bluetoothctl                        # pair <MAC del HC-06>, trust <MAC>
  sudo rfcomm bind 0 <MAC del HC-06>  # crea /dev/rfcomm0
  ```

## Uso

1. En la placa, con el reproductor corriendo, subir **SW9** (fuente Bluetooth; se enciende LEDR9).
2. En la PC:
   ```bash
   python3 ClienteBT/main.py
   ```
3. **Enlace Bluetooth:** elegir el puerto (`/dev/rfcomm0` por defecto, o `COMx` en Windows) y
   presionar **Conectar**.
4. **Archivo WAV:** **Abrir WAV...** y luego **Iniciar Stream**. La placa acumula unos 384 ms de
   audio antes de sonar.
5. **Control de reproducción:** ▶ Play, ⏸ Pause y ⏹ Stop; la ventana muestra el progreso y el
   estado que devuelve la placa.

Para probar solo el enlace, `BT_PRUEBA=55 python3 ClienteBT/main.py` envía tramas con un patrón
constante en lugar de audio, y en la placa SW8 (con SW9 abajo) activa el modo eco del UART.

Video de demostración: [`docs/vids/extra_bluetooth_demo.mp4`](../docs/vids/extra_bluetooth_demo.mp4).
