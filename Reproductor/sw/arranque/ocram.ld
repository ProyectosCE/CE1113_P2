/*
 * Mapa de memoria del reproductor (fase 1): todo en la OCRAM del HPS, 64 KB en 0xFFFF0000.
 *
 *   0xFFFF0000  .vectors + .text + .rodata + .data + .bss   (crece hacia arriba)
 *        ...    libre
 *   tope - 3 KB pila SVC (2 KB, crece hacia abajo)
 *   tope - 1 KB pila IRQ (1 KB)
 *   0xFFFFFFF8  tope
 */
MEMORY
{
    OCRAM (rwx) : ORIGIN = 0xFFFF0000, LENGTH = 64K
}

ENTRY(_start)

PILA_IRQ = 1K;
PILA_SVC = 2K;
RESERVA_TOPE = 8;

/*
 * No se permite consumir los ultimos 8 KiB libres. Este margen hace que el
 * build avise antes del solapamiento real con las pilas y deja espacio para
 * crecimiento incidental entre revisiones. Si se alcanza, se debe revisar el
 * mapa y decidir conscientemente entre reducir buffers o migrar a DDR3.
 */
MARGEN_OCRAM = 8K;

SECTIONS
{
    .text : {
        KEEP(*(.vectors))
        *(.text*)
    } > OCRAM

    .rodata : { *(.rodata*) } > OCRAM

    .ARM.exidx : { *(.ARM.exidx*) } > OCRAM

    .data : { *(.data*) } > OCRAM

    .bss (NOLOAD) : {
        . = ALIGN(4);
        __bss_start = .;
        *(.bss*)
        *(COMMON)
        . = ALIGN(4);
        __bss_end = .;
    } > OCRAM

    /*
     * El extremo exclusivo seria 0x100000000 y no cabe en el SP de 32 bits.
     * Se usa 0xFFFFFFF8 para conservar además la alineación AAPCS de 8 bytes.
     */
    __ocram_inicio = ORIGIN(OCRAM);
    __ocram_tamano = LENGTH(OCRAM);
    __ocram_tope = ORIGIN(OCRAM) + LENGTH(OCRAM) - RESERVA_TOPE;
    __imagen_inicio = ADDR(.text);
    __imagen_fin = __bss_end;

    __pila_irq_tope = __ocram_tope;
    __pila_irq_fondo = __pila_irq_tope - PILA_IRQ;
    __pila_svc_tope = __pila_irq_fondo;
    __pila_svc_fondo = __pila_svc_tope - PILA_SVC;

    __pilas_tamano = PILA_IRQ + PILA_SVC;
    __reserva_tope_tamano = RESERVA_TOPE;
    __margen_ocram_minimo = MARGEN_OCRAM;
    __ocram_libre = __pila_svc_fondo - __imagen_fin;
    __ocram_usada = LENGTH(OCRAM) - __ocram_libre;

    ASSERT(__bss_end <= __pila_svc_fondo, "El programa no cabe en la OCRAM junto con las pilas")
    ASSERT(__ocram_libre >= MARGEN_OCRAM, "Margen de seguridad OCRAM menor a 8 KiB")
    ASSERT((__pila_irq_tope & 7) == 0, "La pila IRQ no esta alineada a 8 bytes")
    ASSERT((__pila_svc_tope & 7) == 0, "La pila SVC no esta alineada a 8 bytes")
}
