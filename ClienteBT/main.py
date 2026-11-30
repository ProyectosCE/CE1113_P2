#!/usr/bin/env python3
"""
Cliente Bluetooth (HC-06) unidireccional para el Reproductor FPGA/HPS (DE1-SoC / DE10-Standard).
- Convierte cualquier WAV PCM (8/16/24/32 bits, mono/estéreo, cualquier Fs) a 8 kHz, 8-bit unsigned mono.
- Codifica G.711 mu-law de 8 bits y transmite tramas de audio de forma continua sin esperar ACK.
- Controla Play / Pause / Stop, progreso y tiempo exclusivamente desde la PC.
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
# PROTOCOLO DE STREAMING PC -> PLACA (v11, 115200 baudios)
# ==============================================================================
BAUDRATE = 115200        # HC-06: AT+BAUD8; coincide con el divisor 434 del UART propio
PUERTO_PREFERIDO = "/dev/rfcomm0"
BT_PRE_RX = 0xAA         # PC -> placa: [0xAA, 0x55, tipo, seq, len, payload, crc8]
BT_SYNC2 = 0x55
PAYLOAD_MAX = 160        # debe coincidir con PAYLOAD_MAX en bt_uart.c
BLOQUE_PCM = 96          # 12 ms @ 8 kHz; trama de 102 B, flujo ~8.5 kB/s
PCM_BYTES_POR_SEGUNDO = 8000
PAQUETES_PREBUFFER = 4   # 4 * 96 = 384 muestras (48 ms) de colchón inicial
NIVEL_OBJETIVO = 3072    # bytes de colchón deseados en la placa
BANDA_MUERTA = 250
GANANCIA = 0.15
TX_DIAG_LEN = 36

BT_RX_META = 0x01
BT_RX_EVENTO = 0x03
BT_RX_FIN = 0x04
BT_RX_MULAW = 0x07

KEY_STREAM_START = 1 << 6

LEAD_S = 0.0              # adelanto extra (ver nota de OCRAM abajo)
VEL_LINEA_MAX = 10500.0   # B/s máx. en la línea (115200 baud = 11520)
TRAMA_BYTES = BLOQUE_PCM + 6

# Prueba de enlace: BT_PRUEBA=55 (hex) envía tramas con payload constante en vez de audio
PATRON_PRUEBA = int(os.environ["BT_PRUEBA"], 16) if os.environ.get("BT_PRUEBA") else None


def _codigo_mulaw(muestra_u8: int) -> int:
    """Convierte PCM unsigned lineal a G.711 mu-law (ITU-T G.711)."""
    muestra = (muestra_u8 - 128) << 8
    signo = 0x80 if muestra < 0 else 0
    if muestra < 0:
        muestra = -muestra
    muestra = min(muestra, 32635) + 0x84
    exponente = min(7, muestra.bit_length() - 8)
    mantisa = (muestra >> (exponente + 3)) & 0x0F
    return (~(signo | (exponente << 4) | mantisa)) & 0xFF


MULAW_ENCODE = bytes(_codigo_mulaw(i) for i in range(256))


def codificar_mulaw(pcm: bytes) -> bytes:
    """Una muestra PCM de 8 kHz por cada byte G.711 mu-law."""
    return pcm.translate(MULAW_ENCODE)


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

    total_samples = len(raw_frames) // sampwidth

    if sampwidth == 1:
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
    else:
        unpacked = struct.unpack(f"<{total_samples}i", raw_frames)
        norm = [s / 2147483648.0 for s in unpacked]

    if n_channels == 1:
        samples_mono = norm
    else:
        samples_mono = [
            sum(norm[i : i + n_channels]) / len(norm[i : i + n_channels])
            for i in range(0, len(norm), n_channels)
        ]

    target_rate = 8000
    if framerate == target_rate:
        resampled = samples_mono
    else:
        ratio = framerate / target_rate
        out_len = int(len(samples_mono) / ratio)
        resampled = [0.0] * out_len
        max_idx = len(samples_mono) - 1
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

    pcm_8bit = bytearray(len(resampled))
    for i, s in enumerate(resampled):
        val = int(round((s * 127.0) + 128.0))
        pcm_8bit[i] = 0 if val < 0 else (255 if val > 255 else val)

    return bytes(pcm_8bit)


class ClienteBluetoothAudio:
    def __init__(self, root: tk.Tk):
        self.root = root
        self.root.title("Control Bluetooth - Reproductor FPGA")
        self.root.resizable(False, False)

        # Estado de conexión y reproducción local (sin retorno de la placa)
        self.ser: serial.Serial | None = None
        self.running = False
        self.tx_lock = threading.Lock()
        self.stream_lock = threading.Lock()
        self.stream_cv = threading.Condition()
        self.tx_thread: threading.Thread | None = None

        self.wav_pcm_8k: bytes = b""
        self.wav_nombre: str = ""
        self.wav_meta: dict[str, str] = {"titulo": "", "artista": "", "album": ""}
        self.stream_pos = 0
        self.stream_activo = False
        self.stream_pausado = False
        self.seq_datos = 0
        self.tx_deadline = 0.0
        self.n_blq = 0
        self.bytes_tx = 0
        self.t_inicio = 0.0
        self.tasa_efectiva = float(PCM_BYTES_POR_SEGUNDO)

        # Variables de interfaz
        self.puerto_var = tk.StringVar()
        self.baud_var = tk.StringVar(value=str(BAUDRATE))
        self.estado_conn_var = tk.StringVar(value="Desconectado")
        self.archivo_var = tk.StringVar(value="Ningún WAV cargado")
        self.estado_repro_var = tk.StringVar(value="DETENIDO (STOP)")
        self.info_tiempo_var = tk.StringVar(value="Tiempo: 00:00 / 00:00 | Progreso: 0%")
        self.flujo_var = tk.StringVar(value="Stream: detenido | TX: 0 B (0 bloques)")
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

        lbl_wav = tk.Label(frame_wav, textvariable=self.archivo_var, bg=bg_main, width=38, anchor="w")
        lbl_wav.grid(row=1, column=0, columnspan=2, sticky="w", padx=4, pady=(4, 2))

        self.bar_tx = ttk.Progressbar(frame_wav, variable=self.progreso_tx_var, maximum=100.0)
        self.bar_tx.grid(row=2, column=0, columnspan=2, sticky="ew", padx=4, pady=2)

        # 3. Control Local de Reproducción (PC)
        frame_ctrl = tk.LabelFrame(self.root, text="3. Control de Reproducción (PC -> FPGA)", bg=bg_main, padx=8, pady=6)
        frame_ctrl.pack(fill="x", **pad)

        ttk.Button(frame_ctrl, text="▶ Play", width=12, command=self._play).grid(row=0, column=0, padx=6)
        ttk.Button(frame_ctrl, text="⏸ Pause", width=12, command=self._pause).grid(row=0, column=1, padx=6)
        ttk.Button(frame_ctrl, text="⏹ Stop", width=12, command=self._stop).grid(row=0, column=2, padx=6)

        lbl_estado = tk.Label(frame_ctrl, textvariable=self.estado_repro_var, bg=bg_main, fg="#134F5C", font=("sans-serif", 10, "bold"))
        lbl_estado.grid(row=1, column=0, columnspan=3, pady=(8, 2))

        lbl_detalle = tk.Label(frame_ctrl, textvariable=self.info_tiempo_var, bg=bg_main, fg="#333333")
        lbl_detalle.grid(row=2, column=0, columnspan=3, pady=(0, 2))

        lbl_flujo = tk.Label(frame_ctrl, textvariable=self.flujo_var, bg=bg_main, fg="#7F6000")
        lbl_flujo.grid(row=3, column=0, columnspan=3, pady=(0, 2))

    def _refrescar_puertos(self):
        puertos = [p.device for p in serial.tools.list_ports.comports()]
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
            self.ser = serial.Serial(
                puerto, int(self.baud_var.get()), timeout=0.1, write_timeout=0.5
            )
            self.running = True
            self.tx_thread = threading.Thread(target=self._hilo_envio, daemon=True)
            self.tx_thread.start()
            threading.Thread(target=self._hilo_lectura, daemon=True).start()

            self.estado_conn_var.set(f"Conectado ({os.path.basename(puerto)})")
            self.btn_conectar.configure(text="Desconectar")
            if self.wav_pcm_8k:
                self.btn_enviar.configure(state="normal")
            self.estado_repro_var.set("LISTO (Asegura SW9 activo en placa)")
        except Exception as e:
            messagebox.showerror("Error de conexión", f"No se pudo abrir {puerto}:\n{e}")

    def _desconectar(self):
        self.running = False
        with self.stream_lock:
            self.stream_activo = False
            self.stream_pausado = False
        with self.stream_cv:
            self.stream_cv.notify_all()
        if self.ser:
            try:
                self.ser.close()
            except Exception:
                pass
            self.ser = None
        self.estado_conn_var.set("Desconectado")
        self.btn_conectar.configure(text="Conectar")
        self.btn_enviar.configure(state="disabled")
        self.estado_repro_var.set("DETENIDO (STOP)")
        self.flujo_var.set("Stream: detenido | TX: 0 B (0 bloques)")

    @staticmethod
    def _mascara(datos: bytes) -> bytes:
        """XOR con la misma secuencia que mascara_iniciar() del firmware (anti-rachas de ceros)."""
        m = 0xB7
        out = bytearray()
        for b in datos:
            out.append(b ^ m)
            m = (m * 5 + 0x3B) & 0xFF
        return bytes(out)

    @staticmethod
    def _crc8(datos: bytes) -> int:
        crc = 0
        for b in datos:
            crc ^= b
            for _ in range(8):
                crc = ((crc << 1) ^ 0x07) & 0xFF if crc & 0x80 else (crc << 1) & 0xFF
        return crc

    def _hilo_lectura(self):
        buf = bytearray()
        while self.running and self.ser:
            try:
                datos = self.ser.read(256)
            except Exception:
                break
            if not datos:
                continue
            buf += datos
            while True:
                i = buf.find(b"\x55D")
                if i < 0:
                    del buf[:-1]
                    break
                if len(buf) < i + 3 + TX_DIAG_LEN:
                    del buf[:i]
                    break
                payload = bytes(buf[i + 2:i + 2 + TX_DIAG_LEN])
                if self._crc8(payload) == buf[i + 2 + TX_DIAG_LEN]:
                    self._on_diag(payload)
                    del buf[:i + 3 + TX_DIAG_LEN]
                else:
                    del buf[:i + 1]

    def _on_diag(self, p: bytes):
        (tramas, bytes_rx, cons, nivel, raw, malas, perdidos,
         gaps, fifo_max, irq, raw_total) = struct.unpack("<IIIHHIIIHHI", p)
        print(f"[D] nivel={nivel:4d} tasa={self.tasa_efectiva:.1f} perdidos={perdidos} "
              f"gaps={gaps} malas={malas} fifo_max={fifo_max} raw_total={raw_total}")
        if self.stream_activo and not self.stream_pausado:
            err = nivel - NIVEL_OBJETIVO
            if abs(err) > BANDA_MUERTA:
                err_c = max(-1200, min(2500, err))
                self.t_inicio += err_c * GANANCIA / self.tasa_efectiva
                self.tasa_efectiva -= err_c * 0.015
                self.tasa_efectiva = max(7600.0, min(8400.0, self.tasa_efectiva))

    def _construir_trama(self, tipo: int, payload: bytes = b"") -> bytes:
        """Contrato v11: [AA][55][TIPO][SEQ][LEN][PAYLOAD][CRC8].
        CONTROL (META/EVENTO/FIN): SEQ=0. DATOS (MULAW): SEQ incrementa por trama."""
        if len(payload) > PAYLOAD_MAX:
            raise ValueError(f"Payload Bluetooth demasiado grande: {len(payload)}")
        seq = 0
        if tipo == BT_RX_MULAW:
            seq = self.seq_datos
            self.seq_datos = (self.seq_datos + 1) & 0xFF
        cuerpo = bytes([tipo, seq, len(payload)]) + payload
        cuerpo += bytes([self._crc8(cuerpo)])
        return bytes([BT_PRE_RX, BT_SYNC2]) + self._mascara(cuerpo)

    def _enviar_trama(self, tipo: int, payload: bytes = b"", flush: bool = False) -> bool:
        if not self.ser or not self.ser.is_open:
            return False
        trama = self._construir_trama(tipo, payload)
        with self.tx_lock:
            try:
                escritos = self.ser.write(trama)
                if escritos != len(trama):
                    raise serial.SerialTimeoutException(
                        f"Trama UART incompleta: {escritos}/{len(trama)} bytes"
                    )
                if flush:
                    self.ser.flush()
                return True
            except Exception as e:
                self.root.after(0, lambda err=str(e): messagebox.showerror("Error UART", err))
                self.root.after(0, self._desconectar)
                return False

    def _enviar_evento(self, evento: int) -> bool:
        return self._enviar_trama(BT_RX_EVENTO, bytes([evento & 0xFF]), flush=True)

    @staticmethod
    def _fmt_tiempo(segundos: int) -> str:
        return f"{segundos // 60:02d}:{segundos % 60:02d}"

    def _actualizar_progreso_ui(self, posicion: int, estado_texto: str | None = None):
        total_bytes = len(self.wav_pcm_8k)
        duracion_s = (total_bytes + 7999) // 8000 if total_bytes else 0
        actual_s = min(duracion_s, posicion // 8000) if total_bytes else 0
        pct = (posicion / total_bytes) * 100.0 if total_bytes else 0.0

        info_tiempo = (
            f"Tiempo: {self._fmt_tiempo(actual_s)} / {self._fmt_tiempo(duracion_s)} "
            f"| Progreso: {int(pct)}%"
        )
        flujo = f"Stream: {estado_texto or 'activo'} | TX: {self.bytes_tx} B ({self.n_blq} bloques)"

        def _aplicar():
            self.progreso_tx_var.set(pct)
            self.info_tiempo_var.set(info_tiempo)
            self.flujo_var.set(flujo)

        self.root.after(0, _aplicar)

    def _cargar_wav(self):
        ruta = filedialog.askopenfilename(
            title="Seleccionar archivo WAV",
            filetypes=[("Archivos WAV", "*.wav"), ("Todos los archivos", "*.*")],
        )
        if not ruta:
            return
        try:
            self._stop()
            self.wav_pcm_8k = convertir_wav_a_8k_8bit(ruta)
            self.wav_nombre = os.path.basename(ruta)
            self.wav_meta = leer_metadatos_wav(ruta)
            duracion_s = len(self.wav_pcm_8k) / 8000.0
            titulo = self.wav_meta.get("titulo") or self.wav_nombre
            self.archivo_var.set(f"{titulo} ({duracion_s:.1f} s @ 8 kHz)")
            self._actualizar_progreso_ui(0, "listo")
            if self.ser and self.ser.is_open:
                self.btn_enviar.configure(state="normal")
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
        return self._enviar_trama(BT_RX_META, payload, flush=True)

    def _iniciar_stream(self):
        if not self.wav_pcm_8k or not self.ser or not self.ser.is_open:
            return

        with self.stream_lock:
            self.stream_activo = False
            self.stream_pausado = False
            self.stream_pos = 0

        self.seq_datos = 0
        self.n_blq = 0
        self.bytes_tx = 0
        self.tasa_efectiva = float(PCM_BYTES_POR_SEGUNDO)
        self._actualizar_progreso_ui(0, "enviando metadata")

        # 1. Enviar primero la metadata (tipo 0x01, seq 0) con título, artista y álbum
        if not self._enviar_metadatos():
            return

        # 2. Pausa breve para asegurar entrega en el HC-06 antes de inundar RFCOMM
        time.sleep(0.04)

        # 3. Activar stream en la placa
        if not self._enviar_evento(KEY_STREAM_START):
            return

        with self.stream_lock:
            self.stream_activo = True
            self.stream_pausado = False

        # 4. Precargar 3-4 paquetes iniciales para llenar BT_PREBUFFER sin esperar
        for _ in range(PAQUETES_PREBUFFER):
            if self._enviar_bloque_stream() <= 0:
                break

        # Comentar tx
        #self.tx_deadline = time.monotonic()
        self.t_inicio = time.monotonic()
        self.estado_repro_var.set("REPRODUCIENDO (PLAY)")
        with self.stream_cv:
            self.stream_cv.notify_all()

    def _play(self):
        if not self.wav_pcm_8k:
            messagebox.showwarning("Stream", "Primero selecciona un archivo WAV.")
            return
        if not self.ser or not self.ser.is_open:
            messagebox.showwarning("Bluetooth", "Conecta primero el puerto Bluetooth.")
            return

        with self.stream_lock:
            en_pausa = self.stream_activo and self.stream_pausado
            if en_pausa:
                self.stream_pausado = False

        if en_pausa:
            #self.tx_deadline = time.monotonic()
            self.t_inicio = time.monotonic() - (self.stream_pos / self.tasa_efectiva)
            self.estado_repro_var.set("REPRODUCIENDO (PLAY)")
            self._actualizar_progreso_ui(self.stream_pos, "enviando")
            with self.stream_cv:
                self.stream_cv.notify_all()
        else:
            self._iniciar_stream()

    def _pause(self):
        with self.stream_lock:
            if not self.stream_activo or self.stream_pausado:
                return
            self.stream_pausado = True
            pos = self.stream_pos

        self.estado_repro_var.set("PAUSADO (PAUSE)")
        self._actualizar_progreso_ui(pos, "pausado")
        with self.stream_cv:
            self.stream_cv.notify_all()

    def _stop(self):
        with self.stream_lock:
            estaba_activo = self.stream_activo
            self.stream_activo = False
            self.stream_pausado = False
            self.stream_pos = 0

        self.n_blq = 0
        self.bytes_tx = 0
        self.estado_repro_var.set("DETENIDO (STOP)")
        self._actualizar_progreso_ui(0, "detenido")
        with self.stream_cv:
            self.stream_cv.notify_all()

        if estaba_activo and self.ser and self.ser.is_open:
            self._enviar_trama(BT_RX_FIN, flush=True)

    def _hilo_envio(self):
        yo = threading.current_thread()
        ultimo_envio = 0.0
        while self.running and self.tx_thread is yo:
            with self.stream_cv:
                while self.running and self.tx_thread is yo:
                    if self.stream_activo and not self.stream_pausado:
                        break
                    self.stream_cv.wait(0.05)
                if not self.running or self.tx_thread is not yo:
                    break

            with self.stream_lock:
                pos = self.stream_pos
            ahora = time.monotonic()

            # Reloj de audio absoluto: un retraso NO se olvida, se recupera enviando
            # algo más rápido que el tiempo real (sin pasar de VEL_LINEA_MAX).
            permitido = self.t_inicio + pos / self.tasa_efectiva - LEAD_S
            if ahora - permitido > 1.5:      # PC congelada: no inundar al HC-06
                self.t_inicio = ahora - pos / self.tasa_efectiva + LEAD_S
                permitido = ahora
            t_envio = max(permitido, ultimo_envio + TRAMA_BYTES / VEL_LINEA_MAX)

            espera = t_envio - ahora
            if espera > 0:
                with self.stream_cv:
                    self.stream_cv.wait(espera)
                continue                      # reevaluar pausa/stop tras esperar

            if self._enviar_bloque_stream() > 0:
                ultimo_envio = time.monotonic()

        
    def _enviar_bloque_stream(self) -> int:
        """Envía el siguiente bloque de 96 muestras mu-law y devuelve bytes avanzados."""
        terminado = False
        enviados = 0
        posicion = 0

        with self.stream_lock:
            if not self.stream_activo or self.stream_pausado:
                return 0
            inicio = self.stream_pos
            fin = min(inicio + BLOQUE_PCM, len(self.wav_pcm_8k))
            bloque = self.wav_pcm_8k[inicio:fin]

            if bloque:
                payload = (
                    bytes([PATRON_PRUEBA]) * len(bloque)
                    if PATRON_PRUEBA is not None
                    else codificar_mulaw(bloque)
                )
                if self._enviar_trama(BT_RX_MULAW, payload, flush=True):
                    self.stream_pos = fin
                    enviados = len(bloque)
                    self.n_blq += 1
                    self.bytes_tx += enviados
                else:
                    return 0

            posicion = self.stream_pos
            terminado = self.stream_pos >= len(self.wav_pcm_8k)
            if terminado:
                self.stream_activo = False
                self.stream_pausado = False

        if terminado:
            self._enviar_trama(BT_RX_FIN, flush=True)
            self.root.after(0, lambda: self.estado_repro_var.set("FINALIZADO"))
            self._actualizar_progreso_ui(posicion, "transmitido")
            with self.stream_cv:
                self.stream_cv.notify_all()
        elif self.n_blq == 1 or self.n_blq % 20 == 0:
            self._actualizar_progreso_ui(posicion, "enviando")

        return enviados


if __name__ == "__main__":
    root = tk.Tk()
    app = ClienteBluetoothAudio(root)
    root.mainloop()