#!/usr/bin/env python3
"""
Cliente Bluetooth (HC-06) para el Reproductor FPGA/HPS (DE1-SoC / DE10-Standard).
- Convierte cualquier WAV PCM (8/16/24/32 bits, mono/estéreo, cualquier Fs) a 8 kHz, 8-bit unsigned mono.
- Envía el audio por bloques de <= 256 bytes con control de flujo y verificación CRC-8.
- Controla Play / Pause / Stop y sincroniza el estado en tiempo real con la placa.
"""

import os
import struct
import threading
import time
import wave
import tkinter as tk
from tkinter import filedialog, messagebox, ttk

import serial
import serial.tools.list_ports

# ==============================================================================
# PROTOCOLO DE STREAMING (debe coincidir con sw/drivers/bt_uart.h)
# ==============================================================================
BAUDRATE = 115200        # El HC-06 de la placa esta configurado a 115200 baudios
PUERTO_PREFERIDO = "/dev/rfcomm0"
BT_PRE_RX = 0xAA         # PC -> placa: [0xAA, tipo, longitud8, payload]
BT_PRE_TX = 0x55         # Placa -> PC: [0x55, comando, ...]
PAYLOAD_MAX = 255

BT_RX_META = 0x01
BT_RX_AUDIO = 0x02
BT_RX_EVENTO = 0x03
BT_RX_FIN = 0x04

BT_TX_INICIO = ord("I")
BT_TX_SALIDA = ord("O")
BT_TX_PEDIR_AUDIO = ord("R")
BT_TX_ESTADO = ord("E")
BT_TX_STOP = ord("S")
BT_TX_ANTERIOR = ord("P")
BT_TX_SIGUIENTE = ord("N")

KEY_PLAY_PAUSA = 1 << 0
KEY_STOP = 1 << 1
KEY_ANTERIOR = 1 << 2
KEY_SIGUIENTE = 1 << 3
KEY_SYNC = 1 << 7

ESTADOS_PLACA = {
    0: "DETENIDO (STOP)",
    1: "REPRODUCIENDO (PLAY)",
    2: "PAUSADO (PAUSE)",
}


def _texto_info(datos: bytes) -> str:
    datos = datos.rstrip(b"\0 ")
    for codificacion in ("utf-8", "latin-1"):
        try:
            return datos.decode(codificacion)
        except UnicodeDecodeError:
            pass
    return datos.decode("latin-1", errors="replace")


def leer_metadatos_wav(ruta_wav: str) -> dict[str, str]:
    """Extrae INAM/IART/IPRD de LIST/INFO sin cargar audio en la placa."""
    meta = {
        "titulo": os.path.splitext(os.path.basename(ruta_wav))[0],
        "artista": "",
        "album": "",
    }
    etiquetas = {b"INAM": "titulo", b"IART": "artista", b"IPRD": "album"}
    try:
        with open(ruta_wav, "rb") as archivo:
            if archivo.read(4) != b"RIFF":
                return meta
            archivo.seek(8)
            if archivo.read(4) != b"WAVE":
                return meta
            while True:
                cabecera = archivo.read(8)
                if len(cabecera) != 8:
                    break
                chunk_id, tamano = struct.unpack("<4sI", cabecera)
                inicio = archivo.tell()
                if chunk_id == b"LIST" and tamano >= 4 and archivo.read(4) == b"INFO":
                    consumidos = 4
                    while consumidos + 8 <= tamano:
                        sub = archivo.read(8)
                        sub_id, sub_tamano = struct.unpack("<4sI", sub)
                        valor = archivo.read(sub_tamano)
                        if sub_id in etiquetas:
                            meta[etiquetas[sub_id]] = _texto_info(valor)
                        relleno = sub_tamano & 1
                        if relleno:
                            archivo.seek(1, os.SEEK_CUR)
                        consumidos += 8 + sub_tamano + relleno
                archivo.seek(inicio + tamano + (tamano & 1))
    except (OSError, struct.error):
        pass
    return meta


