/*
 * Arranque determinista del reproductor en el Cortex-A9 (core 0), en OCRAM (0xFFFF0000).
 *
 * Contrato de entrada desde U-Boot (`go 0xFFFF0000`) o depuracion JTAG/GDB:
 *   - Garantizado por U-Boot: ejecucion en CPU0 en estado ARM, DDR3 y PLLs principales
 *     ya configurados por SPL, imagen cargada en 0xFFFF0000..__imagen_fin.
 *   - NO asumido como estado de reset: modo exacto de CPSR, estado de IRQ/FIQ, VBAR,
 *     MMU (SCTLR.M), cache de datos L1 (SCTLR.C), cache L2 PL310 (0xFFFEF000), TLB,
 *     predictor de saltos, watchdog L4WD0 ni punteros de pila SP_svc / SP_irq.
 *
 * Secuencia de inicializacion:
 *   1. Enmascarar IRQ/FIQ y forzar modo Supervisor (SVC, 0x13).
 *   2. Retener en reset el watchdog L4WD0 (RSTMGR.permodrst, bit 6).
 *   3. Limpiar e invalidar D-cache L1 por set/way y sincronizar/apagar L2 PL310
 *      (si U-Boot las dejo activas) ANTES de deshabilitar MMU y D-cache.
 *   4. Apagar MMU (SCTLR.M=0), D-cache (SCTLR.C=0) y vectores altos (SCTLR.V=0);
 *      invalidar TLB, I-cache y predictor; rehabilitar I-cache y predictor (I=1, Z=1).
 *   5. Configurar VBAR = _start, pilas IRQ y SVC, limpiar .bss y registros, y saltar a main().
 */
    .file "start.S"
    .section .vectors, "ax"
    .arm
    .global _start
_start:
    b       reset
    b       .               /* undefined instruction */
    b       .               /* SVC */
    b       .               /* prefetch abort */
    b       .               /* data abort */
    b       .               /* reservado */
    b       irq_entry       /* IRQ */
    b       .               /* FIQ */

    .text
reset:
    /* 1. Enmascarar IRQ/FIQ y asegurar modo SVC (0x13) en estado ARM */
    msr     cpsr_c, #0xD3

    /* 2. Watchdog L4WD0 en reset (RSTMGR.permodrst, bit 6) */
    ldr     r0, =0xFFD05014
    ldr     r1, [r0]
    orr     r1, r1, #(1 << 6)
    str     r1, [r0]

    /* 3. Clean & invalidate D-cache L1 (set/way) antes de apagar D-cache/MMU */
    dsb
    mrc     p15, 1, r0, c0, c0, 1       /* CLIDR */
    ands    r3, r0, #0x07000000         /* LoC en bits [26:24] */
    mov     r3, r3, lsr #23             /* r3 = LoC * 2 */
    beq     l1_done
    mov     r10, #0                     /* r10 = nivel de cache * 2 */
l1_loop_level:
    add     r2, r10, r10, lsr #1
    mov     r1, r0, lsr r2
    and     r1, r1, #7
    cmp     r1, #2
    blt     l1_skip_level               /* sin cache de datos en este nivel */
    mcr     p15, 2, r10, c0, c0, 0      /* CSSELR: seleccionar nivel */
    isb
    mrc     p15, 1, r1, c0, c0, 0       /* CCSIDR */
    and     r2, r1, #7
    add     r2, r2, #4                  /* log2(tamano linea en bytes) */
    ldr     r4, =0x3FF
    ands    r4, r4, r1, lsr #3          /* r4 = max way */
    clz     r5, r4                      /* r5 = bit de desplazamiento de way */
    ldr     r7, =0x7FFF
    ands    r7, r7, r1, lsr #13         /* r7 = max set */
l1_loop_way:
    mov     r9, r7                      /* r9 = contador de set */
