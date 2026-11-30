#!/usr/bin/env python3
"""Detecta el baudrate y configura un HC-05/HC-06 compatible a 115200 8N1."""
import sys
import time

import serial

PUERTO = sys.argv[1] if len(sys.argv) > 1 else "/dev/ttyACM0"
OBJETIVO = 115200


def intercambio(enlace, comando, espera=0.5):
    enlace.reset_input_buffer()
    enlace.write(comando)
    enlace.flush()
    time.sleep(espera)
    respuesta = enlace.read(128)
    print(f"{comando.decode()} -> {respuesta.decode(errors='replace') or '(sin respuesta)'}")
    return respuesta


def detectar():
    for baud in (115200, 57600, 38400, 9600):
        for comando in (b"AT\r\n", b"AT"):
            with serial.Serial(PUERTO, baud, timeout=0.2) as enlace:
                if b"OK" in intercambio(enlace, comando, 0.3):
                    return baud
    return None


actual = detectar()
if actual is None:
    raise SystemExit("ERROR: el modulo no responde; revise TX/RX, GND y que no este enlazado.")
if actual == OBJETIVO:
    print("El modulo ya esta configurado correctamente a 115200.")
    raise SystemExit(0)

print(f"Modulo detectado a {actual}; cambiando a {OBJETIVO}...")
with serial.Serial(PUERTO, actual, timeout=0.3) as enlace:
    # HC-05/ZG-B23090.
    respuesta = intercambio(enlace, b"AT+UART=115200,0,0\r\n")
    if b"OK" not in respuesta:
        # HC-06 linvor clasico; los comandos no llevan CR/LF.
        respuesta = intercambio(enlace, b"AT+BAUD8")
    if respuesta and b"OK" not in respuesta:
        raise SystemExit("ERROR: el modulo rechazo ambos comandos de cambio de baudrate.")

time.sleep(0.5)
if detectar() != OBJETIVO:
    raise SystemExit("ERROR: no se pudo verificar el modulo a 115200.")
print("Configuracion verificada a 115200. Corte la alimentacion antes de conectarlo a la FPGA.")
