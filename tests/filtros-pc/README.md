# Prueba de `filtros.c` en la computadora

Revisa la lógica de `Reproductor/sw/reproductor/filtros.c` sin placa: cuándo carga coeficientes,
cuáles carga (los 40 de las 8 etapas: el filtro de SW[1:0] y las bandas del ecualizador de 5 bandas
de SW2-SW7), cuándo habilita `dsp_filter`, cuándo deja pasar la muestra y la medición del cambio.

Se compila el `filtros.c` real del firmware junto con funciones falsas del driver de
`dsp_filter` (`dsp_iniciar`, `dsp_habilitar`, `dsp_cargar_coeficientes`, `dsp_procesar`) y del
audio (`audio_libres`, `audio_al_codec`), todas en `main.c`. No tocan hardware: anotan lo que se
les pidió o devuelven lo que pone cada caso. `dsp_procesar` devuelve la muestra + 1, así se sabe
si una muestra pasó por el "hardware".

## Uso

Desde cualquier carpeta del repositorio, con el `gcc` del sistema:

```bash
tests/filtros-pc/ejecutar.sh
```

Compila con `-std=c11 -Wall -Wextra -Werror` y los mismos `include/`, `drivers/` y `reproductor/`
del firmware; el binario queda en `tests/filtros-pc/build/` (ignorado por Git). Sale con 0 si
pasan todos los casos. El job "Compilar firmware (ARM)" del CI también la corre.

## Casos

| # | Caso | Qué se espera |
|---|---|---|
| 1 | Arranque | Bypass, `EN = 0`, sin cargas |
| 2 | Cada filtro (`01`, `10`, `11`) | Carga su fila de `coeficientes_dsp` (comparada valor por valor) y `EN = 1` |
| 3 | Repetir la misma posición | No recarga (se llama en cada vuelta del lazo) |
| 4 | De un filtro a otro | Carga la fila nueva |
| 5 | Volver a bypass | `EN = 0`, la muestra sale igual y no se llama a `dsp_procesar` |
| 6 | Canales | `filtros_procesar(x, 0)` y `(x, 1)` llegan al driver con el canal 0 y el 1 |
| 7 | `dsp_filter` no responde | Ningún modo carga ni procesa; todas las muestras salen iguales |
| 8 | Nombres | Los cuatro textos esperados, de 1 a 30 caracteres (ancho de la lista del VGA) |
| 9 | Medición del cambio | Con 4000 muestras en la cola y una vuelta de 50: `en_cola = 4000`, `vuelta = 50`, `total = 4178` |
| 10 | Sin cambio no se mide | Más vueltas con el mismo filtro no cambian la medición |
| 11 | Vuelta del arranque | Si el switch ya estaba en un filtro, la primera vuelta (SD, FAT) no cuenta |
| 12 | Contador del codec | `audio_al_codec` puede dar la vuelta (32 bits); la resta sin signo lo resuelve |
| 13 | SW2 apagado | Con SW3-SW7 arriba y SW2 abajo no hay bandas: sin filtro no carga nada (bypass) y con filtro carga solo el filtro |
| 14 | Una banda sin filtro | SW2 y SW3 con SW[1:0] = 0: etapas 0-2 identidad, la banda de 100 Hz en la etapa 3, `EN = 1` y la muestra pasa por el hardware |
| 15 | Cada banda | La banda `i` va en la etapa `3 + i` y las demás etapas quedan en identidad |
| 16 | Filtro y 5 bandas | Cada filtro de SW[1:0] en las etapas 0-2 y las 5 bandas en las 3-7, en una sola carga |
| 17 | SW2 sin bandas | Sin filtro es bypass (no carga); con filtro carga lo mismo que el filtro solo |
| 18 | Cambiar una banda | Repetir las mismas posiciones no recarga; agregar una banda recarga los 40 coeficientes y cuenta como un cambio en la medición |
| 19 | Bajar SW2 sin filtro | Vuelve a bypass sin cargar coeficientes; la muestra sale igual |
| 20 | `filtros_seleccionar` | Elegir solo el filtro deja las bandas apagadas |
| 21 | `dsp_filter` no responde | Con filtro y bandas, la interfaz sigue a los switches pero nada pasa por el hardware |
| 22 | Nombres de las bandas | "100 Hz" … "10 kHz", de 1 a 7 caracteres (ancho de cada banda en el VGA) |

Las etapas de cada carga se comparan con las tablas de `coeficientes_dsp.h` (`coeficientes_dsp`,
`coeficientes_eq5` y `coeficientes_identidad`), que `dsp/tests/test_c_header.py` compara a su vez
con los vectores con los que se verificó el hardware.

## Resultado

```
Prueba de filtros.c (dsp_filter y audio falsos)
  ok    1. arranque en bypass
  ok    2. cada filtro carga su fila y habilita EN
  ok    3. repetir la misma posicion no recarga
  ok    4. cambio de un filtro a otro
  ok    5. volver a bypass no usa el hardware
  ok    6. cada canal llega al driver
  ok    7. sin dsp_filter todo queda en bypass
  ok    8. nombres de los filtros
  ok    9. medicion del cambio de filtro
  ok    10. sin cambio de filtro no se mide
  ok    11. la vuelta del arranque no cuenta
  ok    12. el contador del codec da la vuelta
  ok    13. SW2 apagado ignora SW3-SW7
  ok    14. una banda sin filtro usa el hardware
  ok    15. cada banda va en su etapa
  ok    16. cada filtro con las 5 bandas
  ok    17. SW2 sin bandas es el filtro solo
  ok    18. cambiar una banda recarga y se mide
  ok    19. bajar SW2 sin filtro vuelve a bypass
  ok    20. filtros_seleccionar apaga las bandas
  ok    21. sin dsp_filter las bandas no usan hardware
  ok    22. nombres de las bandas
22/22 casos pasaron
```

Si un caso falla, la prueba imprime la condición que no se cumplió y su línea. Para comprobar que
detecta errores se rompió `filtros.c` a propósito: cargar siempre la fila 0 hace fallar los casos
2 y 4; recargar en cada vuelta, el 3; cruzar los canales, el 6; quitar el respaldo sin
`dsp_filter`, el 7; quitar el FIFO del codec del total, el 9; y contar la vuelta del arranque, el 11.
Para el ecualizador de 5 bandas: ignorar SW2 hace fallar los casos 13 y 19, y poner las bandas en
orden inverso (la de 100 Hz en la etapa 7), el 14, el 15 y el 18.
