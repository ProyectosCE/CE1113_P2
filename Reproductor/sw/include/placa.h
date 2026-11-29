/*
 * Nombre de la placa para la consola y la pantalla. Lo define el Makefile según la placa activa
 * (BOARD o .board.mk): "DE1-SoC" o "DE10-Standard". El resto del firmware es igual en las dos
 * placas: los periféricos y sus direcciones no cambian (include/hw.h).
 */
#ifndef PLACA_H
#define PLACA_H

#ifndef PLACA_NOMBRE
#define PLACA_NOMBRE "DE1-SoC"
#endif

#endif /* PLACA_H */