def convertir_wav_a_8k_8bit(ruta_wav: str) -> bytes:
    """
    Lee un archivo WAV PCM, lo mezcla a mono, lo remuestrea a 8000 Hz
    y lo cuantiza a PCM 8 bits sin signo (0..255, silencio = 128).
    """
    with wave.open(ruta_wav, "rb") as wf:
        n_channels = wf.getnchannels()
        sampwidth = wf.getsampwidth()
        framerate = wf.getframerate()
        n_frames = wf.getnframes()
        raw_frames = wf.readframes(n_frames)

    if sampwidth not in (1, 2, 3, 4):
        raise ValueError(f"Ancho de muestra no soportado: {sampwidth * 8} bits")

    # 1. Decodificar muestras a enteros con signo normalizados en [-1.0, 1.0]
    total_samples = len(raw_frames) // sampwidth
    samples_mono = []

    if sampwidth == 1:
        # En WAV de 8 bits los datos son unsigned (0..255)
        unpacked = struct.unpack(f"<{total_samples}B", raw_frames)
        norm = [(s - 128) / 128.0 for s in unpacked]
    elif sampwidth == 2:
        unpacked = struct.unpack(f"<{total_samples}h", raw_frames)
        norm = [s / 32768.0 for s in unpacked]
    elif sampwidth == 3:
        norm = []
        for i in range(0, len(raw_frames), 3):
            val = int.from_bytes(raw_frames[i : i + 3], byteorder="little", signed=True)
            norm.append(val / 8388608.0)
    else:  # 4 bytes (32-bit PCM)
        unpacked = struct.unpack(f"<{total_samples}i", raw_frames)
        norm = [s / 2147483648.0 for s in unpacked]

    # 2. Mezclar canales a Mono
    if n_channels == 1:
        samples_mono = norm
    else:
        for i in range(0, len(norm), n_channels):
            frame = norm[i : i + n_channels]
            samples_mono.append(sum(frame) / len(frame))

    # 3. Remuestrear a 8000 Hz con interpolación lineal + filtro promediador anti-aliasing
    target_rate = 8000
    if framerate == target_rate:
        resampled = samples_mono
    else:
        ratio = framerate / target_rate
        out_len = int(len(samples_mono) / ratio)
        resampled = [0.0] * out_len
        max_idx = len(samples_mono) - 1

        # Si reducimos frecuencia (decimación), promediamos la ventana para evitar aliasing
        win = max(1, int(ratio))
        for i in range(out_len):
            src_pos = i * ratio
            idx0 = int(src_pos)
            frac = src_pos - idx0
            if win > 1:
                start = max(0, idx0 - win // 2)
                end = min(max_idx + 1, start + win)
                resampled[i] = sum(samples_mono[start:end]) / (end - start)
            else:
                idx1 = min(idx0 + 1, max_idx)
                resampled[i] = samples_mono[idx0] * (1.0 - frac) + samples_mono[idx1] * frac

    # 4. Cuantizar a 8 bits sin signo (0..255, centro en 128)
    pcm_8bit = bytearray(len(resampled))
    for i, s in enumerate(resampled):
        val = int(round((s * 127.0) + 128.0))
        if val < 0:
            val = 0
        elif val > 255:
            val = 255
        pcm_8bit[i] = val

    return bytes(pcm_8bit)


class ClienteBluetoothAudio:
    def __init__(self, root: tk.Tk):
        self.root = root
        self.root.title("Control Bluetooth - Reproductor FPGA")
        self.root.resizable(False, False)

        # Estado de conexión y audio
        self.ser: serial.Serial | None = None
        self.rx_thread: threading.Thread | None = None
        self.running = False
        self.tx_lock = threading.Lock()
        self.stream_lock = threading.Lock()

        self.wav_pcm_8k: bytes = b""
        self.wav_nombre: str = ""
        self.wav_meta: dict[str, str] = {"titulo": "", "artista": "", "album": ""}
        self.stream_pos = 0
        self.stream_activo = False
        self.estado_placa = 0
        self.bt_listo = False

        # Variables de interfaz (máximo 9 elementos visuales principales por bloque)
        self.puerto_var = tk.StringVar()
        self.baud_var = tk.StringVar(value=str(BAUDRATE))
        self.estado_conn_var = tk.StringVar(value="Desconectado")
        self.archivo_var = tk.StringVar(value="Ningún WAV cargado")
        self.estado_placa_var = tk.StringVar(value="Sin sincronizar")
        self.info_placa_var = tk.StringVar(value="Filtro: -- | Vol: -- | Progreso: 0%")
        self.progreso_tx_var = tk.DoubleVar(value=0.0)

        self._construir_ui()
        self._refrescar_puertos()

    def _construir_ui(self):
        pad = {"padx": 10, "pady": 6}
        bg_main = "#F0F7FF"
        self.root.configure(bg=bg_main)

        # 1. Conexión Bluetooth Serial
        frame_conn = tk.LabelFrame(self.root, text="1. Enlace Bluetooth (HC-06)", bg=bg_main, padx=8, pady=6)
        frame_conn.pack(fill="x", **pad)

        self.combo_puertos = ttk.Combobox(frame_conn, textvariable=self.puerto_var, width=18, state="readonly")
        self.combo_puertos.grid(row=0, column=0, padx=4)

        ttk.Button(frame_conn, text="↻", width=3, command=self._refrescar_puertos).grid(row=0, column=1, padx=2)
        self.btn_conectar = ttk.Button(frame_conn, text="Conectar", width=11, command=self._toggle_conexion)
        self.btn_conectar.grid(row=0, column=2, padx=4)

        lbl_conn = tk.Label(frame_conn, textvariable=self.estado_conn_var, bg=bg_main, fg="#0B5394", font=("sans-serif", 9, "bold"), width=16)
        lbl_conn.grid(row=0, column=3, padx=4)

        # 2. Carga y reducción de archivo WAV (8 kHz, 8 bits)
        frame_wav = tk.LabelFrame(self.root, text="2. Archivo WAV (Conversión 8 kHz / 8-bit)", bg=bg_main, padx=8, pady=6)
        frame_wav.pack(fill="x", **pad)

        ttk.Button(frame_wav, text="Abrir WAV...", width=13, command=self._cargar_wav).grid(row=0, column=0, padx=4)
        self.btn_enviar = ttk.Button(frame_wav, text="Iniciar Stream", width=14, command=self._iniciar_stream, state="disabled")
        self.btn_enviar.grid(row=0, column=1, padx=4)

        lbl_wav = tk.Label(frame_wav, textvariable=self.archivo_var, bg=bg_main, width=32, anchor="w")
        lbl_wav.grid(row=1, column=0, columnspan=2, sticky="w", padx=4, pady=(4, 2))

        self.bar_tx = ttk.Progressbar(frame_wav, variable=self.progreso_tx_var, maximum=100.0)
        self.bar_tx.grid(row=2, column=0, columnspan=2, sticky="ew", padx=4, pady=2)

        # 3. Control de Reproducción y Sincronización con la Placa
        frame_ctrl = tk.LabelFrame(self.root, text="3. Control y Estado Sincronizado de la Placa", bg=bg_main, padx=8, pady=6)
        frame_ctrl.pack(fill="x", **pad)

        ttk.Button(frame_ctrl, text="▶ Play", width=10, command=self._play).grid(row=0, column=0, padx=4)
        ttk.Button(frame_ctrl, text="⏸ Pause", width=10, command=lambda: self._enviar_evento(KEY_PLAY_PAUSA)).grid(row=0, column=1, padx=4)
        ttk.Button(frame_ctrl, text="⏹ Stop", width=10, command=self._stop).grid(row=0, column=2, padx=4)
        ttk.Button(frame_ctrl, text="Sincronizar", width=11, command=self._sincronizar).grid(row=0, column=3, padx=4)

        lbl_estado = tk.Label(frame_ctrl, textvariable=self.estado_placa_var, bg=bg_main, fg="#134F5C", font=("sans-serif", 10, "bold"))
        lbl_estado.grid(row=1, column=0, columnspan=4, pady=(8, 2))

        lbl_detalle = tk.Label(frame_ctrl, textvariable=self.info_placa_var, bg=bg_main, fg="#333333")
        lbl_detalle.grid(row=2, column=0, columnspan=4, pady=(0, 2))

    def _refrescar_puertos(self):
        puertos = [p.device for p in serial.tools.list_ports.comports()]
        # Algunos backends de pyserial no enumeran dispositivos RFCOMM aunque el nodo exista.
        if os.path.exists(PUERTO_PREFERIDO) and PUERTO_PREFERIDO not in puertos:
            puertos.insert(0, PUERTO_PREFERIDO)
        self.combo_puertos["values"] = puertos
        if puertos and self.puerto_var.get() not in puertos:
            preferido = PUERTO_PREFERIDO if PUERTO_PREFERIDO in puertos else puertos[0]
            self.puerto_var.set(preferido)

    def _toggle_conexion(self):
        if self.ser and self.ser.is_open:
            self._desconectar()
        else:
            self._conectar()

    def _conectar(self):
        puerto = self.puerto_var.get()
        if not puerto:
            messagebox.showwarning("Puerto", "Selecciona un puerto serie (ej. /dev/rfcomm0 o COMx).")
            return
        try:
            self.ser = serial.Serial(puerto, int(self.baud_var.get()), timeout=0.1)
            self.running = True
            self.rx_thread = threading.Thread(target=self._hilo_recepcion, daemon=True)
            self.rx_thread.start()

            self.estado_conn_var.set(f"Conectado ({os.path.basename(puerto)})")
            self.btn_conectar.configure(text="Desconectar")
            self.bt_listo = False
            self.estado_placa_var.set("Esperando SW9 (fuente Bluetooth)")

            # Consultar el estado actual: funciona aunque SW9 ya estuviera arriba al conectar.
            self._sincronizar()
        except Exception as e:
            messagebox.showerror("Error de conexión", f"No se pudo abrir {puerto}:\n{e}")

    def _desconectar(self):
        self.running = False
        self.stream_activo = False
        self.bt_listo = False
        if self.ser:
            try:
                self.ser.close()
            except Exception:
                pass
            self.ser = None
        self.estado_conn_var.set("Desconectado")
        self.btn_conectar.configure(text="Conectar")
        self.btn_enviar.configure(state="disabled")
        self.estado_placa_var.set("Sin sincronizar")

    def _construir_trama(self, tipo: int, payload: bytes = b"") -> bytes:
        if len(payload) > PAYLOAD_MAX:
            raise ValueError(f"Payload Bluetooth demasiado grande: {len(payload)}")
        return bytes([BT_PRE_RX, tipo, len(payload)]) + payload

    def _enviar_trama(self, tipo: int, payload: bytes = b"") -> bool:
        if not self.ser or not self.ser.is_open:
            return False
        trama = self._construir_trama(tipo, payload)
        with self.tx_lock:
            try:
                self.ser.write(trama)
                self.ser.flush()
                return True
            except Exception as e:
                self.root.after(0, lambda: messagebox.showerror("Error UART", str(e)))
                self.root.after(0, self._desconectar)
                return False

    def _enviar_evento(self, evento: int) -> bool:
        return self._enviar_trama(BT_RX_EVENTO, bytes([evento & 0xFF]))

    def _cargar_wav(self):
        ruta = filedialog.askopenfilename(
            title="Seleccionar archivo WAV",
            filetypes=[("Archivos WAV", "*.wav"), ("Todos los archivos", "*.*")],
        )
        if not ruta:
            return
        try:
            self.wav_pcm_8k = convertir_wav_a_8k_8bit(ruta)
            self.wav_nombre = os.path.basename(ruta)
            self.wav_meta = leer_metadatos_wav(ruta)
            self.stream_pos = 0
            self.stream_activo = False
            duracion_s = len(self.wav_pcm_8k) / 8000.0
            self.archivo_var.set(f"{self.wav_nombre} ({len(self.wav_pcm_8k)} B | {duracion_s:.1f} s @ 8k/8b)")
            self.progreso_tx_var.set(0.0)
            if self.ser and self.ser.is_open:
                self._sincronizar()
        except Exception as e:
            messagebox.showerror("Error al procesar WAV", str(e))

    @staticmethod
    def _campo_meta(texto: str, max_bytes: int = 47) -> bytes:
        return texto.encode("latin-1", errors="replace")[:max_bytes] + b"\0"

    def _enviar_metadatos(self) -> bool:
        if not self.wav_pcm_8k:
            return False
        duracion = min(0xFFFF, (len(self.wav_pcm_8k) + 7999) // 8000)
        payload = struct.pack("<BBHH", 0, 1, duracion, 8000)
        payload += self._campo_meta(self.wav_meta.get("titulo", ""))
        payload += self._campo_meta(self.wav_meta.get("artista", ""))
        payload += self._campo_meta(self.wav_meta.get("album", ""))
        return self._enviar_trama(BT_RX_META, payload)

    def _sincronizar(self) -> bool:
        """Consulta SW9/estado; la placa responde I u O y luego su estado."""
        enviado = self._enviar_evento(KEY_SYNC)
        if enviado and self.bt_listo:
            self._enviar_metadatos()
        return enviado

    def _iniciar_stream(self):
        if not self.wav_pcm_8k or not self.ser or not self.ser.is_open:
            return
        if not self.bt_listo:
            messagebox.showwarning("Bluetooth", "Activa SW9 en la placa para seleccionar la fuente Bluetooth.")
            return
        with self.stream_lock:
            self.stream_pos = 0
            self.stream_activo = True
        self.progreso_tx_var.set(0.0)
        self._enviar_metadatos()
        self._enviar_evento(KEY_PLAY_PAUSA)

    def _play(self):
        if not self.wav_pcm_8k:
            messagebox.showwarning("Stream", "Primero selecciona un archivo WAV.")
            return
        if not self.bt_listo:
            messagebox.showwarning("Bluetooth", "Activa SW9 en la placa antes de reproducir.")
            return
        if not self.stream_activo and self.estado_placa == 0:
            self._iniciar_stream()
        else:
            self._enviar_evento(KEY_PLAY_PAUSA)

    def _stop(self):
        with self.stream_lock:
            self.stream_activo = False
            self.stream_pos = 0
        self.progreso_tx_var.set(0.0)
        self._enviar_evento(KEY_STOP)

    def _enviar_bloque_solicitado(self):
        """La placa llama con 'R'; solo entonces se entrega el siguiente bloque."""
        with self.stream_lock:
            if not self.stream_activo:
                self._enviar_trama(BT_RX_FIN)
                return
            inicio = self.stream_pos
            fin = min(inicio + PAYLOAD_MAX, len(self.wav_pcm_8k))
            bloque = self.wav_pcm_8k[inicio:fin]
            if bloque and self._enviar_trama(BT_RX_AUDIO, bloque):
                self.stream_pos = fin
            terminado = self.stream_pos >= len(self.wav_pcm_8k)
            posicion = self.stream_pos
            if terminado:
                self.stream_activo = False
                self._enviar_trama(BT_RX_FIN)

        pct = (posicion / len(self.wav_pcm_8k)) * 100.0
        self.root.after(0, lambda p=pct: self.progreso_tx_var.set(p))

    def _hilo_recepcion(self):
        """Procesa solicitudes de flujo y estado enviadas por la placa."""
        buf = bytearray()
        while self.running and self.ser and self.ser.is_open:
            try:
                datos = self.ser.read(64)
                if not datos:
                    continue
                buf.extend(datos)

                while len(buf) >= 2:
                    if buf[0] != BT_PRE_TX:
                        del buf[0]
                        continue

                    cmd = buf[1]
                    frame_len = 6 if cmd == BT_TX_ESTADO else 2
                    if len(buf) < frame_len:
                        break
                    payload = bytes(buf[2:frame_len])
                    del buf[:frame_len]
                    self._procesar_trama_placa(cmd, payload)
            except Exception:
                if self.running:
                    self.root.after(0, self._desconectar)
                break

    def _procesar_trama_placa(self, cmd: int, payload: bytes):
        if cmd == BT_TX_PEDIR_AUDIO:
            self._enviar_bloque_solicitado()
        elif cmd == BT_TX_INICIO:
            self.bt_listo = True
            self._enviar_metadatos()
            self.root.after(0, lambda: self.estado_placa_var.set("Bluetooth listo; selecciona WAV y Play"))
            if self.wav_pcm_8k:
                self.root.after(0, lambda: self.btn_enviar.configure(state="normal"))
        elif cmd == BT_TX_SALIDA:
            self.bt_listo = False
            self.stream_activo = False
            self.root.after(0, lambda: self.btn_enviar.configure(state="disabled"))
            self.root.after(0, lambda: self.estado_placa_var.set("SW9 apagado; fuente SD/tonos"))
        elif cmd == BT_TX_ESTADO and len(payload) == 4:
            estado_id = payload[0]
            cancion = payload[1] + 1
            segundos = payload[2] | (payload[3] << 8)
            self.estado_placa = estado_id
            texto_estado = ESTADOS_PLACA.get(estado_id, f"DESCONOCIDO ({estado_id})")
            duracion = (len(self.wav_pcm_8k) + 7999) // 8000 if self.wav_pcm_8k else 0
            progreso = min(100, int(segundos * 100 / duracion)) if duracion else 0
            fuente = "Streaming Bluetooth" if self.bt_listo else f"Canción: {cancion}"
            texto_info = f"{fuente} | Tiempo: {segundos}/{duracion} s | Progreso: {progreso}%"
            self.root.after(0, lambda: self.estado_placa_var.set(texto_estado))
            self.root.after(0, lambda: self.info_placa_var.set(texto_info))
        elif cmd in (BT_TX_STOP, BT_TX_ANTERIOR, BT_TX_SIGUIENTE):
            with self.stream_lock:
                self.stream_pos = 0
                self.stream_activo = False
            self.root.after(0, lambda: self.progreso_tx_var.set(0.0))
            self._enviar_metadatos()


if __name__ == "__main__":
    root = tk.Tk()
    app = ClienteBluetoothAudio(root)
    root.mainloop()