l1_loop_set:
    orr     r11, r10, r4, lsl r5        /* nivel + way */
    orr     r11, r11, r9, lsl r2        /* + set */
    mcr     p15, 0, r11, c7, c14, 2     /* DCCISW: clean & invalidate por set/way */
    subs    r9, r9, #1
    bge     l1_loop_set
    subs    r4, r4, #1
    bge     l1_loop_way
l1_skip_level:
    add     r10, r10, #2
    cmp     r3, r10
    bgt     l1_loop_level
l1_done:
    mov     r0, #0
    mcr     p15, 2, r0, c0, c0, 0       /* restaurar CSSELR = 0 */
    dsb
    isb

    /* Si la cache L2 PL310 (0xFFFEF000) quedo activa por U-Boot, sincronizar y deshabilitar */
    ldr     r0, =0xFFFEF100             /* L2X0_CTRL */
    ldr     r1, [r0]
    tst     r1, #1
    beq     l2_done
    ldr     r2, =0xFFFEF730             /* L2X0_CACHE_SYNC */
    mov     r3, #0
    str     r3, [r2]
l2_sync_wait:
    ldr     r3, [r2]
    tst     r3, #1
    bne     l2_sync_wait
    str     r3, [r0]                    /* L2X0_CTRL = 0 (deshabilitar L2) */
    dsb
l2_done:

    /* 4. Apagar MMU (M), D-cache (C), vectores altos (V), I-cache (I) y predictor (Z) */
    mrc     p15, 0, r0, c1, c0, 0
    bic     r0, r0, #(1 << 0)           /* M: MMU off */
    bic     r0, r0, #(1 << 1)           /* A: alignment fault off */
    bic     r0, r0, #(1 << 2)           /* C: D-cache off */
    bic     r0, r0, #(1 << 11)          /* Z: branch prediction off */
    bic     r0, r0, #(1 << 12)          /* I: I-cache off */
    bic     r0, r0, #(1 << 13)          /* V: vectores en VBAR */
    mcr     p15, 0, r0, c1, c0, 0
    dsb
    isb

    /* Invalidar TLB, cache de instrucciones y predictor de saltos */
    mov     r0, #0
    mcr     p15, 0, r0, c8, c7, 0       /* TLBIALL: invalidar TLB unificada */
    mcr     p15, 0, r0, c7, c5, 0       /* ICIALLU: invalidar I-cache */
    mcr     p15, 0, r0, c7, c5, 6       /* BPIALL: invalidar predictor de saltos */
    dsb
    isb

    /* 5. Configurar VBAR = _start y reactivar I-cache + predictor de saltos */
    ldr     r0, =_start
    mcr     p15, 0, r0, c12, c0, 0
    mrc     p15, 0, r0, c1, c0, 0
    orr     r0, r0, #(1 << 12)          /* I: I-cache on */
    orr     r0, r0, #(1 << 11)          /* Z: branch prediction on */
    mcr     p15, 0, r0, c1, c0, 0
    isb

    /* Pilas alineadas a 8 bytes (tamanos en ocram.ld) */
    cps     #0x12                       /* modo IRQ */
    ldr     sp, =__pila_irq_tope
    cps     #0x13                       /* modo SVC */
    ldr     sp, =__pila_svc_tope

    /* .bss en cero */
    ldr     r0, =__bss_start
    ldr     r1, =__bss_end
    mov     r2, #0
1:  cmp     r0, r1
    strlo   r2, [r0], #4
    blo     1b

    /* Limpiar registros de proposito general antes de entrar a C */
    mov     r0, #0
    mov     r1, #0
    mov     r2, #0
    mov     r3, #0
    mov     r4, #0
    mov     r5, #0
    mov     r6, #0
    mov     r7, #0
    mov     r8, #0
    mov     r9, #0
    mov     r10, #0
    mov     r11, #0
    mov     r12, #0
    mov     lr, #0

    bl      main
2:  b       2b

/* Entrada de IRQ: guarda los registros que C puede modificar y vuelve con LR-4 */
irq_entry:
    sub     lr, lr, #4
    push    {r0-r3, r12, lr}
    bl      irq_despachar
    ldmfd   sp!, {r0-r3, r12, pc}^
