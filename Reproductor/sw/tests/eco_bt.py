#!/usr/bin/env python3
"""Eco crudo HC-06 <-> FPGA activado por el protocolo BT, sin depender de switches."""
import random
import sys
import threading
import time

import serial

PUERTO = sys.argv[1] if len(sys.argv) > 1 else "/dev/rfcomm0"
BLOQUE = int(sys.argv[2]) if len(sys.argv) > 2 else 98
PERIODO = (float(sys.argv[3]) if len(sys.argv) > 3 else 22.4) / 1000.0
SEGUNDOS = float(sys.argv[4]) if len(sys.argv) > 4 else 10.0
BAUDIOS = int(sys.argv[5]) if len(sys.argv) > 5 else 115200


def crc8(datos):
    crc = 0
    for b in datos:
        crc ^= b
        for _ in range(8):
            crc = ((crc << 1) ^ 0x07) & 0xFF if crc & 0x80 else (crc << 1) & 0xFF
    return crc


def mascara(datos):
    m = 0xB7
    out = bytearray()
    for b in datos:
        out.append(b ^ m)
        m = (m * 5 + 0x3B) & 0xFF
    return bytes(out)


def trama_entrar_eco():
    cuerpo = bytes((0x06, 0, 0))
    cuerpo += bytes((crc8(cuerpo),))
    return bytes((0xAA, 0x55)) + mascara(cuerpo)


ser = serial.Serial(PUERTO, BAUDIOS, timeout=0.05)
time.sleep(0.3)
ser.reset_input_buffer()
ser.write(trama_entrar_eco())
ser.flush()

confirmado = False
limite = time.monotonic() + 2.0
respuesta = bytearray()
while time.monotonic() < limite:
    respuesta.extend(ser.read(64))
    if b"\x55K" in respuesta:
        confirmado = True
        break
if not confirmado:
    ser.close()
    raise SystemExit(f"ERROR: el firmware no confirmo eco (RX={respuesta.hex(' ')})")

ser.reset_input_buffer()
rx = bytearray()
activo = True


def leer():
    while activo:
        datos = ser.read(256)
        if datos:
            rx.extend(datos)


hilo = threading.Thread(target=leer, daemon=True)
hilo.start()
rng = random.Random(0xCE1113)
tx = bytearray()
n = int(SEGUNDOS / PERIODO)
t0 = time.monotonic()
for i in range(n):
    clase = i & 3
    if clase == 0:
        bloque = bytes(rng.getrandbits(8) for _ in range(BLOQUE))
    else:
        bloque = bytes((0x00, 0x55, 0xFF)[clase - 1] for _ in range(BLOQUE))
    tx.extend(bloque)
    ser.write(bloque)
    destino = t0 + (i + 1) * PERIODO
    while time.monotonic() < destino:
        time.sleep(0.0005)

time.sleep(1.0)
activo = False
hilo.join(timeout=1.0)
ser.close()

iguales = sum(a == b for a, b in zip(tx, rx))
primer = next((i for i, (a, b) in enumerate(zip(tx, rx)) if a != b), None)
print(f"Eco confirmado. Enviados={len(tx)} B Recibidos={len(rx)} B Diferencia={len(rx)-len(tx):+d}")
print(f"Bytes iguales en posicion={iguales}/{min(len(tx), len(rx))}; primer_error={primer}")
if tx == rx:
    print("RESULTADO: ENLACE PERFECTO")
else:
    print("RESULTADO: ENLACE CON PERDIDAS/CORRUPCION")
