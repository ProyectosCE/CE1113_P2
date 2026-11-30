#!/usr/bin/env python3
"""Vectores mínimos del codificador G.711 mu-law usado por ClienteBT."""
import ast
from pathlib import Path


def cargar_codec():
    ruta = Path(__file__).parents[3] / "ClienteBT" / "main.py"
    arbol = ast.parse(ruta.read_text(encoding="utf-8"), filename=str(ruta))
    nodos = []
    for nodo in arbol.body:
        if isinstance(nodo, ast.FunctionDef) and nodo.name in {"_codigo_mulaw", "codificar_mulaw"}:
            nodos.append(nodo)
        elif isinstance(nodo, ast.Assign) and any(
            isinstance(obj, ast.Name) and obj.id == "MULAW_ENCODE" for obj in nodo.targets
        ):
            nodos.append(nodo)
    modulo = ast.Module(body=nodos, type_ignores=[])
    ns = {}
    exec(compile(modulo, str(ruta), "exec"), ns)
    return ns


codec = cargar_codec()
codigo = codec["_codigo_mulaw"]
codificar = codec["codificar_mulaw"]

assert codigo(128) == 0xFF                 # silencio positivo
assert codigo(0) == 0x00                   # extremo negativo
assert codigo(255) == 0x80                 # extremo positivo
assert codificar(bytes([0, 128, 255])) == bytes([0x00, 0xFF, 0x80])
print("G.711 mu-law: vectores OK")
