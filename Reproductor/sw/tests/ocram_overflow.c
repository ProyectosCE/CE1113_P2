/*
 * Solo se enlaza mediante `make test-ocram-guard`.
 *
 * El Makefile calcula el tamaño desde los símbolos del ELF normal para probar
 * por separado la frontera válida, el margen mínimo y el solapamiento real con
 * las pilas. El símbolo se fuerza como raíz del enlace para que --gc-sections
 * no lo elimine.
 */
#ifndef PRUEBA_OCRAM_BYTES
#define PRUEBA_OCRAM_BYTES (10u * 1024u)
#endif

__attribute__((section(".bss.prueba_desborde_ocram")))
volatile unsigned char prueba_desborde_ocram[PRUEBA_OCRAM_BYTES];
