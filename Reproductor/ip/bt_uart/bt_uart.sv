// bt_uart - UART 8N1 propio con interfaz Avalon-MM.
//
// Reloj esperado: 50 MHz. DIVISOR contiene ciclos por bit (434 para 115200 bit/s,
// 5208 para 9600 bit/s). El cambio se aplica al siguiente caracter.
//
// Mapa de registros (offset en bytes):
//   0x00 DATOS    R: extrae un byte del FIFO RX; W: agrega un byte al FIFO TX
//   0x04 ESTADO   [13:0] nivel RX, [24:16] espacio TX, [30] overflow RX,
//                 [31] overflow TX
//   0x08 CONTROL  [0] habilita IRQ, [1] vacia RX, [2] vacia TX,
//                 [3] limpia banderas de overflow
//   0x0C DIVISOR  ciclos por bit (minimo 4)
//   0x10 UMBRAL   nivel RX que activa IRQ (1..8192)
//   0x14 ID       0x4254010D: "BT", version 1, log2(FIFO RX)=13
module bt_uart (
    input  logic        clk,
    input  logic        reset,

    input  logic [2:0]  avs_address,
    input  logic        avs_read,
    output logic [31:0] avs_readdata,
    input  logic        avs_write,
    input  logic [31:0] avs_writedata,

    input  logic        uart_rx,
    output logic        uart_tx,
    output logic        irq
);
    localparam int RX_AW = 13;
    localparam int RX_N  = 1 << RX_AW;
    localparam int TX_AW = 8;
    localparam int TX_N  = 1 << TX_AW;

    localparam logic [2:0] R_DATOS   = 3'd0;
    localparam logic [2:0] R_ESTADO  = 3'd1;
    localparam logic [2:0] R_CONTROL = 3'd2;
    localparam logic [2:0] R_DIVISOR = 3'd3;
    localparam logic [2:0] R_UMBRAL  = 3'd4;
    localparam logic [2:0] R_ID      = 3'd5;
    localparam logic [31:0] ID       = 32'h4254_010D;

    (* ramstyle = "M10K, no_rw_check" *) logic [7:0] rx_mem [0:RX_N-1];
    (* ramstyle = "M10K, no_rw_check" *) logic [7:0] tx_mem [0:TX_N-1];

    logic [RX_AW-1:0] rx_wr_ptr, rx_rd_ptr;
    logic [RX_AW:0]   rx_count;
    logic [TX_AW-1:0] tx_wr_ptr, tx_rd_ptr;
    logic [TX_AW:0]   tx_count;
    logic             rx_overflow, tx_overflow;
    logic             irq_en;
    logic [15:0]      divisor;
    logic [RX_AW:0]   umbral;

    wire [TX_AW:0] tx_espacio = TX_N - tx_count;
    assign irq = irq_en && (rx_count >= umbral);

    // Sincronizador y detector de inicio del receptor.
    logic rx_meta, rx_sync, rx_prev;
    wire  rx_inicio = rx_prev && !rx_sync;

    typedef enum logic [1:0] {RX_IDLE, RX_START, RX_BITS, RX_STOP} rx_estado_t;
    rx_estado_t rx_estado;
    logic [15:0] rx_timer;
    logic [2:0]  rx_bit;
    logic [7:0]  rx_shift;
    logic        rx_push;
    logic [7:0]  rx_push_data;

    // Transmisor: al quedar libre extrae un byte del FIFO y genera start, 8 datos y stop.
    typedef enum logic [1:0] {TX_IDLE, TX_START, TX_BITS, TX_STOP} tx_estado_t;
    tx_estado_t tx_estado;
    logic [15:0] tx_timer;
    logic [2:0]  tx_bit;
    logic [7:0]  tx_shift;
    logic        tx_pop;

    wire cpu_rx_pop = avs_read && (avs_address == R_DATOS) && (rx_count != 0);
    wire cpu_tx_push = avs_write && (avs_address == R_DATOS) && (tx_count != TX_N);
    wire limpia_rx = avs_write && (avs_address == R_CONTROL) && avs_writedata[1];
    wire limpia_tx = avs_write && (avs_address == R_CONTROL) && avs_writedata[2];

    always_ff @(posedge clk) begin
        if (reset) begin
            rx_meta <= 1'b1;
            rx_sync <= 1'b1;
            rx_prev <= 1'b1;
        end else begin
            rx_meta <= uart_rx;
            rx_sync <= rx_meta;
            rx_prev <= rx_sync;
        end
    end

    // Receptor. Se valida el start en su centro y el stop antes de aceptar el byte.
    always_ff @(posedge clk) begin
        rx_push <= 1'b0;
        if (reset) begin
            rx_estado    <= RX_IDLE;
            rx_timer     <= '0;
            rx_bit       <= '0;
            rx_shift     <= '0;
            rx_push_data <= '0;
        end else begin
            case (rx_estado)
                RX_IDLE: if (rx_inicio) begin
                    rx_timer  <= (divisor >> 1) - 1'b1;
                    rx_estado <= RX_START;
                end
                RX_START: if (rx_timer != 0) begin
                    rx_timer <= rx_timer - 1'b1;
                end else if (!rx_sync) begin
                    rx_timer  <= divisor - 1'b1;
                    rx_bit    <= 3'd0;
                    rx_estado <= RX_BITS;
                end else begin
                    rx_estado <= RX_IDLE;
                end
                RX_BITS: if (rx_timer != 0) begin
                    rx_timer <= rx_timer - 1'b1;
                end else begin
                    rx_shift[rx_bit] <= rx_sync;
                    rx_timer <= divisor - 1'b1;
                    if (rx_bit == 3'd7)
                        rx_estado <= RX_STOP;
                    else
                        rx_bit <= rx_bit + 1'b1;
                end
                RX_STOP: if (rx_timer != 0) begin
                    rx_timer <= rx_timer - 1'b1;
                end else begin
                    if (rx_sync) begin
                        rx_push_data <= rx_shift;
                        rx_push <= 1'b1;
                    end
                    rx_estado <= RX_IDLE;
                end
                default: rx_estado <= RX_IDLE;
            endcase
        end
    end

    always_ff @(posedge clk) begin
        tx_pop <= 1'b0;
        if (reset || limpia_tx) begin
            tx_estado <= TX_IDLE;
            tx_timer  <= '0;
            tx_bit    <= '0;
            tx_shift  <= '0;
            uart_tx   <= 1'b1;
        end else begin
            case (tx_estado)
                TX_IDLE: begin
                    uart_tx <= 1'b1;
                    if (tx_count != 0) begin
                        tx_shift <= tx_mem[tx_rd_ptr];
                        tx_pop   <= 1'b1;
                        uart_tx  <= 1'b0;
                        tx_timer <= divisor - 1'b1;
                        tx_estado <= TX_START;
                    end
                end
                TX_START: if (tx_timer != 0) begin
                    tx_timer <= tx_timer - 1'b1;
                end else begin
                    uart_tx <= tx_shift[0];
                    tx_bit <= 3'd0;
                    tx_timer <= divisor - 1'b1;
                    tx_estado <= TX_BITS;
                end
                TX_BITS: if (tx_timer != 0) begin
                    tx_timer <= tx_timer - 1'b1;
                end else if (tx_bit == 3'd7) begin
                    uart_tx <= 1'b1;
                    tx_timer <= divisor - 1'b1;
                    tx_estado <= TX_STOP;
                end else begin
                    tx_bit <= tx_bit + 1'b1;
                    uart_tx <= tx_shift[tx_bit + 1'b1];
                    tx_timer <= divisor - 1'b1;
                end
                TX_STOP: if (tx_timer != 0) begin
                    tx_timer <= tx_timer - 1'b1;
                end else begin
                    uart_tx <= 1'b1;
                    tx_estado <= TX_IDLE;
                end
                default: tx_estado <= TX_IDLE;
            endcase
        end
    end

    // FIFO RX: productor UART y consumidor Avalon pueden avanzar en el mismo ciclo.
    always_ff @(posedge clk) begin
        if (reset || limpia_rx) begin
            rx_wr_ptr   <= '0;
            rx_rd_ptr   <= '0;
            rx_count    <= '0;
            rx_overflow <= 1'b0;
        end else begin
            if (rx_push && rx_count != RX_N) begin
                rx_mem[rx_wr_ptr] <= rx_push_data;
                rx_wr_ptr <= rx_wr_ptr + 1'b1;
            end else if (rx_push) begin
                rx_overflow <= 1'b1;
            end
            if (cpu_rx_pop)
                rx_rd_ptr <= rx_rd_ptr + 1'b1;
            case ({rx_push && (rx_count != RX_N), cpu_rx_pop})
                2'b10: rx_count <= rx_count + 1'b1;
                2'b01: rx_count <= rx_count - 1'b1;
                default: ;
            endcase
            if (avs_write && avs_address == R_CONTROL && avs_writedata[3])
                rx_overflow <= 1'b0;
        end
    end

    // FIFO TX: productor Avalon y consumidor UART pueden avanzar en el mismo ciclo.
    always_ff @(posedge clk) begin
        if (reset || limpia_tx) begin
            tx_wr_ptr   <= '0;
            tx_rd_ptr   <= '0;
            tx_count    <= '0;
            tx_overflow <= 1'b0;
        end else begin
            if (cpu_tx_push) begin
                tx_mem[tx_wr_ptr] <= avs_writedata[7:0];
                tx_wr_ptr <= tx_wr_ptr + 1'b1;
            end else if (avs_write && avs_address == R_DATOS) begin
                tx_overflow <= 1'b1;
            end
            if (tx_pop)
                tx_rd_ptr <= tx_rd_ptr + 1'b1;
            case ({cpu_tx_push, tx_pop})
                2'b10: tx_count <= tx_count + 1'b1;
                2'b01: tx_count <= tx_count - 1'b1;
                default: ;
            endcase
            if (avs_write && avs_address == R_CONTROL && avs_writedata[3])
                tx_overflow <= 1'b0;
        end
    end

    always_ff @(posedge clk) begin
        if (reset) begin
            irq_en  <= 1'b0;
            divisor <= 16'd434;
            umbral  <= 14'd256;
        end else if (avs_write) begin
            case (avs_address)
                R_CONTROL: irq_en <= avs_writedata[0];
                R_DIVISOR: divisor <= (avs_writedata[15:0] < 16'd4) ? 16'd4
                                                                          : avs_writedata[15:0];
                R_UMBRAL: begin
                    if (avs_writedata[13:0] == 0)
                        umbral <= 14'd1;
                    else if (avs_writedata[13:0] > RX_N)
                        umbral <= RX_N;
                    else
                        umbral <= avs_writedata[13:0];
                end
                default: ;
            endcase
        end
    end

    // Lectura Avalon registrada. DATOS devuelve el byte anterior a incrementar rx_rd_ptr.
    always_ff @(posedge clk) begin
        if (reset) begin
            avs_readdata <= '0;
        end else if (avs_read) begin
            case (avs_address)
                R_DATOS:   avs_readdata <= (rx_count != 0) ? {24'd0, rx_mem[rx_rd_ptr]} : 32'd0;
                R_ESTADO:  avs_readdata <= {tx_overflow, rx_overflow, 5'd0,
                                            tx_espacio, 2'd0, rx_count};
                R_CONTROL: avs_readdata <= {31'd0, irq_en};
                R_DIVISOR: avs_readdata <= {16'd0, divisor};
                R_UMBRAL:  avs_readdata <= {{(32-(RX_AW+1)){1'b0}}, umbral};
                R_ID:      avs_readdata <= ID;
                default:   avs_readdata <= 32'd0;
            endcase
        end
    end
endmodule
