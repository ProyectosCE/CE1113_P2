`timescale 1ns/1ps

module tb_bt_uart;
    localparam int DIV = 8;
    logic clk = 0;
    logic reset = 1;
    logic [2:0] avs_address = 0;
    logic avs_read = 0;
    logic [31:0] avs_readdata;
    logic avs_write = 0;
    logic [31:0] avs_writedata = 0;
    logic uart_rx = 1;
    logic uart_tx;
    logic irq;

    bt_uart dut (.*);
    always #10 clk = ~clk;

    task automatic escribir(input logic [2:0] dir, input logic [31:0] dato);
        @(negedge clk);
        avs_address = dir;
        avs_writedata = dato;
        avs_write = 1;
        @(negedge clk);
        avs_write = 0;
    endtask

    task automatic leer(input logic [2:0] dir, output logic [31:0] dato);
        @(negedge clk);
        avs_address = dir;
        avs_read = 1;
        @(posedge clk);
        #1 dato = avs_readdata;
        @(negedge clk);
        avs_read = 0;
    endtask

    task automatic enviar_uart(input logic [7:0] dato);
        uart_rx = 0;
        repeat (DIV) @(posedge clk);
        for (int i = 0; i < 8; ++i) begin
            uart_rx = dato[i];
            repeat (DIV) @(posedge clk);
        end
        uart_rx = 1;
        repeat (DIV) @(posedge clk);
    endtask

    task automatic recibir_uart(output logic [7:0] dato);
        @(negedge uart_tx);
        repeat (DIV + DIV/2) @(posedge clk);
        for (int i = 0; i < 8; ++i) begin
            dato[i] = uart_tx;
            repeat (DIV) @(posedge clk);
        end
        if (!uart_tx) $fatal(1, "bit de parada TX invalido");
    endtask

    logic [31:0] r;
    logic [7:0] tx_recibido;
    initial begin
        repeat (5) @(posedge clk);
        reset = 0;

        leer(3'd5, r);
        if (r != 32'h4254010D) $fatal(1, "ID incorrecto: %08x", r);
        escribir(3'd3, DIV);
        escribir(3'd4, 2);
        escribir(3'd2, 1);

        enviar_uart(8'hA5);
        enviar_uart(8'h3C);
        repeat (4) @(posedge clk);
        leer(3'd1, r);
        if (r[13:0] != 2 || !irq) $fatal(1, "nivel/IRQ RX incorrectos: %08x irq=%b", r, irq);
        leer(3'd0, r);
        if (r[7:0] != 8'hA5) $fatal(1, "primer byte RX incorrecto: %02x", r[7:0]);
        leer(3'd0, r);
        if (r[7:0] != 8'h3C) $fatal(1, "segundo byte RX incorrecto: %02x", r[7:0]);
        repeat (2) @(posedge clk);
        if (irq) $fatal(1, "IRQ no bajo al vaciar RX");

        fork
            recibir_uart(tx_recibido);
            escribir(3'd0, 8'h96);
        join
        if (tx_recibido != 8'h96) $fatal(1, "byte TX incorrecto: %02x", tx_recibido);

        escribir(3'd2, 32'hE);  // limpiar FIFO y desbordes
        leer(3'd1, r);
        if (r[13:0] != 0 || r[31:30] != 0) $fatal(1, "CONTROL no limpio ESTADO: %08x", r);

        $display("bt_uart: RX, TX, registros e IRQ OK");
        $finish;
    end

    initial begin
        #2_000_000;
        $fatal(1, "timeout");
    end
endmodule
