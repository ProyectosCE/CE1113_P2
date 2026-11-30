# Componente de Platform Designer: UART Bluetooth propio del reproductor.
package require -exact qsys 16.1

set_module_property NAME bt_uart
set_module_property VERSION 1.0
set_module_property GROUP "Reproductor"
set_module_property DISPLAY_NAME "bt_uart (UART Bluetooth propio)"
set_module_property DESCRIPTION "UART 8N1 con divisor programable, FIFO RX de 8 KiB, FIFO TX e interrupcion"
set_module_property AUTHOR "CE1113 Proyecto II"
set_module_property INSTANTIATE_IN_SYSTEM_MODULE true
set_module_property EDITABLE false
set_module_property REPORT_TO_TALKBACK false
set_module_property ALLOW_GREYBOX_GENERATION false
set_module_property REPORT_HIERARCHY false

add_fileset QUARTUS_SYNTH QUARTUS_SYNTH "" ""
set_fileset_property QUARTUS_SYNTH TOP_LEVEL bt_uart
add_fileset_file bt_uart.sv SYSTEM_VERILOG PATH bt_uart.sv TOP_LEVEL_FILE

add_fileset SIM_VERILOG SIM_VERILOG "" ""
set_fileset_property SIM_VERILOG TOP_LEVEL bt_uart
add_fileset_file bt_uart.sv SYSTEM_VERILOG PATH bt_uart.sv

add_interface clock clock end
set_interface_property clock clockRate 0
add_interface_port clock clk clk Input 1

add_interface reset reset end
set_interface_property reset associatedClock clock
set_interface_property reset synchronousEdges DEASSERT
add_interface_port reset reset reset Input 1

# Seis registros de 32 bits; las lecturas tienen latencia fija de un ciclo.
add_interface s0 avalon end
set_interface_property s0 addressUnits WORDS
set_interface_property s0 associatedClock clock
set_interface_property s0 associatedReset reset
set_interface_property s0 bitsPerSymbol 8
set_interface_property s0 burstOnBurstBoundariesOnly false
set_interface_property s0 explicitAddressSpan 0
set_interface_property s0 holdTime 0
set_interface_property s0 linewrapBursts false
set_interface_property s0 maximumPendingReadTransactions 0
set_interface_property s0 readLatency 1
set_interface_property s0 readWaitTime 0
set_interface_property s0 setupTime 0
set_interface_property s0 timingUnits Cycles
set_interface_property s0 writeWaitTime 0
add_interface_port s0 avs_address address Input 3
add_interface_port s0 avs_read read Input 1
add_interface_port s0 avs_readdata readdata Output 32
add_interface_port s0 avs_write write Input 1
add_interface_port s0 avs_writedata writedata Input 32

add_interface uart conduit end
set_interface_property uart associatedClock clock
set_interface_property uart associatedReset reset
add_interface_port uart uart_rx RXD Input 1
add_interface_port uart uart_tx TXD Output 1

add_interface irq interrupt sender
set_interface_property irq associatedClock clock
set_interface_property irq associatedReset reset
add_interface_port irq irq irq Output 1
