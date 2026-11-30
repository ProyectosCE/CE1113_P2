// Testbench autoverificable de dsp_filter (version 0x03: cascada de 8 biquads con 2 bits de
// margen entre etapas).
// Uso: tests/hw/sim.sh dsp_filter
// Prueba los registros, el banco de 40 coeficientes, el bypass, la MAC con un filtro sencillo
// calculado a mano (el ejemplo de la seccion 9.5 de docs/dsp/especificacion-modulo.md) en la
// primera y en la ultima etapa, el estado por canal, LIMPIAR, el bit SATURO (por una etapa y por
// la salida final) y el descarte de DATA_IN con OCUPADO = 1.
`timescale 1ns/1ps
module tb_dsp_filter;

    logic        clk = 0, reset = 1;
    logic [2:0]  address = '0;
    logic        read = 0, write = 0;
    logic [31:0] writedata = '0;
    logic [31:0] readdata;

    int errores = 0;

    localparam logic [2:0] CTRL = 3'd0, STATUS = 3'd1, DATA_IN = 3'd2, DATA_OUT = 3'd3,
                           COEF_IDX = 3'd4, COEF_DATA = 3'd5, INFO = 3'd6;

    // Bits de CTRL
    localparam logic [31:0] EN = 32'h1, LIMPIAR = 32'h2, CANAL1 = 32'h4;

    // Muestras de prueba: cero, +-1, extremos de 16 bits y un valor cualquiera
    logic signed [15:0] entrada [6] = '{16'sd0, 16'sd1, -16'sd1, 16'sd32767, -16'sd32768, 16'sd1234};

    localparam int NUM_COEF = 40;   // 8 etapas x (b0 b1 b2 a1 a2)

    // Bancos de coeficientes (Q3.15, orden b0 b1 b2 a1 a2 por etapa); se arman con armar()
    logic [17:0] identidad      [NUM_COEF];   // b0 = 1.0 en cada etapa
    logic [17:0] promedio       [NUM_COEF];   // etapa 0: y = 0.5*x + 0.5*x1; el resto identidad
    logic [17:0] promedio_ult   [NUM_COEF];   // lo mismo en la etapa 7 (la ultima)
    logic [17:0] ganancia4      [NUM_COEF];   // etapa 0 con b0 ~ 4 (0x1FFFF, el maximo de Q3.15)
    logic [17:0] ganancia4_doble[NUM_COEF];   // b0 ~ 4 en las etapas 0 y 1
    logic [17:0] valores        [NUM_COEF];   // 40 valores distintos para escribir y leer el banco

    // Extremos, -1, 1, 1.0 y otros con y sin signo; valores[i] = base[i % 15] ^ (i << 12)
    // (los bits 17:12 distinguen cada indice)
    logic [17:0] base [15] = '{18'h1FFFF, 18'h20000, 18'h3FFFF, 18'h00001, 18'h08000,
                               18'h31650, 18'h0409A, 18'h381E4, 18'h03D95, 18'h12345,
                               18'h2ABCD, 18'h00000, 18'h10000, 18'h30000, 18'h0FFFF};

    // Banco identidad con b0 = valor en las etapas pedidas (b0 de la etapa e: indice 5*e)
    task automatic armar(output logic [17:0] c [NUM_COEF]);
        for (int i = 0; i < NUM_COEF; i++) c[i] = (i % 5 == 0) ? 18'h08000 : 18'h00000;
    endtask

    dsp_filter dut (
        .clk, .reset,
        .avs_address(address), .avs_read(read), .avs_readdata(readdata),
        .avs_write(write), .avs_writedata(writedata)
    );

    always #10 clk = ~clk;   // 50 MHz

    task automatic escribir(logic [2:0] a, logic [31:0] d);
        @(negedge clk); address = a; writedata = d; write = 1;
        @(negedge clk); write = 0;
    endtask

    task automatic leer(logic [2:0] a, output logic [31:0] d);
        @(negedge clk); address = a; read = 1;
        @(negedge clk); read = 0;
        d = readdata;
    endtask

    task automatic revisar(string nombre, logic ok, logic [31:0] dato);
        assert (ok)
        else begin
            $error("%s: leido %h (%0d)", nombre, dato, $signed(dato));
            errores++;
        end
    endtask

    // Carga los 40 coeficientes (cada escritura de COEF_DATA tambien borra el estado)
    task automatic cargar(logic [17:0] c [NUM_COEF]);
        for (int i = 0; i < NUM_COEF; i++) begin
            escribir(COEF_IDX, i);
            escribir(COEF_DATA, {{14{c[i][17]}}, c[i]});
        end
    endtask

    // Espera STATUS.LISTO (con limite) y devuelve DATA_OUT
    task automatic esperar_resultado(output logic signed [31:0] salida);
        logic [31:0] st = '0;
        int espera = 0;
        while (st[0] !== 1'b1 && espera < 100) begin
            leer(STATUS, st);
            espera++;
        end
        revisar("LISTO subio", espera < 100, st);
        leer(DATA_OUT, salida);
    endtask

    // Escribe una muestra, espera LISTO y devuelve DATA_OUT
    task automatic procesar(logic signed [15:0] muestra, output logic signed [31:0] salida);
        escribir(DATA_IN, {16'd0, muestra});
        esperar_resultado(salida);
    endtask

    initial begin
        logic [31:0] dato;
        logic signed [31:0] salida;

        armar(identidad);
        armar(promedio);
        promedio[0] = 18'h04000; promedio[1] = 18'h04000;
        armar(promedio_ult);
        promedio_ult[35] = 18'h04000; promedio_ult[36] = 18'h04000;
        armar(ganancia4);
        ganancia4[0] = 18'h1FFFF;
        armar(ganancia4_doble);
        ganancia4_doble[0] = 18'h1FFFF; ganancia4_doble[5] = 18'h1FFFF;
        for (int i = 0; i < NUM_COEF; i++) valores[i] = base[i % 15] ^ (18'(i) << 12);

        repeat (3) @(negedge clk);
        reset = 0;

        // 1. INFO: ID, version 0x03 y 40 coeficientes
        leer(INFO, dato);
        revisar("INFO", dato === 32'hD5F10328, dato);

        // 2. Tras el reset: LISTO = 0, OCUPADO = 0, SATURO = 0
        leer(STATUS, dato);
        revisar("STATUS tras reset", dato[2:0] === 3'b000, dato);

        // 3. Coeficientes de reset: identidad en cada etapa (b0 en 0, 5, ..., 35); el indice 40
        //    se lee como 0
        for (int i = 0; i <= NUM_COEF; i++) begin
            escribir(COEF_IDX, i);
            leer(COEF_DATA, dato);
            revisar($sformatf("coeficiente %0d tras reset", i),
                    dato === ((i < NUM_COEF && i % 5 == 0) ? 32'h00008000 : 32'h0), dato);
        end

        // 4. Escribir los 40 coeficientes (con basura en los bits 31:18) y leerlos extendidos en
        //    signo; las escrituras con indice 40 y 63 se ignoran y esos indices se leen como 0
        for (int i = 0; i < NUM_COEF; i++) begin
            escribir(COEF_IDX, i);
            escribir(COEF_DATA, {14'h2AAA, valores[i]});
        end
        escribir(COEF_IDX, 40);
        escribir(COEF_DATA, 32'h00012345);
        leer(COEF_DATA, dato);
        revisar("coeficiente 40 (no valido)", dato === 32'h0, dato);
        escribir(COEF_IDX, 63);
        escribir(COEF_DATA, 32'h00012345);
        leer(COEF_DATA, dato);
        revisar("coeficiente 63 (no valido)", dato === 32'h0, dato);
        for (int i = 0; i < NUM_COEF; i++) begin
            escribir(COEF_IDX, i);
            leer(COEF_DATA, dato);
            revisar($sformatf("coeficiente %0d", i),
                    dato === {{14{valores[i][17]}}, valores[i]}, dato);
        end

        // 5. Identidad con EN = 1: la salida es igual a la entrada tras las 8 etapas
        cargar(identidad);
        escribir(CTRL, EN);
        foreach (entrada[i]) begin
            procesar(entrada[i], salida);
            revisar($sformatf("identidad, muestra %0d", entrada[i]), salida == entrada[i], salida);
        end

        // 6. Bypass (EN = 0): la salida es igual a la entrada
        escribir(CTRL, 32'h0);
        foreach (entrada[i]) begin
            procesar(entrada[i], salida);
            revisar($sformatf("bypass, muestra %0d", entrada[i]), salida == entrada[i], salida);
        end

        // 7. Promedio (seccion 9.5 de la especificacion): 1000 -> 500, luego 2000 -> 1500
        cargar(promedio);
        escribir(CTRL, EN);
        procesar(16'sd1000, salida);
        revisar("promedio, 1000", salida == 500, salida);
        procesar(16'sd2000, salida);
        revisar("promedio, 2000 (con 1000 antes)", salida == 1500, salida);

        // 8. Canales independientes: el canal 1 no ve el historial del canal 0
        escribir(CTRL, EN | CANAL1);
        procesar(16'sd1000, salida);
        revisar("canal 1, 1000", salida == 500, salida);

        // 9. LIMPIAR borra el historial: en el canal 0, 1000 -> 500 otra vez (no 1500)
        escribir(CTRL, EN | LIMPIAR);
        procesar(16'sd1000, salida);
        revisar("LIMPIAR, canal 0, 1000", salida == 500, salida);

        // 10. Promedio en la ultima etapa (indices 35 y 36): la muestra recorre las 8 etapas y
        //     la etapa 7 guarda su propio historial
        cargar(promedio_ult);
        escribir(CTRL, EN);
        procesar(16'sd1000, salida);
        revisar("promedio en la etapa 7, 1000", salida == 500, salida);
        procesar(16'sd2000, salida);
        revisar("promedio en la etapa 7, 2000 (con 1000 antes)", salida == 1500, salida);

        // 11. SATURO por la salida final: con ganancia ~4 en una etapa, el margen de 2 bits
        //     alcanza y la etapa no satura, pero el resultado no cabe en 16 bits: la salida queda
        //     en 32767 (o -32768) y SATURO = 1. Escribir COEF_DATA lo borra
        cargar(ganancia4);
        leer(STATUS, dato);
        revisar("SATURO en 0 antes de saturar", dato[2] === 1'b0, dato);
        procesar(16'sd32767, salida);
        revisar("ganancia 4, 32767", salida == 32767, salida);
        leer(STATUS, dato);
        revisar("SATURO en 1 (salida final)", dato[2] === 1'b1, dato);
        procesar(-16'sd32768, salida);
        revisar("ganancia 4, -32768", salida == -32768, salida);
        escribir(COEF_IDX, 0);
        escribir(COEF_DATA, 32'h00008000);
        leer(STATUS, dato);
        revisar("SATURO borrado al escribir COEF_DATA", dato[2] === 1'b0, dato);

        // 12. Con ganancia ~4 en una etapa, una muestra pequena no satura nada: 1000 -> ~4000
        cargar(ganancia4);
        procesar(16'sd1000, salida);
        revisar("ganancia 4, 1000", salida == 4000, salida);
        leer(STATUS, dato);
        revisar("SATURO en 0 sin saturar", dato[2] === 1'b0, dato);

        // 13. SATURO por una etapa: con ganancia ~4 en las etapas 0 y 1, la etapa 1 pasa de 4
        //     veces la escala completa y se satura; la salida queda en 32767
        cargar(ganancia4_doble);
        procesar(16'sd32767, salida);
        revisar("ganancia 16, 32767", salida == 32767, salida);
        leer(STATUS, dato);
        revisar("SATURO en 1 (etapa)", dato[2] === 1'b1, dato);

        // 14. El bypass nunca enciende SATURO, ni con los extremos
        escribir(CTRL, LIMPIAR);
        procesar(16'sd32767, salida);
        procesar(-16'sd32768, salida);
        revisar("bypass, -32768", salida == -32768, salida);
        leer(STATUS, dato);
        revisar("SATURO en 0 en bypass", dato[2] === 1'b0, dato);

        // 15. DATA_IN con OCUPADO = 1: la segunda escritura seguida se descarta
        cargar(identidad);
        escribir(CTRL, EN);
        escribir(DATA_IN, 32'd111);
        escribir(DATA_IN, 32'd222);
        esperar_resultado(salida);
        revisar("DATA_OUT con escritura descartada", salida == 111, salida);
        leer(DATA_IN, dato);
        revisar("DATA_IN conserva la primera muestra", dato === 32'd111, dato);

        // 16. CTRL se lee de vuelta (EN y CANAL; LIMPIAR siempre 0)
        escribir(CTRL, 32'h7);
        leer(CTRL, dato);
        revisar("lectura CTRL", dato[2:0] === 3'b101, dato);

        if (errores == 0) $display("RESULTADO dsp_filter: OK (todas las pruebas pasaron)");
        else              $display("RESULTADO dsp_filter: %0d FALLAS", errores);
        $finish;
    end

endmodule
